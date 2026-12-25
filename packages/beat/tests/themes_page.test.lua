-- Naming a theme where it is shown: a press on the name types in its place, a right click asks in a
-- dialog, and neither turns the theme on. And the artist under a track, which is the theme's to say.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local element = require("wonderland.element")
local wonderland = require("wonderland")
local paths = require("beat.paths")
local App = require("beat.app")
local files = require("beat.app.services.appearance.files")
local trackRow = require("beat.app.components.track_row")

local configDirectory = os.tmpname() .. "-beat-themes-page"
os.remove(configDirectory)
fs.mkdirAll(configDirectory .. "/themes")
local reef = configDirectory .. "/themes/reef.json"

local realDirectory = paths.directory
paths.directory = || -> configDirectory

test.afterEach(function()
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
	App.layoutPlugin = nil
	fs.delete(paths.file("settings.json"))
end)

test.afterAll(function()
	paths.directory = realDirectory
	fs.rmdir(configDirectory)
end)

local canRender = (pcall(function()
	wonderland.headless.new(function() return wonderland.div() end, { width = 8, height = 8 }):close()
end))

--- The middle of the text that says `value` on the last frame, or nothing when none does.
---@param screen wonderland.Headless
---@param value string
---@return { x: number, y: number }?
local function textCentre(screen, value)
	local ctx = screen.layoutPlugin.contexts[screen.window]
	local tree, root = ctx?.screen, ctx?.root
	if tree == nil or root == nil then return nil end
	local found
	---@param index number
	---@param parentX number
	---@param parentY number
	local function walk(index, parentX, parentY)
		local node = tree:node(index)
		local x, y = parentX + node.x, parentY + node.y
		local shown = element.pointers[node.element]
		if shown ~= nil and element.textOf(shown) == value and found == nil then
			found = { x = x + math.min(node.width / 2, 20), y = y + node.height / 2 }
		end
		for child = 0, node.childCount - 1 do
			local at = tree.childIndices[node.firstChild + child - 1]
			if at ~= nil then walk(at, x, y) end
		end
	end
	walk(root, 0, 0)
	return found
end

--- The themes page on a screen of its own, with what it asks for handed to the app as it is there.
---@return wonderland.Headless
local function themesScreen()
	fs.write(reef, [[{ "name": "Reef" }]])
	App:init({ scan = false })
	App.services.settings.values.root = configDirectory
	App.navigator.page = App.navigator:pageFor({ kind = "themes" })
	local screen = wonderland.headless.new(function(window, assets)
		App.window, App.assets = window, assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, {
		width = 1200,
		height = 900,
		onMessage = function(message) App:act(message) end
	})
	App.layoutPlugin = screen.layoutPlugin
	screen:draw()
	screen:draw()
	return screen
end

local NO_MODIFIERS = { alt = false, ctrl = false, lock = false, shift = false, super = false }

--- Presses a key in the focused field, with what it types.
---@param screen wonderland.Headless
---@param key string
---@param typed string?
local function press(screen, key, typed)
	screen:event({ name = "keyPress", window = screen.window, key = key, modifiers = NO_MODIFIERS, text = typed })
	screen:draw()
end

---@return string?
local function savedName()
	App.services.appearance:flush()
	return files.parse("reef.json", assert(fs.read(reef))).name
end

test.skipIf(not canRender)("a press on a theme's name types a new one in its place", function()
	local screen = themesScreen()
	local before = App.services.settings.values.theme
	local name = assert(textCentre(screen, "Reef"), "the theme is on the shelf")
	screen:click(name.x, name.y)
	screen:draw()
	press(screen, "s", "s")
	test.equal(savedName(), "Reefs", "what is typed is the name")
	press(screen, "return")
	test.equal(App.navigator.page.state.naming, nil, "return is done with it")
	test.truthy(textCentre(screen, "Reefs"), "and the shelf says the new one")
	test.equal(App.services.settings.values.theme, before, "naming a theme does not turn it on")

	local night = assert(textCentre(screen, "Night"))
	screen:click(night.x, night.y)
	test.equal(App.navigator.page.state.naming, nil, "a built-in theme keeps its name")
	test.equal(App.services.settings.values.theme, "night", "a press on it turns it on")
	screen:close()
end)

test.skipIf(not canRender)("leaving the field is being done with the name", function()
	local screen = themesScreen()
	local name = assert(textCentre(screen, "Reef"))
	screen:click(name.x, name.y)
	screen:draw()
	for _ = 1, 4 do press(screen, "backspace") end
	press(screen, "escape")
	test.equal(App.navigator.page.kind, "themes", "escape leaves the field and not the page")
	test.truthy(textCentre(screen, savedName() or ""), "a theme with no name typed keeps one")
	test.truthy((savedName() or ""):match("%S"))
	screen:close()
end)

test.skipIf(not canRender)("a right click on a theme asks for its name", function()
	local screen = themesScreen()
	local name = assert(textCentre(screen, "Reef"))
	screen:event({ name = "mousePress", window = screen.window, x = name.x, y = name.y - 60, button = 3 })
	screen:draw()
	test.truthy(App:overlay("theme_rename"), "anywhere on its card")
	press(screen, "s", "s")
	local cancel = assert(textCentre(screen, "Cancel"))
	screen:click(cancel.x, cancel.y)
	screen:draw()
	test.equal(savedName(), "Reef", "cancel leaves it as it was")

	App:open("theme_rename", { theme = "file:reef" })
	screen:draw()
	press(screen, "s", "s")
	press(screen, "return")
	test.falsy(App:overlay("theme_rename"))
	test.equal(savedName(), "Reefs")
	test.equal(App:open("theme_rename", { theme = "night" }), nil, "a built-in one has nothing to rename")
	screen:close()
end)

test.it("says who a track is by in every list or in none", function()
	App:init({ scan = false })
	local track = {
		id = 1, path = "/a.flac", title = "Song", artist = "Somebody", album = "Album", albumId = 1, duration = 60
	} --[[@as beat.Track]]
	local appearance = App.services.appearance
	---@param mobile boolean
	---@return boolean
	local function named(mobile)
		element.beginFrame()
		local window = { width = mobile and 400 or 1200, height = 800 } --[[@as wonderland.RenderWindow & beat.WindowCalls]]
		local stack = { trackRow.view(App, {
			track = track, index = 1, current = false, playing = false, onClick = { type = "keep" },
			width = 380, mobile = mobile, ui = App:ui(window)
		}) }
		while #stack > 0 do
			local node = assert(table.remove(stack))
			if element.textOf(node) == "Somebody" then return true end
			local child = node.childFirst
			while child ~= 0 do
				stack[#stack + 1] = element.at(child)
				child = element.at(child).nextSibling
			end
		end
		return false
	end
	test.falsy(named(false), "not until it is asked for")
	test.falsy(named(true), "on a phone as on a desk")
	App:act({ type = "trackArtists", value = true })
	test.truthy(named(false))
	test.truthy(named(true))
	test.truthy(appearance.theme.trackArtists)
end)

test.it("is never larger than a phone has room for", function()
	local platform = require("beat.platform")
	local largest = platform.maxScale
	App:init({ scan = false })
	local appearance = App.services.appearance
	App:act({ type = "uiScale", value = 1.25 })
	test.equal(appearance.theme.scale, 1.25 * platform.screen().density)
	-- Settings from a computer, or from before there was a limit.
	platform.maxScale = 1
	App:act({ type = "uiScale", value = 1.25 })
	test.equal(appearance.theme.scale, platform.screen().density)
	test.equal(appearance:scaleChoice(), 1)
	platform.maxScale = largest
	App:act({ type = "uiScale", value = 1 })
	App.services.playback.player:close()
end)
