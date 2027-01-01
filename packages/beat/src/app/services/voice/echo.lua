-- Takes what beat plays out of what the microphone hears. The sound that goes to the speakers is known, so what is
-- learned is only what the room does to it: a filter of four tenths of a second, in frequencies and in blocks, which a
-- Kalman filter keeps right (Kuech, Mabande and Enzner, 2014). That one knows by itself how sure it is of each
-- frequency, so it doesn't unlearn the room when somebody talks, which is exactly when it is needed.
--
-- It works in place on arrays which were made once, a sixtieth of a second at a time.
local ffi = require("ffi")
local bit = require("bit")

local Doubles = ffi.typeof("double[?]")

local HOP, SIZE, BINS = 256, 512, 257
local BITS = 9
-- How long an echo can be, in blocks of 16 milliseconds.
local BLOCKS = 26
-- How much the room is thought to change from one block to the next.
local STAYS = 0.998
-- Some of the blocks are cut to their length at each step: all of them at once would be most of the work.
local CUT_AT_ONCE = 3
-- After so many blocks that were worse with it than without, it learns from the beginning.
local WRONG = 12
-- How much of the sound it takes out when it knows the room, and how little when it doesn't, for about three seconds.
local GOOD, POOR, POOR_BLOCKS = 0.75, 0.45, 190

local COS, SIN, ORDER = Doubles(SIZE), Doubles(SIZE), ffi.new("uint16_t[?]", SIZE)
for at = 0, SIZE - 1 do
	COS[at], SIN[at] = math.cos(2 * math.pi * at / SIZE), -math.sin(2 * math.pi * at / SIZE)
	local value, out = at, 0
	for _ = 1, BITS do out, value = out * 2 + bit.band(value, 1), bit.rshift(value, 1) end
	ORDER[at] = out
end

--- The transform of `re` and `im`, in place. Backwards it is this one with the two the other way round, and not divided.
---@param re ffi.ptr<ffi.double>
---@param im ffi.ptr<ffi.double>
local function transform(re, im)
	for at = 0, SIZE - 1 do
		local other = ORDER[at]
		if other > at then
			re[at], re[other] = re[other], re[at]
			im[at], im[other] = im[other], im[at]
		end
	end
	-- The first two rounds have nothing to multiply by.
	for at = 0, SIZE - 1, 4 do
		local ar, ai, br, bi, cr, ci, dr, di = re[at], im[at], re[at + 1], im[at + 1], re[at + 2], im[at + 2], re[at + 3], im[at + 3]
		local pr, pi, qr, qi = ar + br, ai + bi, ar - br, ai - bi
		local sr, si, tr, ti = cr + dr, ci + di, cr - dr, ci - di
		re[at], im[at], re[at + 2], im[at + 2] = pr + sr, pi + si, pr - sr, pi - si
		re[at + 1], im[at + 1], re[at + 3], im[at + 3] = qr + ti, qi - tr, qr - ti, qi + tr
	end
	local half = 4
	while half < SIZE do
		local step = SIZE / (half * 2)
		for first = 0, half - 1 do
			local c, s = COS[first * step], SIN[first * step]
			for at = first, SIZE - 1, half * 2 do
				local to = at + half
				local xr, xi = re[to] * c - im[to] * s, re[to] * s + im[to] * c
				re[to], im[to] = re[at] - xr, im[at] - xi
				re[at], im[at] = re[at] + xr, im[at] + xi
			end
		end
		half = half * 2
	end
end

---@class beat.voice.Echo
---@field private far ffi.ptr<ffi.double> # What was played lately
---@field private xr ffi.ptr<ffi.double> # The transform of each block of it
---@field private xi ffi.ptr<ffi.double>
---@field private wr ffi.ptr<ffi.double> # What the room does to each
---@field private wi ffi.ptr<ffi.double>
---@field private unsure ffi.ptr<ffi.double> # And how far off that can be
---@field private newest number # Which block is the last
---@field private cutting number
---@field private noise ffi.ptr<ffi.double> # What is there besides the echo
---@field private re ffi.ptr<ffi.double>
---@field private im ffi.ptr<ffi.double>
---@field private er ffi.ptr<ffi.double>
---@field private ei ffi.ptr<ffi.double>
---@field private yr ffi.ptr<ffi.double>
---@field private yi ffi.ptr<ffi.double>
---@field private wrong number # How many blocks were worse with it lately
---@field private poor number? # How many blocks it got little out, since it last was good at it
---@field removed number # How much of the sound was the echo lately, from nought to one
local Echo = {}
Echo.__index = Echo
Echo.HOP = HOP

---@return beat.voice.Echo
function Echo.new()
	local self = setmetatable({
		far = Doubles(SIZE), xr = Doubles(BLOCKS * BINS), xi = Doubles(BLOCKS * BINS), wr = Doubles(BLOCKS * BINS), wi = Doubles(BLOCKS * BINS),
		unsure = Doubles(BLOCKS * BINS), noise = Doubles(BINS), re = Doubles(SIZE), im = Doubles(SIZE), er = Doubles(SIZE), ei = Doubles(SIZE),
		yr = Doubles(SIZE), yi = Doubles(SIZE), newest = 0, cutting = 0, wrong = 0, removed = 0
	}, Echo)
	self:forget()
	return self
end

--- Learns the room anew.
function Echo:forget()
	ffi.fill(self.wr, BLOCKS * BINS * 8)
	ffi.fill(self.wi, BLOCKS * BINS * 8)
	-- An echo gets quieter as it goes on, and so does what there is to be wrong about.
	for block = 0, BLOCKS - 1 do
		for at = 0, BINS - 1 do self.unsure[block * BINS + at] = 0.5 * math.exp(-block * 0.22) end
	end
	for at = 0, BINS - 1 do self.noise[at] = 1e-4 end
	self.poor = nil
end

---@private
function Echo:learn()
	local xr, xi, wr, wi, unsure, er, ei, noise = self.xr, self.xi, self.wr, self.wi, self.unsure, self.er, self.ei, self.noise
	local yr = self.yr
	-- How much of what is left could be echo that it does not know yet.
	for at = 0, BINS - 1 do yr[at] = 0 end
	for block = 0, BLOCKS - 1 do
		local from, x = block * BINS, (self.newest + block) % BLOCKS * BINS
		for at = 0, BINS - 1 do yr[at] = yr[at] + (xr[x + at] * xr[x + at] + xi[x + at] * xi[x + at]) * unsure[from + at] end
	end
	for at = 0, BINS - 1 do
		local power = er[at] * er[at] + ei[at] * ei[at]
		noise[at] = 0.9 * noise[at] + 0.1 * power
		yr[at] = 1 / (0.5 * yr[at] + noise[at] + 1e-9)
	end
	for block = 0, BLOCKS - 1 do
		local from, x = block * BINS, (self.newest + block) % BLOCKS * BINS
		for at = 0, BINS - 1 do
			local r, i, p = xr[x + at], xi[x + at], unsure[from + at]
			local step = p * yr[at]
			wr[from + at] = wr[from + at] + step * (r * er[at] + i * ei[at])
			wi[from + at] = wi[from + at] + step * (r * ei[at] - i * er[at])
			local known = wr[from + at] * wr[from + at] + wi[from + at] * wi[from + at]
			unsure[from + at] = STAYS * STAYS * (1 - 0.5 * step * (r * r + i * i)) * p + (1 - STAYS * STAYS) * known + 1e-12
		end
	end
	-- A block is as long as a block: what comes out longer belongs to the next one.
	local re, im = self.re, self.im
	for _ = 1, CUT_AT_ONCE do
		local from = self.cutting * BINS
		self.cutting = (self.cutting + 1) % BLOCKS
		for at = 0, BINS - 1 do re[at], im[at] = wr[from + at], wi[from + at] end
		for at = 1, HOP - 1 do re[SIZE - at], im[SIZE - at] = wr[from + at], -wi[from + at] end
		transform(im, re)
		for at = 0, HOP - 1 do re[at], im[at] = re[at] / SIZE, 0 end
		for at = HOP, SIZE - 1 do re[at], im[at] = 0, 0 end
		transform(re, im)
		for at = 0, BINS - 1 do wr[from + at], wi[from + at] = re[at], im[at] end
	end
end

--- Takes the echo out of one block of sound.
---@param heard ffi.ptr<ffi.float> # From the microphone, `HOP` long; what is left is written over it
---@param played ffi.ptr<ffi.float> # What was played at the time
function Echo:process(heard, played)
	local re, im, er, ei, yr, yi, far = self.re, self.im, self.er, self.ei, self.yr, self.yi, self.far
	local xr, xi, wr, wi = self.xr, self.xi, self.wr, self.wi
	for at = 0, HOP - 1 do
		far[at] = far[at + HOP]
		far[at + HOP] = played[at]
	end
	self.newest = (self.newest + BLOCKS - 1) % BLOCKS
	local x = self.newest * BINS
	for at = 0, SIZE - 1 do re[at], im[at] = far[at], 0 end
	transform(re, im)
	for at = 0, BINS - 1 do xr[x + at], xi[x + at], yr[at], yi[at] = re[at], im[at], 0, 0 end
	for block = 0, BLOCKS - 1 do
		local from, to = block * BINS, (self.newest + block) % BLOCKS * BINS
		for at = 0, BINS - 1 do
			local ar, ai, br, bi = xr[to + at], xi[to + at], wr[from + at], wi[from + at]
			yr[at] = yr[at] + ar * br - ai * bi
			yi[at] = yi[at] + ar * bi + ai * br
		end
	end
	for at = 1, HOP - 1 do yr[SIZE - at], yi[SIZE - at] = yr[at], -yi[at] end
	yi[0], yi[HOP] = 0, 0
	-- Backwards it is the same with the two the other way round.
	transform(yi, yr)
	local all, rest = 1e-12, 1e-12
	for at = 0, HOP - 1 do
		local now = heard[at]
		local without = now - yr[HOP + at] / SIZE
		er[at], ei[at] = 0, 0
		er[HOP + at], ei[HOP + at] = without, 0
		all, rest = all + now * now, rest + without * without
	end
	-- Worse with it than without: what it learned is no longer so. By itself it would take long to believe that.
	local isWrong = rest > all * 1.5
	self.wrong = isWrong and self.wrong + 1 or math.max(0, self.wrong - 0.5)
	if isWrong then
		for at = 0, HOP - 1 do er[HOP + at] = heard[at] end
		rest = all
		if self.wrong > WRONG then
			self:forget()
			self.wrong = 0
		end
	end
	self.removed = 0.95 * self.removed + 0.05 * (1 - rest / all)
	-- It was good at it and isn't any more: somebody moved something, and what it is sure of keeps it from learning that.
	if self.removed > GOOD then
		self.poor = 0
	elseif self.poor ~= nil then
		self.poor = self.removed < POOR and self.poor + 1 or self.poor
		if self.poor > POOR_BLOCKS then self:forget() end
	end
	for at = 0, HOP - 1 do heard[at] = er[HOP + at] end
	transform(er, ei)
	self:learn()
end

return Echo
