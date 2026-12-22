require("tests.support.sandbox")
local test = require("lde-test")
local ffi = require("ffi")
local Spectrum = require("beat.app.services.playback.spectrum")

test.it("puts a sine wave in the upper half of the band strip", function()
	local samples = ffi.new("int16_t[?]", 512)
	local cycles = 64
	for at = 0, 511 do
		samples[at] = math.floor(math.sin(2 * math.pi * cycles * at / 512) * 20000)
	end

	local spectrum = Spectrum.new()
	spectrum:feed(samples, 512, 1)
	test.truthy(spectrum:step(1))

	local levels = spectrum:values()
	local best, bestAt = 0, 0
	for at, value in ipairs(levels) do
		if value > best then best, bestAt = value, at end
	end

	test.truthy(best > 0.3)
	test.truthy(bestAt > 16, "the low half is not the peak")
end)

test.it("decays when nothing new arrives", function()
	local samples = ffi.new("int16_t[?]", 512)
	for at = 0, 511 do samples[at] = 10000 end

	local spectrum = Spectrum.new()
	spectrum:feed(samples, 512, 1)
	test.truthy(spectrum:step(1))
	spectrum:clear()
	for _, value in ipairs(spectrum:values()) do test.equal(value, 0) end
end)

test.it("puts a pure tone in the band whose bins contain it", function()
	-- A full window -- no zero padding -- of a tone exactly on FFT bin `TONE`: its energy is in
	-- that bin, and the module's logarithmic band edges say which band owns it.
	local N = 1024
	local BANDS = 48
	local TONE = 32
	local samples = ffi.new("int16_t[?]", N)
	for at = 0, N - 1 do
		samples[at] = math.floor(math.sin(2 * math.pi * TONE * at / N) * 20000)
	end

	local half = N / 2
	local expected = 1
	for band = 1, BANDS do
		local lastBin = math.floor(half ^ (band / BANDS) + 0.5)
		if band == BANDS then lastBin = half - 1 end
		if lastBin >= TONE then
			expected = band
			break
		end
	end

	local spectrum = Spectrum.new()
	spectrum:feed(samples, N, 1)
	test.truthy(spectrum:step(1))

	local best, bestAt = 0, 0
	for at, value in ipairs(spectrum:values()) do
		if value > best then best, bestAt = value, at end
	end

	test.equal(bestAt, expected)
	test.truthy(best > 0.9)
end)

test.it("holds the last bands until a whole fresh window arrives after showing again", function()
	local N = 1024
	local samples = ffi.new("int16_t[?]", N)
	for at = 0, N - 1 do
		samples[at] = math.floor(math.sin(2 * math.pi * 32 * at / N) * 20000)
	end

	local spectrum = Spectrum.new()
	spectrum:feed(samples, N, 1)
	test.truthy(spectrum:step(1))

	local held = {}
	local brightest = 0
	for band, value in ipairs(spectrum:values()) do
		held[band] = value
		if value > brightest then brightest = value end
	end
	test.truthy(brightest > 0, "something is shown before the window goes away")

	-- The window was hidden and the tap stopped; feeding resumes at frame N and the app is told
	-- where the new timeline starts. Half a window is not yet a whole window of fresh audio.
	spectrum:resume(2)
	test.falsy(spectrum:step(2.001, N), "the frozen timeline is not analysed before the feed moves")

	-- A different tone fills the fresh window, so its bands differ from the held ones.
	local fresh = ffi.new("int16_t[?]", N)
	for at = 0, N - 1 do
		fresh[at] = math.floor(math.sin(2 * math.pi * 96 * at / N) * 20000)
	end
	local half = ffi.new("int16_t[?]", N / 2)
	for at = 0, N / 2 - 1 do half[at] = fresh[at] end
	spectrum:feed(half, N / 2, 1, N)
	spectrum:sync(N + N / 2, N)

	local changed = spectrum:step(2.01, N + N / 2)
	test.falsy(changed, "a partial window is not analysed")
	for band, value in ipairs(spectrum:values()) do
		test.equal(value, held[band], "and the last bands are held")
	end

	-- The rest of the window: now the newest whole window is all fresh audio.
	local rest = ffi.new("int16_t[?]", N / 2)
	for at = 0, N / 2 - 1 do rest[at] = fresh[N / 2 + at] end
	spectrum:feed(rest, N / 2, 1, N + N / 2)

	local moved = spectrum:step(2.02, N + N)
	test.truthy(moved, "the first whole fresh window moves the meter")
end)

test.it("asks for no repaint when the shown bars are at rest", function()
	local samples = ffi.new("int16_t[?]", 1024)
	local spectrum = Spectrum.new()
	spectrum:feed(samples, 1024, 1)

	local changed, easing = spectrum:step(1)
	test.falsy(changed, "silence leaves the shown bars where they were")
	test.falsy(easing, "and nothing needs easing")
	for _, value in ipairs(spectrum:values()) do test.equal(value, 0) end
end)

test.it("reads each band as the loudest bin a plain transform gives it", function()
	-- The transform is worked out the long way here, a sum for each bin, against samples with
	-- something in every band and a window the track's start cuts into.
	local N, BANDS, HALF = 1024, 48, 512
	local samples = ffi.new("int16_t[?]", N)
	local seed = 7
	for at = 0, N - 1 do
		seed = (seed * 1103515245 + 12345) % 2147483648
		samples[at] = math.floor(9000 * math.sin(at * 0.11) + 5000 * math.cos(at * 1.9) + seed / 2147483648 * 4000)
	end

	for _, frames in ipairs({ N, 700, 333 }) do
		local spectrum = Spectrum.new()
		spectrum:feed(samples, frames, 1)
		spectrum:step(1)

		local first = 1
		for band = 1, BANDS do
			local last = math.max(first, math.floor(HALF ^ (band / BANDS) + 0.5))
			if band == BANDS then last = HALF - 1 end
			local loudest = 0
			for bin = first, last do
				local real, imag = 0, 0
				for at = 0, frames - 1 do
					local place = N - frames + at
					local value = samples[at] / 32768 * (0.5 - 0.5 * math.cos(2 * math.pi * place / (N - 1)))
					local angle = -2 * math.pi * (bin * place % N) / N
					real = real + value * math.cos(angle)
					imag = imag + value * math.sin(angle)
				end
				loudest = math.max(loudest, math.sqrt(real * real + imag * imag) * 2 / N)
			end
			local expected = loudest * (1 + 5 * ((band - 1) / (BANDS - 1)) ^ 1.3)
			test.truthy(math.abs(assert(spectrum.peaks[band]) - expected) < 1e-9, "band " .. band .. " of " .. frames)
			first = last + 1
		end
	end
end)
