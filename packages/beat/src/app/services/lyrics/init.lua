-- The lyrics of what plays. They are looked for when something wants to show them and not before, so what somebody listens to
-- is not sent anywhere for nothing. What was found is kept in a file for each song, with what was changed about it.
local json = require("json")
local wonderland = require("wonderland")
local files = require("beat.files")
local md5 = require("beat.music.md5")
local names = require("beat.music.names")
local paths = require("beat.paths")
local sources = require("beat.app.services.lyrics.sources")
local lyricsText = require("beat.app.services.lyrics.text")

local time = wonderland.time

-- How many songs are kept at hand.
local MOST = 6
-- When a source is asked again that didn't answer, and after how many days for a song that nobody had.
local AGAIN, DAYS = 30, 7
-- The least between two frames.
local FRAME = 1 / 60

---@class beat.LyricsEntry
---@field track beat.Track
---@field key string
---@field state "looking"|"found"|"none"|"instrumental"|"offline"
---@field lyrics beat.Lyrics?
---@field raw string?
---@field source string? # Who had them
---@field offset number # How many seconds later they are than they say
---@field refused table<string, true?> # Whose were wrong
---@field retryAt number?
---@field turn number # Which search this is, so that an answer to another is not taken for one to this
---@field used number

---@class beat.LyricsService: beat.Service
---@field http beat.HttpService
---@field settings beat.SettingsService
---@field playback beat.PlaybackService
---@field toasts beat.ToastsService
---@field entries beat.LyricsEntry[]
---@field said unknown # What the settings said of the sources
---@field choices beat.LyricsChoice[]
---@field waiting { handle: threading.Handle, answer: fun(said: unknown) }[]
---@field uses number
---@field revision number # Another one whenever what is shown is
---@field shownRevision number
---@field nextAt number? # When what is drawn is another picture
local Lyrics = {}
Lyrics.__index = Lyrics
Lyrics.needs = { "http", "settings", "playback", "toasts" }

---@param deps { http: beat.HttpService, settings: beat.SettingsService, playback: beat.PlaybackService, toasts: beat.ToastsService }
---@return beat.LyricsService
function Lyrics.new(deps)
	return setmetatable({
		http = deps.http, settings = deps.settings, playback = deps.playback, toasts = deps.toasts, entries = {}, choices = {}, waiting = {}, uses = 0, revision = 0, shownRevision = 0
	}, Lyrics)
end

---@param key string
---@return string
local function fileOf(key) return paths.file("lyrics/" .. md5.sumhexa(key) .. ".json") end

---@private
---@param id string?
---@return boolean
function Lyrics:isOn(id)
	for _, choice in ipairs(self.choices) do
		if choice.source.id == id then return choice.isOn end
	end
	return false
end

---@param self beat.LyricsService
---@param entry beat.LyricsEntry
local function save(self, entry)
	local refused = {} ---@type string[]
	for id in pairs(entry.refused) do refused[#refused + 1] = id end
	table.sort(refused)
	files.write(fileOf(entry.key), json.encode({
		title = entry.track.title, artist = entry.track.artist, source = entry.source, raw = entry.raw, isInstrumental = entry.state == "instrumental", offset = entry.offset,
		refused = refused, asked = tostring(self.said), at = os.time()
	}))
end

---@param entry beat.LyricsEntry
---@param raw string
---@param isInstrumental boolean
---@param source string?
local function take(entry, raw, isInstrumental, source)
	entry.raw, entry.source = raw, source
	entry.lyrics = not isInstrumental and lyricsText.parse(raw) or nil
	entry.state = (isInstrumental or entry.lyrics?.lines[1] == nil) and "instrumental" or "found"
end

--- What was found another time, if it is still worth something.
---@param self beat.LyricsService
---@param entry beat.LyricsEntry
---@return boolean
local function remembered(self, entry)
	local raw = files.read(fileOf(entry.key))
	local ok, said = pcall(|| -> json.decode(assert(raw)):unpack())
	if not ok or type(said) ~= "table" then return false end
	local kept = said --[[@as table<string, unknown>]]
	entry.offset = tonumber(kept.offset) or 0
	for _, id in ipairs((type(kept.refused) == "table" and kept.refused or {}) --[[@as unknown[] ]]) do entry.refused[tostring(id)] = true end
	if type(kept.raw) == "string" and type(kept.source) == "string" and self:isOn(kept.source --[[@as string]]) then
		take(entry, kept.raw --[[@as string]], kept.isInstrumental == true, kept.source --[[@as string]])
		return true
	end
	if kept.raw == nil and kept.asked == tostring(self.said) and os.time() - (tonumber(kept.at) or 0) < DAYS * 86400 then
		entry.state = "none"
		return true
	end
	return false
end

local look ---@type fun(self: beat.LyricsService, entry: beat.LyricsEntry)

--- Asks one after the other. The first that knows when it is sung is taken, or else the first that has the words.
---@param self beat.LyricsService
---@param entry beat.LyricsEntry
function look(self, entry)
	entry.state, entry.retryAt, entry.turn = "looking", nil, entry.turn + 1
	local turn, order = entry.turn, {} ---@type number, beat.LyricsSource[]
	for _, choice in ipairs(self.choices) do
		if choice.isOn and not entry.refused[choice.source.id] then order[#order + 1] = choice.source end
	end
	local best, isSilent = nil, false ---@type { found: beat.LyricsFound, id: string }?, boolean
	---@param at number
	local function ask(at)
		local source = order[at]
		if source == nil then
			self.revision += 1
			if best ~= nil then
				take(entry, best.found.raw, best.found.isInstrumental == true, best.id)
				save(self, entry)
			elseif next(entry.refused) ~= nil then
				-- After the last it starts from the first.
				entry.refused = {}
				self.toasts:show("No other lyrics found")
				return look(self, entry)
			elseif isSilent then
				entry.state, entry.retryAt = "offline", time.now() + AGAIN
			else
				entry.state, entry.raw, entry.lyrics, entry.source = "none", nil, nil, nil
				save(self, entry)
			end
			return
		end
		local isAnswered = false
		source.find(self, entry.track, function(found)
			if isAnswered or entry.turn ~= turn then return end
			isAnswered = true
			if found == nil then isSilent = true end
			if found then
				local isSynced = not found.isInstrumental and lyricsText.parse(found.raw).isSynced
				local isBetter = best == nil or best.found.isInstrumental == true and not found.isInstrumental
				if isSynced or isBetter then best = { found = found, id = source.id } end
				-- Somebody else may have the words of what one says has none.
				if isSynced then return ask(#order + 1) end
			end
			ask(at + 1)
		end)
	end
	ask(1)
end

--- The lyrics of a song, which are looked for when this is asked first.
---@param track beat.Track
---@return beat.LyricsEntry
function Lyrics:of(track)
	local said = self.settings:plugin("lyrics").sources
	if said ~= self.said or self.choices[1] == nil then
		self.said, self.choices, self.entries = said, sources.read(said), {}
		self.revision += 1
	end
	self.uses += 1
	local entries = self.entries
	for at = 1, #entries do
		local entry = entries[at]
		if entry.track == track then
			entry.used = self.uses
			if entry.retryAt ~= nil and time.now() >= entry.retryAt then look(self, entry) end
			return entry
		end
	end
	local entry = { track = track, key = names.trackKey(track), state = "looking", offset = 0, refused = {}, turn = 0, used = self.uses } ---@type beat.LyricsEntry
	if #entries >= MOST then
		local oldest = 1
		for at = 2, #entries do
			if assert(entries[at]).used < assert(entries[oldest]).used then oldest = at end
		end
		assert(entries[oldest]).turn += 1
		table.remove(entries, oldest)
	end
	entries[#entries + 1] = entry
	if not remembered(self, entry) then look(self, entry) end
	return entry
end

--- Those of what plays.
---@return beat.LyricsEntry?
function Lyrics:current()
	local track = self.playback:current()
	return track ~= nil and self:of(track) or nil
end

--- How far the song is by the lyrics' own times.
---@param entry beat.LyricsEntry
---@return number
function Lyrics:position(entry) return self.playback.player:position() - entry.offset end

--- Which line is sung at a time, or nought before the first.
---@param lines beat.LyricsLine[]
---@param seconds number
---@return number
function Lyrics.lineAt(lines, seconds)
	local low, high = 0, #lines
	while low < high do
		local middle = math.ceil((low + high) / 2)
		if assert(lines[middle]).at <= seconds then low = middle else high = middle - 1 end
	end
	return low
end

--- What is drawn is another picture at a time: it is drawn again then, as long as somebody still says so.
---@param at number
function Lyrics:drawAt(at)
	local known = self.nextAt
	if known == nil or at < known then self.nextAt = at end
end

--- Hears of what a thread comes back with.
---@param handle threading.Handle
---@param answer fun(said: unknown)
function Lyrics:await(handle, answer) self.waiting[#self.waiting + 1] = { handle = handle, answer = answer } end

---@param now number
---@return boolean? changed
---@return boolean|number? busy
---@return boolean? repaint
function Lyrics:step(now)
	for at = #self.waiting, 1, -1 do
		local item = self.waiting[at]
		if item.handle:done() then
			table.remove(self.waiting, at)
			local ok, said = pcall(item.handle.join, item.handle)
			item.answer(ok and said or nil)
		end
	end
	local changed = self.revision ~= self.shownRevision
	self.shownRevision = self.revision
	local due = self.nextAt
	if due ~= nil and now >= due then
		self.nextAt = nil
		return changed, FRAME, true
	end
	local wait = due ~= nil and math.max(FRAME, due - now) or nil
	if self.waiting[1] ~= nil then wait = math.min(wait or 0.05, 0.05) end
	if changed or wait ~= nil then return changed, wait or false end
	return nil
end

function Lyrics:close()
	for _, item in ipairs(self.waiting) do pcall(item.handle.join, item.handle) end
	self.waiting = {}
end

function Lyrics:release() self:close() end

Lyrics.on = {
	--- These are of another song, or not in time: whoever is next is asked.
	---@param self beat.LyricsService
	["lyrics:another"] = function(self)
		local entry = self:current()
		if entry == nil or entry.state == "looking" then return end
		if entry.source ~= nil then entry.refused[entry.source] = true end
		entry.offset = 0
		self.revision += 1
		look(self, entry)
	end,
	--- They come sooner or later than they are sung.
	---@param self beat.LyricsService
	---@param message beat.CustomMessage
	["lyrics:shift"] = function(self, message)
		local entry = self:current()
		if entry == nil or entry.state ~= "found" then return end
		entry.offset = math.max(-30, math.min(30, math.floor((entry.offset + (tonumber(message.by) or 0)) * 100 + 0.5) / 100))
		self.revision += 1
		save(self, entry)
	end
}

return Lyrics
