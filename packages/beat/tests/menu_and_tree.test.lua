-- The menu bar and the tree of the library, which a skin can have: that they are where they are said to be, that a
-- branch opens and leads somewhere, and that the menus go from one to the next.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local wonderland = require("wonderland")
local element = require("wonderland.element")
local paths = require("beat.paths")
local App = require("beat.app")
local Library = require("beat.music.library")
local widgets = require("beat.app.services.appearance.widgets")
local places = require("beat.app.components.chrome.bar_places")
local model = require("beat.app.services.settings.model")

local configDirectory = os.tmpname() .. "-beat-tree"
os.remove(configDirectory)
fs.mkdirAll(configDirectory .. "/themes")
local realDirectory = paths.directory
paths.directory = || -> configDirectory
test.afterAll(function()
	paths.directory = realDirectory
	fs.rmdir(configDirectory)
end)
test.afterEach(function()
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
	App.layoutPlugin = nil
	fs.delete(paths.file("settings.json"))
end)

local canRender = (pcall(function()
	wonderland.headless.new(function() return wonderland.div() end, { width = 8, height = 8 }):close()
end))

---@return beat.Library
local function music()
	local library = Library.new("/music")
	local at = 0
	---@param album string
	---@param artist string
	---@param year number?
	---@param genre string?
	local function add(album, artist, year, genre)
		at = at + 1
		library:add(
			{ tags = { title = "Song " .. at, artist = artist, album = album, albumArtist = artist, date = year ~= nil and tostring(year) or nil, genre = genre, track = 1 }, duration = 100, format = "flac", sampleRate = 44100, channels = 2, hasPicture = false } --[[@as beat.TrackInfo]],
			{ path = "/music/" .. album .. "/1.flac", dir = "/music/" .. album, name = "1.flac", ext = "flac", modifyTime = at } --[[@as beat.ScanEntry]]
		)
	end
	add("Blue", "Zoe", 2001, "Rock; Pop")
	add("Red", "Ann", 1999, "rock")
	add("Green", "émile", 2001, nil)
	add("Odd", "Ann", nil, "Jazz")
	library:finish()
	return library
end

---@param albums beat.Album[]
---@return string
local function titles(albums)
	local list = {}
	for at, album in ipairs(albums) do list[at] = album.title end
	return table.concat(list, " ")
end

test.it("knows the genres and the years there are, and what is of one", function()
	App:init({ scan = false })
	local service = App.services.library
	service.current = music()
	test.equal(table.concat(service:genres(), "|"), "Jazz|Pop|Rock", "each once, however it is written")
	test.equal(table.concat(service:years(), "|"), "2001|1999")
	test.equal(titles(service:some("title", "genre", "Rock")), "Blue Red")
	test.equal(titles(service:some("title", "genre", "Pop")), "Blue")
	test.equal(titles(service:some("title", "year", 2001)), "Blue Green")
	test.equal(titles(service:some("title", "year", 1900)), "")
	test.equal(titles(service:some("recent", "recent")), "Odd Green Red Blue")
	local first = service:some("title", "year", 2001)
	test.truthy(service:some("title", "year", 2001) == first, "asked again it is the same list")
end)

test.it("reads and writes them, and says what is wrong", function()
	local problem ---@type string?
	local function wrong(text) problem = problem or text end
	local made = assert(widgets.parse({ left = { { widget = "menu", menus = { "file", "help" } } } }, wrong, "topbarLayout"))
	test.equal(problem, nil)
	local text = widgets.write(made)
	test.truthy(text:find('"menus": ["file", "help"]', 1, true))
	for _, said in ipairs({ { "file", "file" }, { "nothing" }, {} }) do
		problem = nil
		widgets.parse({ left = { { widget = "menu", menus = said } } }, wrong, "topbarLayout")
		test.truthy(problem)
	end
	problem = nil
	widgets.parse({ left = { "tree" } }, wrong, "topbarLayout")
	test.truthy(problem, "a tree is for the sidebar")
	-- The settings are in the tools, so a skin with those needs no button for them.
	test.truthy(widgets.isSettings({ widget = "menu" }))
	test.falsy(widgets.isSettings({ widget = "menu", menus = { "file" } }))
end)

test.it("gives the tree all the room that is left", function()
	App:init({ scan = false })
	local theme = App.services.appearance.theme
	for _, height in ipairs({ 300, 700, 1400 }) do
		local placed = places.column(theme, 240, height, { top = { { widget = "logo" }, { widget = "tree" } }, bottom = { { widget = "volume" } } }, {})
		local tree, volume ---@type beat.BarPlace?, beat.BarPlace?
		for _, place in ipairs(placed.list) do
			if place.widget.widget == "tree" then tree = place elseif place.widget.widget == "volume" then volume = place end
		end
		local gap = assert(volume).y - (assert(tree).y + assert(tree).height)
		test.truthy(gap >= 0 and gap <= 1, "down to what is under it: " .. gap)
	end
end)

test.it("keeps which branches are open", function()
	App:init({ scan = false })
	App:act({ type = "treeToggle", name = "years" })
	App:act({ type = "treeToggle", name = "artists" })
	test.equal(table.concat(App.services.settings.values.treeOpen, ","), "years")
	App.services.settings:flush()
	require("beat.files").drain()
	test.equal(table.concat(model.load().treeOpen, ","), "years")
end)

---@param screen wonderland.Headless
---@param value string
---@return { x: number, y: number }?
local function find(screen, value)
	local ctx = screen.layoutPlugin.contexts[screen.window]
	local tree, root = assert(ctx?.screen), assert(ctx?.root)
	local found
	---@param index number
	---@param parentX number
	---@param parentY number
	local function walk(index, parentX, parentY)
		local node = tree:node(index)
		local x, y = parentX + node.x, parentY + node.y
		local shown = element.pointers[node.element]
		if shown ~= nil and element.textOf(shown) == value then found = found or { x = x + math.min(node.width / 2, 10), y = y + node.height / 2 } end
		for child = 0, node.childCount - 1 do
			local at = tree.childIndices[node.firstChild + child - 1]
			if at ~= nil then walk(at, x, y) end
		end
	end
	walk(root, 0, 0)
	return found
end

---@return wonderland.Headless
---@return fun(value: string)
local function screenOf()
	fs.write(paths.file("themes") .. "/old.json", [[{
		"name": "Old",
		"topbarLayout": { "left": ["menu"], "right": ["search"] },
		"sidebarLayout": { "top": ["tree"] }
	}]])
	fs.write(paths.file("settings.json"), '{ "theme": "file:old", "treeOpen": [] }')
	App:init({ scan = false })
	App.services.library.current = music()
	App.services.settings.values.root = configDirectory
	App.navigator.page = App.navigator:pageFor({ kind = "home" })
	local screen = wonderland.headless.new(function(window, assets)
		App.window, App.assets = window, assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 800, onMessage = function(message) App:act(message) end })
	App.layoutPlugin = screen.layoutPlugin
	local function settle()
		for _ = 1, 30 do
			App.services.motion:step(wonderland.time.now())
			require("threading").sleep(8)
		end
		screen:draw()
		screen:draw()
	end
	settle()
	return screen, function(value)
		local there = assert(find(screen, value), "nothing says " .. value)
		screen:click(there.x, there.y)
		settle()
	end
end

test.it("reads and writes a scroll bar of a skin's own", function()
	local files = require("beat.app.services.appearance.files")
	local made = files.parse("a.json", '{ "scrollbars": { "width": 18, "arrows": true, "edge": "flat" }, "images": { "scrollThumb": "a.png" } }')
	test.equal(made.problem, nil)
	test.equal(made.parts.scrollbars?.width, 18)
	test.equal(made.parts.scrollbars?.arrows, true)
	test.equal(files.parse("a.json", '{ "scrollbars": { "width": 400 } }').parts.scrollbars?.width, 28)
	test.equal(files.parse("a.json", '{ "scrollbars": { "width": "theme", "arrows": "theme" } }').problem, nil, "what the editor writes for one that says nothing any more")
	test.truthy(files.parse("a.json", '{ "scrollbars": { "arrows": 3 } }').problem)
	test.truthy(files.parse("a.json", '{ "scrollbars": { "width": "wide" } }').problem)
	test.truthy(files.parse("a.json", '{ "buttons": { "gap": 3 } }').problem)
end)

test.skipIf(not canRender)("a page scrolls by the arrows of a skin's bar, in a frame or not", function()
	for _, gap in ipairs({ 0, 6 }) do
		fs.write(paths.file("themes") .. "/bars.json", '{ "name": "Bars", "scrollbars": { "width": 20, "arrows": true }, "panels": { "edge": "raised", "gap": ' .. gap .. " } }")
		fs.write(paths.file("settings.json"), '{ "theme": "file:bars" }')
		App:init({ scan = false })
		App.services.library.current = music()
		App.services.settings.values.root = configDirectory
		App.navigator.page = App.navigator:pageFor({ kind = "settings" })
		local screen = wonderland.headless.new(function(window, assets)
			App.window, App.assets = window, assets
			App.services.covers:use(assets)
			return require("beat.app.shell").view(App, window)
		end, { width = 1200, height = 700, onMessage = function(message) App:act(message) end })
		App.layoutPlugin = screen.layoutPlugin
		screen:draw()
		screen:draw()
		local metrics = require("beat.app.components.helpers.metrics")
		local scroll, x = App.services.scroll, 1200 - gap - 10
		local bottom = metrics.topbarHeight(App, 1200) + gap + metrics.viewportHeight(App, 1200, 700)
		test.truthy((scroll:limit("settings") or 0) > 0)
		screen:click(x, bottom - 8)
		test.truthy((scroll.targets.settings or 0) > 0, "down by the lower one")
		screen:click(x, metrics.topbarHeight(App, 1200) + gap + 8)
		test.equal(scroll.targets.settings, 0, "and back by the upper one")
		screen:close()
		App.services.playback.player:close()
		App.layoutPlugin = nil
	end
end)

test.skipIf(not canRender)("a branch opens, and what is in it leads to those albums", function()
	local screen, press = screenOf()
	test.falsy(find(screen, "2001"))
	press("Years")
	press("2001")
	local page = App.navigator.page
	test.equal(page.kind, "library")
	test.equal(page.value, 2001)
	test.truthy(find(screen, "2 albums, 2 tracks"))
	press("Genres")
	press("Jazz")
	test.equal(App.navigator.page.value, "Jazz")
	test.truthy(find(screen, "1 album, 1 track"))
	App:act({ type = "back" })
	test.equal(App.navigator.page.value, 2001, "each is a page of its own to go back to")
	local saved = App.registry:page("library").save(App, App.navigator.page)
	test.equal(App.navigator:savedRoute(saved)?.value, 2001, "and the next launch opens it")
	press("Artists")
	press("émile")
	test.equal(App.navigator.page.kind, "artist")
	press("Artists")
	test.falsy(find(screen, "Ann"))
	screen:close()
end)

test.skipIf(not canRender)("the menus open under their names and one leads to the next", function()
	local screen, press = screenOf()
	press("View")
	test.truthy(App:overlay("menu_bar"))
	local entry, title = assert(find(screen, "Library as a list")), assert(find(screen, "View"))
	test.truthy(math.abs(entry.x - title.x) < 60 and entry.y > title.y and entry.y - title.y < 200, "right under it")
	local help = assert(find(screen, "Help"))
	screen:event({ name = "mouseMove", window = screen.window, x = help.x, y = help.y })
	screen:draw()
	test.truthy(find(screen, "Report a problem"), "with one open, being over another opens that")
	local modifiers = { alt = false, ctrl = false, lock = false, shift = false, super = false }
	---@param key string
	local function key(key)
		App:event({ name = "keyPress", window = screen.window, key = key, modifiers = modifiers } --[[@as beat.AppEvent]])
		screen:draw()
	end
	key("right")
	test.truthy(find(screen, "Open folder…"), "around the end")
	key("left")
	key("left")
	test.truthy(find(screen, "Edit this skin"))
	key("up")
	key("return")
	test.equal(App.navigator.page.kind, "settings", "the last of the tools")
	test.falsy(App:overlay("menu_bar"))
	press("View")
	press("Library as a list")
	test.equal(App.services.settings.values.view, "list")
	press("Play")
	key("escape")
	test.falsy(App:overlay("menu_bar"))
	screen:close()
end)
