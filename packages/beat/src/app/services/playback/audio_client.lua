-- The app thread's half of the audio thread: two channels, the state each snapshot carries, and
-- commands that look like the treble.Player they replace.
--
-- `player.lua` drives this the way it drove treble when the player lived on the app's thread.
-- What changes is where the work is: `update` here only drains what the audio thread reported, and
-- the position it answers is the last snapshot moved on by the time since it arrived. That
-- interpolation is what lets the bar and the clocks run at the display's rate while the audio
-- thread reports a dozen times a second.
local ffi = require("ffi")
local threading = require("threading")
local PcmRing = require("beat.app.services.playback.pcm")

--- One command or event on its way to or from the audio thread. Which fields mean something is
--- what `kind` says; both sides serialize it with string.buffer.
---@class beat.AudioMessage
---@field kind string
---@field id number?
---@field tracks beat.AudioTrack[]?
---@field track beat.AudioTrack?
---@field index number?
---@field startAt number?
---@field autoplay boolean?
---@field repeatOne boolean?
---@field seconds number?
---@field value number?
---@field enabled boolean?
---@field blend beat.Blend?
---@field serial number?
---@field wake number?
---@field device string?
---@field commandId number?
---@field bands treble.Equalizer.Bands?
---@field position number?
---@field duration number?
---@field playing boolean?
---@field buffering boolean? # The thread wants to play but holds the device paused until enough is buffered
---@field buffered number? # Seconds of decoded audio ready ahead of the device; 0 when unknown
---@field completed boolean?
---@field last boolean? # Whether nothing is staged or repeated after the track that ended
---@field heard number?
---@field sampleRate number?
---@field written number?
---@field floor number?
---@field commandId number?
---@field message string?
---@field from number? # The frame a `pcm` event's samples start at
---@field data string? # Those samples: mono floats

--- The audio-side backend `beat.Player` drives: the app's thread client, or a test stand-in.
---@interface beat.AudioBackend
---@field onTrackEnd (fun(completed: boolean?))?
---@field onError (fun(message: string))?
---@field setVolume fun(self: beat.AudioBackend, value: number)
---@field close fun(self: beat.AudioBackend)
---@field enqueue fun(self: beat.AudioBackend, path: string, sampleRate: number, channels: number, duration: number, track: beat.Track?)
---@field play fun(self: beat.AudioBackend)
---@field pause fun(self: beat.AudioBackend)
---@field stop fun(self: beat.AudioBackend)
---@field seek fun(self: beat.AudioBackend, seconds: number)
---@field position fun(self: beat.AudioBackend): number
---@field duration fun(self: beat.AudioBackend): number
---@field setStartAt (fun(self: beat.AudioBackend, seconds: number))?
---@field setEqualizer (fun(self: beat.AudioBackend, bands: treble.Equalizer.Bands))?
---@field setBlend (fun(self: beat.AudioBackend, how: beat.Blend))?
---@field setUpcoming (fun(self: beat.AudioBackend, tracks: beat.Track[]): number)? # Answers which order this is
---@field onArranged fun(serial: number)? # That order is what will be played
---@field setDevice (fun(self: beat.AudioBackend, device: string?))?
---@field setBackground (fun(self: beat.AudioBackend, background: boolean, wake: number?))?
---@field isPlaying fun(self: beat.AudioBackend): boolean
---@field isLoading (fun(self: beat.AudioBackend): boolean)?
---@field isAudible (fun(self: beat.AudioBackend): boolean)?
---@field hasHeard (fun(self: beat.AudioBackend): boolean)?
---@field playedFrames fun(self: beat.AudioBackend): number
---@field pcmState (fun(self: beat.AudioBackend): number?, number?)?
---@field update fun(self: beat.AudioBackend, now: number?)
---@field shutdown (fun(self: beat.AudioBackend): boolean?)?
---@field release (fun(self: beat.AudioBackend))?

-- How long a paused track may take to be heard again before that is shown as loading.
local RESUME_GRACE = 0.25

---@class beat.AudioClient
---@field private commands threading.Channel
---@field private events threading.Channel
---@field private handle threading.Handle?
---@field private commandId number # Commands sent, so a snapshot can say what it already includes
---@field private stateId number # The last command that changed what the device does
---@field private appliedId number # The last command the audio thread says it applied
---@field private pendingTracks beat.AudioTrack[] # Tracks collected for the next load
---@field private pendingStartAt number
---@field private collecting boolean # Whether tracks are waiting for a load
---@field private closed boolean
---@field at number # The playhead the last snapshot reported
---@field trackDuration number
---@field playing boolean
---@field endedId number? # The command whose last track played out with nothing after it
---@field sampledAt number? # `now` when the last snapshot reporting play was applied
---@field heard number
---@field sampleRate number?
---@field written number?
---@field floor number?
---@field now number
---@field audioIndex number?
---@field loading boolean # Whether a requested track has yet to be heard
---@field loadingId number # The command that requested it
---@field resumedAt number? # When a track that was heard before was asked to go on; infinite until the next step
---@field seeking boolean # Whether a seek's snapshot has yet to arrive
---@field seekId number # The command that asked for the seek
---@field seekAt number? # The place a seek asked for, shown while the device refills there
---@field heardAny boolean # Whether any of the current track has ever been heard
---@field buffering boolean # Whether the thread holds the device paused waiting for data
---@field buffered number # Seconds of decoded audio the thread has ahead of the device
---@field released boolean # Whether the thread was only told to stop, never joined
---@field unjoined boolean # Whether a shutdown left the thread (and its channels) running
---@field dead boolean # Whether the audio thread ended without being asked
---@field pcm ffi.cdata*? # The spectrum's ring, where the audio thread cannot write it itself
---@field error string?
---@field onTrackEnd fun(completed: boolean?)?
---@field onError fun(message: string)?
---@field onStarted fun(index: number)?
---@field onArranged fun(serial: number)?
local AudioClient = {}
AudioClient.__index = AudioClient

-- Threads a shutdown could not wait for because their decoder was still in a read, and the
-- channels they read and write. A channel may only lose this side's reference once the thread has
-- attached to it -- a spawned function starts after this one returns -- or it could be freed just
-- as the thread reaches for it. The records are joined on a later start or shutdown once the
-- thread has finished; if the process ends first, the OS reclaims both.
---@class beat.ClosingClient
---@field handle threading.Handle
---@field commands threading.Channel
---@field events threading.Channel

---@class beat.AbandonedThreads
---@field records beat.ClosingClient[]
---@type beat.AbandonedThreads
local abandoned = { records = {} }

-- Only once the audio thread has joined: then no state on the other side can still be reaching for
-- the channels, and closing this side's reference is what frees them.
local function reap()
	local records = abandoned.records
	for at = #records, 1, -1 do
		local record = records[at]
		if record.handle:done() then
			pcall(record.handle.join, record.handle)
			record.commands:close()
			record.events:close()
			table.remove(records, at)
		end
	end
end

--- A client on channels already made, with the thread that answers them. `new` makes both; this
--- is what a test uses to stand a slow or scripted audio thread in place of the real one.
---@param commands threading.Channel
---@param events threading.Channel
---@param handle threading.Handle?
---@return beat.AudioClient
function AudioClient.attach(commands, events, handle)
	return setmetatable({
		commands = commands,
		events = events,
		handle = handle,
		commandId = 0,
		stateId = 0,
		appliedId = 0,
		pendingTracks = {},
		pendingStartAt = 0,
		collecting = true,
		closed = false,
		at = 0,
		trackDuration = 0,
		playing = false,
		endedId = nil,
		sampledAt = 0,
		heard = 0,
		sampleRate = nil,
		written = nil,
		floor = nil,
		now = 0,
		audioIndex = nil,
		loading = false,
		loadingId = 0,
		resumedAt = nil,
		seeking = false,
		seekId = 0,
		seekAt = nil,
		heardAny = false,
		buffering = false,
		buffered = 0,
		released = false,
		unjoined = false,
		dead = false,
		error = nil,
		onTrackEnd = nil,
		onError = nil,
		onStarted = nil
	}, AudioClient)
end

--- Starts the audio thread and makes the channels it reads and writes.
---@param pcmAddress string? # The shared spectrum ring's address; nil when the spectrum is local
---@return beat.AudioClient
function AudioClient.new(pcmAddress)
	reap()

	local commands = threading.channel()
	local events = threading.channel()

	-- In a browser it is apart: the page may be busy for longer than any buffer lasts.
	local ok, handle, isApart = pcall(threading.isolate, function()
		require("beat.app.services.playback.audio_thread").run(commands, events, pcmAddress)
	end)
	if not ok then
		commands:close()
		events:close()
		error(handle, 2)
	end

	local client = AudioClient.attach(commands, events, handle --[[@as threading.Handle]])
	if isApart and pcmAddress ~= nil then client.pcm = PcmRing.fromAddress(pcmAddress).pointer end
	return client
end

--- Copies samples an audio thread with memory of its own has sent into the spectrum's ring.
---@param from number
---@param data string
function AudioClient:takePcm(from, data)
	local ring = self.pcm
	if ring == nil then return end
	local size = PcmRing.CAPACITY
	local count = #data / 4
	local samples = ffi.cast("const float*", data)
	local at = from % size
	local first = math.min(count, size - at)
	ffi.copy(ring + at, samples, first * 4)
	if first < count then ffi.copy(ring, samples + first, (count - first) * 4) end
end

--- Marks the command just sent as one whose track is not heard yet. Snapshots carry the id of the
--- last command they applied, so one with the id and a moving heard frame is what says the device
--- has started on it.
function AudioClient:beginLoading()
	self.loading = true
	self.resumedAt = nil
	self.loadingId = self.commandId
end

--- Whether the track the user asked for has yet to produce heard audio, or the thread is holding
--- the device paused while it buffers enough of it. A seek is neither: the track is already known
--- and the bar keeps its place and its length while the ring refills at the new one.
--- A paused track that goes on is heard again within a few steps, which is no wait to show: it is
--- loading only once that has taken longer. `isAudible` does not wait to say what is heard.
---@return boolean
function AudioClient:isLoading()
	if self.resumedAt ~= nil and self.now - self.resumedAt < RESUME_GRACE then return false end
	if self.loading then return true end
	return self.buffering and self.seekAt == nil
end

--- Whether any of the current track has actually been heard. Until it has, the bar has no place to
--- show: a snapshot's position is where the device will start, not somewhere it has been. A seek
--- starts the track's heard frame count again at the target, but the track has still been heard:
--- the flag is latched until a load replaces the track.
---@return boolean
function AudioClient:hasHeard()
	return self.heardAny or self.heard > 0
end

--- Whether frames are being heard now: playing, with a snapshot of this track's audio behind it.
--- A load the thread is still buffering is not audible, however much the user wants it to be.
---@return boolean
function AudioClient:isAudible()
	return self.playing and not self.loading and not self.buffering
end

---@param command beat.AudioMessage
---@param changesState boolean
---@return boolean sent
function AudioClient:send(command, changesState)
	self.commandId += 1
	command.id = self.commandId
	if changesState then self.stateId = self.commandId end
	return self.commands:push(command)
end

--- The next track's place, used by the load that starts it: a restored session asks for a seek
--- before anything is loaded, and the audio thread can open the source at that frame instead of
--- decoding from the top and throwing it away.
---@param seconds number
function AudioClient:setStartAt(seconds)
	self.pendingStartAt = math.max(0, seconds or 0)
end

--- What one queued track hands the audio thread: where it is and how to size its stream without
--- opening it first. A test or a caller with only paths gets the fields filled in later by the
--- reader, which is slower but still correct.
---@param path string
---@param sampleRate number?
---@param channels number?
---@param duration number?
---@param track beat.Track? # For where on its album it is
---@return beat.AudioTrack
local function trackOf(path, sampleRate, channels, duration, track)
	local frameCount = nil
	if sampleRate ~= nil and sampleRate > 0 and duration ~= nil and duration > 0 then
		frameCount = math.floor(duration * sampleRate)
	end
	return { path = path, sampleRate = sampleRate, channels = channels, frameCount = frameCount, album = track?.albumId, number = track?.number, disc = track?.disc }
end

--- Replaces what the audio thread is playing, starting paused or playing. The tracks after the
--- first are what treble stages behind it.
---@param tracks (string|beat.AudioTrack)[]
---@param startAt number?
---@param autoplay boolean?
---@param repeatOne boolean?
function AudioClient:load(tracks, startAt, autoplay, repeatOne)
	---@type beat.AudioTrack[]
	local queued = {}
	for at = 1, #tracks do
		local item = tracks[at]
		if type(item) == "string" then
			queued[at] = trackOf(item)
		else
			queued[at] = item
		end
	end

	local handle = self.handle
	if handle ~= nil then
		for at = 1, #queued do handle:giveFile(queued[at].path) end
	end

	self.pendingTracks = {}
	self.collecting = false
	self.audioIndex = 1
	self.endedId = nil
	self.at = startAt or 0
	-- A load has nothing of this track heard yet: any place or length from before it belongs to the
	-- track being replaced, and the clocks stay placeholders until snapshots bring the new ones.
	self.trackDuration = 0
	self.heard = 0
	self.heardAny = false
	self.written = nil
	self.floor = nil
	self.seeking = false
	self.seekAt = nil
	self.buffering = false
	self.buffered = 0
	self.sampledAt = nil
	self:send({
		kind = "load",
		tracks = queued,
		index = 1,
		startAt = startAt or 0,
		autoplay = autoplay ~= false,
		repeatOne = repeatOne == true
	}, true)
	if autoplay ~= false then
		self.playing = true
		self:beginLoading()
	else
		self.playing = false
		self.loading = false
	end
end

--- Called by the queue when a track is appended while this player already has one: treble stages
--- it behind what it is decoding, so no reload is needed and nothing audible is cut.
---@param path string
---@param sampleRate number?
---@param channels number?
---@param duration number?
---@param of beat.Track?
function AudioClient:enqueue(path, sampleRate, channels, duration, of)
	local track = trackOf(path, sampleRate, channels, duration, of)
	if self.collecting then
		self.pendingTracks[#self.pendingTracks + 1] = track
		return
	end
	if self.handle ~= nil then self.handle:giveFile(path) end
	self:send({ kind = "enqueue", track = track }, false)
end

--- Starts what was staged, or resumes a paused track.
function AudioClient:play()
	if self.collecting and #self.pendingTracks > 0 then
		local tracks = self.pendingTracks
		local startAt = self.pendingStartAt
		self.pendingStartAt = 0
		self:load(tracks, startAt, true, false)
		return
	end
	self.playing = true
	self:send({ kind = "play" }, true)
	self:beginLoading()
	-- The clock stands still while the app sleeps through a pause: the next step is when this begins.
	if self:hasHeard() then self.resumedAt = math.huge end
end

--- Pauses at once, including a track the thread is still opening or buffering: the user hears
--- nothing of it, so the place the bar keeps is the one the last snapshot reported, never one
--- interpolated towards a moment nothing was audible.
function AudioClient:pause()
	local waiting = self.loading or self.buffering
	if not waiting and not self.playing then return end
	-- A playing track freezes at the place on screen, including a seek's target while the device
	-- refills there; a track still being opened keeps the place its snapshot will report.
	if not self.loading then self.at = self:position() end
	self.loading = false
	self.buffering = false
	self.buffered = 0
	self.seeking = false
	self.seekAt = nil
	self.playing = false
	self.sampledAt = nil
	self:send({ kind = "pause" }, true)
end

function AudioClient:stop()
	self.loading = false
	self.buffering = false
	self.buffered = 0
	self.seeking = false
	self.seekAt = nil
	self.heard = 0
	self.heardAny = false
	self.playing = false
	self.at = 0
	self.trackDuration = 0
	self.sampledAt = nil
	self:send({ kind = "stop" }, true)
end

---@param seconds number
function AudioClient:seek(seconds)
	-- A seek is not a load: the track and its length stay, the clocks stay real, and the bar shows
	-- this place at once. The thread may pause to refill the ring there; that wait is not a new
	-- track, so it does not make the UI look like one. `position` keeps answering the target while
	-- the seek's snapshot is outstanding, and while the device refills there afterwards, so a
	-- repeated seek steps on from the last one rather than from a stale heard frame.
	local target = math.max(0, seconds or 0)
	local duration = self.trackDuration
	if duration > 0 and target > duration then target = duration end
	self.at = target
	self.seekAt = target
	self.seeking = true
	self.sampledAt = nil
	self:send({ kind = "seek", seconds = target }, true)
	self.seekId = self.commandId
end

--- Closes the audio thread's treble player and drops its queue, keeping the thread for the next
--- reload. This is what a track boundary and a skip do, so it must not cost a Lua state.
function AudioClient:close()
	self.loading = false
	self.collecting = true
	self.pendingTracks = {}
	-- A start place set for this load is kept: the player sets it just before a reload, and the
	-- load that follows is the one that consumes it.
	self.playing = false
	self.at = 0
	self.trackDuration = 0
	self.heard = 0
	self.heardAny = false
	self.written = nil
	self.floor = nil
	self.seeking = false
	self.seekAt = nil
	self.buffering = false
	self.buffered = 0
	self.sampledAt = nil
	self:send({ kind = "close" }, true)
end

---@param value number
function AudioClient:setVolume(value)
	self:send({ kind = "volume", value = value }, false)
end

---@param bands treble.Equalizer.Bands?
function AudioClient:setEqualizer(bands)
	self:send({ kind = "equalizer", bands = bands }, false)
end

---@param how beat.Blend
function AudioClient:setBlend(how) self:send({ kind = "blend", blend = { seconds = how.seconds, keepsAlbums = how.keepsAlbums, skipsSilence = how.skipsSilence } }, false) end

--- Has others come after the song that plays. The audio thread says so when it has taken them: it doesn't where the next
--- one is on its way already.
---@param tracks beat.Track[]
---@return number serial
function AudioClient:setUpcoming(tracks)
	local list = {} ---@type beat.AudioTrack[]
	for at, track in ipairs(tracks) do
		if self.handle ~= nil then self.handle:giveFile(track.path) end
		list[at] = trackOf(track.path, track.sampleRate, track.channels, track.duration, track)
	end
	self:send({ kind = "upcoming", tracks = list, index = self.audioIndex, serial = self.commandId + 1 }, false)
	return self.commandId
end

---@param device string?
function AudioClient:setDevice(device)
	self:send({ kind = "device", device = device }, false)
end

---@param background boolean
---@param wake number? # Milliseconds between audio-thread wakes while hidden; nil keeps its own default
function AudioClient:setBackground(background, wake)
	self:send({ kind = "background", enabled = background, wake = wake }, false)
end

---@param snapshot beat.AudioMessage
function AudioClient:apply(snapshot)
	local commandId = snapshot.commandId
	-- The device played the last track out and has nothing after it: no snapshot queued at or
	-- before that end can say it is playing. One from a command the app sent since is newer and
	-- is the truth again.
	local afterEnd = self.endedId == nil or (commandId or 0) > self.endedId
	self.appliedId = commandId or self.appliedId
	self.audioIndex = snapshot.index or self.audioIndex
	local rate = snapshot.sampleRate
	if type(rate) == "number" then self.sampleRate = rate end

	-- A snapshot is the state after the commands it says it applied. Anything newer than that from
	-- this side -- a play, a pause, a seek -- is what the user is looking at, even though the device
	-- has not caught up yet; the next snapshot carries its command id and becomes the truth.
	-- The length is gated with the place: a snapshot from before a load still describes the track
	-- being replaced, and its end time must not sit beside the new track's place.
	if self.appliedId >= self.stateId then
		if afterEnd then
			-- A seek's own re-buffer is not a pause: the user still asked for sound, so the play
			-- control keeps saying so while the ring fills at the new place.
			if self.seekAt == nil then self.playing = snapshot.playing == true end
			self.buffering = snapshot.buffering == true
		end
		self.at = snapshot.position or 0
		-- A seek keeps the length it had: a snapshot taken while the thread refills has no new
		-- one to give, and the right-hand clock must not blank for it.
		if (snapshot.duration or 0) > 0 or self.seekAt == nil then
			self.trackDuration = snapshot.duration or 0
		end
		self.heard = snapshot.heard or 0
		if self.heard > 0 then self.heardAny = true end
		self.written = snapshot.written
		self.floor = snapshot.floor
		self.buffered = type(snapshot.buffered) == "number" and snapshot.buffered or 0
		-- Only a snapshot of audio actually playing is a clock to move on from: one taken while
		-- the thread buffers holds a place the device has not reached.
		self.sampledAt = (self.playing and not self.buffering and self.now > 0) and self.now or nil
	end

	-- A snapshot at or after the seek says the thread has the new place. Until the device reads
	-- it again the bar keeps showing the target: the buffering snapshots in between describe a
	-- place the device has not reached, and a stale one from before the seek says less still.
	if self.seekId > 0 and (commandId or 0) >= self.seekId then
		self.seeking = false
		if snapshot.buffering ~= true then self.seekAt = nil end
	end

	-- The command that asked for the track has been applied and the device has played some of it:
	-- the wait is over. The heard frame is treble's own count from the track's timeline, so a
	-- snapshot from before a load or seek has nought there and cannot end the wait early. A thread
	-- still buffering has not started the device, so its place is not a heard frame yet.
	if
		self.loading
		and self.appliedId >= self.loadingId
		and self.playing
		and not self.buffering
		and (snapshot.heard or 0) > 0
	then
		self.loading = false
	end
end

--- One step on the app's thread: takes everything the audio thread reported, without touching a
--- file or the device. Called from the player's own `update`, before it looks at track transitions.
---@param now number?
function AudioClient:update(now)
	if now ~= nil then self.now = now end
	if self.resumedAt == math.huge then self.resumedAt = self.now end

	for _ = 1, 256 do
		local event = self.events:pop() --[[@as beat.AudioMessage?]]
		if event == nil then break end
		local kind = event.kind
		if kind == "snapshot" then
			self:apply(event)
		elseif kind == "pcm" then
			self:takePcm(event.from or 0, event.data or "")
		elseif kind == "ended" then
			self.loading = false
			self.buffering = false
			self.buffered = 0
			self.seeking = false
			self.seekAt = nil
			self.sampledAt = nil
			-- The audio thread says nothing follows: the device has stopped, whatever a snapshot
			-- from before this moment still says. The pause button must not outlive the track.
			if event.last == true then
				self.endedId = self.appliedId
				self.playing = false
			end
			if self.onTrackEnd ~= nil then self.onTrackEnd(event.completed == true) end
		elseif kind == "arranged" then
			if self.onArranged ~= nil then self.onArranged(event.serial or 0) end
		elseif kind == "started" then
			local index = event.index
			if type(index) == "number" then
				self.endedId = nil
				self.audioIndex = index
				if self.onStarted ~= nil then self.onStarted(index) end
			end
		elseif kind == "error" then
			self.loading = false
			self.buffering = false
			self.buffered = 0
			self.seeking = false
			self.seekAt = nil
			local message = event.message or "the audio thread reported an error"
			self.error = message
			if self.onError ~= nil then self.onError(message) end
		end
	end

	-- A thread that ended by itself will never answer again. Freezing the playhead and saying so
	-- is better than interpolating a position nothing is playing.
	local handle = self.handle
	if handle ~= nil and handle:done() then
		self.handle = nil
		local ok, err = pcall(handle.join, handle)
		self.closed = true
		self.commands:close()
		self.events:close()
		self.dead = true
		self.loading = false
		self.buffering = false
		self.buffered = 0
		self.seeking = false
		self.seekAt = nil
		self.at = self:position()
		self.playing = false
		self.sampledAt = nil
		self.error = ok and "the audio thread stopped" or tostring(err)
		if self.onError ~= nil then self.onError(self.error) end
	end
end

--- Seconds into the current track, moved on since the last snapshot while it is playing. A seek
--- answers the place it asked for until the thread has the new place and the device reads it
--- again, including while it re-buffers there: the bar must not fall back to a stale place. A
--- track still loading keeps the place its snapshot reported, and its bar shows placeholders.
---@return number
function AudioClient:position()
	local position = self.at
	if self.seekAt ~= nil and (self.seeking or self.buffering) then
		position = self.seekAt
	elseif self.playing and not self.loading and not self.buffering and self.sampledAt ~= nil then
		local elapsed = self.now - self.sampledAt
		if elapsed > 0 then position += elapsed end
	end
	local duration = self.trackDuration
	if duration > 0 and position > duration then position = duration end
	if position < 0 then position = 0 end
	return position
end

---@return number
function AudioClient:duration()
	return self.trackDuration
end

---@return boolean
function AudioClient:isPlaying()
	return self.playing
end

--- The device frame being heard, moved on like the position: what the spectrum's window ends at.
--- A track still loading or buffering keeps the frame its snapshot reported, so the meter never
--- reads a window of audio that is not on the device yet.
---@return number
function AudioClient:heardFrame()
	local heard = self.heard
	if self.playing and not self.loading and not self.buffering and self.sampleRate ~= nil and self.sampledAt ~= nil then
		local elapsed = self.now - self.sampledAt
		if elapsed > 0 then
			heard += elapsed * self.sampleRate
			if self.written ~= nil and heard > self.written then heard = self.written end
		end
	end
	if heard < 0 then heard = 0 end
	return math.floor(heard)
end

--- treble's name for the frame being heard, which the player above asks for.
---@return number
function AudioClient:playedFrames()
	return self:heardFrame()
end

--- The ring's frame counts, for the spectrum to read what the audio thread wrote.
---@return number? written
---@return number? floor
function AudioClient:pcmState()
	return self.written, self.floor
end

--- Asks the audio thread to stop and gives the channels back. Joining waits only so long: a
--- decoder still blocked on a network mount must not hold the window open. Answers whether the
--- thread was joined; when it was not, the channels are kept alive for it and the caller must not
--- give back the PCM ring the thread may still be writing.
---@return boolean joined
function AudioClient:shutdown()
	if self.closed then return not (self.released or self.unjoined) end
	self.closed = true

	local commands, events = self.commands, self.events
	commands:push({ kind = "quit" })
	local handle = self.handle
	self.handle = nil
	if handle == nil then
		commands:close()
		events:close()
		return true
	end

	for _ = 1, 10 do
		if handle:done() then break end
		threading.sleep(5)
	end
	if handle:done() then
		pcall(handle.join, handle)
		commands:close()
		events:close()
		return true
	end

	abandoned.records[#abandoned.records + 1] = { handle = handle, commands = commands, events = events }
	self.unjoined = true
	return false
end

--- Asks every thread to stop without waiting and without giving anything back. What the app calls
--- as its window closes: the OS reclaims the threads and memory, and no Lua finalizer runs on an
--- object a thread may still be using.
function AudioClient:release()
	if self.closed then return end
	self.closed = true
	self.released = true
	self.unjoined = true
	local commands = self.commands
	if commands ~= nil then commands:push({ kind = "quit" }) end
end

return AudioClient
