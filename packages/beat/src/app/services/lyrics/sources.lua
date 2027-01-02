-- Where lyrics are looked for. Each is asked for one song and answers once: with what it has, with `false` when it has
-- none, and with nothing when it didn't answer, so that it can be asked again.
local json = require("json")
local threading = require("threading")
local files = require("beat.files")
local platform = require("beat.platform")
local sameName = require("beat.music.same_name")
local lyricsText = require("beat.app.services.lyrics.text")

local plain, first, short, typed, encoded = sameName.plain, sameName.first, sameName.short, sameName.typed, sameName.encoded

local sources = {}

---@class beat.LyricsFound
---@field raw string
---@field isInstrumental boolean?

---@alias beat.LyricsAnswer fun(found: beat.LyricsFound|false|nil)

---@class beat.LyricsSource
---@field id string
---@field name string
---@field about string
---@field isOff boolean? # Until somebody turns it on
---@field find fun(service: beat.LyricsService, track: beat.Track, answer: beat.LyricsAnswer)

-- Songs of these lengths are the same recording, in seconds.
local APART = 3
-- LRCLIB wants to know who asks.
local AGENT = { ["User-Agent"] = "beat/1.0 ( https://github.com/beat-player/beat )" }

---@param body string?
---@return table<string, unknown>?
local function decoded(body)
	local ok, said = pcall(|| -> json.decode(assert(body)):unpack())
	return ok and type(said) == "table" and said --[[@as table<string, unknown>]] or nil
end

---@param value unknown
---@return string?
local function textOf(value) return type(value) == "string" and value:find("%S") ~= nil and value --[[@as string]] or nil end

--- Whether a song somebody else has is this one.
---@param track beat.Track
---@param title unknown
---@param artist unknown
---@param seconds unknown
---@return boolean
local function isSame(track, title, artist, seconds)
	if type(title) ~= "string" or type(artist) ~= "string" then return false end
	if plain(title) ~= plain(track.title) then return false end
	local theirs, wanted = plain(artist), plain(first(track.artist))
	if theirs:find(wanted, 1, true) == nil and wanted:find(theirs, 1, true) == nil then return false end
	return track.duration <= 0 or type(seconds) == "number" and math.abs(seconds - track.duration) <= APART
end

--- What LRCLIB has of one song: each word of it, each line, or only what is sung.
---@param record table<string, unknown>
---@return beat.LyricsFound|false
local function fromRecord(record)
	if record.instrumental == true then return { raw = "", isInstrumental = true } end
	local file = textOf(record.lyricsfile)
	local lines = file ~= nil and record.hasWordSync == true and lyricsText.readFile(file) or nil
	if lines ~= nil then return { raw = lyricsText.write(lines) } end
	local raw = textOf(record.syncedLyrics) or textOf(record.plainLyrics)
	return raw ~= nil and { raw = raw } or false
end

---@param record table<string, unknown>
---@return number
local function worth(record)
	return record.hasWordSync == true and 3 or textOf(record.syncedLyrics) ~= nil and 2 or record.instrumental == true and 1 or 0
end

-- What NetEase has before the song: who wrote it, and so on.
local CREDITS = { "作词", "作曲", "编曲", "制作", "混音", "母带", "录音", "监制", "出品", "吉他", "贝斯", "和声", "发行" }

---@param raw string
---@return string
local function withoutCredits(raw)
	local kept = {} ---@type string[]
	for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
		local isCredit = line:sub(1, 1) == "{"
		for _, word in ipairs(CREDITS) do
			isCredit = isCredit or line:find(word, 1, true) ~= nil and (line:find(":", 11, true) ~= nil or line:find("：", 1, true) ~= nil)
		end
		if not isCredit then kept[#kept + 1] = line end
	end
	return table.concat(kept, "\n")
end

-- What reads the tags of a file, in a state of its own.
---@param file string
---@return fun(): string?
local function reader(file)
	return function() return require("beat.app.services.lyrics.embedded").read(file) end
end

---@type beat.LyricsSource[]
sources.list = {
	{
		id = "files", name = "Your files", about = "An .lrc file beside the song, or its tags",
		---@param service beat.LyricsService
		---@param track beat.Track
		---@param answer beat.LyricsAnswer
		find = function(service, track, answer)
			files.readAsync((track.path:gsub("%.[^%./\\]+$", "")) .. ".lrc", function(result)
				local raw = result.ok and textOf(result.data) or nil
				if raw ~= nil then return answer({ raw = raw }) end
				local ok, handle = pcall(threading.spawn, reader(track.path))
				if not ok then return answer(false) end
				service:await(handle --[[@as threading.Handle]], function(said)
					local text = textOf(said)
					answer(text ~= nil and { raw = text } or false)
				end)
			end)
		end
	},
	{
		id = "lrclib", name = "LRCLIB", about = "Free. Often has the time of every word",
		---@param service beat.LyricsService
		---@param track beat.Track
		---@param answer beat.LyricsAnswer
		find = function(service, track, answer)
			local function search()
				service.http:request({
					url = "https://lrclib.net/api/search?track_name=" .. encoded(typed(short(track.title))) .. "&artist_name=" .. encoded(typed(first(track.artist))), headers = AGENT,
					onDone = function(response)
						local list = response.status == 200 and decoded(response.body) or nil
						if list == nil then return answer(nil) end
						local best ---@type table<string, unknown>?
						for _, record in ipairs(list --[[@as table<string, unknown>[] ]]) do
							if isSame(track, record.trackName, record.artistName, record.duration) and (best == nil or worth(record) > worth(best)) then best = record end
						end
						answer(best ~= nil and fromRecord(best) or false)
					end
				})
			end
			service.http:request({
				url = ("https://lrclib.net/api/get?track_name=%s&artist_name=%s&album_name=%s&duration=%d"):format(encoded(typed(track.title)), encoded(typed(track.artist)), encoded(typed(track.album)), math.floor(track.duration + 0.5)),
				headers = AGENT,
				onDone = function(response)
					local record = response.status == 200 and decoded(response.body) or nil
					if record ~= nil and worth(record) >= 1 then return answer(fromRecord(record)) end
					if record == nil and response.status ~= 404 and response.status ~= 400 then return answer(nil) end
					-- It is under another album, or there is one with times among the others.
					search()
				end
			})
		end
	},
	{
		id = "netease", name = "NetEase Cloud Music", about = "Large. Has the time of every line",
		---@param service beat.LyricsService
		---@param track beat.Track
		---@param answer beat.LyricsAnswer
		find = function(service, track, answer)
			service.http:request({
				url = "https://music.163.com/api/search/get?type=1&limit=10&s=" .. encoded(typed(first(track.artist) .. " " .. short(track.title))),
				onDone = function(response)
					local said = response.status == 200 and decoded(response.body) or nil
					if said == nil then return answer(nil) end
					local songs = (said.result --[[@as table<string, unknown>?]])?.songs --[[@as table<string, unknown>[]?]]
					local id ---@type number?
					for _, song in ipairs(songs or {}) do
						local artists = {} ---@type string[]
						for at, artist in ipairs((song.artists or {}) --[[@as table<string, unknown>[] ]]) do artists[at] = tostring(artist.name) end
						if id == nil and type(song.id) == "number" and isSame(track, song.name, table.concat(artists, " "), (tonumber(song.duration) or 0) / 1000) then id = song.id --[[@as number]] end
					end
					if id == nil then return answer(false) end
					service.http:request({
						url = ("https://music.163.com/api/song/lyric?id=%d&lv=1&kv=1&tv=-1"):format(id),
						onDone = function(lyric)
							local own = lyric.status == 200 and decoded(lyric.body) or nil
							if own == nil then return answer(nil) end
							local raw = textOf((own.lrc --[[@as table<string, unknown>?]])?.lyric)
							if own.nolyric == true or raw ~= nil and raw:find("纯音乐", 1, true) then return answer({ raw = "", isInstrumental = true }) end
							raw = raw ~= nil and textOf(withoutCredits(raw)) or nil
							answer(raw ~= nil and { raw = raw } or false)
						end
					})
				end
			})
		end
	},
	{
		id = "ovh", name = "lyrics.ovh", about = "No times. Can be the wrong song", isOff = true,
		---@param service beat.LyricsService
		---@param track beat.Track
		---@param answer beat.LyricsAnswer
		find = function(service, track, answer)
			service.http:request({
				url = "https://api.lyrics.ovh/v1/" .. encoded(typed(first(track.artist))) .. "/" .. encoded(typed(short(track.title))),
				onDone = function(response)
					if response.status == 404 then return answer(false) end
					local said = response.status == 200 and decoded(response.body) or nil
					if said == nil then return answer(nil) end
					local raw = textOf(said.lyrics)
					-- It has every line twice as far from the next.
					answer(raw ~= nil and { raw = (raw:gsub("^Paroles de la chanson[^\n]*\n", ""):gsub("\n\n", "\n")) } or false)
				end
			})
		end
	}
}

-- A page on the web can't ask this one.
if platform.web then table.remove(sources.list, 3) end

sources.byId = {} ---@type table<string, beat.LyricsSource?>
for _, source in ipairs(sources.list) do sources.byId[source.id] = source end

---@class beat.LyricsChoice
---@field source beat.LyricsSource
---@field isOn boolean

--- In which order they are asked and which of them are, as the settings have it: their names, with a minus before one that is not.
---@param said unknown
---@return beat.LyricsChoice[]
function sources.read(said)
	local made, has = {}, {} ---@type beat.LyricsChoice[], table<string, true?>
	for minus, id in (type(said) == "string" and said or ""):gmatch("(%-?)(%w+)") do
		local source = sources.byId[id]
		if source ~= nil and not has[id] then
			has[id], made[#made + 1] = true, { source = source, isOn = minus == "" }
		end
	end
	for _, source in ipairs(sources.list) do
		if not has[source.id] then made[#made + 1] = { source = source, isOn = not source.isOff } end
	end
	return made
end

---@param choices beat.LyricsChoice[]
---@return string
function sources.write(choices)
	local made = {} ---@type string[]
	for at, choice in ipairs(choices) do made[at] = (choice.isOn and "" or "-") .. choice.source.id end
	return table.concat(made, ",")
end

return sources
