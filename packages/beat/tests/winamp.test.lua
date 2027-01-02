-- Winamp skins: every part is cut from where it is in all of them, packed bitmaps are read, what is written can be read
-- whatever the colors are, and the plugin adds one to beat.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local image = require("image")
local Archive = require("archive")
local convert = require("beat.app.services.appearance.winamp")
local files = require("beat.app.services.appearance.files")

local root = os.tmpname() .. "-beat-winamp"
os.remove(root)
fs.mkdirAll(root .. "/themes")
test.afterAll(function() fs.rmdir(root) end)

---@param width number
---@param height number
---@param color fun(x: number, y: number): number, number, number
---@return string
local function sheet(width, height, color)
	local made = image.new(width, height, 4)
	for y = 0, height - 1 do
		for x = 0, width - 1 do
			local r, g, b = color(x, y)
			made:setPixel(x, y, r, g, b, 255)
		end
	end
	return assert(made:encode("bmp"))
end

---@param more table<string, string>?
---@return table<string, string>
local function classic(more)
	local made = {
		["pledit.bmp"] = sheet(280, 186, function() return 60, 60, 90 end),
		-- Each button is a color of its own, and another when it is held.
		["cbuttons.bmp"] = sheet(136, 36, function(x, y) return 200, math.floor(x / 23) * 20, y < 18 and 0 or 255 end),
		["numbers.bmp"] = sheet(99, 13, function(x, y) return 0, y == 6 and 255 or 0, 0 end),
		["posbar.bmp"] = sheet(307, 10, function(x) return x >= 248 and 255 or 10, 10, 10 end),
		["shufrep.bmp"] = sheet(92, 85, function(x, y) return x < 28 and 1 or 2, math.floor(y / 15), 0 end),
		["pledit.txt"] = "[Text]\r\nNormal=#00FF00\r\nCurrent=#FFFFFF\r\nNormalBG=#000000\r\nSelectedBG=#0000C6\r\n"
	}
	for name, content in pairs(more or {}) do made[name] = content end
	return made
end

---@param bytes string?
---@param x number
---@param y number
---@return string
local function pixel(bytes, x, y)
	local made = assert(image.decode(assert(bytes), { channels = 4 }))
	local r, g, b = made:getPixel(x, y)
	return ("%d %d %d"):format(r, g, b)
end

test.it("cuts every part from its place, and beat reads what comes of it", function()
	local where = root .. "/Test.wsz"
	local contents = {}
	-- In a folder and in capital letters, as many are.
	for name, content in pairs(classic()) do contents["My Skin/" .. name:upper()] = content end
	assert(Archive.new(contents):save(root .. "/Test.zip"))
	assert(fs.move(root .. "/Test.zip", where))
	local file = assert(convert.unpack(where, root .. "/themes", "Test", "original"))
	test.equal(file, "Test.json")
	local made = files.parse(file, assert(fs.read(root .. "/themes/" .. file)))
	test.equal(made.problem, nil)
	test.equal(made.images?.sliderThumb?.file, "Test/thumb.png")
	test.equal(made.palette.bg, "#000000")
	test.equal(made.scrollText, true, "a title too long for its place moves, as it did there")
	test.equal(made.accent, "#ffffff")
	local place = root .. "/themes/Test/"
	test.equal(pixel(fs.read(place .. "play.png"), 10, 10), "200 20 0")
	test.equal(pixel(fs.read(place .. "pause-down.png"), 10, 10), "200 40 255")
	test.equal(pixel(fs.read(place .. "next.png"), 10, 10), "200 80 0")
	test.equal(pixel(fs.read(place .. "shuffleon.png"), 10, 10), "2 2 0")
	test.equal(pixel(fs.read(place .. "repeat.png"), 10, 10), "1 0 0")
	test.equal(pixel(fs.read(place .. "track.png"), 200, 5), "10 10 10")
	test.equal(pixel(fs.read(place .. "thumb.png"), 5, 5), "255 10 10")
	-- The two dots are not in a skin's numbers, and neither is a minus in these.
	test.equal(pixel(fs.read(place .. "digits.png"), 93, 3), "0 255 0")
	test.equal(pixel(fs.read(place .. "digits.png"), 90, 0), "0 0 0")
	test.equal(pixel(fs.read(place .. "digits.png"), 103, 6), "0 255 0")
	-- The same again doesn't take the place of the first.
	test.equal(convert.unpack(where, root .. "/themes", "Test", "redrawn"), "Test-2.json")
	test.equal(files.parse("Test-2.json", assert(fs.read(root .. "/themes/Test-2.json"))).problem, nil)
	test.falsy(fs.exists(root .. "/themes/Test-2"), "redrawn, there is nothing of its own to keep")
end)

---@param value number
---@param length number
---@return string
local function little(value, length)
	local made = {}
	for at = 1, length do
		made[at] = string.char(value % 256)
		value = math.floor(value / 256)
	end
	return table.concat(made)
end

test.it("reads bitmaps with packed rows, and stops where a broken one does", function()
	local red, blue = "\0\0\255\0", "\255\0\0\0"
	---@param rows string
	---@param depth number
	---@param packing number
	local function packed(rows, depth, packing)
		return "BM" .. little(62 + #rows, 4) .. little(0, 4) .. little(62, 4) .. little(40, 4) .. little(136, 4) .. little(36, 4)
			.. little(1, 2) .. little(depth, 2) .. little(packing, 4) .. ("\0"):rep(12) .. little(2, 4) .. little(0, 4) .. red .. blue .. rows
	end
	-- Every row of it is the second color, but for the lowest, whose first four are said one by one.
	local rows = { "\0\4\0\0\0\0" .. "\132\1" .. "\0\0" }
	for at = 2, 36 do rows[at] = "\136\1\0\0" end
	local skin, pictures = convert.skin(classic({ ["cbuttons.bmp"] = packed(table.concat(rows) .. "\0\1", 8, 1) }), "Packed", "original")
	test.truthy(skin)
	test.equal(pixel(pictures["previous.png"], 20, 20), "0 0 255")
	test.equal(pixel(pictures["previous-down.png"], 2, 35), "255 0 0")
	test.equal(pixel(pictures["previous-down.png"], 10, 35), "0 0 255")
	-- Two in turn, four bits each.
	for at = 1, 36 do rows[at] = "\136\16\0\0" end
	local _, halves = convert.skin(classic({ ["cbuttons.bmp"] = packed(table.concat(rows) .. "\0\1", 4, 2) }), "Packed", "original")
	test.equal(pixel(halves["previous.png"], 0, 0), "0 0 255")
	test.equal(pixel(halves["previous.png"], 2, 0), "255 0 0")
	-- One that is cut off is what there is of it, and one that is nonsense is no skin.
	test.truthy((convert.skin(classic({ ["cbuttons.bmp"] = packed("\136\1\0\0\200", 8, 1) }), "Cut", "original")))
	local none, why = convert.skin(classic({ ["cbuttons.bmp"] = "BM nothing" }), "Broken", "original")
	test.equal(none, nil)
	test.equal(why, "That isn't a classic Winamp skin")
end)

test.it("makes do without what a skin leaves out", function()
	local contents = classic()
	for _, name in ipairs({ "numbers.bmp", "posbar.bmp", "shufrep.bmp", "pledit.txt" }) do contents[name] = nil end
	local skin = assert((convert.skin(contents, "Little", "original")))
	local images = skin.images --[[@as table<string, unknown>]]
	test.equal(images.digits, nil)
	test.equal(images.sliderTrack, nil)
	test.truthy(images.bar)
end)

test.it("writes in colors that can be read, whatever a skin says", function()
	---@param color string
	local function light(color)
		local sum = 0
		for at, weight in ipairs({ 0.2126, 0.7152, 0.0722 }) do
			local share = assert(tonumber(color:sub(at * 2, at * 2 + 1), 16)) / 255
			sum = sum + weight * (share <= 0.03928 and share / 12.92 or ((share + 0.055) / 1.055) ^ 2.4)
		end
		return sum + 0.05
	end
	for _, said in ipairs({ "Normal=#101010\nNormalBG=#000000", "Normal=#808080\nNormalBG=#808080", "Normal=#eeeeee\nNormalBG=#ffffff\nSelectedBG=#ffffff" }) do
		local skin = assert((convert.skin(classic({ ["pledit.txt"] = said }), "Dim", "redrawn")))
		local colors = skin.colors --[[@as table<string, string>]]
		local ink, ground = light(assert(colors.text)), light(assert(colors.bg))
		test.truthy(math.max(ink, ground) / math.min(ink, ground) >= 4.4, said)
	end
end)

test.it("adds one in the app and puts it on", function()
	local paths, App = require("beat.paths"), require("beat.app")
	local configDirectory, realDirectory = root .. "/config", paths.directory
	fs.mkdirAll(configDirectory .. "/themes")
	paths.directory = || -> configDirectory
	fs.write(paths.file("settings.json"), '{ "disabledPlugins": [], "pluginDefaultsVersion": 3, "plugins": { "winamp": { "style": "original" } } }')
	App:init({ scan = false })
	local service = App.services.themeInstall
	App:act({ type = "themeImport", path = root .. "/Test.wsz" })
	for _ = 1, 400 do
		service:step()
		if service.worker == nil then break end
		require("threading").sleep(5)
	end
	local file = App.services.appearance.file
	test.equal(file?.name, "Test")
	test.equal(file?.images?.bar?.file, "Test/bar.png")
	App.services.playback.player:close()
	paths.directory = realDirectory
end)

test.it("keeps a skin's window whole, with what works in it where it was", function()
	local contents = classic({
		-- A window whose every pixel says where it is.
		["main.bmp"] = sheet(275, 116, function(x, y) return x % 256, y, 7 end),
		["pledit.bmp"] = sheet(280, 186, function() return 3, 3, 3 end),
		["eqmain.bmp"] = sheet(275, 315, function(x, y) return y < 116 and 1 or 2, x % 256, 0 end),
		["titlebar.bmp"] = sheet(344, 87, function() return 9, 9, 9 end),
		["volume.bmp"] = sheet(68, 433, function(_, y) return math.floor(y / 15), 0, 99 end)
	})
	for style, size in pairs({ original = 1, double = 2 }) do
		local skin, pictures = convert.skin(contents, "Whole", style)
		assert(skin, style)
		test.equal(skin.mobile, false)
		test.equal(pixel(pictures["main.png"], 50 * size, 60 * size), "50 60 7")
		test.equal(pixel(pictures["main.png"], 50 * size, 5 * size), "9 9 9")
		-- The equalizer is right under it in the same picture, with its sliders from further down on its sheet.
		test.equal(pixel(pictures["main.png"], 60 * size, (116 + 60) * size), "1 60 0")
		test.equal(pixel(pictures["main.png"], 78 * size, (116 + 45) * size), "1 78 0", "what moves is not in it")
		-- A picture for each step of a slider, from the lowest up.
		test.equal(pixel(pictures["fader.png"], 0, 0), "2 13 0")
		test.equal(pixel(pictures["fader.png"], 0, 63 * 15), "2 28 0")
		-- The steps of the volume are one under the other, without the two rows between them.
		test.equal(pixel(pictures["volume.png"], 5, 13 * 27), "27 0 99")
		local written = files.parse("whole.json", require("json").encode(skin))
		test.equal(written.problem, nil)
		-- All of it is in the sidebar, which is as wide as that, and there is no bar under the page.
		test.truthy(written.playerBar?.isHidden)
		test.truthy(written.sidebarLayout?.isFixed)
		test.equal(written.sidebar, 275 * size)
		local window = assert(written.sidebarLayout?.top?.[1])
		test.equal(window.height, (232 + 20) * size)
		test.equal(window.widget, "free")
		local at = {} ---@type table<string, string>
		local faders = 0
		for _, item in ipairs(assert(window.items)) do
			if item.widget == "fader" then faders = faders + 1 end
			at[item.buttons?.[1] or item.widget] = (item.x or 0) / size .. " " .. (item.y or 0) / size
		end
		test.equal(faders, 11)
		test.equal(at.equalizerPower, "14 134")
		test.equal(written.pages?.album?.items?.[2]?.lines, true)
		test.equal(at.previous, "16 88")
		test.equal(at.stop, "85 88")
		test.equal(at["repeat"], "210 89")
	end
end)
