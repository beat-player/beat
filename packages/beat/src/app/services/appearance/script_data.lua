-- What the scripts of a skin are told besides what is heard: the song and its queue, the sound, the time, the app and the
-- library. Each part is written out once when something of it changed, as the text of a table, and handed to every script
-- that hasn't had it. They have no way to send any of it anywhere.
local names = require("beat.music.names")
local version = require("beat.version")
local metrics = require("beat.app.components.helpers.metrics")
local sides = require("beat.app.services.appearance.sides")
-- How much of what a search found is told.
local FOUND_ALBUMS, FOUND_TRACKS, MOST_TRACKS = 300, 60, 1000

local scriptData = {}

-- How much of a large library is told.
local MOST_ALBUMS, MOST_ARTISTS, NEXT = 3000, 3000, 12

--- A value as Lua writes it.
---@param value unknown
---@param into string[]
local function write(value, into)
	local kind = type(value)
	if kind == "table" then
		into[#into + 1] = "{"
		for key, field in pairs(value --[[@as table<unknown, unknown>]]) do
			if type(key) == "string" then into[#into + 1] = ("[%q]="):format(key) end
			write(field, into)
			into[#into + 1] = ","
		end
		into[#into + 1] = "}"
	elseif kind == "string" then
		into[#into + 1] = ("%q"):format(value)
	elseif kind == "number" then
		into[#into + 1] = value == value and value ~= math.huge and value ~= -math.huge and ("%.14g"):format(value) or "0"
	else
		into[#into + 1] = kind == "boolean" and tostring(value) or "nil"
	end
end

---@param value table
---@return string
function scriptData.text(value)
	local into = { "return " }
	write(value, into)
	return table.concat(into)
end

---@param track beat.Track
---@return table
local function briefly(track) return { title = track.title, artist = track.artist, album = track.album, albumId = track.albumId, duration = track.duration } end

---@class beat.ScriptPart
---@field stamp fun(app: beat.App): unknown, unknown, unknown, unknown, unknown, unknown, unknown, unknown # It is another when one of these is
---@field make fun(app: beat.App): table

---@type table<string, beat.ScriptPart>
local PARTS = {
	track = {
		stamp = function(app)
			local track = app.services.playback:current()
			return track, track?.title, app.services.collections?.taxonomy.revision, app.services.library.current?.version
		end,
		make = function(app)
			local track = app.services.playback:current()
			if track == nil then return {} end
			local made, taxonomy = briefly(track), app.services.collections?.taxonomy
			made.albumArtist, made.number, made.disc, made.year, made.genre = track.albumArtist, track.number, track.disc, track.year, track.genre
			made.side, made.index, made.of = sides.of(app.services.library.current, track)
			made.format, made.sampleRate, made.channels, made.modified = track.format, track.sampleRate, track.channels, track.modified
			if taxonomy ~= nil then
				local key = names.trackKey(track)
				local metric = taxonomy.metrics.tracks[key] --[[@as beat.Metric?]]
				local tags = {} ---@type string[]
				made.rating, made.plays, made.lastPlayed, made.tags = taxonomy:rating(key), metric?.count or 0, metric?.last, tags
				for id in pairs(taxonomy.byKey[key] or {}) do
					local tag = taxonomy.tagById[id]
					if tag ~= nil and not tag.hidden then tags[#tags + 1] = tag.name end
				end
			end
			return made
		end
	},
	queue = {
		stamp = function(app)
			local queue = app.services.playback.player.queue
			return queue, queue?.position, queue?.shuffleMode, queue?.repeatMode, queue?.order, queue ~= nil and #queue.tracks or 0
		end,
		make = function(app)
			local queue, upcoming = app.services.playback.player.queue, {}
			if queue == nil then return { index = 0, count = 0, shuffle = "off", ["repeat"] = "off", next = upcoming } end
			for at = 1, NEXT do
				local track = queue.tracks[queue.order[queue.position + at]]
				if track ~= nil then upcoming[at] = briefly(track) end
			end
			return { index = queue.position, count = #queue.order, shuffle = queue.shuffleMode, ["repeat"] = queue.repeatMode, next = upcoming }
		end
	},
	sound = {
		stamp = function(app)
			local values, equalizer = app.services.settings.values, app.services.equalizer
			return values.volume, values.isMuted, values.equalizerOff, values.equalizerPreset, equalizer?.bandTable, values.equalizerPreamp
		end,
		make = function(app)
			local values, equalizer = app.services.settings.values, app.services.equalizer
			local made = { volume = values.volume, muted = values.isMuted == true }
			if equalizer ~= nil then
				local gains = {}
				for at, gain in ipairs(equalizer:gains()) do gains[at] = gain end
				made.equalizer = { on = equalizer:isOn(), preset = equalizer:find(equalizer:selected())?.name, preamp = equalizer:preamp(), gains = gains, frequencies = equalizer.frequencies, least = equalizer.minimum, most = equalizer.maximum }
			end
			return made
		end
	},
	lyrics = {
		stamp = function(app)
			local entry = app.services.lyrics?.current(assert(app.services.lyrics))
			return entry, entry?.state, entry?.lyrics, entry?.offset
		end,
		make = function(app)
			local service = app.services.lyrics
			local entry = service ~= nil and service:current() or nil
			local found, lines = entry?.lyrics, {}
			for at, line in ipairs(found?.lines or {}) do
				local words ---@type table[]?
				for index, word in ipairs(line.words or {}) do
					words = words or {}
					words[index] = { at = word.at + assert(entry).offset, ends = (word.ends or word.at) + assert(entry).offset, text = word.text }
				end
				lines[at] = { at = line.at + assert(entry).offset, ends = line.ends + assert(entry).offset, text = line.text, words = words }
			end
			return { state = entry?.state or "none", synced = found?.isSynced == true, source = entry?.source, lines = lines }
		end
	},
	clock = {
		stamp = function() return os.time() end,
		make = function()
			local now = os.date("*t")
			return { hour = now.hour, minute = now.min, second = now.sec, day = now.day, month = now.month, year = now.year, weekday = now.wday, yearday = now.yday, unix = os.time() }
		end
	},
	app = {
		stamp = function(app)
			local window, values = app.window, app.services.settings.values
			return app.navigator.page, window?.width, window?.height, app.services.appearance.theme, values.batteryProfile, values.reduceMotion, (#app.overlays) * 2 + (require("beat.app.stage").isPlayer(app) and 1 or 0), metrics.sidebarWidth(app, window?.width or 0)
		end,
		make = function(app)
			local window, values, theme, overlays = app.window, app.services.settings.values, app.services.appearance.theme, {}
			for at, overlay in ipairs(app.overlays) do overlays[at] = overlay.name end
			return {
				page = app.navigator.page.kind, id = (app.navigator.page --[[@as { id: number? }]]).id, stage = require("beat.app.stage").of(app, window), overlays = overlays, width = window?.width or 0, height = window?.height or 0, sidebar = metrics.sidebarWidth(app, window?.width or 0), bar = metrics.bottomHeight(app, window?.width or 0), skin = app.services.appearance.file?.name or theme.name, dark = theme.isDark, font = theme.fontFamily,
				battery = values.batteryProfile, still = values.reduceMotion == true, version = version
			}
		end
	},
	search = {
		stamp = function(app)
			local isOpen = app.navigator.page.kind == "search"
			return isOpen, isOpen and app.services.search.query, app.services.library.current?.version
		end,
		make = function(app)
			if app.navigator.page.kind ~= "search" or app.services.search.query == "" then return { query = "", albums = {}, tracks = {} } end
			local albums, _, tracks = app.services.search:results()
			local found, songs = {}, {}
			for at = 1, math.min(FOUND_ALBUMS, #albums) do found[at] = assert(albums[at]).id end
			for at = 1, math.min(FOUND_TRACKS, #tracks) do
				local track = assert(tracks[at])
				songs[at] = briefly(track)
				songs[at].id = track.id
			end
			return { query = app.services.search.query, albums = found, tracks = songs }
		end
	},
	library = {
		stamp = function(app)
			local library = app.services.library.current
			return library, library?.version, library ~= nil and #library.albums or 0
		end,
		make = function(app)
			local library, albums, artists, playlists = app.services.library.current, {}, {}, {}
			if library == nil then return { albums = albums, artists = artists, playlists = playlists, tracks = 0, duration = 0 } end
			local duration = 0
			for _, track in ipairs(library.tracks) do duration += track.duration or 0 end
			for at = 1, math.min(MOST_ALBUMS, #library.albums) do
				local album = assert(library.albums[at])
				albums[at] = { id = album.id, title = album.title, artist = album.artist, year = album.year, tracks = album.trackCount, duration = album.duration }
			end
			for at = 1, math.min(MOST_ARTISTS, #library.artists) do
				local artist = assert(library.artists[at])
				artists[at] = { name = artist.name, albums = #artist.albums, tracks = #artist.tracks }
			end
			for at, playlist in ipairs(app.services.collections?.taxonomy.playlists or {}) do playlists[at] = playlist.name end
			return { albums = albums, artists = artists, playlists = playlists, tracks = #library.tracks, duration = duration }
		end
	}
}

--- What is on an album, in its order.
---@param app beat.App
---@param id number
---@return string
function scriptData.tracks(app, id)
	local album, made = app.services.library.current?.albumById[id], {}
	for at, track in ipairs(album?.tracks or {}) do
		if at > MOST_TRACKS then break end
		made[at] = briefly(track)
		made[at].id, made[at].number, made[at].disc = track.id, track.number, track.disc
	end
	return scriptData.text(made)
end

-- What every script has without asking. The library can be large, so that one is asked for.
scriptData.ALWAYS = { "track", "queue", "sound", "clock", "app" }

---@class beat.ScriptDataPart
---@field text string
---@field serial number
---@field stamp unknown[]
---@field frame number?

---@class beat.ScriptData
---@field app beat.App
---@field parts table<string, beat.ScriptDataPart?>
local Data = {}
Data.__index = Data

---@param app beat.App
---@return beat.ScriptData
function scriptData.new(app) return setmetatable({ app = app, parts = {} }, Data) end

--- One of the parts as it is now, looked at once a frame however many scripts there are.
---@param name string
---@param frame number
---@return beat.ScriptDataPart
function Data:get(name, frame)
	local known, part = self.parts[name], assert(PARTS[name])
	if known ~= nil and known.frame == frame then return known end
	local a, b, c, d, e, f, g, h = part.stamp(self.app)
	if known ~= nil then
		known.frame = frame
		local was = known.stamp
		if was[1] == a and was[2] == b and was[3] == c and was[4] == d and was[5] == e and was[6] == f and was[7] == g and was[8] == h then return known end
	end
	local made = { text = scriptData.text(part.make(self.app)), serial = (known?.serial or 0) + 1, stamp = { a, b, c, d, e, f, g, h }, frame = frame }
	self.parts[name] = made
	return made
end

return scriptData
