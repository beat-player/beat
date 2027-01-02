-- treble, under the library's queue.
--
-- treble owns the device and the audio queue; this owns what the app means by next, previous,
-- repeat and shuffle. A manual skip reloads the treble queue at the new position, which costs a
-- short silence and keeps the two orders from drifting after a shuffle or a repeat.
--
-- Playback runs on a thread of its own: the backend below is a client that sends commands and
-- mirrors what the audio thread reports, instead of a treble player whose `update` reads files on
-- this thread. Everything the rest of the app sees -- the queue, when a track starts and
-- ends -- stays here, so a slow network mount cannot freeze a frame.
local Queue = require("beat.app.services.playback.queue")
local PcmRing = require("beat.app.services.playback.pcm")
local AudioClient = require("beat.app.services.playback.audio_client")

---@class beat.Player
---@field queue beat.Queue?
---@field player beat.AudioBackend? # The audio-side backend: the app's thread client, or a test's stand-in
---@field pcm beat.PcmRing? # The spectrum's ring the audio thread writes
---@field device string? # The output device the next player opens
---@field background boolean? # The app shows nothing; the audio thread wakes less
---@field backgroundWake number? # Milliseconds between audio-thread wakes while background, from the battery profile
---@field volume number
---@field lastVolume number
---@field isMuted boolean
---@field error string?
---@field pending string?
---@field pendingNextAt number?
---@field loaded boolean
---@field lastPosition number
---@field playheadWidth number? # Pixels the progress bar draws its playhead across; the view keeps it here
---@field lastPlayheadPixel number? # The pixel the playhead was last drawn at, so it asks for a frame only when it moves
---@field orderDirty boolean
---@field loadedRepeatMode "off"|"all"|"one"
---@field onTrackStarted fun(track: beat.Track, position: number)?
---@field onTrackEnded fun(track: beat.Track, completed: boolean)?
---@field onQueueChanged fun()?
---@field playingTrack beat.Track? # The track listeners were told has started, until told it ended
---@field equalizerBands treble.Equalizer.Bands?
---@field blend beat.Blend?
---@field arranging number? # The order the audio thread was told of last and has not taken yet
---@field startAt number? # Where the current track starts when it next plays: a restored session's place, or a seek made while nothing was loaded
local Player = {}
Player.__index = Player

---@return beat.Player
function Player.new()
	---@type beat.Player
	return setmetatable({
		queue = nil,
		player = nil,
		pcm = PcmRing.shared(),
		device = nil,
		volume = 1,
		lastVolume = 1,
		isMuted = false,
		error = nil,
		pending = nil,
		pendingNextAt = nil,
		loaded = false,
		lastPosition = 0,
		playheadWidth = nil,
		lastPlayheadPixel = nil,
		orderDirty = false,
		loadedRepeatMode = "off",
		equalizerBands = nil,
		playingTrack = nil
	}, Player)
end

---@param value number
local function clampVolume(value)
	return math.max(0, math.min(1, value))
end

---@param self beat.Player
local function applyVolume(self)
	if self.player == nil then return end
	self.player:setVolume(self.isMuted ? 0 : self.volume)
end

-- A track that starts or stops being the one playing is announced once, here, rather than by
-- looking at the queue every tick: a repeat-one restart stays on the same track, and a skip moves
-- the queue before the new track has had a chance to start.
---@param self beat.Player
---@param track beat.Track
---@param position number
local function beginTrack(self, track, position)
	self.playingTrack = track
	if self.onTrackStarted ~= nil then self.onTrackStarted(track, position) end
end

---@param self beat.Player
---@param completed boolean # Whether the track played to its end rather than being cut short
local function endTrack(self, completed)
	local track = self.playingTrack
	if track == nil then return end
	self.playingTrack = nil
	if self.onTrackEnded ~= nil then self.onTrackEnded(track, completed) end
end

---@param self beat.Player
local function queueChanged(self)
	if self.onQueueChanged ~= nil then self.onQueueChanged() end
end

---@param self beat.Player
---@return beat.AudioBackend
local function ensurePlayer(self)
	local player = self.player
	if player ~= nil then return player end

	player = AudioClient.new(assert(self.pcm).address)
	self.player = player
	player.onTrackEnd = function() self.pending = "ended" end
	player.onError = function(err) self.error = tostring(err); self.pending = "error" end
	if self.device ~= nil then player:setDevice(self.device) end
	if self.equalizerBands ~= nil then player:setEqualizer(self.equalizerBands) end
	if self.blend ~= nil and player.setBlend ~= nil then player:setBlend(self.blend) end
	player.onArranged = function(serial) self:arranged(serial) end

	if self.background then player:setBackground(true, self.backgroundWake) end
	applyVolume(self)
	return player
end

--- Hands the audio thread the songs to come as they are now, so that the one that plays can go over into the next. Until
--- it says it has them, the queue is put right where the song ends.
---@param self beat.Player
local function arrange(self)
	local backend, queue = self.player, self.queue
	if not self.loaded or queue == nil or backend == nil or backend.setUpcoming == nil then return end
	local list = {} ---@type beat.Track[]
	for at = queue.position + 1, queue.repeatMode == "one" and 0 or #queue.order do
		list[#list + 1] = queue.tracks[assert(queue.order[at])]
	end
	self.arranging = backend:setUpcoming(list)
end

--- Starts the queue at its current position.
---@param self beat.Player
---@param isPlaying boolean?
function Player:reload(isPlaying)
	local player = ensurePlayer(self)
	player:close()
	self.loaded = false
	self.lastPosition = 0
	self.lastPlayheadPixel = nil
	local startAt = self.startAt
	self.startAt = nil

	local queue = self.queue
	local track = queue and queue:current()
	-- Whatever was playing stops being the one playing: a skip has already moved the queue to the
	-- next track, and a new queue means the old track is gone. A repeat or an automatic advance
	-- ended it before asking for this reload, so there is nothing left to announce.
	endTrack(self, false)
	if queue == nil or track == nil then
		self.loaded = false
		return
	end

	-- Repeat-one is the one order treble cannot express: it must have no track after this one, or
	-- it will move on before the app can ask for the same track again.
	if queue.repeatMode == "one" then
		player:enqueue(track.path, track.sampleRate, track.channels, track.duration, track)
	else
		for at = queue.position, #queue.order do
			local nextTrack = queue.tracks[queue.order[at]]
			if nextTrack ~= nil then
				player:enqueue(nextTrack.path, nextTrack.sampleRate, nextTrack.channels, nextTrack.duration, nextTrack)
			end
		end
	end

	self.loaded = true
	self.orderDirty, self.arranging = false, nil
	self.loadedRepeatMode = queue.repeatMode
	applyVolume(self)

	if isPlaying ~= false then
		player:play()
		-- A queue put back by a restored session starts where it was left, not at the top.
		beginTrack(self, track, startAt or 0)
	end
end

---@param queue beat.Queue
---@param isPlaying boolean?
function Player:load(queue, isPlaying)
	self.queue = queue
	self.pendingNextAt = nil
	queueChanged(self)
	self:reload(isPlaying)
end

---@param tracks beat.Track[]
---@param index number?
---@param opts { repeatMode: beat.RepeatMode?, shuffle: boolean?, shuffleMode: beat.ShuffleMode?, source: string? }?
function Player:playTracks(tracks, index, opts)
	if #tracks == 0 then return end
	self:load(Queue.new(tracks, index, opts))
end

--- Puts tracks after the current one. The current track is left alone: the queue is reordered
--- at its end, because cutting into the audio already staged for the next track is what made this
--- action stutter.
---@param tracks beat.Track[]
function Player:playNext(tracks)
	if #tracks == 0 then return end
	if self.queue == nil or self.queue:current() == nil then
		self:playTracks(tracks, 1, { source = "queue" })
		return
	end

	self.queue:add(tracks, true)
	self.pendingNextAt = self.pendingNextAt or (self.queue.position + 1)
	queueChanged(self)
	arrange(self)
end

--- Adds tracks after everything already queued. With no current track they wait, paused, as
--- the queue instead of starting playback.
---@param tracks beat.Track[]
function Player:addToQueue(tracks)
	if #tracks == 0 then return end
	if self.queue == nil or self.queue:current() == nil then
		self:load(Queue.new(tracks, 1, { source = "queue" }), false)
		return
	end

	self.queue:add(tracks, false)
	if self.player ~= nil and self.queue.repeatMode ~= "one" then
		for _, track in ipairs(tracks) do
			self.player:enqueue(track.path, track.sampleRate, track.channels, track.duration, track)
		end
	end
	queueChanged(self)
end

---@param album beat.Album
---@param trackId number?
function Player:playAlbum(album, trackId)
	local index = 1
	if trackId ~= nil then
		for at, track in ipairs(album.tracks) do
			if track.id == trackId then
				index = at
				break
			end
		end
	end

	self:playTracks(album.tracks, index, { source = "album" })
end

---@param artist beat.Artist
---@param trackId number?
function Player:playArtist(artist, trackId)
	local tracks = artist.tracks
	local index = 1
	if trackId ~= nil then
		for at, track in ipairs(tracks) do
			if track.id == trackId then
				index = at
				break
			end
		end
	end

	self:playTracks(tracks, index, { source = "artist" })
end

---@param track beat.Track
---@param tracks beat.Track[]?
---@param index number?
---@param source string? # What the queue is a list of; a lone track when not given
function Player:playTrack(track, tracks, index, source)
	if tracks == nil then tracks = { track } end
	if index == nil then
		for at, candidate in ipairs(tracks) do
			if candidate.id == track.id then
				index = at
				break
			end
		end
	end

	self:playTracks(tracks, index or 1, { source = source or "track" })
end

-- How close to its end a track's position counts as the end. A saved session or a pause that came
-- in the last moment of a track leaves a position the decoder has nothing after.
local END_MARGIN = 0.25

---@param track beat.Track
---@param seconds number?
local function atEnd(track, seconds)
	return seconds ~= nil and track.duration > 0 and seconds >= track.duration - END_MARGIN
end

--- Plays, or resumes. A track that has already played to its end starts again from the top: a
--- play there would otherwise resume at a position with nothing left to hear, and nothing happens.
function Player:play()
	local track = self.queue ~= nil and self.queue:current() or nil
	if track == nil then return end
	local player = ensurePlayer(self)
	if not self.loaded then
		local startAt = self.startAt
		if atEnd(track, startAt) then
			startAt = nil
			self.startAt = nil
		end
		-- An audio thread can open the source at the restored frame as it loads instead of
		-- decoding the track from the top and throwing those frames away. A treble player in
		-- process only takes the seek after the queue is staged.
		if startAt ~= nil and player.setStartAt ~= nil then
			player:setStartAt(startAt)
			startAt = nil
		end
		self:reload(true)
		if startAt ~= nil then self:seek(startAt) end
	elseif not self:isPlaying() then
		if atEnd(track, player:position()) then
			self:reload(true)
			return
		end
		applyVolume(self)
		player:play()
	end
end

--- A saved queue put back, paused at a place in its track. Nothing is staged and no device is
--- opened until it is played.
---@param queue beat.Queue
---@param seconds number
function Player:restore(queue, seconds)
	self.queue = queue
	self.pendingNextAt = nil
	self.loaded = false
	self.startAt = seconds
end

function Player:stop()
	if self.player ~= nil then self.player:stop() end
	endTrack(self, false)
	self.loaded = false
	self.lastPosition = 0
	self.lastPlayheadPixel = nil
	self.pendingNextAt = nil
	self.startAt = nil
end

function Player:pause()
	local player = self.player
	if player ~= nil and self:isPlaying() then player:pause() end
end

function Player:toggle()
	if self:isPlaying() then
		self:pause()
	else
		self:play()
	end
end

---@param direction "next"|"previous"
function Player:skip(direction)
	local queue = self.queue
	if queue == nil then return end
	self.pendingNextAt = nil

	local track
	if direction == "next" then
		track = queue:next()
	else
		track = queue:previous()
	end

	if track == nil then
		if self.player ~= nil then self.player:stop() end
		endTrack(self, false)
		self.loaded = false
		return
	end

	self:reload(true)
end

--- Jumps to a track already in the queue, keeping shuffle and repeat.
---@param trackId number
function Player:jump(trackId)
	local queue = self.queue
	if queue == nil then return end
	self.pendingNextAt = nil
	if queue:jump(trackId) == nil then return end
	self:reload(true)
end

function Player:next()
	self:skip("next")
end

function Player:previous()
	if self:position() > 3 then
		self:seek(0)
		return
	end
	self:skip("previous")
end

--- Skips the rest of the album or artist playing: the queue moves to the first track of the next
--- group in play order. With no next group, playback stops the way it does at the queue's end.
---@param by "album"|"artist"
function Player:skipGroup(by)
	local queue = self.queue
	if queue == nil then return end
	self.pendingNextAt = nil

	if queue:skipGroup(by) == nil then
		if self.player ~= nil then self.player:stop() end
		endTrack(self, false)
		self.loaded = false
		return
	end

	self:reload(true)
end

---@param seconds number
function Player:seek(seconds)
	-- With nothing loaded there is nothing to move; the place is kept for when the track starts.
	if not self.loaded then
		if self.queue ~= nil then self.startAt = math.max(0, seconds) end
		return
	end
	if self.player == nil then return end
	self.player:seek(seconds)
	self.lastPosition = self.player:position()
end

--- The bands are kept here as well as in treble: a reload closes treble's player and opens it
--- again for the next track, and the equalizer has to survive that hand-over.
---@param bands treble.Equalizer.Bands?
function Player:setEqualizer(bands)
	if bands == nil or #bands == 0 then
		self.equalizerBands = nil
	else
		---@type treble.Equalizer.Bands
		local copy = {}
		for at = 1, #bands do
			copy[at] =
				{ frequency = bands[at].frequency, gain = bands[at].gain, q = bands[at].q, type = bands[at].type }
		end
		copy.preamp = bands.preamp
		self.equalizerBands = copy
	end
	local player = self.player
	if player ~= nil and player.setEqualizer ~= nil then
		player:setEqualizer(self.equalizerBands)
	end
end

--- The audio thread has the songs to come as the queue had them then, so the next one needs no reload to be the right one.
---@param serial number
function Player:arranged(serial)
	if serial ~= self.arranging then return end
	local mode = self.queue?.repeatMode or "off"
	self.arranging, self.orderDirty, self.loadedRepeatMode = nil, false, mode
	if mode ~= "one" then self.pendingNextAt = nil end
end

--- How songs follow each other.
---@param how beat.Blend
function Player:setBlend(how)
	self.blend = how
	local player = self.player
	if player ~= nil and player.setBlend ~= nil then player:setBlend(how) end
end

--- The output the next audio player opens. An audio thread that is already playing moves to it
--- without losing its place, which is what `setDevice` on a running player means.
---@param device string?
function Player:setDevice(device)
	self.device = device
	local devicePlayer = self.player
	if devicePlayer ~= nil then
		local setDevice = devicePlayer.setDevice
		if setDevice ~= nil then setDevice(devicePlayer, device) end
	end
end

--- Whether the app is showing anything. A hidden app has nobody watching the playhead, so the
--- audio thread is told to wake only as often as the device needs feeding.
---@param background boolean
function Player:setBackground(background)
	if self.background == background then return end
	self.background = background
	local backgroundPlayer = self.player
	if backgroundPlayer ~= nil then
		local setBackground = backgroundPlayer.setBackground
		if setBackground ~= nil then setBackground(backgroundPlayer, background, self.backgroundWake) end
	end
end

--- The background wake interval the audio thread should use, in milliseconds. A hidden app sends
--- a changed value at once so switching profile does not wait for another hide edge.
---@param wake number
function Player:setBackgroundWake(wake)
	if self.backgroundWake == wake then return end
	self.backgroundWake = wake
	local backgroundPlayer = self.player
	if backgroundPlayer ~= nil and self.background then
		local setBackground = backgroundPlayer.setBackground
		if setBackground ~= nil then setBackground(backgroundPlayer, true, wake) end
	end
end

---@param value number
function Player:setVolume(value)
	self.volume = clampVolume(value)
	if not self.isMuted then self.lastVolume = self.volume end
	applyVolume(self)
end

function Player:toggleMute()
	self.isMuted = not self.isMuted
	applyVolume(self)
	return self.isMuted
end

--- A setting change only reorders the app's queue. Treble has already staged a next track and
--- is left alone; the order is handed over at the track boundary, where a reload is expected.
---@param mode beat.ShuffleMode
function Player:setShuffleMode(mode)
	local queue = self.queue
	if queue == nil then return end
	local before = queue.shuffleMode
	queue:setShuffleMode(mode)
	if queue.shuffleMode == before then return end
	queueChanged(self)
	self.orderDirty = true
	arrange(self)
end

---@param value boolean
function Player:setShuffle(value)
	self:setShuffleMode(value and "tracks" or "off")
end

--- Removes a row of the queue overlay. `index` is its 1-based position among the upcoming tracks;
--- index 0 is the current track, which only a caller that shows it can ask for. Removing the
--- current track moves playback on to the next one; removing any other leaves it playing and the
--- next track boundary applies the shorter order.
---@param index number
function Player:removeQueued(index)
	local queue = self.queue
	if queue == nil then return end
	local removed = index == 0 and queue:removeAt(queue.position) or queue:removeUpcoming(index)
	if removed == nil then return end

	if removed.wasCurrent then
		self.pendingNextAt = nil
		queueChanged(self)
		self:reload(self:isPlaying())
	else
		queueChanged(self)
		self.orderDirty = true
		arrange(self)
	end
end

--- Drops tracks whose files are being deleted from the queue. Removing the current track moves
--- playback on to the next one that is left, or stops it when nothing follows; removing only
--- upcoming tracks leaves the current audio playing and marks the staged order stale.
---@param ids table<number, boolean>
---@return boolean changed
function Player:forgetTracks(ids)
	local queue = self.queue
	if queue == nil then return false end

	local removedAny, removedCurrent = false, false
	for index = #queue.order, 1, -1 do
		local trackIndex = queue.order[index]
		local track = trackIndex ~= nil and queue.tracks[trackIndex] or nil
		if track ~= nil and ids[track.id] then
			local removed = queue:removeAt(index)
			if removed ~= nil then
				removedAny = true
				if removed.wasCurrent then removedCurrent = true end
			end
		end
	end
	if not removedAny then return false end

	if removedCurrent then
		self.pendingNextAt = nil
		local wasPlaying = self:isPlaying()
		queueChanged(self)
		if queue:current() == nil then
			self:stop()
		else
			self:reload(wasPlaying)
		end
	else
		queueChanged(self)
		self.orderDirty = true
		arrange(self)
	end
	return true
end

--- Moves one row of the queue overlay to another, both 1-based among the upcoming tracks. The
--- current track keeps playing; the new order is what treble is handed at the next boundary.
---@param from number
---@param to number
function Player:moveQueued(from, to)
	local queue = self.queue
	if queue == nil then return end
	if not queue:moveUpcoming(from, to) then return end
	queueChanged(self)
	self.orderDirty = true
	arrange(self)
end

function Player:cycleRepeat()
	if self.queue == nil then return end
	self.queue:cycleRepeat()
	if (self.loadedRepeatMode == "one") ~= (self.queue.repeatMode == "one") then arrange(self) end
end

---@param mode beat.RepeatMode
function Player:setRepeat(mode)
	if self.queue == nil then return end
	self.queue.repeatMode = mode
	if (self.loadedRepeatMode == "one") ~= (mode == "one") then arrange(self) end
end

---@return beat.Track?
function Player:current()
	return self.queue ? (self.queue:current()) : nil
end

---@return number
function Player:position()
	if self.startAt ~= nil then return self.startAt end
	if self.player == nil then return 0 end
	return self.player:position()
end

---@return number
function Player:duration()
	local track = self:current()
	if track ~= nil and track.duration > 0 then return track.duration end
	if self.player == nil then return 0 end
	return self.player:duration()
end

--- Whether the user wants playback: the device is playing, or the audio thread is still loading
--- or buffering the track it was asked for. It is what the play/pause control asks, so a click
--- during a slow load pauses instead of starting the track a second time.
---@return boolean
function Player:isPlaying()
	local backend = self.player
	if backend == nil then return false end
	if backend:isPlaying() == true then return true end
	return backend.isLoading ~= nil and backend:isLoading() == true
end

--- Whether audio is actually being heard right now. A loading or buffering track is not: what
--- counts as listened, scrobbled or moving the meter asks this rather than `isPlaying`.
---@return boolean
function Player:isAudible()
	local backend = self.player
	if backend == nil then return false end
	if backend.isAudible ~= nil then return backend:isAudible() == true end
	return backend:isPlaying() == true
end

--- Whether any of the current track has been heard. Before it has, the bar has no place to show.
---@return boolean
function Player:hasHeard()
	local backend = self.player
	if backend == nil then return false end
	if backend.hasHeard ~= nil then return backend:hasHeard() == true end
	return backend:position() > 0
end

--- Whether the track the user asked for has yet to produce heard audio. The player is loading
--- from the moment play, load or skip asks for it until the audio thread reports frames of that
--- track being heard; a pause, a stop or an error ends the wait. A seek is not a load: the track
--- is the one already known, so the bar keeps its real clocks while the ring refills at the target.
---@return boolean
function Player:isLoading()
	local backend = self.player
	return backend ~= nil and backend.isLoading ~= nil and backend:isLoading()
end

--- The device frame being heard now, on the count `onSamples` numbers its chunks by; nil with no
--- audio player.
---@return number?
function Player:heardFrame()
	if self.player == nil then return nil end
	return self.player:playedFrames()
end

--- How far the audio thread has written the spectrum's ring, and from which frame its timeline
--- starts. Nil before a player exists, or for a stand-in backend that has no ring of its own.
---@return number? written
---@return number? floor
function Player:pcmState()
	local backend = self.player
	if backend == nil or backend.pcmState == nil then return nil end
	return backend:pcmState()
end

---@return string?
function Player:takeError()
	local err = self.error
	self.error = nil
	return err
end

--- One step of the audio device. Returns whether the playhead moved -- a frame to draw, though not
--- one the view has to be built for -- and whether what the bar is laid out from changed instead:
--- a track that ended or advanced, an error to show.
---@param now number?
---@return boolean moved
---@return boolean structural
function Player:update(now)
	if self.player == nil then return false, false end

	self.player:update(now)

	local pending = self.pending
	self.pending = nil

	if pending == "error" then
		return false, true
	end

	if pending == "ended" then
		local queue = self.queue
		if queue == nil then
			endTrack(self, true)
			if self.player ~= nil then self.player:stop() end
			self.loaded = false
			return false, true
		end

		local pendingNextAt = self.pendingNextAt
		if pendingNextAt ~= nil then
			endTrack(self, true)
			queue.position = math.max(1, math.min(pendingNextAt, #queue.order))
			self.pendingNextAt = nil
			self:reload(true)
			return false, true
		end

		local action = queue:onEnded()
		-- Shuffle and repeat-one cannot be applied to treble's already staged queue without
		-- cutting the current track. The setting was allowed to change at once; the reload that
		-- makes the staged queue agree with it happens here, at the boundary.
		local stale = self.orderDirty or (self.loadedRepeatMode == "one") ~= (queue.repeatMode == "one")
		-- The track played to its end, whichever comes next: the same one for repeat-one, the
		-- staged one treble already started, or nothing at all at the end of the queue.
		endTrack(self, true)
		if stale then
			if action == "stop" then
				if self.player ~= nil then self.player:stop() end
				self.loaded = false
			else
				self:reload(true)
			end
		elseif action == "again" then
			self:reload(true)
		elseif action == "next" then
			-- treble already started the next item it had queued.
			beginTrack(self,  queue:current() --[[@as beat.Track]],  0 )
		else
			-- Nothing comes next: the device is idle, and the client is told so rather than left
			-- to a snapshot that may still describe the track before it ended.
			if self.player ~= nil then self.player:stop() end
			self.loaded = false
		end
		return false, true
	end

	local player = self.player
	if player == nil or not self:isAudible() then return false, false end

	local position = player:position()
	if position == self.lastPosition then return false, false end
	self.lastPosition = position

	-- What the bar draws is a nub at a whole pixel: a move inside the pixel the last frame drew
	-- is the same picture, so it is not worth a frame. The width is what the view that draws the
	-- bar kept here; without one, or with a track whose length is not known yet, every move is
	-- drawn as it always was.
	local width = self.playheadWidth
	if width ~= nil and width > 0 then
		local duration = self:duration()
		if duration > 0 then
			local pixel = math.floor(position / duration * width)
			if pixel == self.lastPlayheadPixel then return false, false end
			self.lastPlayheadPixel = pixel
		end
	end

	return true, false
end

function Player:close()
	endTrack(self, false)
	if self.queue ~= nil then queueChanged(self) end
	local joined = true
	if self.player ~= nil then
		if self.player.shutdown ~= nil then
			joined = self.player:shutdown() ~= false
		else
			self.player:close()
		end
		self.player = nil
	end
	-- An audio thread that could not be joined may still be writing the spectrum's ring. That ring
	-- is left to it, and the next player this object makes gets one of its own.
	if not joined and self.pcm ~= nil then
		self.pcm = PcmRing.shared()
	end
	self.queue = nil
	self.loaded = false
	self.startAt = nil
end

--- Tells the audio thread to stop without waiting and without giving any memory back. The window is
--- closing and the process is about to end, so the OS reclaims the thread, its readers and the
--- rings. Nothing a thread can still touch is closed or freed here.
function Player:release()
	local backend = self.player
	if backend ~= nil and backend.release ~= nil then backend:release() end
end

--- Gives back everything the player owns, including the spectrum's ring: what the app calls when
--- it is torn down, rather than when it moves to another track. A ring an unjoined audio thread
--- may still write is not freed; it was already replaced in `close` and is left to that thread.
function Player:destroy()
	self:close()
	if self.pcm ~= nil then
		self.pcm:free()
		self.pcm = nil
	end
end

return Player
