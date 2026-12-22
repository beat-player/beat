require("tests.support.sandbox")
local test = require("lde-test")
local time = require("wonderland").time
local paths = require("beat.paths")
local fs = require("fs")
local Settings = require("beat.app.services.settings")
local Motion = require("beat.app.services.motion")
local Appearance = require("beat.app.services.appearance")

-- Settings reads its values from `paths.directory`; a scratch one keeps the user's own settings
-- out of the way of the themes this test makes.
local configDirectory = os.tmpname() .. "-beat-theme-config"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local realDirectory = paths.directory
paths.directory = function() return configDirectory end

test.afterAll(function()
	paths.directory = realDirectory
	fs.rmdir(configDirectory)
end)

--- The real settings and motion services, with the values this test wants to read from them.
---@param theme string
---@param accent string
---@param scale number
local function appearance(theme, accent, scale)
	local settings = Settings.new()
	settings.values.theme = theme
	settings.values.accent = accent
	settings.values.uiScale = scale
	local motion = Motion.new({ settings = settings })
	motion.clock.reduce = false
	return Appearance.new({ settings = settings, motion = motion })
end

test.it("interpolates colours while a theme change is in flight", function()
	local old = appearance("night", "lime", 1).theme
	local new = appearance("day", "violet", 1).theme
	new.fromColors = old.colors
	new.mix = 0.5

	local blended = new:color("bg")
	test.truthy(blended ~= old:color("bg"), "the old colour is not still used")
	test.truthy(blended ~= new.colors.bg, "the target colour is not there yet")
	test.equal(#blended, 9, "a colour is a full RGBA hex string")

	new.mix = 1
	new.fromColors = nil
	test.equal(new:color("bg"):sub(1, 7), new.colors.bg, "the settled theme is exact")
end)

test.it("scales sizes and exposes the accent ink", function()
	local current = appearance("night", "lime", 1.25).theme
	test.equal(current:px(100), 125)
	test.equal(current:space(16), 20)
	test.truthy(current.accentInk ~= current.accentColour)
end)

test.it("accepts a custom accent colour and gives it a readable ink", function()
	local service = appearance("night", "#FF7A66", 1)
	local custom = service.theme
	test.equal(custom.accent, "#ff7a66")
	test.equal(custom.accentColour, "#ff7a66")
	test.equal(custom.colors.accent, "#ff7a66")
	test.equal(service:accentColour("#FF7A66"), "#ff7a66")
	test.equal(custom.accentInk, "#f7f7fa", "a mid-dark custom colour takes the light ink")

	local light = appearance("night", "#ffffff", 1).theme
	test.equal(light.accentInk, "#0a0c08", "a pale custom colour takes the dark ink")
end)

test.it("draws an accent that is lost on its theme as one that is not", function()
	local white = appearance("day", "#ffffff", 1)
	test.equal(white.theme.accentColour, white.theme.colors.text, "white on white is what the theme writes in")
	test.equal(white.theme.accentInk, "#f7f7fa")
	test.equal(white:pickedColour("#ffffff"), "#ffffff", "and what was picked is still what was picked")
	test.equal(appearance("night", "#ffffff", 1).theme.accentColour, "#ffffff", "it is itself where it can be seen")

	local black = appearance("night", "#000000", 1).theme
	test.equal(black.accentColour, black.colors.text)

	local lime = appearance("day", "lime", 1).theme
	local r, g, b = lime.accentColour:match("^#(%x%x)(%x%x)(%x%x)$")
	local red, green, blue = tonumber(r, 16) or 0, tonumber(g, 16) or 0, tonumber(b, 16) or 0
	test.truthy(green > red and red > blue, "a colour keeps its hue")
	test.less(green, 180, "and is darker")
end)

test.it("follows the clock while the theme is auto", function()
	-- `auto` is resolved when the theme is made, so the test gives the service a clock it can move
	-- instead of waiting half a day for the real one.
	local realDate = os.date
	local hour = 10
	---@param format string?
	---@return string|osdate
	local function fakeDate(format)
		if format == "*t" then
			local raw = { hour = hour, min = 0 }
			return (raw --[[@as osdate]])
		end
		return ""
	end
	os.date = fakeDate

	local ok, err = pcall(function()
		local service = appearance("auto", "lime", 1)
		test.equal(service.theme.name, "day")
		test.equal(service.theme:color("bg"), "#f6f7f9")

		local startedAt = time.now()
		test.falsy(service:step(startedAt), "the launch and the clock agree")

		hour = 22
		-- The hour is not read on every tick: the check waits out its half minute first.
		test.falsy(service:step(startedAt + 20), "the clock is left alone inside the interval")
		test.equal(service.theme.name, "day")

		test.truthy(service:step(startedAt + 31), "a turn of the clock remakes the theme")
		test.equal(service.theme.name, "night", "the resolved name is kept on the service")
		test.equal(service.theme:color("bg"), "#0b0c10", "the background is the night palette")

		-- Its hours and its two themes are the listener's, and a day may run past midnight.
		local on = assert(service.on)
		on.themeAuto(service, { type = "themeAuto", dark = "amoled" })
		test.equal(service.theme.name, "amoled")
		on.themeAuto(service, { type = "themeAuto", from = 18 * 60, to = 2 * 60 })
		test.equal(service.theme.name, "day")
		hour = 2
		on.themeAuto(service, { type = "themeAuto", light = "file:gone" })
		test.equal(service.theme.name, "amoled")
		hour = 1
		test.truthy((service:step(startedAt + 100)))
		test.equal(service.theme.name, "day", "a theme that is gone is the one beat has for the time of day")
		on.themeAuto(service, { type = "themeAuto", off = true })
		test.equal(service.settings.values.theme, "day", "and it stops where it is")
	end)

	os.date = realDate
	if not ok then error(err) end
end)

test.it("rounds every corner by the roundness, and artists by their own", function()
	local theme = appearance("night", "lime", 1).theme
	local soft = theme:radius("md")
	local settings = require("beat.app.services.appearance.theme")
	local square = settings.new("night", "lime", 1, { roundness = "square", roundArtists = true })
	test.equal(square:radius("md"), 0)
	test.equal(square:radius("full"), 0, "square takes the pills with it")
	test.truthy(square:radius("circle") > 100, "but a play button is a circle whatever the corners are")
	test.truthy(square:artistRadius("sm") > 100, "but not a circle that was asked for")
	local round = settings.new("night", "lime", 1, { roundness = "round", roundArtists = false })
	test.equal(round:radius("md"), soft * 2)
	test.equal(round:artistRadius("md"), round:radius("md"))
end)

test.it("reads a theme file, and says what is wrong with one", function()
	local files = require("beat.app.services.appearance.files")
	local made = files.parse("sea.json", [[{ "name": "Sea", "base": "day", "corners": "round", "border": 1, "font": "Inter",
		"colors": { "bg": "#def", "accent": "#0a84ff" } }]])
	test.equal(made.id, "file:sea")
	test.equal(made.name, "Sea")
	test.equal(made.palette.bg, "#ddeeff")
	test.equal(made.palette.text, "#111318", "what it leaves out is its base's")
	test.equal(made.accent, "#0a84ff")
	test.equal(made.corners, 2)
	test.equal(made.problem, nil)

	test.equal(files.parse("a.json", "{ nope").problem, "Not valid JSON")
	test.equal(files.parse("a.json", "[]").problem, nil)
	test.equal(files.parse("a.json", [[{ "colors": { "background": "#fff" } }]]).problem, 'No color called "background"')
	local bad = files.parse("a.json", [[{ "colors": { "bg": "blue", "text": "#ff0000" } }]])
	test.equal(bad.problem, '"bg" is not a color like #1b1e24 or album -80')
	test.equal(bad.palette.text, "#ff0000", "the rest of it is still read")
end)

test.it("follows a theme file as it is saved", function()
	local fs = require("fs")
	local paths = require("beat.paths")
	local folder = os.tmpname()
	os.remove(folder)
	local before = paths.directory
	paths.directory = function() return folder end
	fs.mkdirAll(folder .. "/themes")
	fs.write(folder .. "/themes/sea.json", [[{ "colors": { "bg": "#112233", "accent": "#ff8800" } }]])

	local service = appearance("file:sea", "lime", 1)
	test.equal(service.theme.colors.bg, "#112233")
	test.equal(service.theme.accentColour, "#ff8800", "in its own accent")
	service:step(100)
	fs.write(folder .. "/themes/sea.json", [[{ "colors": { "bg": "#445566" } }]])
	test.truthy((service:step(102)))
	test.equal(service.theme.colors.bg, "#445566")
	fs.delete(folder .. "/themes/sea.json")
	service:step(104)
	test.equal(service.theme.name, "night", "and one that is gone is the night theme")

	local files = require("beat.app.services.appearance.files")
	local name = assert(files.create(service.theme, "album", 1.25, {}))
	service:step(106)
	test.equal(assert(service.files[1]).file, name)
	test.equal(assert(service.files[1]).problem, nil, "the one it writes to start from has nothing wrong with it")

	test.equal(assert(service.files[1]).accent, "album")
	test.equal(assert(service.files[1]).scale, 1.25)

	-- A theme answers for its own look, and what is changed about it is kept in its file, around
	-- everything else that is there.
	local values, on = service.settings.values, assert(service.on)
	local reef = folder .. "/themes/reef.json"
	fs.write(reef, [[{
  "name": "Reef", "author": "someone",
  "corners": "round",
  "colors": { "border": "#223344" }
}]])
	service:step(108)
	on.theme(service, { type = "theme", name = "file:reef" })
	test.equal(service.theme.corners, 2)
	on.roundness(service, { type = "roundness", value = "square" })
	on.border(service, { type = "border", value = 4 })
	on.accent(service, { type = "accent", name = "blue" })
	on.uiScale(service, { type = "uiScale", value = 0.9 })
	on.themeColor(service, { type = "themeColor", token = "bg", value = "#101112" })
	on.themeName(service, { type = "themeName", value = 'The "Reef"' })
	values.sidebarCollapsed = true
	on.sidebarWidth(service, { type = "sidebarWidth", width = 200 })
	on.sidebarWidth(service, { type = "sidebarWidth", width = 200 })
	test.equal(service.theme.sidebar, 264, "a collapsed sidebar opens as wide as it was")
	for width = 201, 300 do on.sidebarWidth(service, { type = "sidebarWidth", width = width }) end
	test.equal(service.theme.corners, 0, "the screen has it at once")
	test.equal(service.theme.sidebar, 300)
	test.falsy(values.sidebarCollapsed, "dragging a collapsed sidebar opens it")
	test.equal(values.roundness, "soft", "the look of the built-in ones is not touched")
	test.equal(values.sidebarWidth, 264)
	service:flush()
	local written = files.parse("reef.json", assert(fs.read(reef)))
	test.equal(written.problem, nil)
	test.equal(written.name, 'The "Reef"')
	test.equal(written.corners, 0)
	test.equal(written.border, 4)
	test.equal(written.scale, 0.9)
	test.equal(written.sidebar, 300)
	test.equal(written.accent, "#6ea8ff")
	test.equal(written.palette.bg, "#101112")
	test.equal(written.palette.border, "#223344", "the color by the same name as a setting is its own")
	test.truthy(assert(fs.read(reef)):find('"author": "someone"', 1, true))
	on.theme(service, { type = "theme", name = "night" })
	test.equal(service.theme.corners, 1)
	test.equal(service.theme.sidebar, 264)

	for before_, after in pairs({
		["{}"] = '{"colors": {"bg": "#111111"}}',
		['{ "name": "colors", "font": "a\\"{" }'] = "kept",
		['{ "colors": { "text": "#ffffff" } }'] = "kept"
	}) do
		local made = files.edited(before_, { within = "colors", key = "bg", value = "#111111" })
		test.equal(files.parse("x.json", made).problem, nil, made)
		test.equal(files.parse("x.json", made).palette.bg, "#111111", made .. after)
	end

	-- One from a link, one that is not a theme, and taking one out while it is on.
	local ThemeInstall = require("beat.app.services.appearance.theme_install")
	local said = ""
	local asked = {} --[[@as beat.HttpRequest]]
	local app = { act = function(_, message) assert((on --[[@as table<string, fun(self: beat.AppearanceService, message: beat.AnyMessage)>]])[message.type])(service, message) end } --[[@as unknown]]
	local http = { active = {}, queue = {}, new = function() end, request = function(_, request) asked = request end } --[[@as unknown]]
	local install = ThemeInstall.new({
		app = app --[[@as beat.App]],
		appearance = service,
		http = http --[[@as beat.HttpService]],
		toasts = { list = {}, new = function() end, show = function(_, words) said = words end } --[[@as beat.ToastsService]],
		window = function() end
	} --[[@as beat.ThemeInstallService]])
	install:install("  https://github.com/a/b/blob/main/My%20Reef.json?x=1 ")
	test.equal(asked.url, "https://raw.githubusercontent.com/a/b/main/My%20Reef.json?x=1")
	asked.onDone({ status = 200, body = [[{ "name": "Deep" }]] })
	test.equal(values.theme, "file:My Reef")
	test.equal(said, "Added Deep")
	asked.onDone({ status = 200, body = "<!doctype html>" })
	test.equal(said, "That isn't a theme file")
	test.equal(assert(service:fileFor("file:My Reef")).name, "Deep", "and what was there is still there")
	asked.onDone({ status = 404, body = "" })
	test.equal(said, "Couldn't download that theme")
	install:install("theme.json")
	test.equal(said, "Paste a link to a .json theme file")
	test.equal(files.nameFor("https://x.y/..%2f..%2fetc.json"), "2f2fetc.json")
	test.equal(files.nameFor("C:\\themes\\Sea.JSON"), "Sea.json")
	install:remove("file:My Reef")
	test.equal(values.theme, "night")
	test.equal(service:fileFor("file:My Reef"), nil)

	paths.directory = before
	fs.rmdir(folder)
end)

test.it("takes the accent of the cover that is playing, when that is what was asked for", function()
	local service = appearance("night", "album", 1)
	test.equal(service.theme.accentColour, "#ffffff", "before there is one")
	test.truthy(service:setAlbumColour("#ff8866"))
	test.equal(service.theme.accentColour, "#ff8866")
	test.falsy(service:setAlbumColour("#ff8866"))
	test.falsy(appearance("night", "lime", 1):setAlbumColour("#ff8866"), "and not otherwise")
end)

test.it("reads what the desktop says about light and dark", function()
	local system = require("beat.app.services.appearance.system")
	if require("jit").os == "OSX" then return end
	test.equal(system.parse("(<<uint32 1>>,)\n"), true)
	test.equal(system.parse("(<<uint32 2>>,)\n"), false)
	test.equal(system.parse("(<<uint32 0>>,)\n"), false, "no preference is light, as it is elsewhere")
	test.equal(system.parse(""), nil)
end)

test.it("reads a color said in terms of another", function()
	local tone = require("beat.app.services.appearance.tone")
	---@param text string
	---@param signals table<string, number>?
	local function at(text, signals)
		return tone.colour(assert(tone.parse(text), text), "#ff8000", "#0000ff", signals)
	end
	test.equal(at("#ABC"), "#aabbcc")
	test.equal(at("album"), "#ff8000")
	test.equal(at("album -100"), "#000000")
	test.equal(at("album +100"), "#ffffff")
	test.equal(at("album -50"), "#804000")
	test.equal(at("accent +20 @40"), "#3333ff66")
	test.equal(at("#11223344 -50"), "#09111a44", "it is as opaque as it was")
	test.equal(at("album -50 bass+50"), "#804000", "at rest")
	test.equal(at("album -50 bass+50", { bass = 1 }), "#ff8000")
	test.equal(at("album my-plugin:energy-100", { ["my-plugin:energy"] = 0.5 }), "#804000")
	for _, wrong in ipairs({ "", "blue", "album 20", "album -", "-20", "album -20 bass", "#12", "album #fff" }) do
		test.equal(tone.parse(wrong), nil, wrong)
	end
	for _, same in ipairs({ "album -85", "album +10 bass+30", "accent -20 mids-15 @40", "#1b1e24" }) do
		test.equal(tone.write(assert(tone.parse(same))), same)
	end
end)

test.it("colors a theme from the cover, and moves it with the music", function()
	local fs = require("fs")
	local paths = require("beat.paths")
	local folder = os.tmpname()
	os.remove(folder)
	local before = paths.directory
	paths.directory = function() return folder end
	fs.mkdirAll(folder .. "/themes")
	fs.write(folder .. "/themes/sleeve.json", [[{ "colors": { "bg": "album -80", "accent": "album bass+100", "menu": "accent -50" } }]])

	-- The setting's accent is another one: the theme's own is what counts.
	local service = appearance("file:sleeve", "lime", 1)
	local on = assert(service.on)
	test.truthy(service:setAlbumColour("#aa5500"))
	test.equal(service.theme.colors.bg, "#221100")
	test.equal(service.theme.colors.accent, "#aa5500")
	test.equal(service.theme.colors.menu, "#552b00")
	test.equal(service.theme.colors.button, service.theme.colors.hover, "one that is not said is the one it follows")

	local rest = service.theme
	service:signal("bass", 1)
	test.truthy((service:step(1000)))
	test.equal(service.theme.colors.accent, "#ffffff")
	test.equal(service.theme.colors.bg, "#221100", "what does not move stays")
	service:signal("bass", 0)
	test.falsy((service:step(1000.01)), "no more often than can be seen")
	test.truthy((service:step(1000.5)))
	test.equal(service.theme, rest, "and it goes back to the theme it was")
	service.motion.clock.reduce = true
	service:signal("bass", 1)
	test.falsy((service:step(1001)), "nothing moves for someone who asked for less of that")
	service.motion.clock.reduce = false

	-- A copy, and a change, keep what a color was said to be.
	on.themeColor(service, { type = "themeColor", token = "hover", value = "album -60" })
	on.accent(service, { type = "accent", name = "album +20" })
	on.createTheme(service)
	local copy = assert(service.file)
	test.equal(copy.accent, "album +20")
	test.equal(copy.said.bg, "album -80")
	test.equal(copy.said.hover, "album -60")
	test.equal(copy.problem, nil)
	on.themeColor(service, { type = "themeColor", token = "bg", value = "#123456" })
	test.equal(service.theme.colors.bg, "#123456")
	service:flush()
	test.equal(assert(service.file).said.bg, nil)
	test.equal(service.theme.colors.bg, "#123456")

	paths.directory = before
	fs.rmdir(folder)
end)

test.it("has the themes plugins come with, which are theirs to change", function()
	local Registry = require("beat.app.registry")
	local registry = Registry.new({} --[[@as beat.App]])
	local plugin = { name = "seasons" } --[[@as beat.Plugin]]
	local undo = registry:addTheme({ name = "Late Autumn", base = "night", colors = { bg = "#201008" } }, plugin)
	test.falsy(pcall(registry.addTheme, registry, { name = "late autumn" }, plugin), "one name, one theme")
	test.falsy(pcall(registry.addTheme, registry, {}, plugin))

	local settings = Settings.new()
	settings.values.theme = "plugin:seasons:late-autumn"
	local service = Appearance.new({ settings = settings, motion = Motion.new({ settings = settings }), registry = registry })
	test.equal(service.theme.colors.bg, "#201008")
	assert(service.on).themeColor(service, { type = "themeColor", token = "bg", value = "#ffffff" })
	test.equal(service.theme.colors.bg, "#201008")
	undo()
	test.equal(#registry:themes(), 0)
end)
