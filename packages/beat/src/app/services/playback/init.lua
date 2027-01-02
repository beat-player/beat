-- Everything that makes a sound: the audio player, the queue and the spectrum the bar draws. They
-- are one service because they are one act -- a track starts, the queue advances, a listen counts
-- -- and because none of them means anything without the others. Views read `player` and
-- `spectrum` to draw the bar; nothing outside changes them, so every control that moves playback
-- arrives here as a message. Last.fm is deliberately not here: it watches what this plays from
-- its own service, and nothing about playing depends on it.
local platform = require("beat.platform")
local Player = require("beat.app.services.playback.player")
local Queue = require("beat.app.services.playback.queue")
local Session = require("beat.app.services.playback.session")
local Spectrum = require("beat.app.services.playback.spectrum")
local wonderland = require("wonderland")
local battery = require("beat.app.battery")

local time = wonderland.time

-- How long the playhead takes to reach where a seek put it, and how long after one another seek is the
-- same hand still at it.
local GLIDE_TIME = 0.16
local SEEK_RUN = 0.25

-- A change to the queue comes in bursts -- a shuffle, then a skip -- so it is written once they
-- settle. While a track plays, its place is written this often, so a crash loses little of it: once
-- every thirty seconds on a window somebody is looking at, and every minute once it is hidden and
-- nothing is drawn. Both are only the place inside the track: the queue itself is encoded once and
-- reused until one of its own fields changes.
local SESSION_DELAY = 1
local SESSION_STRIDE = 30
local BACKGROUND_SESSION_STRIDE = 60

--- Whether the part of the session the queue owns -- everything `Queue:pack` writes -- differs
--- from what was last written. The queue mutates in place, so the arrays it replaces and the
--- numbers it moves are compared rather than a string built from them.
---@param self beat.PlaybackService
---@param queue beat.Queue
local function queueChangedForSession(self, queue)
	return queue ~= self.sessionQueue
		or queue.tracks ~= self.sessionTracks
		or queue.order ~= self.sessionOrder
		or queue.naturalOrder ~= self.sessionNaturalOrder
		or #queue.order ~= self.sessionOrderCount
		or queue.position ~= self.sessionPosition
		or queue.repeatMode ~= self.sessionRepeatMode
		or queue.shuffle ~= self.sessionShuffle
		or queue.shuffleMode ~= self.sessionShuffleMode
		or queue.source ~= self.sessionSource
end

--- Takes the queue and play head as they stand for the next comparison, after a write or at
--- start-up. The encoded queue string is kept: a later write that only moves the play head reuses
--- it rather than encoding the paths, order and settings again.
---@param self beat.PlaybackService
local function rememberSession(self)
	local queue = self.player.queue
	if queue ~= nil then
		self.sessionQueue = queue
		self.sessionTracks = queue.tracks
		self.sessionOrder = queue.order
		self.sessionNaturalOrder = queue.naturalOrder
		self.sessionOrderCount = #queue.order
		self.sessionPosition = queue.position
		self.sessionRepeatMode = queue.repeatMode
		self.sessionShuffle = queue.shuffle
		self.sessionShuffleMode = queue.shuffleMode
		self.sessionSource = queue.source
	else
		self.sessionQueue = nil
		self.sessionTracks = nil
		self.sessionOrder = nil
		self.sessionNaturalOrder = nil
		self.sessionOrderCount = 0
		self.sessionPosition = 0
		self.sessionRepeatMode = nil
		self.sessionShuffle = nil
		self.sessionShuffleMode = nil
		self.sessionSource = nil
		self.sessionQueueJson = nil
	end
	local stride = self.player.background and BACKGROUND_SESSION_STRIDE or SESSION_STRIDE
	self.sessionBucket = math.floor(self.player:position() / stride)
	self.sessionKey = self:sessionKeyOf()
end

--- The messages the playback service answers, by the key each handler is filed under. The
--- handler takes the message class its key names, so a wrong signature is caught here.
---@class beat.PlaybackHandlers
---@field togglePlay fun(self: beat.ServiceInstance, message: beat.TogglePlayMessage)
---@field next fun(self: beat.ServiceInstance, message: beat.NextMessage)
---@field previous fun(self: beat.ServiceInstance, message: beat.PreviousMessage)
---@field seek fun(self: beat.ServiceInstance, message: beat.SeekMessage)
---@field volume fun(self: beat.ServiceInstance, message: beat.VolumeMessage)
---@field crossfade fun(self: beat.ServiceInstance, message: beat.CrossfadeMessage)
---@field crossfadeAlbums fun(self: beat.ServiceInstance, message: beat.CrossfadeAlbumsMessage)
---@field skipSilence fun(self: beat.ServiceInstance, message: beat.SkipSilenceMessage)
---@field mute fun(self: beat.ServiceInstance, message: beat.MuteMessage)
---@field shuffle fun(self: beat.ServiceInstance, message: beat.ShuffleMessage)
---@field shuffleMode fun(self: beat.ServiceInstance, message: beat.ShuffleModeMessage)
---@field skipGroup fun(self: beat.ServiceInstance, message: beat.SkipGroupMessage)
---@field queueClear fun(self: beat.ServiceInstance)
---@field queueRemove fun(self: beat.ServiceInstance, message: beat.QueueRemoveMessage)
---@field queueMove fun(self: beat.ServiceInstance, message: beat.QueueMoveMessage)
---@field playAlbum fun(self: beat.ServiceInstance, message: beat.PlayAlbumMessage)
---@field queueAlbum fun(self: beat.ServiceInstance, message: beat.QueueAlbumMessage)
---@field queueTrack fun(self: beat.ServiceInstance, message: beat.QueueTrackMessage)
---@field playTrack fun(self: beat.ServiceInstance, message: beat.PlayTrackMessage)
---@field playArtist fun(self: beat.ServiceInstance, message: beat.PlayArtistMessage)
---@field playPlaylist fun(self: beat.ServiceInstance, message: beat.PlayPlaylistMessage)
---@field playPlaylistTrack fun(self: beat.ServiceInstance, message: beat.PlayPlaylistTrackMessage)
---@field jumpTrack fun(self: beat.ServiceInstance, message: beat.JumpTrackMessage)
---@field play fun(self: beat.ServiceInstance, message: beat.PlayMessage)
---@field pause fun(self: beat.ServiceInstance, message: beat.PauseMessage)
---@field stop fun(self: beat.ServiceInstance, message: beat.StopMessage)
---@field ["repeat"] fun(self: beat.ServiceInstance, message: beat.RepeatMessage)

--- What a restart hands playback: the queue it had and where in it the player was.
---@class beat.RestartSession
---@field queue beat.Queue
---@field seconds number

---@class beat.PlaybackOptions
---@field session beat.RestartSession?

---@class beat.PlaybackService: beat.Service
---@field on beat.PlaybackHandlers?
---@field player beat.Player
---@field spectrum beat.Spectrum
---@field spectrumDrawn boolean? # Whether the last view built drew a visualiser; set by spectrum_background
---@field glideFrom number? # How far off its place a seek left the playhead, in seconds, while it catches up
---@field glideAt number? # And when
---@field soughtAt number? # When the last seek was
---@field clockDrawn boolean? # Whether the last view built drew a clock; set by progress
---@field lastListenedTrackId number? # The track a listen has already been counted for
---@field settings beat.SettingsService
---@field library beat.LibraryService
---@field collections beat.CollectionsService
---@field toasts beat.ToastsService
---@field emit fun(message: unknown) # Sends an event to whoever is listening; delivered after this message
---@field sessionKey string # What the session file holds, as `sessionKeyOf` puts it
---@field sessionDueAt number? # When a changed session is to be written
---@field sessionQueue beat.Queue? # The queue as last written, and the fields below, so a tick compares numbers instead of building a key
---@field sessionTracks beat.Track[]?
---@field sessionOrder number[]?
---@field sessionNaturalOrder number[]?
---@field sessionOrderCount number
---@field sessionPosition number
---@field sessionRepeatMode string?
---@field sessionShuffle boolean?
---@field sessionShuffleMode beat.ShuffleMode?
---@field sessionSource string?
---@field sessionBucket number? # The SESSION_STRIDE-sized step of the play head last written
---@field sessionQueueJson string? # The queue's encoded part, reused until the queue itself changes
---@field shownSecond number? # The second of the track the bar's clock was last laid out for
---@field shownTrackId number? # And the track and whether it played, which the bar is laid out from
---@field shownPlaying boolean?
---@field shownLoading boolean? # Whether the loading indicator was up in the frame last drawn
local Playback = {}
Playback.__index = Playback
Playback.needs = { "settings", "library", "collections", "toasts", "emit", "options" }

---@class beat.PlaybackDeps
---@field settings beat.SettingsService
---@field library beat.LibraryService
---@field collections beat.CollectionsService
---@field toasts beat.ToastsService
---@field emit fun(message: unknown)
---@field options beat.PlaybackOptions?

--- Drops a deleted playlist from the queue's source label. The queued tracks stay where they
--- are; no later listen counts towards a list that no longer exists and the session does not
--- restore a name for it.
---@param playlistId number
function Playback:forgetPlaylist(playlistId)
	local queue = self.player.queue
	if queue == nil then return end
	if queue.source == "playlist:" .. tostring(playlistId) then
		queue.source = "library"
	end
end

---@param deps beat.PlaybackDeps
---@return beat.PlaybackService
function Playback.new(deps)
	---@type beat.PlaybackService
	local self = setmetatable({
		settings = deps.settings,
		library = deps.library,
		collections = deps.collections,
		toasts = deps.toasts,
		emit = deps.emit,
		player = Player.new(),
		shownLoading = nil,
		lastListenedTrackId = nil,
		sessionKey = "",
		sessionDueAt = nil,
		sessionQueue = nil,
		sessionTracks = nil,
		sessionOrder = nil,
		sessionNaturalOrder = nil,
		sessionOrderCount = 0,
		sessionPosition = 0,
		sessionRepeatMode = nil,
		sessionShuffle = nil,
		sessionShuffleMode = nil,
		sessionSource = nil,
		sessionBucket = nil,
		sessionQueueJson = nil
	}, Playback)

	local pcm = self.player.pcm --[[@as beat.PcmRing]]
	-- The audio thread writes the PCM the meter is made of into the ring the player made.
	self.spectrum = Spectrum.new(pcm.pointer)

	-- Playlists are collections' data; when one is removed the queue that still holds its tracks
	-- must stop naming it as its source.
	deps.collections.playlistDeleted:connect(function(playlistId)
		self:forgetPlaylist(playlistId)
	end)

	local values = self.settings.values
	self.player:setVolume(values.volume)
	self.player.isMuted = values.isMuted
	self:blend()
	self.player:setBackgroundWake(battery.policy(values.batteryProfile).backgroundWake)

	-- A restart hands the queue its last player had, so the switch that rebuilt the app does not
	-- go back to the session file to learn what was playing. Otherwise the session names its
	-- tracks by path, so it can only be matched against a library that has them: a launch reads
	-- the cache after the first frame, and a restore that ran here would find nothing and the
	-- queue would be lost. It waits for the library and restores once, before the first scan, so
	-- the queue a scan replaces is the last session's rather than one restored late.
	local options = deps.options
	if options ~= nil and options.session ~= nil then
		local session = options.session
		local queue = session.queue
		self.player:restore(queue, session.seconds)
		local current = queue:current()
		if current ~= nil then self.lastListenedTrackId = current.id end
		rememberSession(self)
	elseif self.library:isLoading() then
		self.library.loaded:connect(function()
			if self.player.queue == nil then
				self:restoreSession()
				rememberSession(self)
			end
		end)
	else
		self:restoreSession()
		rememberSession(self)
	end

	-- The player knows when a track actually starts or stops; everything listening to playback
	-- -- the tag store, Last.fm, a plugin -- hears it as a message rather than watching the queue.
	self.player.onTrackStarted = |track, position| -> self.emit({
		type = "trackStarted",
		track = track,
		position = position
	})
	self.player.onTrackEnded = |track, completed| -> self.emit({
		type = "trackEnded",
		track = track,
		completed = completed
	})
	self.player.onQueueChanged = || -> self.emit({ type = "queueChanged" })
	return self
end

--- Carries on from where the last launch stopped: the queue it had, paused where its track was.
--- The track is not a new listen; it was counted when it first started.
function Playback:restoreSession()
	local library = self.library.current
	local saved = Session.load()
	local packed = saved ~= nil and saved.queue or nil
	if library == nil or saved == nil or packed == nil then return end

	local byPath = {}
	for _, track in ipairs(library.tracks) do byPath[track.path] = track end
	local queue, sameTrack = Queue.unpack(packed, |path| -> byPath[path])
	if queue == nil then return end

	self.player:restore(queue, sameTrack and saved.seconds or 0)
	local current = queue:current()
	self.lastListenedTrackId = current?.id
end

--- What would be written, in a form that changes when the file would: the queue, where its play
--- head is, and -- to the stride the window's state asks for -- how far into the track.
---@return string
function Playback:sessionKeyOf()
	local queue = self.player.queue
	if queue == nil then return "" end
	local stride = self.player.background and BACKGROUND_SESSION_STRIDE or SESSION_STRIDE
	return table.concat({
		tostring(queue),
		tostring(queue.tracks),
		tostring(queue.order),
		#queue.order,
		queue.position,
		queue.repeatMode,
		tostring(queue.shuffle),
		tostring(queue.shuffleMode),
		queue.source,
		math.floor(self.player:position() / stride)
	}, "|")
end

--- Whether a tick would write something the file does not already hold. Compared field by field:
--- this runs every tick, so it does not build the key or pack the queue to find out. The queue
--- itself is everything `Queue:pack` keeps; the play head in it moves on a skip, while how far
--- into the track it is moves every frame and is compared only once per stride.
---@return boolean
function Playback:sessionChanged()
	local queue = self.player.queue
	if queue == nil then return self.sessionKey ~= "" end
	if queueChangedForSession(self, queue) then return true end
	local stride = self.player.background and BACKGROUND_SESSION_STRIDE or SESSION_STRIDE
	return math.floor(self.player:position() / stride) ~= self.sessionBucket
end

--- Writes where listening is now. The window closing asks for it at once. A launch that never had
--- a queue -- its library still being scanned -- leaves the last session's file as it was.
function Playback:flush()
	local queue = self.player.queue
	if queue == nil and self.sessionKey == "" then return end

	-- The queue is most of the file and changes rarely. A write that only moves the play head
	-- hands `Session.save` the queue's encoded part from the last one instead of encoding it again;
	-- while the same queue is playing, this is what keeps a position save from touching its paths.
	local packed = nil
	local queueJson = nil
	if queue ~= nil then
		if self.sessionQueueJson == nil or queueChangedForSession(self, queue) then
			local packedQueue = queue:pack()
			packed = packedQueue
			queueJson = Session.encodeQueue(packedQueue)
			self.sessionQueueJson = queueJson
		else
			queueJson = self.sessionQueueJson
		end
	end
	local current, library = queue ~= nil and queue:current() or nil, self.library.current
	local album = current ~= nil and library ~= nil and library:album(current.albumId) or nil
	Session.save({ queue = packed, seconds = self.player:position(), cover = album?.coverCache }, nil, queueJson)
	rememberSession(self)
	self.sessionDueAt = nil
end

--- Removes deleted tracks from the queue, stopping or advancing playback when the current file
--- went with them. The session writer sees the changed queue and saves it on its next tick.
---@param ids table<number, boolean>
---@return boolean changed
function Playback:forgetTracks(ids)
	return self.player:forgetTracks(ids)
end

--- The track playing, for the bar and every page that marks the current row.
---@return beat.Track?
function Playback:current()
	return self.player:current()
end

--- Whether the player is still waiting for the track the user asked for to be heard.
---@return boolean
function Playback:isLoading()
	return self.player:isLoading()
end

--- The window is showing again: the app has already told the player it is no longer in the
--- background before the services step, and the meter picks up from the frame that starts the
--- feed again rather than analysing the ring's stretch of missing audio. See `Spectrum:resume`.
---@param now number
function Playback:resume(now)
	self.spectrum:resume(now)
end

--- The start of a view build: what the last frame drew is no longer known until a view that draws
--- it says so. Repaints keep the last view's tree, so the marks stay true until the next build.
function Playback:beginView()
	self.spectrumDrawn = false
	self.clockDrawn = false
end

--- The view being built includes a visualiser.
function Playback:markSpectrum()
	self.spectrumDrawn = true
end

--- The view being built includes a clock.
function Playback:markClock()
	self.clockDrawn = true
end

--- A new library invalidates what is playing: its ids and paths are gone, so the queue, the
--- device and the spectrum go with it.
function Playback:reset()
	self.player:close()
	-- `close` replaces the ring when the old audio thread could not be joined, so the spectrum is
	-- made again around whatever ring the player will use next rather than left on the old one.
	local pcm = assert(self.player.pcm)
	self.spectrum = Spectrum.new(pcm.pointer)
end

-- Media controls
function Playback:play()
	if self.player.queue == nil then
		-- Set up the queue with the library's tracks
		local library = self.library.current
		if library ~= nil and #library.tracks > 0 then
			self.player:playTracks(library.tracks, 1, { source = "library" })
		end
		return
	end

	self.player:play()
end

function Playback:pause()
	self.player:pause()
	-- A pause is a place worth remembering at once: the next launch carries on there even if the
	-- process ends before the stride's next write.
	self:flush()
end

function Playback:stop()
	self.player:stop()
end

--- The control with nothing queued starts something: the whole library. A page that has
--- something better to start -- an album page, its album -- answers `togglePlay` itself first.
function Playback:toggle()
	if self.player:isPlaying() then
		self:pause()
	else
		self:play()
	end
end

--- An album's play or shuffle. Playing the album already in the queue is the pause button, unless
--- the message asks for a restart: a menu's "Play album" means from the top, whatever is playing.
--- The mode is the kind of shuffle the button's menu chose, and is what says to shuffle when it
--- is given at all.
---@param albumId number
---@param shuffle boolean?
---@param restart boolean?
---@param mode beat.ShuffleMode?
function Playback:playAlbum(albumId, shuffle, restart, mode)
	local library = self.library.current
	local album = library ~= nil ? (library:album(albumId)) : nil
	if album == nil then return end

	local current = self.player:current()
	local shuffled = shuffle == true or (mode ~= nil and mode ~= "off")
	if not shuffled and not restart and current ~= nil and current.albumId == album.id then
		self.player:toggle()
	elseif shuffled then
		self.player:playTracks(album.tracks, nil, { shuffle = true, shuffleMode = mode, source = "album" })
	else
		self.player:playAlbum(album)
	end
end

--- An album put after the current track, or after everything queued, without interrupting what
--- plays now. This is the album menu's "Play next" and "Add to queue", which used to reach into
--- the player from the overlay.
---@param albumId number
---@param asNext boolean? # True puts it after the current track; false at the end of the queue
function Playback:queueAlbum(albumId, asNext)
	local library = self.library.current
	local album = library ~= nil ? (library:album(albumId)) : nil
	if album == nil then return end

	if asNext then
		self.player:playNext(album.tracks)
		self.toasts:show("Playing next · " .. album.title)
	else
		self.player:addToQueue(album.tracks)
		self.toasts:show("Added to queue · " .. album.title)
	end
end

--- A song put after everything queued.
---@param trackId number
function Playback:queueTrack(trackId)
	local library = self.library.current
	local track = library ~= nil ? (library:track(trackId)) : nil
	if track == nil then return end
	self.player:addToQueue({ track })
	self.toasts:show("Added to queue · " .. track.title)
end

--- A track row. What the row was listed in decides what the queue holds after it: an album's
--- rows queue the album, an artist's the artist, and a list that only knows its own ids -- the
--- search results -- queues them in the order it showed them. The current track's row is its
--- pause button, unless the message asks for a restart.
---@param message beat.PlayTrackMessage
function Playback:playTrack(message)
	local library = self.library.current
	local track = library ~= nil ? (library:track(message.trackId)) : nil
	local tracks = nil
	local source = "track"
	if message.trackIds ~= nil and #message.trackIds > 0 and library ~= nil then
		tracks = {}
		for _, id in ipairs(message.trackIds) do
			local listed = library:track(id)
			if listed ~= nil then tracks[#tracks + 1] = listed end
		end
		source = "search"
	elseif message.albumId ~= nil and library ~= nil then
		local album = library:album(message.albumId --[[@as number]] )
		tracks = album?.tracks
		source = "album"
	elseif message.artistId ~= nil and library ~= nil then
		local artist = library:artist(message.artistId --[[@as number]] )
		tracks = artist?.tracks
		source = "artist"
	end

	local current = self.player:current()
	if track ~= nil and not message.restart and current ~= nil and current.id == track.id then
		self.player:toggle()
	elseif track ~= nil then
		self.player:playTrack(track, tracks, nil, source)
	end
end

--- Starts a playlist from its page, shuffled or in order. It has to hold tracks the library
--- showing still has, or there is nothing to play. The mode is the shuffle the page's menu chose.
---@param playlistId number
---@param shuffle boolean?
---@param mode beat.ShuffleMode?
---@return boolean
function Playback:playPlaylist(playlistId, shuffle, mode)
	local playlist = self.collections.taxonomy:playlist(playlistId)
	if playlist == nil or self.library.current == nil then return false end
	local tracks = self.collections:playlistTracks(playlist)
	if #tracks == 0 then
		self.toasts:show("That playlist has no tracks yet", "error")
		return false
	end
	local shuffled = shuffle == true or (mode ~= nil and mode ~= "off")
	self.player:playTracks(
		tracks,
		nil,
		{ source = "playlist:" .. tostring(playlist.id), shuffle = shuffled, shuffleMode = mode }
	)
	self.toasts:show("Playing " .. playlist.name)
	return true
end

--- A track inside a playlist: the queue is the playlist from that row on, so the tracks after it
--- are its own rather than the library's.
---@param playlistId number
---@param trackId number
function Playback:playPlaylistTrack(playlistId, trackId)
	local playlist = self.collections.taxonomy:playlist(playlistId)
	if playlist == nil then return end
	local tracks = self.collections:playlistTracks(playlist)
	local index = 1
	for at, track in ipairs(tracks) do
		if track.id == trackId then
			index = at
			break
		end
	end
	if #tracks > 0 then
		self.player:playTracks(tracks, index, { source = "playlist:" .. tostring(playlist.id) })
	end
end

--- The volume slider. Moving it is also how a muted player comes back, so it unmutes.
---@param value number?
function Playback:setVolume(value)
	local values = self.settings.values
	values.volume = math.max(0, math.min(1, value or 0))
	values.isMuted = false
	self.player.isMuted = false
	self.player:setVolume(values.volume)
	self.settings:changed()
end

--- Has songs follow each other as the settings say.
---@private
function Playback:blend()
	local values = self.settings.values
	self.player:setBlend({ seconds = values.crossfade, keepsAlbums = not values.crossfadeAlbums, skipsSilence = values.skipSilence })
end

function Playback:toggleMute()
	self.settings.values.isMuted = self.player:toggleMute()
	self.settings:changed()
end

--- Whether a message is an artist's play: the app's kind, its artist and the track within it.
---@param value unknown
---@return value is beat.PlayArtistMessage
local function isPlayArtistMessage(value)
	if type(value) ~= "table" or value.type ~= "playArtist" then return false end
	if type(value.id) ~= "number" then return false end
	return value.trackId == nil or type(value.trackId) == "number"
end

--- Whether a message is the playlist row's own play: the app's kind and its track.
---@param value unknown
---@return value is beat.PlayTrackMessage
local function isPlayTrackMessage(value)
	if type(value) ~= "table" or value.type ~= "playTrack" then return false end
	return type(value.trackId) == "number"
end

--- Whether a service instance is this service: the fields its handlers read.
---@param value unknown
---@return value is beat.PlaybackService
local function isPlaybackService(value)
	if type(value) ~= "table" then return false end
	return type(value.player) == "table" and type(value.library) == "table"
end

--- `repeat` is a keyword, so its handler cannot be a named field; it lives outside the table and
--- narrows for itself like the rest.
---@param self beat.ServiceInstance
---@param message beat.RepeatMessage
local function cycleRepeat(self, message)
	if not isPlaybackService(self) then return end
	if message.type ~= "repeat" then return end
	if message.mode ~= nil then self.player:setRepeat(message.mode) else self.player:cycleRepeat() end
end

Playback.on = {
	--- The bar's button, and a page's "play" that has nothing better to start.
	---@param self beat.ServiceInstance
	---@param message beat.TogglePlayMessage
	togglePlay = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "togglePlay" then return end
		self:toggle()
		end,
	---@param self beat.ServiceInstance
	---@param message beat.NextMessage
	next = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "next" then return end
		self.player:next()
		end,
	---@param self beat.ServiceInstance
	---@param message beat.PreviousMessage
	previous = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "previous" then return end
		self.player:previous()
		end,
	--- The progress bar asks for an absolute place; the keys step by `by`.
	---@param self beat.ServiceInstance
	---@param message beat.SeekMessage
	seek = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "seek" then return end
		local seconds = message.seconds
		if message.by ~= nil then seconds = self.player:position() + message.by end
		local now = time.now()
		local before = self:shownPosition(now)
		self.player:seek(math.max(0, seconds or 0))
		-- The first of a run of seeks glides. The rest are a hand dragging the bar or holding a key
		-- down, and the playhead stays under it.
		local first = self.soughtAt == nil or now - self.soughtAt > SEEK_RUN
		self.soughtAt = now
		if first and self.settings.values.reduceMotion ~= true then
			self.glideFrom, self.glideAt = before - self.player:position(), now
		end
	end,
	---@param self beat.ServiceInstance
	---@param message beat.VolumeMessage
	volume = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "volume" then return end
		self:setVolume(message.value)
		end,
	---@param self beat.ServiceInstance
	---@param message beat.CrossfadeMessage
	crossfade = function(self, message)
		if not isPlaybackService(self) then return end
		self.settings.values.crossfade = math.max(0, math.min(12, message.value))
		self:blend()
		self.settings:changed()
	end,
	---@param self beat.ServiceInstance
	---@param message beat.CrossfadeAlbumsMessage
	crossfadeAlbums = function(self, message)
		if not isPlaybackService(self) then return end
		self.settings.values.crossfadeAlbums = message.value
		self:blend()
		self.settings:changed()
	end,
	---@param self beat.ServiceInstance
	---@param message beat.SkipSilenceMessage
	skipSilence = function(self, message)
		if not isPlaybackService(self) then return end
		self.settings.values.skipSilence = message.value
		self:blend()
		self.settings:changed()
	end,
	---@param self beat.ServiceInstance
	---@param message beat.MuteMessage
	mute = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "mute" then return end
		self:toggleMute()
		end,
	---@param self beat.ServiceInstance
	---@param message beat.ShuffleMessage
	shuffle = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "shuffle" then return end
		local queue = self.player.queue
		if queue ~= nil then self.player:setShuffleMode(queue.shuffleMode == "off" and "tracks" or "off") end
	end,
	---@param self beat.ServiceInstance
	---@param message beat.ShuffleModeMessage
	shuffleMode = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "shuffleMode" then return end
		self.player:setShuffleMode(message.mode)
		end,
	---@param self beat.ServiceInstance
	---@param message beat.SkipGroupMessage
	skipGroup = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "skipGroup" then return end
		self.player:skipGroup(message.by)
		end,
	--- Leaves only the song that is on.
	---@param self beat.ServiceInstance
	queueClear = function(self)
		if not isPlaybackService(self) then return end
		local queue, current = self.player.queue, self:current()
		if queue ~= nil and current ~= nil then queue:replace({ current }, 1) end
	end,
	---@param self beat.ServiceInstance
	---@param message beat.QueueRemoveMessage
	queueRemove = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "queueRemove" then return end
		self.player:removeQueued(message.index)
		end,
	---@param self beat.ServiceInstance
	---@param message beat.QueueMoveMessage
	queueMove = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "queueMove" then return end
		self.player:moveQueued(message.from, message.to)
		end,
	["repeat"] = cycleRepeat,
	---@param self beat.ServiceInstance
	---@param message beat.PlayAlbumMessage
	playAlbum = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "playAlbum" then return end
		self:playAlbum(message.id, message.shuffle == true, message.restart == true, message.shuffleMode)
	end,
	---@param self beat.ServiceInstance
	---@param message beat.QueueAlbumMessage
	queueAlbum = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "queueAlbum" then return end
		self:queueAlbum(message.id, message.next == true)
		end,
	---@param self beat.ServiceInstance
	---@param message beat.QueueTrackMessage
	queueTrack = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "queueTrack" then return end
		self:queueTrack(message.id)
	end,
	---@param self beat.ServiceInstance
	---@param message beat.PlayTrackMessage
	playTrack = function(self, message)
		if not isPlaybackService(self) then return end
		if not isPlayTrackMessage(message) then return end
		self:playTrack(message)
		end,
	---@param self beat.ServiceInstance
	---@param message beat.PlayArtistMessage
	playArtist = function(self, message)
		if not isPlaybackService(self) then return end
		if not isPlayArtistMessage(message) then return end
		local library = self.library.current
		local artist = library ~= nil ? (library:artist(message.id)) : nil
		if artist ~= nil then self.player:playArtist(artist, message.trackId) end
	end,
	---@param self beat.ServiceInstance
	---@param message beat.PlayPlaylistMessage
	playPlaylist = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "playPlaylist" then return end
		self:playPlaylist(message.id, message.shuffle == true, message.shuffleMode)
	end,
	---@param self beat.ServiceInstance
	---@param message beat.PlayPlaylistTrackMessage
	playPlaylistTrack = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "playPlaylistTrack" then return end
		self:playPlaylistTrack(message.playlistId, message.trackId)
	end,
	---@param self beat.ServiceInstance
	---@param message beat.JumpTrackMessage
	jumpTrack = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "jumpTrack" then return end
		self.player:jump(message.trackId)
		end,
	---@param self beat.ServiceInstance
	---@param message beat.PlayMessage
	play = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "play" then return end
		self:play()
		end,
	---@param self beat.ServiceInstance
	---@param message beat.PauseMessage
	pause = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "pause" then return end
		self:pause()
		end,
	---@param self beat.ServiceInstance
	---@param message beat.StopMessage
	stop = function(self, message)
		if not isPlaybackService(self) then return end
		if message.type ~= "stop" then return end
		self:stop()
	end
}

-- How soon playing wants the next tick: with a meter to ease, a frame of its thirty a second.
local METER_TICK = 1 / 30
-- And the longest it goes without one, which is how late a track that ended on its own is noticed.
local PLAYHEAD_TICK = 1 / 10

--- Where the playhead is drawn: where the player is, except just after a seek, when it is still on
--- its way there. What is heard, and what the clocks say, is there already.
---@param now number?
---@return number seconds
function Playback:shownPosition(now)
	local position = self.player:position()
	local from, at = self.glideFrom, self.glideAt
	if from == nil or at == nil then return position end
	local left = 1 - ((now or time.now()) - at) / GLIDE_TIME
	if left <= 0 then return position end
	return position + from * left * left * left
end

--- How long the bar stays as it is with no meter in it: until the playhead is on another pixel or
--- the clock on another second.
---@param self beat.PlaybackService
---@return number seconds
local function untilPlayheadMoves(self)
	local player = self.player
	local width, duration = player.playheadWidth or 0, player:duration()
	-- A bar of no known length or width is drawn for every move.
	if width <= 0 or duration <= 0 then return METER_TICK end

	local position = player:position()
	local pixel = duration / width
	local wait = math.min(PLAYHEAD_TICK, (math.floor(position / pixel) + 1) * pixel - position)
	if self.clockDrawn == true then wait = math.min(wait, math.floor(position + 0.5) + 0.5 - position) end
	return math.max(METER_TICK, wait)
end

--- A tick of the player and of the meter. Returns whether the view has to be built again, how soon
--- it wants the next tick -- `true` for the display's rate, a number of seconds for anything slower,
--- false when nothing moves -- and whether what only the canvases draw moved -- the playhead and the
--- spectrum -- which a repaint of the screen already built shows.
---
--- What playing moves is a canvas: the bar's fill and nub, and the meter behind it. The audio
--- thread reports a dozen times a second and the playhead, moved on in between, asks only when it moves a
--- pixel, so thirty frames a second is enough for both; sixty would draw the same ones again. With
--- no meter on screen the playhead alone says when the next one is due.
--- What it moves once a second is text -- the elapsed clock -- and a track that changes or starts
--- or stops is the whole bar laid out again, so those are the rebuilds.
---@param now number
---@return boolean changed
---@return boolean|number busy
---@return boolean repaint
function Playback:step(now)
	local changed = false
	local repaint = false
	local hidden = self.player.background == true
	local policy = battery.policy(self.settings.values.batteryProfile)
	self.player:setBackgroundWake(policy.backgroundWake)

	local moved, structural = self.player:update(now)
	if structural then changed = true end

	-- The spinner is a canvas: while a track is still being opened or buffered, every frame draws
	-- it a little further round, so the app must keep asking for frames even when nothing else
	-- moves. A place that moved while nothing is heard is no reason to draw the playhead. A hidden
	-- window draws nothing, so neither is worth a repaint there.
	local loading = self.player:isLoading()
	if not hidden then
		if moved and not loading then repaint = true end
		if loading then repaint = true end
	end
	local wasLoading = self.shownLoading == true
	if self.shownLoading == nil then
		self.shownLoading = loading
	elseif self.shownLoading ~= loading then
		self.shownLoading = loading
		changed = true
	end
	-- A track being opened has no meter: the bars fall to rest rather than reading the ring the
	-- previous track left while nothing of the new one has been heard.
	if loading and not wasLoading then self.spectrum:clear() end

	local current = self.player:current()
	local playing = self.player:isPlaying()
	-- A listen is counted once per track, when playback has actually started it: that is what the
	-- playlist it came from, its album and its tags remember. Whether the same track is scrobbled
	-- is the Last.fm service's question; it reads the player for itself.
	if self.player:isAudible() and current ~= nil and self.library.current ~= nil and current.id ~= self.lastListenedTrackId then
		self.lastListenedTrackId = current.id
		local playlistId = nil
		local source = self.player.queue?.source
		if source ~= nil then
			local id = source:match("^playlist:(%d+)$")
			if id ~= nil then playlistId = tonumber(id) end
		end
		self.collections:recordListen(current, playlistId, os.time())
		changed = true
	end

	-- What the bar is laid out from: the clocks beside it, which are text, the track, and whether
	-- it plays. The elapsed clock only reads differently once the second it shows is another --
	-- `format.clock` rounds to the nearest second, so this is the same rounding, advanced from the
	-- same position the view reads. A track and a play button are what the rest of the bar is.
	-- A second is only worth a rebuild when a view that shows a clock is on screen: the desktop
	-- bar's seek strip has no clocks, and a hidden window shows nothing at all.
	local second = math.floor(self.player:position() + 0.5)
	local trackId = current?.id
	if self.shownSecond == nil then
		-- The first step records what the frame just drawn is from rather than asking for the same
		-- frame again: nothing has changed since it was drawn.
		self.shownSecond, self.shownTrackId, self.shownPlaying = second, trackId, playing
	else
		local clockMoved = second ~= self.shownSecond
		local stateMoved = trackId ~= self.shownTrackId or playing ~= self.shownPlaying
		self.shownSecond, self.shownTrackId, self.shownPlaying = second, trackId, playing
		if stateMoved or (clockMoved and not hidden and self.clockDrawn == true) then changed = true end
	end

	-- This brings the spectrum's frame count up to what the last snapshot reported. Before a
	-- player exists there is nothing to ask, and the meter holds at rest. A track still loading or
	-- buffering has nothing heard to analyse, and the ring still holds the previous track's audio:
	-- the bars stay at rest until frames of the new one are on the device. A visualiser nobody
	-- drew, a hidden window and a profile that leaves it off need no FFT either.
	local meterEasing = false
	local metered = not hidden and policy.visualiser and self.spectrumDrawn == true
	if metered and not loading then
		local written, floor = self.player:pcmState()
		if written ~= nil then self.spectrum:sync(written, floor) end

		local meterChanged
		meterChanged, meterEasing = self.spectrum:step(now, self.player:heardFrame())
		if meterChanged then repaint = true end
	end

	local err = self.player:takeError()
	if err ~= nil then
		---@cast err string
		local root = self.settings.values.root
		if platform.web and not platform.canReadMusic(root) then
			-- Every track after it is out of reach, too. The click that wanted to play may ask for the folder.
			self.player:stop()
			if require("beat.app.services.system.browser").files().folder(assert(root)) == "missing" then
				self.emit({ type = "chooseFolder" })
			end
		else
			self.toasts:show(err, "error")
		end
		changed = true
	end

	if self.sessionDueAt == nil and self:sessionChanged() then
		self.sessionDueAt = now + SESSION_DELAY
	end
	if self.sessionDueAt ~= nil and now >= self.sessionDueAt then self:flush() end

	-- The meter falling back to rest after the music stops is worth the slower tick a moving meter
	-- asks for; a track still being opened is the spinner, which is drawn at the display's rate.
	local busy = false
	if loading or playing and not self.player:isAudible() then
		-- One that was asked to go on and is not heard yet is looked at as often, for when it is.
		busy = true
	elseif meterEasing or (playing and metered) then
		busy = METER_TICK
	elseif playing then
		busy = untilPlayheadMoves(self)
	end
	if self.glideAt ~= nil then
		-- The frame that ends the glide is one of it: it is what draws the playhead at its place.
		if now - self.glideAt >= GLIDE_TIME then self.glideFrom, self.glideAt = nil, nil end
		if not hidden then repaint, busy = true, true end
	end
	return changed, busy, repaint
end

--- The old player goes when the app is set up again, so a test that makes many apps does not keep
--- one alive per app.
function Playback:close()
	-- The app is being torn down, not a track being ended for anybody still listening.
	self.player.onTrackStarted = nil
	self.player.onTrackEnded = nil
	self.player.onQueueChanged = nil
	self.player:destroy()
	self.spectrum:clear()
end

--- The window is closing: tell the audio thread to stop without waiting for it or giving back
--- what it may still use. The process ending is what reclaims the thread and its memory.
function Playback:release()
	self.player:release()
end

return Playback
