-- What a skin can bring besides its colors: fonts, scripts, and covers in colors of its own.
require("tests.support.sandbox")
local test = require("lde-test")
local ffi = require("ffi")
local fs = require("fs")
local jit = require("jit")
local path = require("path")
local paths = require("beat.paths")
local App = require("beat.app")
local theme = require("beat.app.services.appearance.theme")
local files = require("beat.app.services.appearance.files")
local state = require("beat.app.services.appearance.script_state")
local coverPixels = require("beat.music.cover_pixels")

local EXAMPLES = "../../docs/visualizers"

local it = jit.arch == "wasm32" and test.skip or test.it
it("skins: the example scripts run, loud and silent, large and tiny", function()
	local ran = 0
	for entry in assert(fs.readdir(EXAMPLES)) do
		if entry.name:match("%.lua$") then
			ran += 1
			local handle, problem = state.new(entry.name, assert(fs.read(path.join(EXAMPLES, entry.name))))
			assert(handle, entry.name .. ": " .. tostring(problem))
			for _, size in ipairs({ { 2560, 1440 }, { 400, 60 }, { 1, 1 }, { 390, 844 } }) do
				local frame = state.frame()
				frame.width, frame.height, frame.right, frame.bottom, frame.scale = size[1], size[2], size[1], size[2], 1
				for turn = 1, 4 do
					frame.playing, frame.dt, frame.time = turn % 2, 1 / 60, turn / 60
					frame.duration, frame.position = turn > 2 and 100 or 0, turn * 30
					for band = 0, 47 do frame.bands[band] = turn > 2 and 1 or 0 end
					local count = state.draw(handle, frame)
					test.truthy(count >= 0, ("%s in %dx%d: %s"):format(entry.name, size[1], size[2], count < 0 and state.problem(handle) or ""))
				end
			end
			state.free(handle)
		end
	end
	test.greater(ran, 4)
end)

test.it("skins: a font that isn't one is not used, and says so", function()
	App:init({ scan = false })
	local folder = paths.file("themes")
	fs.mkdirAll(folder)
	fs.write(path.join(folder, "broken.ttf"), "not a font")
	test.equal(assert(theme.readFont)("broken.ttf"), nil)
	test.equal(assert(theme.readFont)("gone.ttf"), nil)
	local broken = files.parse("broken.json", '{ "font": "broken.ttf" }')
	theme.setFiles({ broken })
	local made = theme.new(broken.id, "lime", 1, {})
	test.equal(made.fontFamily, "Quicksand")
	test.equal(made.font, "broken.ttf", "what the skin says stays what it says")
	App.services.playback.player:close()
end)

test.it("skins: a cover is drawn in the colors of the skin, from its darkest to its brightest", function()
	local from = ffi.new("uint8_t[?]", 4 * 4 * 4)
	for at = 0, 15 do
		local light = at < 8 and 50 or 150
		from[at * 4], from[at * 4 + 1], from[at * 4 + 2], from[at * 4 + 3] = light, light, light, 255
	end
	local width, height, address = coverPixels.recolor(from, 4, 4, 4, coverPixels.look({ "#102030", "#a0b0c0" }))
	test.equal(width, 4)
	test.equal(height, 4)
	local pixels = coverPixels.pointer(assert(address))
	test.deepEqual({ pixels[0], pixels[1], pixels[2], pixels[3] }, { 0x10, 0x20, 0x30, 255 })
	test.deepEqual({ pixels[60], pixels[61], pixels[62] }, { 0xa0, 0xb0, 0xc0 })
	coverPixels.free(address)

	-- In squares each is one of the colors, whole, and as many pixels as its box needs.
	local wide, tall, squares = coverPixels.recolor(from, 4, 4, 64, coverPixels.look({ "#000000", "#ff0000", "#ffffff" }, 16))
	test.equal(wide, 64)
	test.equal(tall, 64)
	local made = coverPixels.pointer(assert(squares))
	for at = 0, 64 * 64 - 1 do
		local r, g = made[at * 4], made[at * 4 + 1]
		test.truthy((r == 0 or r == 255) and (g == 0 or g == 255 and r == 255))
	end
	coverPixels.free(squares)
	test.equal(coverPixels.recolor(from, 4, 4, 4, "0#102030"), nil, "one color is none")
end)

test.it("skins: wrong values of the new keys are said and left out", function()
	for key, value in pairs({ background = '"../x.lua"', overlay = "3", coverColors = '["#000"]', coverPixels = '"many"', fontBold = '"x.png"' }) do
		local made = files.parse("wrong.json", ('{ "%s": %s }'):format(key, value))
		test.truthy(made.problem ~= nil and made.problem:find(key, 1, true), key)
		test.equal(made[key], nil)
	end
	local right = files.parse("right.json", '{ "background": "a/b.lua", "coverColors": ["#000000", "#ffffff"], "coverPixels": 64 }')
	test.equal(right.problem, nil)
	test.equal(right.background, "a/b.lua")
end)
