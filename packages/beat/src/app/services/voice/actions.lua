-- What each command does. Every one answers what the user gets to read, or nil if nothing has to be said.
local actions = {}

---@class beat.voice.Answer
---@field text string
---@field isShort boolean? # Nothing which has to be read or said, as it is seen or heard anyway
---@field isProblem boolean?

---@alias beat.voice.Action fun(voice: beat.voice.Assistant, match: beat.voice.Match): beat.voice.Answer?

---@type table<string, beat.voice.Action?>
local run = {}

---@param text string
---@return beat.voice.Answer
local function short(text) return { text = text, isShort = true } end

---@param text string
---@return beat.voice.Answer
local function problem(text) return { text = text, isProblem = true } end

local NOTHING_PLAYS = "Nothing is playing"

---@param track beat.Track
---@return string
local function describe(track) return track.title .. " by " .. track.artist end

--- The songs behind a name.
---@param voice beat.voice.Assistant
---@param name beat.voice.Name
---@return beat.Track[]
local function tracksOf(voice, name)
	local library = voice.library.current
	if library == nil then return {} end
	if name.kind == "artist" then return library:artist(name.id)?.tracks or {} end
	if name.kind == "album" then return library:album(name.id)?.tracks or {} end
	if name.kind == "track" then
		local track = library:track(name.id)
		return track ~= nil and { track } or {}
	end
	local playlist = voice.collections.taxonomy:playlist(name.id)
	return playlist ~= nil and voice.collections:playlistTracks(playlist) or {}
end

---@param seconds number
---@return string
local function length(seconds)
	seconds = math.max(0, math.floor(seconds + 0.5))
	if seconds < 60 then return seconds .. (seconds == 1 and " second" or " seconds") end
	local minutes = math.floor(seconds / 60 + 0.5)
	if minutes < 60 then return minutes .. (minutes == 1 and " minute" or " minutes") end
	local hours = math.floor(minutes / 6 + 0.5) / 10
	return hours .. (hours == 1 and " hour" or " hours")
end

---@param message beat.AnyMessage
---@param text string
---@param needsTrack boolean?
---@return beat.voice.Action
local function send(message, text, needsTrack)
	return function(voice)
		if needsTrack and voice.playback:current() == nil then return problem(NOTHING_PLAYS) end
		voice.emit(message)
		return short(text)
	end
end

run.next = send({ type = "next" }, "Next song", true)
run.previous = send({ type = "previous" }, "Previous song", true)
run.restart = send({ type = "seek", seconds = 0 }, "From the start", true)
run.pause = send({ type = "pause" }, "Paused")
run.resume = send({ type = "play" }, "Playing")
run.skipAlbum = send({ type = "skipGroup", by = "album" }, "Next album", true)
run.skipArtist = send({ type = "skipGroup", by = "artist" }, "Next artist", true)
run.shuffleOff = send({ type = "shuffleMode", mode = "off" }, "Shuffle is off", true)
run.shuffleOn = send({ type = "shuffleMode", mode = "tracks" }, "Shuffle is on", true)
run.repeatOne = send({ type = "repeat", mode = "one" }, "Repeating this song", true)
run.repeatAll = send({ type = "repeat", mode = "all" }, "Repeating everything", true)
run.repeatOff = send({ type = "repeat", mode = "off" }, "Repeat is off", true)
run.goHome = send({ type = "navigate", page = { kind = "home" } }, "Home")
run.goLibrary = send({ type = "navigate", page = { kind = "library" } }, "Library")
run.goPlaylists = send({ type = "navigate", page = { kind = "playlists" } }, "Playlists")
run.goSettings = send({ type = "navigate", page = { kind = "settings" } }, "Settings")
run.goDownloads = send({ type = "navigate", page = { kind = "ytdl:downloads" } }, "Downloads")
run.goBack = send({ type = "back" }, "Back")
function run.help(voice)
	voice.after = { type = "voice:help", custom = true }
	return nil
end
run.cancel = || -> nil

function run.goQueue(voice)
	voice.after = { type = "open", overlay = "queue" }
	return short("The queue")
end

---@param mode beat.ShuffleMode
---@param text string
---@return beat.voice.Action
local function shuffleBy(mode, text)
	return function(voice)
		local library = voice.library.current
		if voice.playback:current() ~= nil then
			voice.emit({ type = "shuffleMode", mode = mode })
		elseif library ~= nil and #library.tracks > 0 then
			voice.playback.player:playTracks(library.tracks, math.random(#library.tracks), { shuffle = true, shuffleMode = mode, source = "library" })
		else
			return problem("There is no music yet")
		end
		return short(text)
	end
end
run.shuffleAlbums = shuffleBy("albums", "Shuffling by album")
run.shuffleArtists = shuffleBy("artists", "Shuffling by artist")

function run.play(voice, match)
	local name = assert(match.name)
	if name.kind == "artist" then
		voice.emit({ type = "playArtist", id = name.id })
	elseif name.kind == "album" then
		voice.emit({ type = "playAlbum", id = name.id, restart = true })
	elseif name.kind == "playlist" then
		voice.emit({ type = "playPlaylist", id = name.id })
	else
		local track = tracksOf(voice, name)[1]
		if track == nil then return problem(name.name .. " is gone") end
		voice.emit({ type = "playTrack", trackId = track.id, albumId = track.albumId, restart = true })
	end
	return { text = "Playing " .. name.name .. (name.by ~= nil and " by " .. name.by or "") }
end

function run.shuffle(voice, match)
	local name = assert(match.name)
	local tracks = tracksOf(voice, name)
	if name.kind == "track" or #tracks == 0 then return assert(run.play)(voice, match) end
	voice.playback.player:playTracks(tracks, math.random(#tracks), { shuffle = true, shuffleMode = "tracks", source = name.kind == "playlist" and "playlist:" .. name.id or name.kind })
	return { text = "Shuffling " .. name.name }
end

function run.playNext(voice, match)
	local name = assert(match.name)
	local tracks = tracksOf(voice, name)
	if #tracks == 0 then return problem(name.name .. " has no songs") end
	voice.playback.player:playNext(tracks)
	return { text = name.name .. " is next" }
end

function run.queue(voice, match)
	local name = assert(match.name)
	local tracks = tracksOf(voice, name)
	if #tracks == 0 then return problem(name.name .. " has no songs") end
	voice.playback.player:addToQueue(tracks)
	return { text = "Added " .. name.name .. " to the queue" }
end

function run.show(voice, match)
	local name = assert(match.name)
	local kind, id = name.kind, name.id
	if kind == "track" then
		local track = tracksOf(voice, name)[1]
		if track == nil then return problem(name.name .. " is gone") end
		kind, id = "album", track.albumId
	end
	voice.emit({ type = "navigate", page = { kind = kind, id = id } })
	return short(name.name)
end

function run.playAlbum(voice)
	local track = voice.playback:current()
	if track == nil then return problem(NOTHING_PLAYS) end
	voice.emit({ type = "playAlbum", id = track.albumId, restart = true })
	return { text = "Playing " .. track.album }
end

function run.playArtist(voice)
	local track = voice.playback:current()
	if track == nil then return problem(NOTHING_PLAYS) end
	voice.emit({ type = "playArtist", id = track.artistId })
	return { text = "Playing " .. track.artist }
end

function run.random(voice)
	local library = voice.library.current
	if library == nil or #library.tracks == 0 then return problem("There is no music yet") end
	voice.playback.player:playTracks(library.tracks, math.random(#library.tracks), { shuffle = true, shuffleMode = "tracks", source = "library" })
	return short("Shuffling everything")
end

function run.randomAlbum(voice)
	local albums = voice.library.current?.albums or {}
	local album = #albums > 0 and albums[math.random(#albums)] or nil
	if album == nil then return problem("There is no music yet") end
	voice.emit({ type = "playAlbum", id = album.id, restart = true })
	return { text = "Playing " .. album.title .. " by " .. album.artist }
end

function run.newest(voice)
	local library = voice.library.current
	local album = library ~= nil and library:recentlyAdded(1)[1] or nil
	if album == nil then return problem("There is no music yet") end
	voice.emit({ type = "playAlbum", id = album.id, restart = true })
	return { text = "Playing " .. album.title .. " by " .. album.artist }
end

---@param voice beat.voice.Assistant
---@param value number # From 0 to 1
---@return beat.voice.Answer
local function setVolume(voice, value)
	value = math.max(0, math.min(1, value))
	voice.emit({ type = "volume", value = value })
	return short("Volume " .. math.floor(value * 100 + 0.5) .. "%")
end

-- A step which is heard at any volume.
function run.volumeUp(voice)
	local now = voice:volume()
	return setVolume(voice, math.max(now + 0.05, now * 1.35))
end
function run.volumeDown(voice)
	local now = voice:volume()
	return setVolume(voice, math.min(now - 0.02, now / 1.35))
end
function run.volume(voice, match) return setVolume(voice, assert(match.name).id / 100) end

function run.mute(voice)
	if not voice.playback.player.isMuted then voice.emit({ type = "mute" }) end
	return short("Muted")
end
function run.unmute(voice)
	if voice.playback.player.isMuted then voice.emit({ type = "mute" }) end
	return short("Sound is on")
end

---@param voice beat.voice.Assistant
---@param by number
---@return beat.voice.Answer
local function seek(voice, by)
	if voice.playback:current() == nil then return problem(NOTHING_PLAYS) end
	voice.emit({ type = "seek", by = by })
	return short(length(math.abs(by)) .. (by > 0 and " forward" or " back"))
end
function run.forward(voice, match) return seek(voice, assert(match.name).id) end
function run.back(voice, match) return seek(voice, -assert(match.name).id) end
function run.forwardABit(voice) return seek(voice, 15) end
function run.backABit(voice) return seek(voice, -15) end

function run.sleep(voice, match)
	local seconds = assert(match.name).id
	voice:sleepIn(seconds)
	return { text = "The music stops in " .. length(seconds) }
end
function run.sleepAfter(voice)
	if voice.playback:current() == nil then return problem(NOTHING_PLAYS) end
	voice.stopsAfterTrack = true
	return { text = "The music stops after this song" }
end
function run.sleepOff(voice)
	voice:sleepIn(nil)
	voice.stopsAfterTrack = false
	return { text = "The sleep timer is off" }
end

function run.nowPlaying(voice)
	local track = voice.playback:current()
	if track == nil then return { text = NOTHING_PLAYS } end
	return { text = describe(track) .. (track.album ~= "" and track.album ~= track.title and ", from " .. track.album or "") }
end

function run.nextPlaying(voice)
	local queue = voice.playback.player.queue
	if queue == nil or queue:current() == nil then return { text = NOTHING_PLAYS } end
	if queue.repeatMode == "one" then return { text = "The same song again" } end
	local track = queue:upcomingAt(1)
	return { text = track ~= nil and "Next is " .. describe(track) or "Nothing comes after this" }
end

function run.leftPlaying(voice)
	local player = voice.playback.player
	if voice.playback:current() == nil then return { text = NOTHING_PLAYS } end
	return { text = length(player:duration() - player:position()) .. " left" }
end

function run.addToPlaylist(voice, match)
	local name, track = assert(match.name), voice.playback:current()
	if track == nil then return problem(NOTHING_PLAYS) end
	local playlist = voice.collections.taxonomy:playlist(name.id)
	if playlist == nil or not playlist.manual then return problem(name.name .. " fills itself, so nothing can be added") end
	voice.collections:setPlaylistItem(playlist, track, true)
	return { text = "Added " .. track.title .. " to " .. name.name }
end

---@param text string
---@return string
local function title(text) return (text:gsub("^%l", string.upper):gsub(" %l", string.upper)) end

function run.newPlaylist(voice, match)
	local name = title(assert(match.text))
	local playlist = voice.collections:createPlaylist(name, {}, "any")
	if playlist == nil then return problem("The playlist could not be made") end
	voice.emit({ type = "navigate", page = { kind = "playlist", id = playlist.id } })
	return { text = "Made the playlist " .. name }
end

function run.goAlbum(voice)
	local track = voice.playback:current()
	if track == nil then return problem(NOTHING_PLAYS) end
	voice.emit({ type = "navigate", page = { kind = "album", id = track.albumId } })
	return short(track.album)
end
function run.goArtist(voice)
	local track = voice.playback:current()
	if track == nil then return problem(NOTHING_PLAYS) end
	voice.emit({ type = "navigate", page = { kind = "artist", id = track.artistId } })
	return short(track.artist)
end

function run.find(voice, match)
	voice.emit({ type = "search", value = assert(match.text) })
	return short("Searching for " .. match.text)
end

--- Shows what YouTube has instead of taking the first of it: what was heard may be wrong, and nothing corrects it here.
function run.youtube(voice, match)
	local text = assert(match.text)
	local album = text:match("^the album (.+)$") or text:match("^album (.+)$")
	voice.emit({ type = "navigate", page = { kind = "ytdl:downloads" } })
	voice.emit({ type = "ytdl:search", custom = true, query = album or text, kind = album ~= nil and "playlist" or "video" })
	return { text = "Searching YouTube for " .. (album or text) }
end

--- How to say something which was written to be read, or nil if it cannot be pronounced: the voice only knows English.
---@param text string
---@return string?
function actions.spoken(text)
	-- Letters after Latin ones, except for typographic punctuation.
	-- Stars and arrows in a name are not said.
	text = text:gsub("\226[\134-\158][\128-\191]", " ")
	if text:gsub("\226\128[\128-\191]", ""):find("[\205-\244]") then return nil end
	local said = text:gsub("\226\128\153", "'"):gsub("%s*[%(%[].-[%)%]]", ""):gsub("\226\128[\128-\191]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
	return said:find("%w") and said or nil
end

---@param voice beat.voice.Assistant
---@param match beat.voice.Match
---@return beat.voice.Answer?
function actions.run(voice, match)
	if match.message ~= nil then
		local message = { type = match.message.type, custom = true, text = match.text, name = match.name } ---@type beat.CustomMessage
		for key, value in pairs(match.message) do message[key] = value end
		voice.emit(message)
		return short("OK")
	end
	local action = run[match.id]
	if action == nil then return problem("Nothing happens for this yet") end
	return action(voice, match)
end

local VERBS = { play = "Play ", shuffle = "Shuffle ", playNext = "Play next: ", queue = "Add to the queue: ", show = "Show ", addToPlaylist = "Add this song to ", volume = "Volume ", forward = "Forward ", back = "Back ", sleep = "Stop in ", youtube = "Search YouTube for ", find = "Search for ", newPlaylist = "Make the playlist " }

--- What a match would do, for a question.
---@param match beat.voice.Match
---@param commands beat.voice.Command[]
---@return string
---@return string? detail
function actions.describe(match, commands)
	local name = match.name
	local verb = VERBS[match.id]
	if verb ~= nil and (name ~= nil or match.text ~= nil) then
		local detail = name ~= nil and (name.by ~= nil and name.kind .. " by " .. name.by or name.kind ~= "percent" and name.kind ~= "duration" and name.kind or nil) or nil
		return verb .. (name ~= nil and name.name or match.text or ""), detail
	end
	for _, command in ipairs(commands) do
		if command.id == match.id then
			local phrase = command.phrases[1] or match.id
			for _, other in ipairs(command.phrases) do if #other > #phrase and #other < 26 then phrase = other end end
			return phrase:gsub("^%l", string.upper), nil
		end
	end
	return match.id, nil
end

return actions
