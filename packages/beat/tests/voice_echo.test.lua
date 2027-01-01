-- Taking what beat plays out of what the microphone hears: the echo goes, a voice stays, and the two sounds find each
-- other although their clocks differ and nothing comes on time.
require("tests.support.sandbox")
local test = require("lde-test")
local ffi = require("ffi")
local Echo = require("beat.app.services.voice.echo")
local Played = require("beat.app.services.voice.played")
local PcmRing = require("beat.app.services.playback.pcm")

local RATE, HOP = 16000, Echo.HOP

-- The same noise every time, a little like music: more of the low than of the high.
local function noise(seed)
	local state, low = seed, 0
	return function()
		state = (state * 16807) % 2147483647
		low = low * 0.7 + (state / 2147483647 - 0.5) * 0.3
		return low
	end
end

---@param samples ffi.cdata*
---@param from number
---@param to number
local function power(samples, from, to)
	local sum = 0
	for at = from, to - 1 do sum = sum + samples[at] * samples[at] end
	return sum / (to - from)
end

local function room(music, count, delay, scale)
	local out = ffi.new("float[?]", count)
	for at = 0, count - 1 do
		local sum = 0
		for _, one in ipairs({ { 0, 1 }, { 37, -0.5 }, { 411, 0.35 }, { 1203, 0.2 }, { 2500, -0.08 } }) do
			local from = at - delay - one[1]
			if from >= 0 then sum = sum + music[from] * one[2] end
		end
		out[at] = sum * scale
	end
	return out
end

test.it("takes out the music and leaves a voice", function()
	local count, next_, other = RATE * 9, noise(7), noise(99)
	local music, voice = ffi.new("float[?]", count), ffi.new("float[?]", count)
	for at = 0, count - 1 do
		music[at] = next_()
		-- Somebody talks in the sixth second, much quieter than the music is.
		if at >= RATE * 5 and at < RATE * 6 then voice[at] = math.sin(at * 0.11) * 0.01 + other() * 0.01 end
	end
	local heard = room(music, count, 900, 0.6)
	local before = power(heard, RATE * 4, RATE * 5)
	for at = 0, count - 1 do heard[at] = heard[at] + voice[at] end
	local echo = Echo.new()
	for at = 0, count - HOP, HOP do echo:process(heard + at, music + at) end
	local after = power(heard, RATE * 4, RATE * 5)
	test.truthy(after < before / 300, "25 dB less of it: " .. before / after)
	local off, said = 0, 0
	for at = RATE * 5, RATE * 6 - 1 do
		off, said = off + (heard[at] - voice[at]) ^ 2, said + voice[at] ^ 2
	end
	test.truthy(off < said * 0.5, "the voice is what it was: " .. off / said)
	test.truthy(power(heard, RATE * 8, RATE * 9) < before / 100, "and it hasn't unlearned the room from it")
	test.truthy(echo.removed > 0.9)
end)

test.it("learns the room again when it is another one, and is never worse than nothing", function()
	local count, next_ = RATE * 12, noise(3)
	local music = ffi.new("float[?]", count)
	for at = 0, count - 1 do music[at] = next_() end
	local first, second = room(music, count, 300, 0.6), room(music, count, 1500, -0.8)
	ffi.copy(first + RATE * 4, second + RATE * 4, RATE * 8 * 4)
	local before, echo = power(first, RATE * 11, RATE * 12), Echo.new()
	local moved = power(first, RATE * 4, RATE * 4 + 2000)
	for at = 0, count - HOP, HOP do echo:process(first + at, music + at) end
	test.truthy(power(first, RATE * 4, RATE * 4 + 2000) < moved * 1.6)
	test.truthy(power(first, RATE * 11, RATE * 12) < before / 50, before / power(first, RATE * 11, RATE * 12))
	-- With nothing played it changes nothing.
	local silence, sound = ffi.new("float[?]", HOP), ffi.new("float[?]", HOP)
	for _ = 1, 40 do echo:process(ffi.new("float[?]", HOP), silence) end
	for at = 0, HOP - 1 do sound[at] = math.sin(at * 0.2) end
	echo:process(sound, silence)
	for at = 0, HOP - 1 do test.truthy(math.abs(sound[at] - math.sin(at * 0.2)) < 1e-4) end
end)

test.it("finds what was played in the ring, with another clock and sound that comes in lumps", function()
	local ring = PcmRing.shared()
	local clock, samples = assert(ring.clock), ring.pointer
	local seconds, rate, drift, late = 20, 44100, 60e-6, 0.12
	local frames, next_ = rate * (seconds + 1), noise(11)
	local music, low = ffi.new("float[?]", frames), 0
	-- Nothing of it is above what the microphone can hear.
	for at = 0, frames - 1 do
		low = low * 0.8 + next_() * 0.2
		music[at] = low
	end
	local played, echo = Played.new(assert(ring.address)), Echo.new()
	local jitter = noise(5)
	clock.rate, clock.floor, clock.isPlaying = rate, 0, 1
	test.truthy(played:isPlaying())
	local heard, out = ffi.new("float[?]", HOP), ffi.new("float[?]", HOP)
	local first, last, blocks = 0, 0, 0
	local written, at = 0, 0
	while at + HOP <= RATE * seconds do
		at = at + HOP
		-- The microphone's second is a little longer than the speaker's.
		local now = at / RATE * (1 + drift)
		if blocks % 6 == 0 then
			clock.heard, clock.at = math.floor(now * rate), now
			local most = math.min(frames, math.floor((now + 0.25) * rate))
			for frame = written, most - 1 do samples[frame % PcmRing.CAPACITY] = music[frame] end
			written = math.max(written, most)
			clock.written = written
		end
		local before, after = 0, 0
		for sample = 0, HOP - 1 do
			local from = ((at - HOP + sample) / RATE * (1 + drift) - late) * rate
			local frame = math.floor(from)
			-- A plain average of its neighbours is the room's.
			heard[sample] = frame >= 1 and (music[frame - 1] + music[frame] * 2 + music[frame + 1]) * 0.2 or 0
			before = before + heard[sample] ^ 2
		end
		played:read(out, HOP, now + jitter() * 0.02)
		echo:process(heard, out)
		for sample = 0, HOP - 1 do after = after + heard[sample] ^ 2 end
		if at > RATE * (seconds - 5) then first, last = first + before, last + after end
		blocks = blocks + 1
	end
	test.truthy(last < first / 10, "10 dB less at the least: " .. first / last)
	ring:free()
end)
