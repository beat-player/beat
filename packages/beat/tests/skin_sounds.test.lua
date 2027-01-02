local test = require("lde-test")
require("tests.support.sandbox")
local ffi = require("ffi")
local fs = require("fs")
local App = require("beat.app")
local paths = require("beat.paths")
local mixer = require("beat.app.services.appearance.sound_mixer")

--- A wav of one value, one channel.
local function wav(value, frames, rate)
	local samples = ffi.new("int16_t[?]", frames)
	for at = 0, frames - 1 do samples[at] = value end
	local function u32(n) return ffi.string(ffi.new("uint32_t[1]", n), 4) end
	local function u16(n) return ffi.string(ffi.new("uint16_t[1]", n), 2) end
	return "RIFF" .. u32(36 + frames * 2) .. "WAVEfmt " .. u32(16) .. u16(1) .. u16(1) .. u32(rate) .. u32(rate * 2) .. u16(2) .. u16(16) .. "data" .. u32(frames * 2) .. ffi.string(samples, frames * 2)
end

fs.mkdirAll(paths.file("themes") .. "/loud")
fs.write(paths.file("themes") .. "/loud/a.wav", wav(8000, 2400, 24000))
fs.write(paths.file("themes") .. "/loud.json", '{ "name": "Loud", "sounds": { "press": "loud/a.wav", "play": { "file": "loud/a.wav", "volume": 50 }, "boom": "loud/a.wav", "track": "loud/a.wav", "bad": "loud/a.exe" } }')
App:init({ scan = false })
local sounds = App.services.skinSounds
local sent = {}
sounds.send = function(_, request) sent[#sent + 1] = request end
App.services.appearance:readFiles()
App:act({ type = "theme", name = "file:loud" })

local function fresh() sent, sounds.heard, sounds.count = {}, {}, 0 end

test.it("a sound is brought to the mixer's rate, and sounds together do not break", function()
	local sound = mixer.read(paths.file("themes") .. "/loud/a.wav")
	test.equal(sound.frames, 4800)
	test.equal(sound.samples[200], 8000)
	test.equal(mixer.read(paths.file("themes") .. "/loud.json"), nil)
	local out = ffi.new("int16_t[?]", 960)
	local voices = {}
	for i = 1, 12 do voices[i] = { sound = sound, at = i == 1 and 4700 or 0, volume = 1 } end
	mixer.mix(voices, out, 480)
	test.equal(#voices, 11)
	test.truthy(out[0] > 22000 and out[0] <= 32767)
	mixer.mix({ { sound = sound, at = 0, volume = 0.5 } }, out, 480)
	test.equal(out[10], 3999)
end)

test.it("a device that takes much at once never runs dry, also while a file is read", function()
	for _, bite in ipairs({ 256, 1024, 2048, 4096 }) do
		local held, holes, isPlaying = 0, 0, false
		local stream = {
			avail = function() return 7200 - held end,
			delay = function() return isPlaying and held or 0 end,
			write = function(_, _, frames)
				held = held + frames
				if held >= 6720 then isPlaying = true end
				return frames
			end
		}
		local feed, due, most = mixer.newFeed(), 0, 0
		local function pass()
			mixer.feed(stream, {}, ffi.new("int16_t[?]", 960), feed)
			if not isPlaying then return end
			due = due + 240
			if due < bite then return end
			due = 0
			if held < bite then holes = holes + 1 end
			held = math.max(0, held - bite)
			most = held
		end
		for _ = 1, 400 do pass() end
		test.equal(holes, 0, "bites of " .. bite)
		test.truthy(most < 2400, "no more than needed is waiting: " .. most)
		local passes = 0
		mixer.read(paths.file("themes") .. "/loud/a.wav", function() passes = passes + 1 end)
		test.truthy(passes >= 2)
	end
end)

test.it("only what was pressed is heard, and another stands in for what the skin has not", function()
	fresh()
	App:update({ type = "togglePlay" })
	test.equal(#sent, 1)
	App:update({ type = "navigate", page = { kind = "library" } })
	test.equal(#sent, 2)
	App:act({ type = "navigate", page = { kind = "home" } })
	App:update({ type = "hover" })
	test.equal(#sent, 2)
	test.truthy(sent[2].volume > sent[1].volume)
	fresh()
	App:act({ type = "trackStarted" })
	test.equal(#sent, 1)
	sent[2] = nil
	test.equal(sent[1].file, paths.file("themes") .. "/loud/a.wav")
end)

test.it("is silent when muted or turned off, and never a machine gun", function()
	local values = App.services.settings.values
	fresh()
	for _ = 1, 50 do sounds:play("boom") end
	test.equal(#sent, 1)
	for _ = 1, 200 do sounds.heard = {} sounds:play("boom") end
	test.truthy(#sent <= 24)
	fresh()
	values.isMuted = true
	test.falsy(sounds:play("boom"))
	values.isMuted = false
	App:act({ type = "skinSounds", value = false })
	test.falsy(sounds:play("boom"))
	App:act({ type = "skinSounds", value = true })
	test.truthy(sounds:play("boom"))
	test.falsy(sounds:play("bad"))
end)
