-- What the automatic equalizer goes by: how loud a song is around each of the bands. It is listened to ahead of being
-- played, in a few moments spread over all of it, on a thread of its own: so there is one shape for a song, which
-- doesn't wander while it plays, and nothing to do but at its start.
local ffi = require("ffi")
local bit = require("bit")
local bands = require("beat.app.services.equalizer.bands")

local listen = {}

-- How many places in a song, and how many windows at each. Two windows are one transform.
local PLACES, TRANSFORMS = 16, 2
local N, BITS = 4096, 12
-- From what share of the song to what share: how one begins and ends is not how it sounds.
local FIRST, LAST = 0.06, 0.94
-- What is quieter than this is nothing to go by.
local LEAST_POWER = 1e-9

-- How loud music mostly is around each band, each as a power per hertz in dB and all about their middle. It is the
-- middle of what 160 songs of many kinds measured.
local USUAL = { 15.6, 11.5, 6, 3.8, -0.9, -6.6, -13.7, -19.6, -25.9, -33.8 }
-- How much of the way to there it goes, and how far at most. Past what is far off there is nothing to bring up: a song
-- that was cut off at 16 kHz has nothing there, and a lute has no bass.
local SHARE, MOST_UP, MOST_DOWN = 0.5, 4, 5
local FAR, FARTHEST = 12, 24

local cosines ---@type ffi.ptr<ffi.double>
local sines ---@type ffi.ptr<ffi.double>
local window ---@type ffi.ptr<ffi.double>
local order ---@type ffi.ptr<ffi.int32_t>

local function prepare()
	if cosines ~= nil then return end
	cosines, sines = ffi.new("double[?]", N / 2), ffi.new("double[?]", N / 2)
	window, order = ffi.new("double[?]", N), ffi.new("int32_t[?]", N)
	for at = 0, N / 2 - 1 do cosines[at], sines[at] = math.cos(2 * math.pi * at / N), -math.sin(2 * math.pi * at / N) end
	for at = 0, N - 1 do
		window[at] = 0.5 - 0.5 * math.cos(2 * math.pi * at / N)
		local value, turned = at, 0
		for _ = 1, BITS do value, turned = bit.rshift(value, 1), turned * 2 + bit.band(value, 1) end
		order[at] = turned
	end
end

---@param real ffi.ptr<ffi.double> # In the order of `order`
---@param imaginary ffi.ptr<ffi.double>
local function transform(real, imaginary)
	local half = 1
	while half < N do
		local step = N / (half * 2)
		for at = 0, N / 2 - 1 do
			local offset = bit.band(at, half - 1)
			local a = (at - offset) * 2 + offset
			local b = a + half
			local c, s, r, i = cosines[offset * step], sines[offset * step], real[b], imaginary[b]
			local tr, ti = r * c - i * s, r * s + i * c
			real[b], imaginary[b] = real[a] - tr, imaginary[a] - ti
			real[a], imaginary[a] = real[a] + tr, imaginary[a] + ti
		end
		half = half * 2
	end
end

--- The levels of a song around each band, in dB per hertz; nothing where it can't be read or is silent.
---@param source treble.Source
---@return number[]?
function listen.levels(source)
	prepare()
	local channels, rate, total = source.channels, source.sampleRate, source.frameCount
	local wanted = N * 2 * TRANSFORMS
	local samples = ffi.new("int16_t[?]", wanted * channels)
	local real, imaginary, powers = ffi.new("double[?]", N), ffi.new("double[?]", N), ffi.new("double[?]", N / 2)
	for place = 1, PLACES do
		-- One that doesn't know how long it is, is heard from its start on.
		if total > wanted then source:seek(math.floor(math.min(total - wanted, total * (FIRST + (LAST - FIRST) * (place - 0.5) / PLACES)))) end
		local got = 0
		while got < wanted do
			local frames = source:read(samples + got * channels, wanted - got)
			if frames == nil or frames == 0 then break end
			got += frames
		end
		for pair = 0, math.floor(got / (N * 2)) - 1 do
			local from, scale = pair * N * 2, 1 / (32768 * channels)
			for at = 0, N - 1 do
				local one, two, first, second = 0, 0, (from + order[at]) * channels, (from + N + order[at]) * channels
				for channel = 0, channels - 1 do one, two = one + samples[first + channel], two + samples[second + channel] end
				real[at], imaginary[at] = one * window[order[at]] * scale, two * window[order[at]] * scale
			end
			transform(real, imaginary)
			-- With one window as the real part and another as the imaginary one, a frequency and its mirror hold the power
			-- of both.
			for at = 1, N / 2 - 1 do powers[at] = powers[at] + real[at] * real[at] + imaginary[at] * imaginary[at] + real[N - at] * real[N - at] + imaginary[N - at] * imaginary[N - at] end
		end
		if got < wanted and total <= wanted then break end
	end

	local levels, most, frequencies = {}, 0, bands.frequencies
	for band, frequency in ipairs(frequencies) do
		local below, above = frequencies[band - 1] or frequency * frequency / assert(frequencies[band + 1]), frequencies[band + 1] or 18000
		local first = math.max(1, math.ceil(math.sqrt(below * frequency) * N / rate))
		local last, sum = math.min(N / 2 - 1, math.floor(math.sqrt(above * frequency) * N / rate)), 0
		for at = first, last do sum += powers[at] end
		local power = last >= first and sum / (last - first + 1) or 0
		most = math.max(most, power)
		levels[band] = 10 * math.log(power + 1e-20) / math.log(10)
	end
	return most / (N * PLACES) > LEAST_POWER and levels or nil
end

--- The gains that bring a song with those levels nearer to how music mostly sounds.
---@param levels number[]
---@return number[]
function listen.gains(levels)
	local middle, gains = 0, {}
	-- How loud it is as a whole is nothing to correct: that is told by the bands in the middle, which everything has.
	for band = 2, 7 do middle += (assert(USUAL[band]) - assert(levels[band])) / 6 end
	for band, level in ipairs(levels) do
		local off = assert(USUAL[band]) - level - middle
		local gain = off * SHARE
		if off > FAR then gain = gain * math.max(0, 1 - (off - FAR) / (FARTHEST - FAR)) end
		gains[band] = math.max(-MOST_DOWN, math.min(MOST_UP, gain))
	end
	-- A step from one band to the next would be heard as such.
	local smooth = {}
	for band, gain in ipairs(gains) do
		local value = (gain * 2 + (gains[band - 1] or gain) + (gains[band + 1] or gain)) / 4
		smooth[band] = math.floor(value * 10 + 0.5) / 10
	end
	return smooth
end

--- What runs on the thread: the levels of a file.
---@param path string
---@return number[]?
function listen.file(path)
	local source = require("beat.app.services.playback.prefetch").open(path)
	if source == nil then return nil end
	local ok, levels = pcall(listen.levels, source)
	source:close()
	return ok and levels or nil
end

return listen
