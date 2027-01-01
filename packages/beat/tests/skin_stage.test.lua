-- A skin that draws whole pages: what it says can be pressed does that and nothing else, and there is always a way back.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local jit = require("jit")
local App = require("beat.app")
local paths = require("beat.paths")
local stage = require("beat.app.stage")
local files = require("beat.app.services.appearance.files")
local state = require("beat.app.services.appearance.script_state")

local it = jit.arch == "wasm32" and test.skip or test.it
local SCRIPT = [[
function draw(v)
	press(0, 0, 100, 100, "album", 7)
	press(50, 50, 20, 20, "seek")
	press(200, 0, 50, 50, "deleteAlbum", 7)
	press(300, 0, 10, 10, "settings")
	if key() == "down" then print("down") end
	print(scroll(), v.app.stage, v.search.query)
end
]]

it("tells where can be pressed, and refuses what makes no sense", function()
	local handle = assert(state.new("a.lua", 'function draw() print(press(0, 0, 9, 9, "next")) press(5, 5, -1, 4, "next") press(0, 0, 9, 9, ("x"):rep(40)) press(1, 1, 4, 4, "play", 12) enter() end'))
	local frame = state.frame()
	frame.width, frame.height, frame.right, frame.bottom, frame.mouseX, frame.mouseY, frame.mouseInside = 50, 50, 50, 50, 3, 3, 1
	test.truthy(state.draw(handle, frame) >= 0)
	test.equal(state.said(handle), "true\n")
	test.equal(state.zones(handle), 2)
	test.deepEqual(state.zone(handle, 1), { x = 1, y = 1, width = 4, height = 4, action = "play", value = 12 })
	test.equal(state.enter(handle).action, "play")
	state.free(handle)
	local many = assert(state.new("b.lua", 'function draw() for i = 1, 5000 do press(0, 0, 9, 9, "next") end end'))
	test.truthy(state.draw(many, frame) >= 0)
	test.equal(state.zones(many), 512)
	state.free(many)
end)

test.it("a skin says which pages, and the settings are never one of them", function()
	local file = files.parse("a.json", '{ "stage": { "file": "a/b.lua", "pages": ["home", "settings"] } }')
	test.deepEqual(file.stage, { file = "a/b.lua", pages = { home = true } })
	test.truthy(file.problem ~= nil)
	test.equal(files.parse("a.json", '{ "stage": { "file": "a/b.txt", "pages": ["home"] } }').stage, nil)
end)

it("only what is known is done, where it was pressed and not dragged", function()
	fs.mkdirAll(paths.file("themes") .. "/world")
	fs.write(paths.file("themes") .. "/world/a.lua", SCRIPT)
	fs.write(paths.file("themes") .. "/world.json", '{ "name": "World", "stage": { "file": "world/a.lua", "pages": ["home", "search"] } }')
	App:init({ scan = false })
	App.services.appearance:readFiles()
	App:act({ type = "theme", name = "file:world" })
	local library = { albums = {}, tracks = { {} }, artists = {}, albumById = { [7] = { id = 7, title = "a", artist = "b", tracks = {} } }, version = 1, forgetSearch = function() end, search = function() return {}, {}, {} end }
	local was, scan = App.services.library.current, App.services.scan.needsFolder
	App.services.library.current, App.services.scan.needsFolder = library, function() return false end
	local window = { width = 1200, height = 800 }
	App.navigator:go({ kind = "home" })
	test.equal(stage.of(App, window), "home")
	App.navigator:go({ kind = "settings" })
	test.equal(stage.of(App, window), nil)
	App.navigator:go({ kind = "home" })

	local scripts = App.services.skinScripts
	scripts:drawer("world/a.lua", "stage", 512)
	local handle = scripts.known["world/a.lua\0stage"].handle
	local data = require("beat.app.services.appearance.script_data")
	state.give(handle, "app", data.text({ stage = "home" }))
	state.give(handle, "search", data.text({ query = "" }))
	local frame = state.frame()
	frame.width, frame.height, frame.right, frame.bottom = 1200, 800, 1200, 800
	test.truthy(state.draw(handle, frame) >= 0)
	-- Ten wide is no button for the settings.
	test.falsy(stage.hasSettings(App, window))

	local done, act, repaint = {}, App.act, App.repaint
	App.act, App.repaint = function(_, message) done[#done + 1] = message end, function() end
	local function click(x, y, toX)
		stage.event(App, { name = "mousePress", x = x, y = y, button = 1 }, window)
		if toX ~= nil then stage.event(App, { name = "mouseMove", x = toX, y = y }, window) end
		stage.event(App, { name = "mouseRelease", x = toX or x, y = y, button = 1 }, window)
	end
	click(10, 10)
	test.deepEqual(done, { { type = "navigate", page = { kind = "album", id = 7 } } })
	done = {}
	click(10, 10, 60)
	click(210, 10)
	click(600, 600)
	test.equal(#done, 0)
	stage.event(App, { name = "mousePress", x = 10, y = 10, button = 3 }, window)
	test.equal(done[1].overlay, "menu")
	done = {}
	stage.event(App, { name = "mouseScroll", dy = -2 }, window)
	test.equal(scripts.turned, -2)

	-- Under something that is open there is nothing to press.
	App.overlays[1] = { name = "queue", state = {} }
	click(10, 10)
	test.equal(#done, 0)
	App.overlays[1] = nil

	App.act = act
	local focus = "search"
	local was_ = App.layoutPlugin
	App.layoutPlugin = { getFocusedId = function() return focus end, setFocus = function(_, _, to) focus = to end }
	local function key(name, modifiers) return stage.key(App, { name = "keyPress", key = name, modifiers = modifiers }, window) end
	-- What a field is for stays with it.
	for _, name in ipairs({ "a", "left", "home", "backspace", "space" }) do test.falsy(key(name)) end
	test.falsy(key("a", { ctrl = true }))
	test.falsy(key("down", { shift = true }))
	test.equal(focus, "search")
	test.truthy(key("down"))
	test.equal(scripts.key, "down")
	test.equal(focus, nil)
	test.truthy(key("page-down"))
	test.equal(scripts.key, "pagedown")
	App:act({ type = "search", value = "a" })
	test.equal(App.navigator.page.kind, "search")
	focus = "search"
	test.truthy(key("escape"))
	test.equal(App.services.search.query, "")
	test.equal(App.navigator.page.kind, "home")
	App.layoutPlugin = was_
	App.repaint, App.services.library.current, App.services.scan.needsFolder = repaint, was, scan
end)

it("a skin's font is there from the start", function()
	local fonts = "../beat-ui/src/assets/fonts/"
	local file = assert(fs.read(fonts .. "Icons.ttf"))
	fs.write(paths.file("themes") .. "/world/f.ttf", file)
	fs.write(paths.file("themes") .. "/lettered.json", '{ "name": "Lettered", "font": "world/f.ttf", "fonts": { "big": "world/f.ttf" } }')
	App.services.appearance:readFiles()
	App:act({ type = "theme", name = "file:lettered" })
	App.services.settings:save()
	App:init({ scan = false })
	App.services.backdrop:step(1)
	test.truthy(App.services.appearance.theme.fontFamily:match("^skin:"))
	test.truthy(App.services.appearance.theme.fonts.big ~= nil)
end)
