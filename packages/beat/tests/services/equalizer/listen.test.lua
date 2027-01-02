require("tests.support.sandbox")
local test = require("lde-test")
local ffi = require("ffi")
local listen = require("beat.app.services.equalizer.listen")
local Equalizer = require("beat.app.services.equalizer")

--- A source of so many seconds of what `at` gives for a sample.
local function source(seconds, at)
	local place, rate = 0, 48000
	local made = { channels = 2, sampleRate = rate, frameCount = seconds * rate, close = function() end }
	function made:seek(frame) place = frame return true end
	function made:read(out, frames)
		frames = math.min(frames, self.frameCount - place)
		for frame = 0, frames - 1 do
			local value = at((place + frame) / rate) * 32767
			out[frame * 2], out[frame * 2 + 1] = value, value
		end
		place = place + frames
		return frames
	end
	return made
end

test.it("hears where a sound is, and nothing in silence", function()
	for band, frequency in pairs({ [1] = 60, [5] = 1000, [8] = 12000 }) do
		local levels = assert(listen.levels(source(20, function(t) return 0.3 * math.sin(2 * math.pi * frequency * t) end)))
		local loudest = 1
		for at = 1, #levels do if levels[at] > levels[loudest] then loudest = at end end
		test.equal(loudest, band)
	end
	test.equal(listen.levels(source(20, function() return 0 end)), nil)
	test.truthy(listen.levels(source(0.05, function(t) return math.sin(t * 999) end)) == nil, "too short to tell")
end)

test.it("leaves music that is as most is, turns down what is too much and doesn't bring up what isn't there", function()
	local usual = { 15.6, 11.5, 6, 3.8, -0.9, -6.6, -13.7, -19.6, -25.9, -33.8 }
	for _, gain in ipairs(listen.gains(usual)) do test.equal(gain, 0) end
	local quiet = {}
	for at, level in ipairs(usual) do quiet[at] = level - 40 end
	for _, gain in ipairs(listen.gains(quiet)) do test.truthy(math.abs(gain) < 0.01, "how loud it is changes nothing") end

	local boomy = { 27, 20, 6, 3.8, -0.9, -6.6, -13.7, -19.6, -25.9, -90 }
	local gains = listen.gains(boomy)
	test.less(gains[1], -2)
	test.less(math.abs(gains[10]), 1, "nothing is there to bring up")
	for _, gain in ipairs(gains) do test.truthy(gain >= -5 and gain <= 4) end
end)

test.it("Auto has a shape for each song, and stops when something else is chosen", function()
	local track, playing = { id = 1, path = "/nowhere/a.flac" }, true
	local applied = {}
	local values = { equalizerPreset = "flat" }
	local player = { current = function() return track end, isPlaying = function() return playing end, setEqualizer = function(_, bank) applied[#applied + 1] = bank end }
	local equalizer = Equalizer.new({ settings = { values = values, changed = function() end }, playback = { player = player }, toasts = { show = function() end }, emit = function() end, window = function() end })
	equalizer.known["/nowhere/a.flac"] = { 3, 2, 1, 0, 0, 0, 0, 0, 0, 0 }
	equalizer.known["/nowhere/b.flac"] = { -2, 0, 0, 0, 0, 0, 0, 0, 0, 0 }
	equalizer:select("auto")
	local function glide()
		for _ = 1, 2 do
			equalizer:step(0)
			if equalizer.glide ~= nil then equalizer.glide.start = equalizer.glide.start - 5 end
		end
	end
	glide()
	test.equal(equalizer:gains()[1], 3)
	test.equal(equalizer:selected(), "auto")
	local bank = applied[#applied]
	test.truthy(bank.preamp < -2 and bank.preamp > -5, "turned down by what it brings up")
	track = { id = 2, path = "/nowhere/b.flac" }
	glide()
	test.equal(equalizer:gains()[1], -2)

	-- A fader that is moved starts from there and is somebody's own.
	equalizer:setGain(5, 2)
	test.equal(equalizer:selected(), "custom")
	test.equal(equalizer:gains()[1], -2)
	track = { id = 1, path = "/nowhere/a.flac" }
	glide()
	test.equal(equalizer:gains()[1], -2, "the next song leaves it alone")
end)

test.it("a song that can't be read is left as it is", function()
	test.equal(listen.file("/nowhere/at/all.flac"), nil)
end)
