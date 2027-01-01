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
---@return beat.SkinSound?
function mixer.read(file)
	local ok, source = pcall(function() return (require("treble.audio").fromPath(file)) end)
	if not ok or source == nil then return nil end
	local channels, rate = source.channels, source.sampleRate
	local most = math.floor(rate * mixer.MOST_SECONDS)
	local read, have = ffi.new("int16_t[?]", most * channels) --[[@as ffi.ptr<number>]], 0
	while have < most do
		local isFine, count = pcall(source.read, source, read + have * channels, math.min(4096, most - have))
		if not isFine or count == nil or count == 0 then break end
		have += count
	end
	source:close()
	if have == 0 then return nil end
	local frames = math.max(1, math.floor(have * RATE / rate))
	local samples = ffi.new("int16_t[?]", frames * 2)
	for at = 0, frames - 1 do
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

---@param requests threading.Channel<beat.SoundRequest>
function mixer.run(requests)
	local output = require("treble.output")
	local sounds, voices = {}, {} ---@type table<string, beat.SkinSound|false>, beat.SkinVoice[]
	local stream ---@type treble.OutputStream?
	local block = ffi.new("int16_t[?]", BLOCK * 2) --[[@as ffi.cdata*]]
	local heardAt, triedAt = 0, -10
	while true do
		local request = stream ~= nil and requests:pop() or stream == nil and requests:take() or nil
		if request == nil and stream == nil then break end
		while request ~= nil do
			if request.type == "close" then
				if stream ~= nil then stream:close() end
				return
			elseif request.type == "forget" then
				sounds = {}
			else
				local sound = sounds[request.file]
				if sound == nil then
					sound = mixer.read(request.file) or false
					sounds[request.file] = sound
				end
				if sound then
					-- The one that has sounded longest makes room.
					if #voices >= mixer.MOST_AT_ONCE then table.remove(voices, 1) end
					voices[#voices + 1] = { sound = sound, at = 0, volume = request.volume }
					if stream == nil and time.now() - triedAt > 2 then
						triedAt = time.now()
						stream = output.open(RATE, 2)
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
				-- Silence too: a stream that runs dry clicks when it starts again.
				-- A device that can't say how much it holds gets what fits in the time, rather than all there is.
				for _ = 1, math.ceil(RATE * AHEAD / BLOCK) do
					if stream:delay() >= RATE * AHEAD or stream:avail() < BLOCK then break end
					mixer.mix(voices, block, BLOCK)
					if stream:write(block, BLOCK) <= 0 then break end
				end
				threading.sleep(5)
			end
		end
	end
end

return mixer
