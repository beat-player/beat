-- The skins that lie in this repository, and what they needed to be made: fonts they bring, what is drawn behind and over
-- the window, and covers in a skin's own colors.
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
local archive = require("beat.app.services.appearance.skin_archive")
local state = require("beat.app.services.appearance.script_state")
local coverPixels = require("beat.music.cover_pixels")

local COLLECTION = "../../skins"

---@return string[]
local function collection()
	local names = {}
	for entry in assert(fs.readdir(COLLECTION)) do
		if fs.isfile(path.join(COLLECTION, entry.name, "skin.json")) then names[#names + 1] = entry.name end
	end
	table.sort(names)
	return names
end

test.it("skins: each of the collection is added from its zip, says nothing wrong, and brings all it names", function()
	App:init({ scan = false })
	local names = collection()
	test.greater(#names, 15)
	local folder = paths.file("themes")
	fs.mkdirAll(folder)
	for _, name in ipairs(names) do
		local contents = {}
		for entry in assert(fs.readdir(path.join(COLLECTION, name))) do contents[entry.name] = assert(fs.read(path.join(COLLECTION, name, entry.name))) end
		local zip = path.join(folder, name .. ".zip")
		assert(require("archive").new(contents):save(zip))
		local file = assert(archive.unpack(zip, folder, name))
		fs.delete(zip)
		local found
		for _, one in ipairs(files.read()) do
			if one.file == file then found = one end
		end
		assert(found, name .. " is among the skins")
		test.equal(name .. ": " .. tostring(found.problem), name .. ": nil")
		for _, key in ipairs({ "font", "fontBold", "background", "overlay", "visualizer" }) do
			local said = found[key]
			if said ~= nil and said ~= "Quicksand" then test.truthy(fs.isfile(path.join(folder, said)), ("%s brings its %s"):format(name, key)) end
		end
		theme.setFiles({ found })
		local made = theme.new(found.id, "lime", 1, {})
		if theme.isFont(made.font) then test.truthy(made.fontFamily:find("skin:", 1, true), name .. " is set in its own font") end
		-- The license of a font goes where the font goes.
		if theme.isFont(made.font) then
			local hasLicense = false
			for entry in pairs(contents) do hasLicense = hasLicense or entry:find("^OFL") ~= nil end
			test.truthy(hasLicense, name .. " has the license of its font")
		end
	end
	App.services.playback.player:close()
end)

local it = jit.arch == "wasm32" and test.skip or test.it
it("skins: their scripts run, loud and silent, large and tiny", function()
	for _, name in ipairs(collection()) do
		for entry in assert(fs.readdir(path.join(COLLECTION, name))) do
			if entry.name:match("%.lua$") then
				local handle, problem = state.new(entry.name, assert(fs.read(path.join(COLLECTION, name, entry.name))))
				assert(handle, name .. "/" .. entry.name .. ": " .. tostring(problem))
				for _, size in ipairs({ { 2560, 1440 }, { 400, 60 }, { 1, 1 }, { 390, 844 } }) do
					for place = 0, 4 do
						local frame = state.frame()
						frame.width, frame.height, frame.right, frame.bottom, frame.scale, frame.place = size[1], size[2], size[1], size[2], 1, place
						for turn = 1, 4 do
							frame.playing, frame.dt, frame.time = turn % 2, 1 / 60, turn / 60
							frame.duration, frame.position = turn > 2 and 100 or 0, turn * 30
							for band = 0, 47 do frame.bands[band] = turn > 2 and 1 or 0 end
							local count = state.draw(handle, frame)
							test.truthy(count >= 0, ("%s/%s in %dx%d: %s"):format(name, entry.name, size[1], size[2], count < 0 and state.problem(handle) or ""))
						end
					end
				end
				state.free(handle)
			end
		end
	end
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
