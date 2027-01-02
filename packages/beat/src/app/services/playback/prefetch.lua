-- A track read and decoded on a thread of its own, so the audio thread never waits on a disk.
--
-- treble's sources read synchronously: a slow network mount turns `source:read` into a sleep, and
-- the thread calling it cannot feed the device meanwhile. A prefetch source keeps a ring of decoded
-- PCM about two and a half seconds long, filled by a reader thread; treble's `read` only copies
-- from that ring, which is memory work. A read that takes half a second then costs nothing audible:
-- the ring already holds more than that. The device buffer stays as small as it was, so pause,
-- seek and track changes still flush and answer at once.
--
-- The reader owns the ring it allocated, so it is the reader that frees it when it stops; the app
-- side only ever maps the address. Counters cross as channel messages, which is also what makes
-- the writes visible: the reader pushes after writing, the audio side pops before reading.
require("beat.interp") -- a reader thread's state honours BEAT_INTERP too
local ffi = require("ffi")
local threading = require("threading")
local treble = require("treble")
local memory = require("beat.memory")
local platform = require("beat.platform")
local blend = require("beat.app.services.playback.blend")

-- The decoded audio kept ahead of the device. More than a network mount's read should ever take;
-- the reader stops filling here and waits for the audio side to drain.
local READ_AHEAD_SECONDS = 2.5

-- How long a reader that failed sleeps before it lets go of its channels: long enough for the app
-- to attach and read the error. A reader with nothing left to do does not poll at all -- it blocks
-- on its command channel until the app seeks or closes it, which costs no wakeups.
local WAIT_MS = 50
-- How long a read that finds its ring empty waits for the reader before answering nought. One
-- loop's worth: longer would be a device that cannot be fed, shorter would answer treble's end of
-- track before the reader has had a chance to deliver.
local READ_WAIT_MS = 20

local Prefetch = {}

--- A pointer as the eight raw bytes another thread reads back as a pointer: Android tags heap
--- pointers on arm64, so an address is above 2^53 and a double would round it somewhere else.
---@param pointer ffi.cdata*
local function encode(pointer)
	return ffi.string(ffi.new("void*[1]", pointer), ffi.sizeof("void*"))
end

---@param address string
---@return ffi.cdata* pointer
local function decode(address)
	return ffi.cast("void* const*", address)[0]
end

-- Readers a track change asked to stop before they were done; a reader can be inside a 500 ms read,
-- and joining it would hold the audio thread. They are joined on a later pass once they finish.
---@class beat.PrefetchClosing
---@field handle threading.Handle
---@field commands threading.Channel?
---@field events threading.Channel?

---@class beat.PrefetchStopped
---@field records beat.PrefetchClosing[]
---@type beat.PrefetchStopped
local stopped = { records = {} }

--- A command the audio side sends a reader: what to read, seek to, or stop.
---@class beat.PrefetchCommand
---@field kind string
---@field read number?
---@field generation number?
---@field frame number?

---@param value unknown
---@return value is beat.PrefetchCommand
local function isPrefetchCommand(value)
	if type(value) ~= "table" or type(value.kind) ~= "string" then return false end
	if value.read ~= nil and type(value.read) ~= "number" then return false end
	if value.generation ~= nil and type(value.generation) ~= "number" then return false end
	return value.frame == nil or type(value.frame) == "number"
end

--- A message a reader sends the audio side: its ring, progress, or the end of the file.
---@class beat.PrefetchEvent
---@field kind string
---@field address string?
---@field capacity number?
---@field channels number?
---@field sampleRate number?
---@field frameCount number?
---@field generation number?
---@field written number?
---@field message string?
---@field soundStart number?
---@field soundEnd number?

---@param value unknown
---@return value is beat.PrefetchEvent
local function isPrefetchEvent(value)
	if type(value) ~= "table" or type(value.kind) ~= "string" then return false end
	if value.address ~= nil and type(value.address) ~= "string" then return false end
	if value.message ~= nil and type(value.message) ~= "string" then return false end
	for _, key in ipairs({ "capacity", "channels", "sampleRate", "frameCount", "generation", "written", "soundStart", "soundEnd" }) do
		local field = value[key]
		if field ~= nil and type(field) ~= "number" then return false end
	end
	return true
end

--- The oldest message on a channel, as a value whose fields the predicates above check.
---@param channel threading.Channel
---@return unknown
local function popMessage(channel)
	return channel:pop()
end

--- Joins the readers that have finished since the last look. Cheap when there are none.
function Prefetch.reap()
	local records = stopped.records
	for at = #records, 1, -1 do
		local record = records[at]
		if record.handle:done() then
			pcall(record.handle.join, record.handle)
			-- The reader has attached and gone; only now can the channels lose this side's refs.
			local commands = record.commands
			if commands ~= nil then commands:close() end
			local events = record.events
			if events ~= nil then events:close() end
			table.remove(records, at)
		end
	end
end

---@param ring ffi.cdata*
---@param length number
---@param channels number
---@param at number
---@param source ffi.cdata*
---@param frames number
local function copyToRing(ring, length, channels, at, source, frames)
	local first = math.min(frames, length - at)
	ffi.copy(ring + at * channels, source, first * channels * 2)
	if first < frames then
		ffi.copy(ring, source + first * channels, (frames - first) * channels * 2)
	end
end

--- Waits for the readers in `stopped` to finish, joining them. A teardown that can afford to wait
--- a moment uses this so a test process does not leave Lua states behind; playback never does.
---@param milliseconds number
---@return boolean allFinished
function Prefetch.waitStopped(milliseconds)
	local tries = math.max(1, math.floor(milliseconds / 5))
	for _ = 1, tries do
		Prefetch.reap()
		if #stopped.records == 0 then return true end
		threading.sleep(5)
	end
	return #stopped.records == 0
end

-- After this many reads that came too early a file is opened the way that waits: see `scan/inspect.lua`.
local EARLY_READS = 8

--- Opens a file. In a browser a read would hold up everything on this thread, and so the sound that is
--- being played, until the disk has answered: there it fails instead, and the file is opened again once
--- its data has arrived.
---@param path string
---@return treble.Source? source
---@return string? err
function Prefetch.open(path)
	if platform.web then
		local browser = require("beat.app.services.system.browser")
		for _ = 1, EARLY_READS do
			browser.later(path, true)
			local source, err = treble.Audio.fromPath(path)
			if not browser.later(path, false) then return source, err end
			if source ~= nil then source:close() end
			while browser.loading(path) do threading.sleep(8) end
		end
	end
	return treble.Audio.fromPath(path)
end

-- What is no louder than this is silence: some 55 dB under the loudest there is.
local AUDIBLE = 58
-- How much of it is left before the first sound and after the last, and how far either is looked for.
local LEAD_SECONDS, TRAIL_SECONDS, NEAR_SECONDS, FARTHEST_SECONDS = 0.05, 0.25, 8, 60
-- Less than this is not worth skipping.
local LEAST_SECONDS = 0.2

--- The first or the last frame that can be heard, of those that were read.
---@param samples ffi.ptr<ffi.int16_t>
---@param frames number
---@param channels number
---@param isLast boolean
---@return number? frame
local function audible(samples, frames, channels, isLast)
	local from, to, step = 0, frames * channels - 1, 1
	if isLast then from, to, step = to, from, -1 end
	for at = from, to, step do
		local value = samples[at]
		if value > AUDIBLE or value < -AUDIBLE then return math.floor(at / channels) end
	end
	return nil
end

--- Where the sound of a file begins. The source is left anywhere.
---@param source treble.Source
---@param scratch ffi.cdata*
---@param room number # In frames
---@return number frame
function Prefetch.soundStart(source, scratch, room)
	local rate, at = source.sampleRate, 0
	while at < rate * FARTHEST_SECONDS do
		local frames = source:read(scratch, math.min(room, 4096))
		if frames == nil or frames == 0 then return 0 end
		local first = audible(scratch, frames, source.channels, false)
		if first ~= nil then
			local start = math.floor(at + first - rate * LEAD_SECONDS)
			return start >= rate * LEAST_SECONDS and start or 0
		end
		at += frames
	end
	return 0
end

--- Where it ends, looked for with a source of its own, as the one that is played is somewhere else.
---@param path string
---@param isWanted fun(): boolean # Whether there is time to go on
---@return number? frame # Nothing where it can't be said
---@return boolean done
function Prefetch.soundEnd(path, isWanted)
	local source = Prefetch.open(path)
	if source == nil then return nil, true end
	local rate, channels, total = source.sampleRate, source.channels, source.frameCount
	local size = math.floor(rate / 2)
	local scratch = ffi.new("int16_t[?]", size * channels)
	-- To go to a place in an MP3 takes as long as all before it does, so that is done once and what follows is read: most
	-- have no more silence than that.
	for _, seconds in ipairs({ NEAR_SECONDS, FARTHEST_SECONDS }) do
		local at, last = math.max(0, total - rate * seconds), nil ---@type number, number?
		if not source:seek(at) then break end
		while at < total do
			if not isWanted() then
				source:close()
				return nil, false
			end
			local frames = source:read(scratch, size)
			if frames == nil or frames == 0 then break end
			local own = audible(scratch, frames, channels, true)
			if own ~= nil then last = at + own end
			at += frames
		end
		if last ~= nil then
			source:close()
			local finish = math.floor(last + rate * TRAIL_SECONDS)
			return total - finish >= rate * LEAST_SECONDS and finish or nil, true
		end
	end
	source:close()
	return nil, true
end

--- What runs in the reader's own Lua state. It opens the path, decodes into the ring it allocated,
--- and follows seek/quit commands until it is asked to stop.
---@param path string
---@param commands threading.Channel
---@param events threading.Channel
---@param startFrame number
---@param skipsSilence boolean? # Whether what is silent before and after the song is left out
function Prefetch.run(path, commands, events, startFrame, skipsSilence)
	local source, err = Prefetch.open(path)
	if source == nil then
		events:push({ kind = "error", message = err or "the audio file could not be opened" })
		commands:wait(WAIT_MS)
		commands:close()
		events:close()
		return
	end

	local channels = source.channels
	local rate = source.sampleRate
	local frameCount = source.frameCount
	local capacity = math.max(1024, math.floor(rate * READ_AHEAD_SECONDS))
	local ring = ffi.cast("int16_t*", memory.alloc(capacity * channels * ffi.sizeof("int16_t")))
	if ring == nil then
		source:close()
		events:push({ kind = "error", message = "not enough memory to read ahead" })
		commands:wait(WAIT_MS)
		commands:close()
		events:close()
		return
	end

	-- A second per read, even at a high rate: one slow read then buys a second of audio, which is
	-- what lets a mount that takes half a second per read still keep ahead of the device. The ring
	-- bounds the chunk when there is less room than that.
	local chunkFrames = math.max(8192, rate)
	local scratch = ffi.new("int16_t[?]", chunkFrames * channels)
	local generation = 0
	local writeFrame = startFrame
	local soundStart ---@type number?
	if skipsSilence and startFrame == 0 then
		soundStart = Prefetch.soundStart(source, scratch, chunkFrames)
		writeFrame = soundStart
		source:seek(soundStart)
	end
	if startFrame > 0 and not source:seek(startFrame) then
		events:push({ kind = "error", message = "the audio file could not be seeked" })
	end

	events:push({
		kind = "ready",
		address = encode(ring),
		capacity = capacity,
		sampleRate = rate,
		channels = channels,
		frameCount = frameCount,
		generation = generation,
		soundStart = soundStart
	})

	local consumed = writeFrame
	-- Where the sound ends is looked for once there is nothing more urgent.
	local knowsEnd = frameCount <= 0
	local function hasTime() return commands:count() == 0 end
	local function findEnd()
		if knowsEnd or not skipsSilence then return end
		local finish, isDone = Prefetch.soundEnd(path, hasTime)
		knowsEnd = isDone
		if finish ~= nil then events:push({ kind = "sound", soundEnd = finish }) end
	end
	local stoppedReading = false
	local quit = false

	while not quit do
		while true do
			local command = popMessage(commands)
			if command == nil then break end
			if not isPrefetchCommand(command) then break end
			local kind = command.kind
			if kind == "quit" or kind == "release" then
				quit = true
				break
			elseif kind == "consumed" then
				consumed = command.read or consumed
			elseif kind == "skip" then
				skipsSilence = true
			elseif kind == "seek" then
				generation = command.generation or generation
				writeFrame = command.frame or 0
				consumed = writeFrame
				source:seek(writeFrame)
				events:push({ kind = "reset", generation = generation, written = writeFrame })
				stoppedReading = false
			end
		end
		if quit then break end

		if stoppedReading then
			-- The file ended, failed, or the app asked for nothing more: no data can be produced
			-- until a seek resets the generation or a quit ends the reader, and both push.
			findEnd()
			commands:wait(math.huge)
		else
			local lead = writeFrame - consumed
			local room = math.min(capacity - lead, chunkFrames)
			if frameCount > 0 then room = math.min(room, frameCount - writeFrame) end

			if room <= 0 then
				if frameCount > 0 and writeFrame >= frameCount then
					events:push({ kind = "ended", generation = generation })
					stoppedReading = true
				else
					-- The ring is full: wait for the audio side to take some, which pushes a
					-- `consumed` token, or for a seek or a close, which push too.
					findEnd()
					commands:wait(math.huge)
				end
			else
				local frames, readError = source:read(scratch, room)
				if frames == nil then
					events:push({ kind = "error", message = readError or "the audio file could not be read" })
					stoppedReading = true
				elseif frames == 0 then
					events:push({ kind = "ended", generation = generation })
					stoppedReading = true
				else
					copyToRing(ring, capacity, channels, writeFrame % capacity, scratch, frames)
					writeFrame += frames
					events:push({ kind = "buffered", generation = generation, written = writeFrame })
				end
			end
		end
	end

	-- The app is done with the ring before it sends release or quit; freeing it here means the
	-- memory belongs to the thread that filled it, and no Lua-side copy ever has to.
	source:close()
	memory.free(ring)
	commands:close()
	events:close()
end

---@class beat.PrefetchSource
---@field path string
---@field sampleRate number
---@field channels number
---@field frameCount number
---@field commands threading.Channel?
---@field events threading.Channel?
---@field handle threading.Handle?
---@field ring ffi.cdata*? # int16[capacity * ringChannels]
---@field capacity number
---@field ringChannels number
---@field readPos number
---@field buffered number
---@field consumedAt number # The read position the reader was last told about
---@field consumedLead number # How much the audio side may take before the reader is woken again
---@field generation number
---@field ended boolean
---@field error string?
---@field closed boolean
---@field prefetched boolean
---@field startFrame number
---@field skipsSilence boolean
---@field soundStart number? # The frame its sound begins at, where that is not its first
---@field soundEnd number? # And the one it ends at
---@field from number # Where it was last placed
---@field cutAt number? # Where it ends for the one after it to begin: see `blend.lua`
---@field isCut boolean? # That it has
---@field fadeOut number? # How many frames before that it gets quieter in
---@field join beat.BlendJoin? # What it begins with
---@field heldFrame number? # A held seek's frame, until treble adopts the track it is for
---@field tags treble.Tags? # Never set: a prefetched source is not a file treble parses
---@field read fun(self: beat.PrefetchSource|treble.Source, out: ffi.cdata*, frames: number): number? # Frames read, or nil and the message a failed source reports (treble's own read is typed number, which drops that)
---@field seek fun(self: beat.PrefetchSource|treble.Source, frame: number): boolean
---@field close fun(self: beat.PrefetchSource)
---@field available fun(self: beat.PrefetchSource|treble.Source): number # Frames decoded ahead, ready to read
---@field ready fun(self: beat.PrefetchSource|treble.Source): boolean
---@field finished fun(self: beat.PrefetchSource|treble.Source): boolean
---@field prefetch fun(self: beat.PrefetchSource|treble.Source): boolean
---@field readOn fun(self: beat.PrefetchSource, out: ffi.cdata*, frames: number): number?, string?
local Source = {}
Source.__index = Source

---@param track { path: string, sampleRate: number?, channels: number?, frameCount: number? }
---@param skipsSilence boolean?
---@return beat.PrefetchSource
function Prefetch.new(track, skipsSilence)
	return setmetatable({
		path = track.path,
		sampleRate = track.sampleRate or 0,
		channels = track.channels or 0,
		frameCount = track.frameCount or 0,
		commands = nil,
		events = nil,
		handle = nil,
		ring = nil,
		capacity = 0,
		ringChannels = 0,
		readPos = 0,
		buffered = 0,
		consumedAt = 0,
		consumedLead = 1024,
		generation = 0,
		ended = false,
		error = nil,
		closed = false,
		prefetched = false,
		startFrame = 0,
		from = 0,
		skipsSilence = skipsSilence == true,
		heldFrame = nil
	}, Source)
end

--- Starts the reader and the ring it fills, and answers at once: the audio thread must never wait
--- for a file, so even the format is left to the reader's `ready` event, which the gate in
--- `audio_thread.lua` waits for before it lets treble read the source.
---@return boolean started
function Source:prefetch()
	if self.prefetched or self.closed then return self.prefetched end

	local commands = threading.channel()
	local events = threading.channel()
	local path, startFrame, skipsSilence = self.path, self.startFrame, self.skipsSilence

	local ok, handle = pcall(threading.spawn, function()
		require("beat.app.services.playback.prefetch").run(path, commands, events, startFrame, skipsSilence)
	end)
	if not ok then
		commands:close()
		events:close()
		self.error = tostring(handle)
		return false
	end

	self.commands = commands
	self.events = events
	self.handle = handle
	self.prefetched = true

	return true
end

---@param handle threading.Handle
---@return boolean finished
function Source:joinIfDone(handle)
	if not handle:done() then return false end
	pcall(handle.join, handle)
	return true
end

---@return boolean dead
function Source:dead()
	local handle = self.handle
	if handle == nil then return false end
	if self:joinIfDone(handle) then
		self.handle = nil
		if self.error == nil and not self.ended then
			self.error = "the audio reader stopped"
		end
		return true
	end
	return false
end

--- Takes the reader's messages. Never waits: the audio thread calls this between steps, and a
--- thread parked here is a device that cannot be fed.
function Source:take()
	local events = self.events
	if events == nil then return end

	for _ = 1, 256 do
		local event = popMessage(events)
		if event == nil then break end
		if not isPrefetchEvent(event) then break end
		local kind = event.kind
		if kind == "ready" then
			local address = event.address
			if type(address) == "string" then self.ring = ffi.cast("int16_t*", decode(address)) end
			self.capacity = event.capacity or self.capacity
			self.ringChannels = event.channels or self.ringChannels
			-- Wake the reader when half the ring has drained rather than on every read: the audio
			-- side then has half a ring to fill from, and the reader sleeps between those wakes.
			self.consumedLead = math.max(1024, math.floor(self.capacity / 2))
			if self.sampleRate <= 0 then self.sampleRate = event.sampleRate or 0 end
			if self.channels <= 0 then self.channels = event.channels or 0 end
			if self.frameCount <= 0 then self.frameCount = event.frameCount or 0 end
			local start = event.soundStart
			if start ~= nil and start > 0 then
				self.soundStart = start
				-- It has read from there on, unless it was sent somewhere else since.
				if self.generation == 0 and self.readPos == 0 then self.readPos, self.buffered, self.consumedAt, self.from = start, start, start, start end
			end
		elseif kind == "sound" then
			self.soundEnd = event.soundEnd
		elseif kind == "buffered" then
			local written = event.written
			if event.generation == self.generation and written ~= nil and written > self.buffered then
				self.buffered = written
			end
		elseif kind == "reset" then
			if event.generation == self.generation then
				self.buffered = event.written or self.readPos
				self.ended = false
			end
		elseif kind == "ended" then
			if event.generation == self.generation then self.ended = true end
		elseif kind == "error" then
			self.error = event.message or "the audio reader failed"
		end
	end
end

--- Frames decoded and not yet read out of the ring. Zero until the reader has allocated it, so a
--- caller can treat "not ready" and "empty" alike: there is nothing to read either way.
---@return number frames
function Source:available()
	if self.closed then return 0 end
	self:take()
	if self.ring == nil then return 0 end
	local available = self.buffered - self.readPos
	return available > 0 and available or 0
end

--- Whether the reader has reported the format and the ring it fills.
---@return boolean ready
function Source:ready()
	if self.closed then return false end
	self:take()
	return self.ring ~= nil
end

--- Whether no more data can arrive for this source: the reader reached the end of the file, failed,
--- or is gone. A gate that waits for a buffer must let a finished source play its tail out.
---@return boolean finished
function Source:finished()
	if self.closed then return true end
	self:take()
	return self.ended or self.error ~= nil or self:dead()
end

--- Copies what the ring holds out, or answers nil when it holds nothing. Never waits.
---@param self beat.PrefetchSource
---@param out ffi.cdata*
---@param frames number
---@return number? count
local function copyOut(self, out, frames)
	local ring = self.ring
	if ring == nil then return nil end
	local available = self.buffered - self.readPos
	if available <= 0 then return nil end

	local channels = self.ringChannels
	local count = math.min(frames, available)
	local at = self.readPos % self.capacity
	local first = math.min(count, self.capacity - at)
	ffi.copy(out, ring + at * channels, first * channels * 2)
	if first < count then
		ffi.copy(out + first * channels, ring, (count - first) * channels * 2)
	end
	self.readPos += count
	local commands = self.commands
	if commands ~= nil and self.readPos - self.consumedAt >= self.consumedLead then
		-- One token per half ring is what wakes a reader waiting on a full ring; a token per read
		-- would wake it fifty times a second for nothing.
		self.consumedAt = self.readPos
		commands:push({ kind = "consumed", read = self.readPos })
	end
	return count
end

--- Copies decoded frames out, waiting at most one loop's worth for the reader. treble answers the
--- number of frames it got, and nil plus a message for a source that failed.
---
--- treble's fill treats a nought as the end of the track, so the audio thread's gate only calls a
--- read when `available()` covers whatever fill will ask for; a seek is applied before the gate
--- looks and resets the count, so the read that follows it still finds data. The one case the gate
--- cannot cover is a source whose ring holds less than the staging buffer after a rate change: a
--- read can then run the ring dry mid-fill, and this waits one loop's worth for the reader rather
--- than answering the nought treble would take for the end of the track.
---@param out ffi.cdata*
---@param frames number
---@return number? frames
---@return string? err
function Source:read(out, frames)
	local cut, at = self.cutAt, self.readPos
	if cut ~= nil then
		if at >= cut then
			self.isCut = true
			return 0
		end
		frames = math.min(frames, cut - at)
	end
	local count, err = self:readOn(out, frames)
	if count ~= nil and count > 0 and (self.join ~= nil or self.fadeOut ~= nil) then blend.shape(self, out, at, count) end
	return count, err
end

--- The same whatever comes after it: also what is left of one that has ended for that.
---@param out ffi.cdata*
---@param frames number
---@return number? frames
---@return string? err
function Source:readOn(out, frames)
	if self.closed then return 0 end

	self:take()
	if self.error ~= nil then return nil, self.error end

	local count = copyOut(self, out, frames)
	if count ~= nil then return count end

	if self.ended then return 0 end
	if self:dead() then return nil, self.error or "the audio reader stopped" end

	local events = self.events
	if events ~= nil and events:wait(READ_WAIT_MS) then
		self:take()
		if self.error ~= nil then return nil, self.error end
		count = copyOut(self, out, frames)
		if count ~= nil then return count end
		if self.ended then return 0 end
	end
	return 0
end

--- Moves the reader to a frame without decoding the part before it. treble has already dropped
--- what the device held, so this answers at once; the first read after it only finds data once the
--- reader has decoded from there, which the audio thread's gate waits for.
---@param frame number
---@return boolean
function Source:seek(frame)
	if self.closed then return false end
	local held = self.heldFrame
	if held ~= nil and held > 0 and frame == 0 then
		-- treble rewinds a non-owned source when it adopts it, before it applies the seek held
		-- for this track. The ring already starts at the held frame -- the gate waited for it --
		-- and rewinding would empty it, so the read after adoption would tell treble the track
		-- ended. A seek to nought the user asked for is not skipped: the audio thread records that
		-- seek's own frame here just before asking for it.
		return true
	end
	-- From the top is from where there is something to hear.
	if frame == 0 then frame = self.soundStart or 0 end
	if self.ring ~= nil and frame == self.readPos then
		-- Already at that frame, with the ring holding what follows it: nothing before it is lost.
		-- treble seeks a source to the top when it adopts it, and a prefetched ring that has not
		-- been read from is exactly that; resetting it would throw away the audio the gate waited
		-- for and make the first read find an empty ring.
		return true
	end
	blend.leave(self)
	self.cutAt, self.isCut, self.fadeOut, self.from = nil, nil, nil, frame
	local commands = self.commands
	if commands == nil then
		-- The reader has not started yet: this only says where it should begin, so there is no
		-- generation to retire and no message to send.
		self.readPos = frame
		self.buffered = frame
		self.consumedAt = frame
		self.startFrame = frame
		self.ended = false
		return true
	end
	self.generation += 1
	self.readPos = frame
	self.buffered = frame
	self.consumedAt = frame
	self.ended = false
	commands:push({ kind = "seek", frame = frame, generation = self.generation })
	return true
end

--- Has it look for where its sound ends, though it began without.
function Source:skipSilence()
	self.skipsSilence = true
	if self.commands ~= nil then self.commands:push({ kind = "skip" }) end
end

--- Stops the reader and gives the channels back. Never waits: a reader inside a network read would
--- hold the audio thread, so it is joined later by `Prefetch.reap`.
function Source:close()
	if self.closed then return end
	self.closed = true
	blend.leave(self)

	local commands, events, handle = self.commands, self.events, self.handle
	self.commands = nil
	self.events = nil
	self.handle = nil
	self.ring = nil

	if handle ~= nil then
		-- The reader may not have attached to the channels yet: a spawned function starts after
		-- anything this thread does next. Both ends' references are kept until the reader is done,
		-- or the channel could be freed while it is still reaching for it.
		if commands ~= nil then commands:push({ kind = "quit" }) end
		stopped.records[#stopped.records + 1] = { handle = handle, commands = commands, events = events }
	else
		if commands ~= nil then commands:close() end
		if events ~= nil then events:close() end
	end
end

--- Closes every source in a list, which is what a reload and a player teardown do.
---@param sources beat.PrefetchSource[]?
function Prefetch.closeAll(sources)
	if sources == nil then return end
	for at = 1, #sources do
		local source = sources[at]
		if source ~= nil then
			source:close()
			sources[at] = nil
		end
	end
end

--- Whether a value is one of this module's sources: a table that can be asked what it has decoded.
---@param value unknown
---@return value is beat.PrefetchSource
function Prefetch.isSource(value)
	return type(value) == "table" and type(value.available) == "function"
end

return Prefetch
