-- The player bar as a skin describes it: what its file may say, where each widget ends up, and that what is there works.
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

local configDirectory = os.tmpname() .. "-beat-player-bar"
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


local files = require("beat.app.services.appearance.files")
local themes = require("beat.app.services.appearance.theme")
local widgets = require("beat.app.services.appearance.widgets")
local places = require("beat.app.components.chrome.bar_places")
local metrics = require("beat.app.components.helpers.metrics")

local MEDIA = [[{
	"height": 84,
	"top": [{ "widget": "progress", "thumb": false, "thickness": 5, "color": "#5fb4ff" }],
	"left": [{ "widget": "cover", "size": 48 }, { "widget": "text", "show": "{artist} at {position}" }],
	"center": [{ "widget": "controls", "buttons": ["previous", "play", "next"], "playSize": 50 }, { "widget": "volume", "slider": "open" }],
	"right": ["open"]
}]]

---@param bar string
---@return beat.ThemeFile
local function skin(bar) return files.parse("bar.json", '{ "playerBar": ' .. bar .. " }") end

---@param bar string?
---@return beat.Theme
local function themed(bar)
	if bar == nil then return themes.new("night", "lime", 1) end
	themes.setFiles({ skin(bar) })
	local made = themes.new("file:bar", "lime", 1)
	themes.setFiles({})
	return made
end

test.it("reads a bar, and says what is wrong with one", function()
	test.equal(skin(MEDIA).problem, nil)
	local made = skin('{ "left": ["cover", "clock"], "right": ["open"] }')
	test.equal(made.problem, 'No widget called "clock"')
	test.equal(#assert(made.playerBar?.left), 1, "the rest of it is still there")
	test.equal(skin('{ "left": [{ "widget": "cover", "show": "title" }] }').problem, 'A "cover" has no "show"')
	test.equal(skin('{ "left": [{ "widget": "text", "show": "{year}" }] }').problem, 'The "show" of a "text" is not right')
	test.equal(skin('{ "left": [{ "widget": "text", "color": "nope" }] }').problem, 'The "color" of a "text" is not right')
	test.equal(skin('{ "left": [{ "widget": "controls", "buttons": ["eject"] }] }').problem, 'The "buttons" of a "controls" is not right')
	test.equal(skin('{ "left": { "widget": "cover" } }').problem, '"left" of the player bar should be a list of widgets')
	test.equal(skin('{ "middle": [] }').problem, 'The player bar has no "middle"')
	test.equal(skin('["cover"]').problem ~= nil, true)
	local outside = skin('{ "left": [{ "widget": "picture", "file": "../../secret.png" }] }')
	test.equal(#assert(outside.playerBar?.left), 0, "a picture is one of the skin's own")
	test.equal(outside.problem ~= nil, true)
end)

test.it("does not take more widgets than there is any use for", function()
	local deep = ("{ \"widget\": \"row\", \"items\": ["):rep(60) .. ("] }"):rep(60)
	test.equal(skin('{ "left": [' .. deep .. "] }").problem, "Too many widgets in the player bar")
end)

test.it("writes a bar as it was read", function()
	local keys = [[{ "left": [{ "widget": "row", "pad": 6, "width": 300, "fill": "display", "edge": "sunken", "items": ["cover", "text"] }],
		"center": [{ "widget": "controls", "keys": true, "keyWidth": 40, "pictures": { "play": "pictures/play.png", "playPressed": "down.png" } }] }]]
	for _, layout in ipairs({ widgets.DEFAULT, assert(skin(MEDIA).playerBar), assert(skin(keys).playerBar) }) do
		local once = widgets.write(layout)
		local again = skin(once)
		test.equal(again.problem, nil)
		test.equal(widgets.write(assert(again.playerBar)), once)
	end
end)

test.it("keeps everything in the bar and off each other, however wide the window is", function()
	for _, bar in ipairs({ "", MEDIA }) do
		local theme = themed(bar ~= "" and bar or nil)
		for width = 400, 3000, 37 do
			local list = places.of(theme, width).list
			local hasControls = false
			for at, place in ipairs(list) do
				local where = place.widget.widget .. " at " .. width
				hasControls = hasControls or place.widget.widget == "controls"
				test.truthy(place.x >= 0 and place.x + place.width <= width, where .. " is in the window")
				for other = at + 1, #list do
					local next = assert(list[other])
					local apart = place.x + place.width <= next.x or next.x + next.width <= place.x
						or place.y + place.height <= next.y or next.y + next.height <= place.y
					test.truthy(apart, where .. " is off the " .. next.widget.widget)
				end
			end
			test.truthy(hasControls, "the controls are there at " .. width)
		end
	end
end)

test.it("keeps what is in a display inside it", function()
	local theme = themed('{ "left": [{ "widget": "row", "pad": 6, "width": 300, "fill": "display", "items": ["cover", { "widget": "text", "width": 900 }] }], "center": ["controls"] }')
	for width = 760, 2000, 90 do
		local list = places.of(theme, width).list
		local display = assert(list[1])
		test.equal(display.widget.widget, "row")
		for at = 2, 3 do
			local place = assert(list[at])
			test.truthy(place.x >= display.x + 6 and place.x + place.width <= display.x + display.width - 6, "at " .. width)
			test.truthy(place.y >= display.y + 6 and place.y + place.height <= display.y + display.height - 6)
		end
	end
end)

test.it("a button's picture is one of the skin's own", function()
	test.truthy(skin('{ "left": [{ "widget": "controls", "pictures": { "play": "../secret.png" } }] }').problem ~= nil)
	test.truthy(skin('{ "left": [{ "widget": "controls", "pictures": { "eject": "a.png" } }] }').problem ~= nil)
end)

test.it("puts the middle in the middle of the window", function()
	local first, last
	for _, place in ipairs(places.of(themed(MEDIA), 1400).list) do
		if place.widget.widget == "controls" then first = place elseif place.widget.widget == "volume" then last = place end
	end
	test.truthy(math.abs((assert(first).x + assert(last).x + assert(last).width) / 2 - 700) <= 1)
end)

if canRender then
	test.it("shows a skin's bar, and what is in it works", function()
		local screen = open(1280, 720)
		local service = App.services.appearance
		service.files = { skin(MEDIA) }
		themes.setFiles(service.files)
		service.settings.values.theme = "file:bar"
		service:screenChanged()
		service.filesAt = math.huge
		screen:draw()
		screen:draw()
		test.equal(metrics.playerBarHeight(service.theme), 84)

		local texts, messages = {}, {} ---@type table<string, boolean>, table<string, { x: number, y: number }>
		boxes(screen, function(element, x, y, width, height)
			local said = elements.textOf(element)
			if said ~= nil then texts[said] = true end
			local message = elements.messages[element.onclick] --[[@as { type: string }?]]
			if message ~= nil and y >= 720 - 84 then messages[message.type] = { x = x + width / 2, y = y + height / 2 } end
		end)
		local clock = require("beat.app.components.helpers.format").clock(0)
		test.truthy(texts["Artist at " .. clock], "a text is what the skin says")
		test.equal(messages.shuffle, nil, "a button that was left out is not there")
		test.truthy(messages.next ~= nil and messages.togglePlay ~= nil)
		test.equal(messages.toggleBarVolume, nil, "a slider that is always there is not folded")

		local mute = assert(messages.mute)
		screen:click(mute.x, mute.y)
		test.equal(App.services.settings.values.isMuted, true)
		screen:close()
		themes.setFiles({})
	end)

	test.it("a bar without a cover still opens the full player", function()
		local screen = open(1280, 720)
		local service = App.services.appearance
		service.files = { skin('{ "center": ["controls"], "right": ["open"] }') }
		themes.setFiles(service.files)
		service.settings.values.theme = "file:bar"
		service:screenChanged()
		service.filesAt = math.huge
		screen:draw()
		App:act({ type = "open", overlay = "now_playing" })
		pass(screen, 0.6)
		test.equal(#App.overlays, 1)
		screen:close()
		themes.setFiles({})
	end)
end
