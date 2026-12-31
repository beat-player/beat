-- Lists with one line for each thing, and icons a skin draws itself.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local wonderland = require("wonderland")
local elements = require("wonderland.element")
local style = require("wonderland.style")
local paths = require("beat.paths")
local platform = require("beat.platform")
local Library = require("beat.music.library")
local Taxonomy = require("beat.app.services.collections.taxonomy")
local Queue = require("beat.app.services.playback.queue")
local App = require("beat.app")

local configDirectory = os.tmpname() .. "-beat-skin-lists"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)
local realDirectory, realNow, realScreen = paths.directory, wonderland.time.now, platform.screen
paths.directory = || -> configDirectory
local now = 1000
wonderland.time.now = || -> now

test.afterEach(function()
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
	App.layoutPlugin = nil
	platform.screen = realScreen
	fs.delete(paths.file("settings.json"))
end)
test.afterAll(function()
	paths.directory, wonderland.time.now = realDirectory, realNow
	fs.rmdir(configDirectory)
end)

local canRender = (pcall(function()
	wonderland.headless.new(function() return wonderland.div() end, { width = 8, height = 8 }):close()
end))

---@return beat.Library
local function fixture()
	local library = Library.new("/beat-fixtures")
	for at = 1, 12 do
		local dir = "/beat-fixtures/Artist/Album " .. at
		library:add({
			format = "FLAC", sampleRate = 44100, channels = 2, duration = 180, hasPicture = false,
			tags = { title = "Song " .. at, artist = "Artist", album = "Album " .. at, albumArtist = "Artist", track = 1 }
		}, { path = dir .. "/1.flac", dir = dir, name = "1.flac", ext = "flac" }, nil)
	end
	library:finish()
	return library
end

---@param width number
---@param height number
---@param density number?
---@return wonderland.Headless
---@return beat.Library
local function open(width, height, density)
	if density ~= nil then platform.screen = function() return { density = density, top = 60, bottom = 40 } end end
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	local library = fixture()
	App.services.library.current = library
	App.services.scan.job = nil
	App.services.collections.taxonomy = Taxonomy.new()
	App.services.collections.save = function() end
	App.services.playback.player.queue = Queue.new(library.tracks, 1)
	App.navigator.page = App.navigator:pageFor({ kind = "library" })
	local screen = wonderland.headless.new(function(window, assets)
		App.window, App.assets = window, assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = width, height = height, onMessage = function(message) App:act(message) end })
	App.layoutPlugin, App.window = screen.layoutPlugin, screen.window
	screen:draw()
	App.services.appearance.theme.styleCache = nil
	screen:draw()
	return screen, library
end

--- Lets time pass a frame at a time, as the window loop does.
---@param screen wonderland.Headless
---@param seconds number
---@param each fun()?
local function pass(screen, seconds, each)
	for _ = 1, math.max(1, math.floor(seconds * 60 + 0.5)) do
		now = now + 1 / 60
		App:tick(now, screen.window)
		screen:draw()
		if each ~= nil then each() end
	end
end

--- Every box on the last frame, with where it is.
---@param screen wonderland.Headless
---@param each fun(element: wonderland.Element, x: number, y: number, width: number, height: number)
local function boxes(screen, each)
	local ctx = assert(screen.layoutPlugin.contexts[screen.window])
	local tree, root = assert(ctx.screen), assert(ctx.root)
	---@param index number
	---@param parentX number
	---@param parentY number
	local function walk(index, parentX, parentY)
		local node = tree:node(index)
		local x, y = parentX + node.x, parentY + node.y
		local element = elements.pointers[node.element]
		if element ~= nil then each(element, x, y, node.width, node.height) end
		for child = 0, node.childCount - 1 do
			local at = tree.childIndices[node.firstChild + child - 1]
			if at ~= nil then walk(at, x, y) end
		end
	end
	walk(root, 0, 0)
end



---@param screen wonderland.Headless
---@param value string
---@return { x: number, y: number }?
local function textAt(screen, value)
	local found
	boxes(screen, function(element, x, y, width, height)
		if elements.textOf(element) == value then found = { x = x + math.min(width / 2, 20), y = y + height / 2 } end
	end)
	return found
end

if canRender then
	test.it("sorts a compact library by the name of a column that is pressed", function()
		local screen = open(1280, 720)
		local values = App.services.settings.values
		values.view, values.sort = "list", "title"
		screen:draw()
		test.equal(textAt(screen, "Length"), nil, "there are no columns to name otherwise")

		App:act({ type = "compactLists", value = true })
		screen:draw()
		local year = assert(textAt(screen, "Year"))
		local first, second = assert(textAt(screen, "Album 1")), assert(textAt(screen, "Album 10"))
		test.truthy(first.y > year.y, "the names are above the rows")
		test.equal(second.y - first.y, require("beat.app.components.helpers.metrics").compactRowHeight(App.services.appearance.theme))
		screen:click(year.x, year.y)
		test.equal(values.sort, "year")
		screen:draw()
		local length = assert(textAt(screen, "Length"))
		screen:click(length.x, length.y)
		test.equal(values.sort, "year", "what it can't be sorted by does nothing")
		screen:close()
	end)

	test.it("draws an icon the skin has, beat's own where it has none, and gives them back", function()
		local screen = open(1280, 720)
		local icon = require("beat-ui.icon")
		local folder = configDirectory .. "/themes/pixels"
		fs.mkdirAll(folder)
		assert(fs.write(folder .. "/home.png", assert(fs.read("tests/fixtures/cover.png"))))
		fs.write(folder .. "/search.png", "not a picture")
		fs.write(configDirectory .. "/themes/pix.json", '{ "icons": "pixels" }')
		local service = App.services.appearance
		service:readFiles()
		App:act({ type = "theme", name = "file:pix" })
		pass(screen, 0.1)
		local drawn = assert(icon.drawn)
		test.equal(drawn("library", 20, "#ffffff"), nil)
		local icons = App.services.skinIcons
		for _ = 1, 200 do
			pass(screen, 0.02)
			if icons.reading == nil and icons.wanted[1] == nil then break end
			require("threading").sleep(5)
		end
		drawn = assert(icon.drawn)
		local size = assert(next(assert(icons.known.home)))
		test.truthy(assert(icons.known.home[size]).asset ~= nil)
		test.truthy(drawn("home", size, "#ffffff") ~= nil)
		test.equal(drawn("search", assert(next(assert(icons.known.search))), "#ffffff"), nil, "one that can't be read is beat's own")

		App:act({ type = "theme", name = "night" })
		pass(screen, 0.1)
		test.equal(icon.drawn, nil)
		pass(screen, 1.5)
		test.equal(#icons.old, 0)
		screen:close()
	end)

	test.it("draws the icons a skin's font has, and says when it is not one", function()
		local icon = require("beat-ui.icon")
		local ours = assert(fs.read("../beat-ui/src/assets/fonts/Icons.ttf"))
		test.equal(icon.setFace("ours", ours), true)
		test.equal(icon.setFace("broken", "not a font"), false)
		test.equal(icon.setFace(nil), true)
	end)
end
