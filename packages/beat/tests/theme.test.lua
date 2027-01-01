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
	on.themeName(service, { type = "themeName", id = "file:reef", value = 'The "Reef"' })
	on.trackArtists(service, { type = "trackArtists", value = true })
	test.truthy(service.theme.trackArtists)
	test.falsy(values.trackArtists, "a theme's own choice stays in its file")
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
	test.equal(written.trackArtists, true)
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
	local app = { overlay = function() end, act = function(_, message) assert((on --[[@as table<string, fun(self: beat.AppearanceService, message: beat.AnyMessage)>]])[message.type])(service, message) end } --[[@as unknown]]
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
	test.equal(said, "That isn't a skin file")
	test.equal(assert(service:fileFor("file:My Reef")).name, "Deep", "and what was there is still there")
	asked.onDone({ status = 404, body = "" })
	test.equal(said, "Couldn't download that skin")
	install:install("theme.json")
	test.equal(said, "Paste a link to a skin, a .zip or a .json")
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
	local function at(text)
		return tone.colour(assert(tone.parse(text), text), "#ff8000", "#0000ff")
	end
	test.equal(at("#ABC"), "#aabbcc")
	test.equal(at("album"), "#ff8000")
	test.equal(at("album -100"), "#000000")
	test.equal(at("album +100"), "#ffffff")
	test.equal(at("album -50"), "#804000")
	test.equal(at("accent +20 @40"), "#3333ff66")
	test.equal(at("#11223344 -50"), "#09111a44", "it is as opaque as it was")
	for _, wrong in ipairs({ "", "blue", "album 20", "album -", "-20", "album -20 bass+20", "#12", "album #fff" }) do
		test.equal(tone.parse(wrong), nil, wrong)
	end
	for _, same in ipairs({ "album -85", "album +10", "accent -20 @40", "#1b1e24" }) do
		test.equal(tone.write(assert(tone.parse(same))), same)
	end
end)

test.it("colors a theme from the cover", function()
	local fs = require("fs")
	local paths = require("beat.paths")
	local folder = os.tmpname()
	os.remove(folder)
	local before = paths.directory
	paths.directory = function() return folder end
	fs.mkdirAll(folder .. "/themes")
	fs.write(folder .. "/themes/sleeve.json", [[{ "colors": { "bg": "album -80", "accent": "album", "menu": "accent -50" } }]])

	local tone = require("beat.app.services.appearance.tone")
	-- The setting's accent is another one: the theme's own is what counts.
	local service = appearance("file:sleeve", "lime", 1)
	local on = assert(service.on)
	test.truthy(service:setAlbumColour("#aa5500"))
	test.equal(service.theme.colors.bg, "#221100")
	test.equal(service.theme.colors.accent, "#aa5500")
	test.equal(service.theme.colors.menu, "#552b00")
	test.equal(service.theme.colors.button, service.theme.colors.hover, "one that is not said is the one it follows")

	-- A copy, and a change, keep what a color was said to be.
	on.themeColor(service, { type = "themeColor", token = "hover", value = "album -60" })
	on.accent(service, { type = "accent", name = "album +20" })
	test.equal(tone.describe(assert(assert(service.file).tones.hover)), "Cover, 60% darker")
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

test.it("gives a part of the app the corners and lines its theme says", function()
	local files = require("beat.app.services.appearance.files")
	local themes = require("beat.app.services.appearance.theme")
	local made = files.parse("parts.json", '{"corners": "square", "border": 1, "density": "compact", "font": "Some Font", "buttons": {"corners": "soft", "border": 4}, "play": {"corners": 0}, "covers": {"corners": "theme"}}')
	test.equal(made.problem, nil)
	themes.setFiles({ made })
	local current = themes.new("file:parts", "lime", 2)
	themes.setFiles({})
	test.equal(current:radius("sm"), 0)
	test.equal(current:radius("sm", "buttons"), 12)
	test.equal(current:radius("sm", "covers"), 0, "what is left to the theme is the theme's")
	test.equal(current:radius("circle"), 999)
	test.equal(current:radius("circle", "play"), 0)
	test.equal(current:radius("full", "controls"), 0)
	test.equal(current:stroke("cards"), 2)
	test.equal(current:stroke("buttons"), 8)
	test.equal(current:space(50), 80)
	test.equal(current:px(50), 100, "what is not room stays as big as it is")
	test.equal(current.fontFamily, "Some Font")
	themes.missingFonts["Some Font"] = true
	test.equal(themes.new("night", "lime", 1, { font = "Some Font" }).fontFamily, "Quicksand", "one that is not there is beat's own")
	themes.missingFonts["Some Font"] = nil

	test.equal(files.parse("a.json", '{"play": {"border": 2}}').problem, '"play" has no border')
	test.equal(files.parse("a.json", '{"menus": {"corners": "bent"}}').problem, 'The corners of "menus" should be square, soft, round or a number')
	test.equal(files.parse("a.json", '{"menus": 3}').problem, '"menus" should be a list like { "corners": 0 }')
end)

test.it("keeps a font, the spacing and the style of a part in the theme's own file", function()
	local files = require("beat.app.services.appearance.files")
	local service = appearance("night", "lime", 1)
	local on = assert(service.on)
	on.themeFont(service, { type = "themeFont", name = "Inter" })
	test.equal(service.settings.values.font, "Inter", "the built-in themes share it")
	on.createTheme(service)
	local file = assert(service.file)
	on.themeFont(service, { type = "themeFont", name = "Some Wide Font", size = 0.8 })
	on.density(service, { type = "density", value = 1.2 })
	on.themePart(service, { type = "themePart", part = "menus", key = "corners", value = 0 })
	on.themePart(service, { type = "themePart", part = "menus", key = "border", value = 4 })
	on.themePart(service, { type = "themePart", part = "covers", key = "corners", value = 2 })
	on.themePart(service, { type = "themePart", part = "covers", key = "corners" })
	test.equal(service.theme:radius("md", "covers"), service.theme:radius("md"))
	service:flush()

	local read = files.parse(file.file, assert(fs.read(files.folder() .. "/" .. file.file)))
	test.equal(read.problem, nil)
	test.equal(read.font, "Some Wide Font")
	test.equal(read.fontSize, 0.8)
	test.equal(read.density, 1.2)
	test.equal(read.parts.menus?.corners, 0)
	test.equal(read.parts.menus?.border, 4)
	test.equal(read.parts.covers, nil)
	test.equal(service.settings.values.font, "Inter")

	-- A copy of it has all of that too.
	on.createTheme(service)
	test.equal(service.file?.parts.menus?.border, 4)
	test.equal(service.theme.fontFamily, "Some Wide Font")
end)

test.it("reads a color that is several, and says what is wrong with one", function()
	local gradient = require("beat.app.services.appearance.gradient")
	local files = require("beat.app.services.appearance.files")
	local stops = assert(gradient.parse("#ffffff > #808080 50% > album -20 50% > #000000"))
	test.equal(#stops, 4)
	test.equal(assert(stops[1]).at, 0)
	test.equal(assert(stops[3]).at, 0.5)
	test.equal(assert(stops[4]).at, 1)
	test.equal(gradient.write(stops), "#ffffff > #808080 50% > album -20 50% > #000000")
	test.equal(assert(gradient.parse("#000 > #111 > #222"))[2].at, 0.5, "they lie evenly")
	local colours = gradient.colours(stops, "#ff0000", "#00ff00")
	test.equal((gradient.colourAt(colours, 0)), 255)
	test.equal(math.floor((gradient.colourAt(colours, 0.499))), 128, "the edge has nothing between its sides")
	test.equal(math.floor((gradient.colourAt(colours, 0.501))), 203)
	for _, bad in ipairs({ "#000000", "#000 >", "> #000", "#000 > purple", "#000 > #111 > #222 > #333 > #444 > #555 > #666" }) do
		test.equal(gradient.parse(bad), nil)
	end
	test.equal(files.parse("a.json", '{"colors": {"text": "#000 > #fff"}}').problem, '"text" can only be one color')
	test.equal(files.parse("a.json", '{"colors": {"bar": "#000 > nothing"}}').problem, '"bar" is not a color like #1b1e24 or album -80')
end)

test.it("fills with a gradient, and follows the cover with it", function()
	local service = appearance("night", "lime", 1)
	local on = assert(service.on)
	on.createTheme(service)
	on.themeColor(service, { type = "themeColor", token = "surface", value = "album +20 > album -40" })
	on.themeColor(service, { type = "themeColor", token = "button", value = "#404040 > #202020" })
	test.truthy(service.theme.gradients.surface ~= nil)
	test.truthy(assert(assert(service.theme.gradients.buttonHover)[1]).r > 64, "a button is lighter under the pointer")
	local before = assert(assert(service.theme.gradients.surface)[2]).r
	test.truthy(service:setAlbumColour("#804020"), "a gradient made of the cover turns with it")
	test.notEqual(assert(assert(service.theme.gradients.surface)[2]).r, before)
	on.themeColor(service, { type = "themeColor", token = "surface", value = "#123456" })
	test.equal(service.theme.gradients.surface, nil)
	test.equal(service.theme.colors.surface, "#123456")
	service:flush()
	test.equal(service.file?.said.button, "#404040 > #202020")
end)

test.it("shows a picture through its parts, each as much as it says", function()
	local files = require("beat.app.services.appearance.files")
	local themes = require("beat.app.services.appearance.theme")
	local Backdrop = require("beat.app.services.appearance.backdrop")
	for _, name in ipairs({ "../secret.png", "/etc/passwd.png", "C:\\\\a.png", "pictures/../../a.png", "other/deep/a.png" }) do
		test.equal(files.parse("a.json", '{"picture": "' .. name .. '"}').picture, nil)
	end
	local made = files.parse("sea.json", '{"picture": "pictures/sea.png", "glass": 0, "glassPage": 90, "pictureBlur": 20}')
	test.equal(made.problem, nil)
	themes.setFiles({ made })
	local current = themes.new("file:sea", "lime", 1)
	test.falsy(current:isOpen(), "it is solid until the picture is there")
	themes.hasPicture = true
	test.truthy(current:isOpen())
	test.equal(current:through("bg"), 0.9)
	test.equal(current:through("sidebar"), 0)
	test.equal(#current:ground("bg"), 9)
	themes.hasPicture = false
	themes.setFiles({})

	local wide = Backdrop.part(2000, 1000, 1000, 1000)
	test.equal(wide.u0, 0.25, "a wide picture loses its sides")
	test.equal(wide.v1, 1)
	local tall = Backdrop.part(1000, 2000, 1000, 1000)
	test.equal(tall.v0, 0.25)
end)

test.it("a gradient can go across, and keeps that when it is written", function()
	local gradient = require("beat.app.services.appearance.gradient")
	local stops = assert(gradient.parse("across #112233 > #445566"))
	test.equal(gradient.isAcross(stops), true)
	test.equal(gradient.isAcross(gradient.colours(stops, "#ffffff", "#ffffff")), true)
	test.equal(gradient.write(stops), "across #112233 > #445566")
	test.equal(gradient.isAcross(assert(gradient.parse("#112233 > #445566"))), false)
	test.equal(gradient.parse("across #112233"), nil)
end)

test.it("gives a part light and shadow instead of its lines", function()
	local files = require("beat.app.services.appearance.files")
	local themes = require("beat.app.services.appearance.theme")
	local made = files.parse("old.json", '{"border": 2, "buttons": {"edge": "raised"}, "fields": {"edge": "sunken"}, "panels": {"edge": "raised", "gap": 5}, "colors": {"edgeLight": "#ff000080"}}')
	test.equal(made.problem, nil)
	themes.setFiles({ made })
	local current = themes.new("file:old", "lime", 1)
	themes.setFiles({})
	test.equal(assert(current:edge("buttons")).isSunken, false)
	test.equal(assert(current:edge("buttons")).light.r, 1)
	test.equal(assert(current:edge("fields")).isSunken, true)
	test.equal(current:edge("cards"), nil)
	test.equal(current:stroke("buttons"), 0)
	test.equal(current:stroke("cards"), 2)
	test.equal(files.parse("a.json", '{"buttons": {"gap": 2}}').problem, '"buttons" has no gap')
	test.equal(files.parse("a.json", '{"covers": {"edge": "raised"}}').problem, 'The edge of "covers" should be raised, sunken or flat')
end)

test.it("keeps the icons and the lists of a theme, and takes no folder outside of its own", function()
	local files = require("beat.app.services.appearance.files")
	local themes = require("beat.app.services.appearance.theme")
	local made = files.parse("i.json", '{"icons": "pixels", "iconTint": false, "compactLists": true}')
	test.equal(made.problem, nil)
	themes.setFiles({ made })
	local current = themes.new("file:i", "lime", 1)
	themes.setFiles({})
	test.equal(current.icons, "pixels")
	test.equal(current.iconTint, false)
	test.equal(current.compactLists, true)
	test.equal(themes.new("night", "lime", 1).compactLists, false)
	for _, folder in ipairs({ "../elsewhere", "/etc", "a/b/c" }) do
		local wrong = files.parse("i.json", '{"icons": "' .. folder .. '"}')
		test.equal(wrong.icons, nil)
		test.equal(wrong.problem, '"icons" should be the name of a folder or a font in the themes folder')
	end

	-- A finger has as much room as before.
	local metrics = require("beat.app.components.helpers.metrics")
	test.equal(metrics.trackRowHeight(current, true), 64)
	test.truthy(metrics.trackRowHeight(current, false) < 48)
end)

test.it("keeps what the small preview of the skin editor draws with for as long as the skin it is of", function()
	local Backdrop = require("beat.app.services.appearance.backdrop")
	local themes = require("beat.app.services.appearance.theme")
	local current = themes.new("night", "lime", 1)
	local released = 0
	local app = {
		services = { appearance = { theme = current, screenChanged = function() end } },
		assets = { upload = function() return {} end, release = function() released = released + 1 end }
	}
	local backdrop = Backdrop.new({ app = app --[[@as beat.App]] })
	backdrop:step(0)
	local colours = { { r = 1, g = 2, b = 3, a = 255, at = 0 }, { r = 9, g = 9, b = 9, a = 255, at = 1 } } --[[@as beat.GradientColour[] ]]
	local small = themes.scaled(themes.scaled(current, 0.5), 0.5)
	assert(backdrop:strip(small, colours, 1))
	backdrop:step(10)
	test.equal(released, 0)
	-- And not longer than that.
	app.services.appearance.theme = themes.new("day", "lime", 1)
	backdrop:step(20)
	backdrop:step(30)
	test.equal(released, 1)
	backdrop:close()
end)

test.it("draws as many bars small as it does large", function()
	local themes = require("beat.app.services.appearance.theme")
	local layout = require("beat.app.components.spectrum_background").layout
	local current = themes.new("night", "lime", 1)
	for _, factor in ipairs({ 0.4, 0.47, 0.6 }) do
		local large, small = layout(current, 1400, false, false), layout(themes.scaled(current, factor), 1400 * factor, false, false)
		test.truthy(math.abs(large - small) <= large * 0.12, factor .. ": " .. large .. " and " .. small)
	end
end)

test.it("a skin can be without a layout for phones", function()
	local files = require("beat.app.services.appearance.files")
	local themes = require("beat.app.services.appearance.theme")
	local metrics = require("beat.app.components.helpers.metrics")
	local platform = require("beat.platform")
	local Appearance = require("beat.app.services.appearance")
	local made = files.parse("old.json", '{"mobile": false}')
	test.equal(made.problem, nil)
	themes.setFiles({ made })
	local current, usual = themes.new("file:old", "lime", 1), themes.new("night", "lime", 1)
	themes.setFiles({})
	---@param of beat.Theme
	local function isMobile(of) return metrics.mobile({ services = { appearance = { theme = of }, settings = { values = {} } } } --[[@as beat.App]], 400) end
	test.equal(isMobile(current), false)
	test.equal(isMobile(usual), true)
	test.equal(Appearance.usable(made), true)
	local real = platform.android
	platform.android = true
	test.equal(Appearance.usable(made), false)
	test.equal(Appearance.usable(files.parse("new.json", "{}")), true)
	platform.android = real
end)
