-- What beat played while the microphone heard something, as 16000 samples a second of the microphone's time. The audio
-- thread writes down which frame is heard and when; the two clocks are never quite the same, so this one is led after
-- the other instead of being set to it, which the echo would have to be learned anew for.
local ffi = require("ffi")
local PcmRing = require("beat.app.services.playback.pcm")

local RATE = 16000
-- The echo can't be before what it is the echo of. Where a system says it heard something later than it did, this makes
-- up for it; where it doesn't, it is the first part of a filter that is long enough.
local AHEAD = 0.03
-- Further off than this it is somewhere else in the music, or another song.
local LOST = 0.09
-- What it can be off by, since the filter makes up for it, and how quickly it is led back from more than that. Two
-- clocks differ by less than this; faster, and the room would seem to move.
local RIGHT, LED = 0.03, 0.0001
local TAPS, PHASES = 32, 64
local MASK = PcmRing.CAPACITY - 1

---@class beat.voice.Played
---@field private ring ffi.ptr<ffi.float>
---@field private clock beat.PcmClock
---@field private at number? # The frame of the next sample
---@field private floor number
---@field private rate number
---@field private filter ffi.ptr<ffi.float> # What is above half of 16000 a second has to go before there are so few
local Played = {}
Played.__index = Played

---@param address string # Of the ring
---@return beat.voice.Played
function Played.new(address)
	local ring = PcmRing.fromAddress(address)
	return setmetatable({ ring = ring.pointer, clock = ring.clock, floor = 0, rate = 0, filter = ffi.new("float[?]", TAPS * (PHASES + 1)) }, Played)
end

--- Whether the audio thread has to go on with it while nothing is drawn.
---@param isWanted boolean
function Played:want(isWanted) self.clock.isWanted = isWanted and 1 or 0 end

function Played:isPlaying() return self.clock.isPlaying ~= 0 and self.clock.rate > 0 end

---@param self beat.voice.Played
---@param rate number
local function makeFilter(self, rate)
	self.rate = rate
	local cut = math.min(1, 7400 / (rate / 2))
	for phase = 0, PHASES do
		local sum = 0
		for tap = 0, TAPS - 1 do
			local x = tap - TAPS / 2 + 1 - phase / PHASES
			local window = 0.5 + 0.5 * math.cos(math.pi * x / (TAPS / 2))
			local value = math.abs(x) >= TAPS / 2 and 0 or (x == 0 and cut or math.sin(math.pi * x * cut) / (math.pi * x)) * window
			self.filter[phase * TAPS + tap] = value
			sum = sum + value
		end
		for tap = 0, TAPS - 1 do self.filter[phase * TAPS + tap] = self.filter[phase * TAPS + tap] / sum end
	end
end

--- What was played during the last `count` samples of the microphone.
---@param out ffi.ptr<ffi.float>
---@param count number
---@param now number # When the last of them was heard
function Played:read(out, count, now)
	local clock, ring, filter = self.clock, self.ring, self.filter
	local rate = clock.rate
	if rate ~= self.rate then
		makeFilter(self, rate)
		self.at = nil
	end
	local step = rate / RATE
	local wanted = clock.heard + (now - clock.at + AHEAD) * rate - count * step
	if self.floor ~= clock.floor then self.floor, self.at = clock.floor, nil end
	local at = self.at
	if at == nil or math.abs(at - wanted) > LOST * rate then
		at = wanted
	else
		local off = (at - wanted) / rate
		if off > RIGHT then step = step * (1 - LED) elseif off < -RIGHT then step = step * (1 + LED) end
	end
	local first, last = math.max(clock.floor, clock.written - MASK + TAPS), clock.written - TAPS
	for sample = 0, count - 1 do
		local frame = math.floor(at)
		local value = 0
		if frame >= first and frame < last then
			local phase = math.floor((at - frame) * PHASES + 0.5) * TAPS
			for tap = 0, TAPS - 1 do value = value + ring[bit.band(frame + tap - TAPS / 2 + 1, MASK)] * filter[phase + tap] end
		end
		out[sample] = value
		at = at + step
	end
	self.at = at
end

return Played
