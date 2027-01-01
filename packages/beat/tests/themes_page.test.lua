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
---@param which number? # Of several
---@return { x: number, y: number }?
local function textCentre(screen, value, which)
	local ctx = screen.layoutPlugin.contexts[screen.window]
	local tree, root = ctx?.screen, ctx?.root
	if tree == nil or root == nil then return nil end
	local found, left = nil, which or 1
	---@param index number
	---@param parentX number
	---@param parentY number
	local function walk(index, parentX, parentY)
		local node = tree:node(index)
		local x, y = parentX + node.x, parentY + node.y
		local shown = element.pointers[node.element]
		if shown ~= nil and element.textOf(shown) == value then left -= 1 end
		if shown ~= nil and element.textOf(shown) == value and left == 0 and found == nil then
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
	App.navigator.page = App.navigator:pageFor({ kind = "settings", section = "appearance" })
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
	local card = assert(textCentre(screen, "Reef"), "the theme is in the list")
	screen:click(card.x, card.y)
	screen:draw()
	local before = App.services.settings.values.theme
	test.equal(before, "file:reef", "a press on it there turns it on")
	-- The other one is under the picture beside the list.
	local name = assert(textCentre(screen, "Reef", 2))
	test.truthy(name.x > card.x + 200)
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
	App:act({ type = "theme", name = "file:reef" })
	screen:draw()
	local name = assert(textCentre(screen, "Reef", 2))
	screen:click(name.x, name.y)
	screen:draw()
	for _ = 1, 4 do press(screen, "backspace") end
	press(screen, "escape")
	test.equal(App.navigator.page.kind, "settings", "escape leaves the field and not the page")
	test.truthy(textCentre(screen, savedName() or ""), "a theme with no name typed keeps one")
	test.truthy((savedName() or ""):match("%S"))
	screen:close()
end)

test.skipIf(not canRender)("a right click on a theme has what can be done with it", function()
	local screen = themesScreen()
	local name = assert(textCentre(screen, "Reef"))
	screen:event({ name = "mousePress", window = screen.window, x = name.x, y = name.y, button = 3 })
	screen:draw()
	test.truthy(App:overlay("menu"), "anywhere on its row")
	test.falsy(App:overlay("theme_rename"), "and nothing is asked before it is chosen")
	-- Until it is all the way out.
	for _ = 1, 30 do
		App.services.motion:step(wonderland.time.now())
		require("threading").sleep(10)
		screen:draw()
	end
	test.truthy(textCentre(screen, "Remove"))
	local rename = assert(textCentre(screen, "Rename"))
	screen:click(rename.x, rename.y)
	screen:draw()
	test.truthy(App:overlay("theme_rename"))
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

test.skipIf(not canRender)("the editor is a press or a key away", function()
	local screen = themesScreen()
	App:act({ type = "theme", name = "file:reef" })
	screen:draw()
	App:act({ type = "themesOver", custom = true, id = "day" })
	screen:draw()
	test.truthy(textCentre(screen, "Click to use it"), "the one that is pointed at is seen first")
	test.falsy(textCentre(screen, "Edit skin"))
	App:act({ type = "themesOver", custom = true })
	screen:draw()
	local edit = assert(textCentre(screen, "Edit skin"))
	screen:click(edit.x, edit.y)
	test.truthy(App:overlay("skin_editor"))
	App:act({ type = "dismiss" })
	App.navigator.page = App.navigator:pageFor({ kind = "home" })
	screen:draw()
	---@param key string
	local function keys(key) App:event({ name = "keyPress", window = screen.window, key = key, modifiers = { ctrl = true, shift = true } } --[[@as beat.AppEvent]]) end
	keys("s")
	screen:draw()
	test.truthy(App:overlay("skin_editor"), "from any page")
	test.equal(App.services.appearance.file?.id, "file:reef", "and no copy is made of one's own")
	keys("S")
	test.falsy(App:overlay("skin_editor"))
	-- One of beat's own is copied, and another is turned to first.
	App:act({ type = "editSkin", id = "day" })
	screen:draw()
	local copy = assert(App.services.appearance.file)
	test.truthy(App:overlay("skin_editor"))
	test.truthy(copy.id ~= "file:reef")
	test.falsy(App.services.appearance.theme.isDark)
	App:act({ type = "dismiss" })
	App:act({ type = "theme", name = "night" })
	fs.delete(files.folder() .. "/" .. copy.file)
	screen:close()
end)

test.skipIf(not canRender)("a hundred skins are a list that is scrolled, in which the one that is on is seen", function()
	for at = 1, 100 do fs.write(configDirectory .. ("/themes/zed%03d.json"):format(at), ('{ "name": "Zed %03d" }'):format(at)) end
	App.services.settings.values.theme = "night"
	local screen = themesScreen()
	App:act({ type = "theme", name = "file:zed050" })
	screen:draw()
	local first = assert(textCentre(screen, "Zed 050"))
	test.truthy(first.y > 0 and first.y < 900)
	test.falsy(textCentre(screen, "Zed 001"), "only what is near is made")
	test.truthy(element.count() < 900, "there are " .. element.count() .. " elements")
	App:act({ type = "scroll", key = "skins:list", to = 0 })
	screen:draw()
	test.truthy(textCentre(screen, "Zed 001"))
	test.truthy(textCentre(screen, "Yours"))
	App:act({ type = "scroll", key = "skins:list", to = 1e6 })
	screen:draw()
	test.truthy(textCentre(screen, "Night"), "and beat's own are at the end")
	App:act({ type = "theme", name = "night" })
	screen:close()
	for at = 1, 100 do fs.delete(configDirectory .. ("/themes/zed%03d.json"):format(at)) end
end)

test.skipIf(not canRender)("a skin with pictures is made one file, removed, and added again from it", function()
	local screen = themesScreen()
	local service, appearance = App.services.themeInstall, App.services.appearance
	---@param isDone fun(): boolean
	local function untilDone(isDone)
		for _ = 1, 400 do
			service:step()
			App.services.backdrop:step(wonderland.time.now())
			screen:draw()
			if isDone() then return end
			require("threading").sleep(5)
		end
		error("it took too long")
	end
	local pictures = files.folder() .. "/pictures"
	fs.mkdirAll(pictures)
	fs.write(pictures .. "/dot.png", assert(fs.read("src/assets/beat-icon-256.png")))
	App:act({ type = "theme", name = "file:reef" })
	App:act({ type = "skinImage", name = "buttons", value = { file = "pictures/dot.png", slice = { 4, 4, 4, 4 } } })
	screen:draw()
	untilDone(function() return appearance.theme:image("buttons") ~= nil end)
	test.truthy(appearance.theme:edge("buttons")?.picture)
	test.truthy(appearance.theme:edge("primary")?.tint, "the main one is that in the accent")
	test.equal(appearance.theme:edge("cards"), nil)
	screen:draw()

	service:pack(assert(appearance.file), configDirectory)
	untilDone(function() return service.worker == nil end)
	local made = configDirectory .. "/Reef.zip"
	test.truthy(fs.isfile(made))
	service:remove("file:reef")
	App:act({ type = "themeImport", path = made })
	untilDone(function() return service.worker == nil end)
	screen:draw()
	local file = assert(appearance.file)
	test.equal(file.name, "Reef")
	test.equal(file.images?.buttons?.file, "Reef/dot.png")
	test.truthy(fs.isfile(files.folder() .. "/Reef/dot.png"))
	-- A copy draws with the same pictures, so they stay for as long as there is one.
	App:act({ type = "createTheme" })
	service:remove("file:Reef")
	test.truthy(fs.isfile(files.folder() .. "/Reef/dot.png"))
	local copy = assert(appearance.file)
	test.equal(copy.images?.buttons?.file, "Reef/dot.png")
	service:remove(copy.id)
	App:act({ type = "theme", name = "night" })
	screen:draw()
	test.equal(appearance.theme:image("buttons"), nil)
	screen:close()
end)
