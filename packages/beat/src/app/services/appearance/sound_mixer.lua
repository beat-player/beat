-- The thread that plays the sounds of a skin: all of them into one stream of their own beside the music, so a click is
-- heard when it is made and a hundred of them cost what one does. For a thread: nothing here is of the app's.
local ffi = require("ffi")
local threading = require("threading")
local time = require("wonderland.time")

local mixer = {}

local RATE, AHEAD, BLOCK = 48000, 0.035, 480
-- What a skin may bring: short ones, and few at once.
mixer.MOST_SECONDS, mixer.MOST_BYTES, mixer.MOST_AT_ONCE = 6, 4 * 1024 * 1024, 12
local KEEP_OPEN = 4
-- So many frames of a file are worked on before what sounds already is looked after.
local PART = 4096

---@class beat.SkinSound # Two channels at the mixer's rate
---@field samples ffi.cdata*
---@field frames number

---@class beat.SkinVoice
---@field sound beat.SkinSound
---@field at number
---@field volume number

---@alias beat.SoundRequest { type: "play", file: string, volume: number } | { type: "forget" } | { type: "close" }

--- A file as the mixer plays it.
---@param file string
---@param meanwhile fun()? # Called often, as a long one takes a while
---@return beat.SkinSound?
function mixer.read(file, meanwhile)
	local ok, source = pcall(function() return (require("treble.audio").fromPath(file)) end)
	if not ok or source == nil then return nil end
	local channels, rate = source.channels, source.sampleRate
	local most = math.floor(rate * mixer.MOST_SECONDS)
	local read, have = ffi.new("int16_t[?]", most * channels) --[[@as ffi.ptr<number>]], 0
	while have < most do
		local isFine, count = pcall(source.read, source, read + have * channels, math.min(PART, most - have))
		if not isFine or count == nil or count == 0 then break end
		have += count
		if meanwhile ~= nil then meanwhile() end
	end
	source:close()
	if have == 0 then return nil end
	local frames = math.max(1, math.floor(have * RATE / rate))
	local samples = ffi.new("int16_t[?]", frames * 2)
	for at = 0, frames - 1 do
		if meanwhile ~= nil and at % PART == 0 then meanwhile() end
		local from = at * rate / RATE
		local first = math.min(have - 1, math.floor(from))
		local second, share = math.min(have - 1, first + 1), from - first
		for side = 0, 1 do
			local channel = math.min(side, channels - 1)
			samples[at * 2 + side] = read[first * channels + channel] * (1 - share) + read[second * channels + channel] * share
		end
	end
	return { samples = samples, frames = frames }
end

--- The next of all that sounds, into `out`. What is over goes.
---@param voices beat.SkinVoice[]
---@param out ffi.cdata*
---@param frames number
function mixer.mix(voices, out, frames)
	local sum = ffi.new("float[?]", frames * 2) --[[@as ffi.ptr<number>]]
	for index = #voices, 1, -1 do
		local voice = assert(voices[index])
		local count = math.min(frames, voice.sound.frames - voice.at)
		local from, volume = voice.sound.samples --[[@as ffi.ptr<number>]] + voice.at * 2, voice.volume
		for at = 0, count * 2 - 1 do sum[at] = sum[at] + from[at] * volume end
		voice.at += count
		if voice.at >= voice.sound.frames then table.remove(voices, index) end
	end
	for at = 0, frames * 2 - 1 do
		-- Together they bend at the top rather than break.
		local value = sum[at] / 32768
		if value > 0.7 or value < -0.7 then
			local over = math.abs(value) - 0.7
			value = (value < 0 and -1 or 1) * (0.7 + 0.3 * over / (over + 0.3))
		end
		out[at] = value * 32767
	end
end

---@class beat.SoundFeed # What a stream has been seen to do
---@field room number # Of its buffer, in frames
---@field held number # In it when it was last looked at
---@field bite number # The most that it took at once

---@return beat.SoundFeed
function mixer.newFeed() return { room = 0, held = 0, bite = 0 } end

--- Gives a stream as much as it needs until the next time. A device takes what it plays in bites, and how large they are
--- is up to the system: with less than one of them ahead there is a hole at each, which is heard as a buzz.
---@param stream treble.OutputStream
---@param voices beat.SkinVoice[]
---@param block ffi.cdata*
---@param feed beat.SoundFeed
function mixer.feed(stream, voices, block, feed)
	local free = stream:avail()
	feed.room = math.max(feed.room, free)
	local held = feed.room - free
	feed.bite = math.max(feed.bite, feed.held - held)
	local wanted = math.max(RATE * AHEAD, feed.bite + BLOCK * 2)
	-- One that hasn't started to play may wait until it is full.
	if stream:delay() == 0 then wanted = math.max(wanted, feed.room) end
	-- Silence too: a stream that runs dry clicks when it starts again.
	while held < wanted and free >= BLOCK do
		mixer.mix(voices, block, BLOCK)
		if stream:write(block, BLOCK) <= 0 then break end
		held, free = held + BLOCK, free - BLOCK
	end
	feed.held = held
end

---@param requests threading.Channel<beat.SoundRequest>
function mixer.run(requests)
	local output = require("treble.output")
	local sounds, voices = {}, {} ---@type table<string, beat.SkinSound|false>, beat.SkinVoice[]
	local stream ---@type treble.OutputStream?
	local block = ffi.new("int16_t[?]", BLOCK * 2) --[[@as ffi.cdata*]]
	local heardAt, triedAt = 0, -10
	local feed = mixer.newFeed()
	local function meanwhile()
		if stream ~= nil then mixer.feed(stream, voices, block, feed) end
	end
	while true do
		local request = stream ~= nil and requests:pop() or stream == nil and requests:take() or nil
		if request == nil and stream == nil then break end
		while request ~= nil do
			if request.type == "close" then
				local open = stream
				if open ~= nil then open:close() end
				return
			elseif request.type == "forget" then
				sounds = {}
			else
				local sound = sounds[request.file]
				if sound == nil then
					sound = mixer.read(request.file, meanwhile) or false
					sounds[request.file] = sound
				end
				if sound then
					-- The one that has sounded longest makes room.
					if #voices >= mixer.MOST_AT_ONCE then table.remove(voices, 1) end
					voices[#voices + 1] = { sound = sound, at = 0, volume = request.volume }
					if stream == nil and time.now() - triedAt > 2 then
						triedAt = time.now()
						stream = output.open(RATE, 2)
						feed = mixer.newFeed()
					end
					if stream == nil then voices = {} end
				end
			end
			request = requests:pop()
		end
		if stream ~= nil then
			local now = time.now()
			if #voices > 0 then heardAt = now end
			if stream.isBroken ~= nil and stream:isBroken() or now - heardAt > KEEP_OPEN then
				stream:close()
				stream = nil
			else
				mixer.feed(stream, voices, block, feed)
				threading.sleep(5)
			end
		end
	end
end

return mixer
