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
	test.equal(skin('{ "left": [{ "widget": "text", "show": "{yaer}" }] }').problem, 'The "show" of a "text" is not right')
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

local barEdit = require("beat.app.services.appearance.bar_edit")

---@param list beat.Widget[]?
---@return string
local function named(list)
	local names = {}
	for at, widget in ipairs(list or {}) do names[at] = widget.widget .. (widget.items ~= nil and "(" .. named(widget.items) .. ")" or "") end
	return table.concat(names, " ")
end

test.it("moves a widget within a list, into another and out of a box", function()
	local layout = assert(skin('{ "left": ["cover", "text", "open"], "center": [{ "widget": "row", "items": ["controls"] }], "right": [] }').playerBar)
	local left = assert(layout.left)
	local cover = assert(left[1])
	barEdit.move({ playerBar = layout }, cover, { list = left, index = 3, x = 0, y = 0, width = 0, height = 0 })
	test.equal(named(left), "text cover open", "before the third, which is second once it is out")
	barEdit.move({ playerBar = layout }, cover, { list = left, index = 2, x = 0, y = 0, width = 0, height = 0 })
	test.equal(named(left), "text cover open", "where it is already")
	local controls = assert(layout.center?.[1]?.items?.[1])
	barEdit.move({ playerBar = layout }, controls, { list = left, index = 1, x = 0, y = 0, width = 0, height = 0 })
	test.equal(named(left), "controls text cover open")
	test.equal(named(layout.center), "", "a box with nothing in it is gone")
	local box = assert(barEdit.wrap({ playerBar = layout }, cover))
	test.equal(named(left), "controls text row(cover) open")
	barEdit.unwrap({ playerBar = layout }, box)
	test.equal(named(left), "controls text cover open")
end)

test.it("a box can't be dropped into itself, and an empty part can be dropped on", function()
	local bar = '{ "left": [{ "widget": "row", "pad": 4, "items": ["cover", "open"] }], "center": ["controls"], "right": [] }'
	local made = themed(bar)
	local layout = assert(made.playerBar)
	local spots = places.of(made, 1280).spots
	local box = assert(layout.left?.[1])
	local inside ---@type beat.BarSpot?
	for _, spot in ipairs(spots) do
		if spot.widget?.widget == "cover" then inside = spot end
	end
	local x, y = assert(inside).x + inside.width, inside.y + 10
	test.equal(assert(barEdit.slotAt(spots, x, y, nil)).list, box.items)
	test.truthy(assert(barEdit.slotAt(spots, x, y, box)).list ~= box.items)
	test.equal(assert(barEdit.slotAt(spots, 1270, 40, box)).list, layout.right)
end)

test.it("writes the bar into a file and leaves the rest of it as it was", function()
	local layout = assert(skin('{ "left": ["cover"] }').playerBar)
	local before_ = '{\n\t"name": "Mine",\n\t"playerBar": { "left": [{ "widget": "text", "show": "a } b" }] },\n\t"colors": { "bg": "#111111" }\n}\n'
	local after = files.edited(before_, { key = "playerBar", value = widgets.write(layout), isRaw = true })
	local read_ = files.parse("mine.json", after)
	test.equal(read_.problem, nil)
	test.equal(named(read_.playerBar?.left), "cover")
	test.truthy(after:find('"colors": { "bg": "#111111" }', 1, true) ~= nil)
	local none = files.parse("mine.json", files.edited('{ "name": "Mine" }', { key = "playerBar", value = widgets.write(layout), isRaw = true }))
	test.equal(named(none.playerBar?.left), "cover")
	test.equal(none.name, "Mine")
end)

if canRender then
	--- Opens the editor on a skin that is a real file.
	---@return wonderland.Headless
	---@return beat.SkinEditorState
	---@return string file
	local function editing()
		local screen = open(1280, 720)
		local service = App.services.appearance
		fs.mkdirAll(files.folder())
		local file = files.folder() .. "/bar.json"
		fs.write(file, '{ "name": "Bar", "playerBar": { "left": ["cover", { "widget": "text", "width": 120 }], "center": ["controls"], "right": ["open"] } }')
		service:readFiles()
		App:act({ type = "theme", name = "file:bar" })
		App:act({ type = "open", overlay = "skin_editor" })
		screen:draw()
		screen:draw()
		return screen, assert(App.overlays[1]).state --[[@as beat.SkinEditorState]], file
	end

	---@param state beat.SkinEditorState
	---@param kind string
	---@return number x
	---@return number y
	local function at(state, kind)
		for _, spot in ipairs(state.spots) do
			if spot.widget?.widget == kind and spot.area == "playerBar" then return math.floor(state.sceneX + spot.x + spot.width / 2), math.floor(state.sceneY + spot.y + spot.height / 2) end
		end
		error("no " .. kind)
	end

	test.it("a widget is dragged across the bar, off it, and brought back", function()
		local screen, state, file = editing()
		local x, y = at(state, "cover")
		local toX, toY = at(state, "open")
		screen:drag(x, y, toX + 15, toY)
		screen:draw()
		test.equal(named(state.layouts.playerBar?.left), "text")
		test.equal(named(state.layouts.playerBar?.right), "open cover")
		x, y = at(state, "cover")
		screen:drag(x, y, 100, 700)
		screen:draw()
		test.equal(named(state.layouts.playerBar?.right), "open", "letting go off the app removes it")
		App:act({ type = "barEdit", custom = true, action = "undo" })
		test.equal(named(state.layouts.playerBar?.right), "open cover")
		App:act({ type = "dismiss" })
		App.services.appearance:flush()
		local saved = files.parse("bar.json", assert(fs.read(file)))
		test.equal(saved.problem, nil)
		test.equal(named(saved.playerBar?.right), "open cover")
		screen:close()
		fs.delete(file)
		themes.setFiles({})
	end)

	--- Where a widget is taken from.
	---@param state beat.SkinEditorState
	---@param kind string
	---@return number x
	---@return number y
	local function card(state, kind)
		local kinds = assert(state.kinds)
		for at_, known in ipairs(kinds) do
			-- The page's own are before them.
			local index = at_ + #kinds - #barEdit.kinds()
			if known.make.widget == kind then return index % 2 == 0 and 150 or 60, 130 + math.floor((index - 1) / 2) * 72 end
		end
		error("no " .. kind)
	end

	test.it("a widget comes out of the toolbox where it is let go of, or beside the others with a click", function()
		local screen, state = editing()
		local toX, toY = at(state, "open")
		local fromX, fromY = card(state, "text")
		-- A press is drawn before the pointer has gone anywhere.
		screen:event({ name = "mousePress", window = screen.window, x = fromX, y = fromY, button = 1 })
		screen:draw()
		for step = 0, 4 do
			screen:event({ name = "mouseMove", window = screen.window, x = fromX + (toX + 15 - fromX) * step / 4, y = fromY + (toY - fromY) * step / 4 })
			screen:draw()
		end
		screen:event({ name = "mouseRelease", window = screen.window, x = toX + 15, y = toY, button = 1 })
		screen:draw()
		test.equal(named(state.layouts.playerBar?.right), "open text")
		test.equal(state.chosen, state.layouts.playerBar?.right?.[2])
		screen:event({ name = "mousePress", window = screen.window, x = fromX, y = fromY, button = 1 })
		screen:draw()
		screen:event({ name = "mouseMove", window = screen.window, x = fromX, y = fromY })
		screen:event({ name = "mouseMove", window = screen.window, x = 100, y = 700 })
		screen:draw()
		screen:event({ name = "mouseRelease", window = screen.window, x = 100, y = 700, button = 1 })
		screen:draw()
		test.equal(named(state.layouts.playerBar?.right), "open text", "one let go of off the app is not added")
		App:act({ type = "barEdit", custom = true, action = "down", part = "playerBar" })
		screen:click(fromX, fromY)
		test.equal(named(state.layouts.playerBar?.right), "open text")
		test.equal(named(state.layouts.playerBar?.center), "controls text")
		App:act({ type = "barEdit", custom = true, action = "cancel" })
		screen:close()
		themes.setFiles({})
	end)

	---@param state beat.SkinEditorState
	---@return beat.Widget[]
	local function selectionOf(state) return state.picked or state.chosen ~= nil and { state.chosen } or {} end

	---@param screen wonderland.Headless
	---@param key string
	---@param modifiers table?
	local function press(screen, key, modifiers)
		App:event({ name = "keyPress", window = screen.window, key = key, modifiers = modifiers } --[[@as beat.AppEvent]])
		screen:draw()
	end

	test.it("several are chosen with Shift or a box around them, and go together", function()
		local screen, state = editing()
		local shift = { shift = true }
		screen:click(at(state, "cover"))
		screen:event({ name = "keyPress", window = screen.window, key = "shift", modifiers = shift })
		screen:click(at(state, "open"))
		screen:draw()
		test.equal(named(state.picked), "cover open")
		screen:click(at(state, "open"))
		test.equal(state.picked, nil)
		test.equal(state.chosen?.widget, "cover", "pressed again it is let go of")
		screen:click(at(state, "open"))
		screen:event({ name = "keyRelease", window = screen.window, key = "shift", modifiers = {} })
		screen:draw()
		local x, y = at(state, "cover")
		local toX, toY = at(state, "controls")
		screen:drag(x, y, toX + 60, toY)
		screen:draw()
		test.equal(named(state.layouts.playerBar?.left), "text")
		test.equal(named(state.layouts.playerBar?.center), "controls cover open")
		test.equal(named(state.picked), "cover open")
		press(screen, "delete")
		test.equal(named(state.layouts.playerBar?.center), "controls")
		press(screen, "z", { ctrl = true })
		test.equal(named(state.layouts.playerBar?.center), "controls cover open")

		-- Around the text alone, from where nothing is.
		local bar ---@type beat.components.SkinArea?
		for _, area in ipairs(state.areas) do if area.name == "playerBar" then bar = area end end
		x, y = at(state, "text")
		screen:drag(math.floor(state.sceneX) + 3, math.floor(state.sceneY + assert(bar).y + 2), toX, y)
		screen:draw()
		test.equal(state.box, nil)
		test.truthy(state.picked ~= nil and named(state.picked):find("text", 1, true) ~= nil and named(state.picked):find("controls", 1, true) ~= nil)
		App:act({ type = "barEdit", custom = true, action = "wrap" })
		test.equal(named(state.layouts.playerBar?.left), "row(text controls)")
		test.equal(named(state.layouts.playerBar?.center), "cover open")
		App:act({ type = "barEdit", custom = true, action = "cancel" })
		screen:close()
		themes.setFiles({})
	end)

	test.it("widgets are copied as a skin has them, and pasted where they can be", function()
		local screen, state = editing()
		App.clipboard = screen.clipboard
		local ctrl = { ctrl = true }
		screen:click(at(state, "text"))
		press(screen, "a", ctrl)
		test.equal(named(state.picked), "cover text controls open")
		press(screen, "c", ctrl)
		test.equal(named(assert(barEdit.read(assert(screen.clipboard:getText())))), "cover text controls open")
		press(screen, "x", ctrl)
		test.equal(barEdit.count(assert(state.layouts.playerBar)), 0)
		press(screen, "z", ctrl)
		screen:click(at(state, "open"))
		press(screen, "v", ctrl)
		test.equal(named(state.layouts.playerBar?.right), "open cover text controls open")
		test.equal(state.layouts.playerBar?.right?.[3]?.width, 120)
		test.truthy(state.layouts.playerBar?.right?.[3] ~= state.layouts.playerBar?.left?.[2])
		-- What a bar can't have, what is not there and what is no widget.
		for said, left in pairs({ ['[{ "widget": "part", "part": "songs" }, "volume"]'] = "volume", ['{ "left": ["cover"], "right": ["nonsense"] }'] = "cover", ['[{ "widget": "picture", "file": "gone/bee.png" }]'] = "", ["hello"] = "", ["[1, 2]"] = "", ["{"] = "", ['["search"]'] = "" }) do
			local before = named(state.layouts.playerBar?.right)
			screen.clipboard:setText(said)
			press(screen, "v", ctrl)
			if left == "" then
				test.equal(named(state.layouts.playerBar?.right), before, said)
			else
				test.equal(named(selectionOf(state)), left, said)
				press(screen, "z", ctrl)
				screen:click(at(state, "open"))
			end
		end
		App.clipboard = nil
		App:act({ type = "barEdit", custom = true, action = "cancel" })
		screen:close()
		themes.setFiles({})
	end)

	test.it("keys nudge, remove and undo, and the app is as it was afterwards", function()
		local screen, state = editing()
		---@param key string
		---@param modifiers table?
		local function press(key, modifiers) App:event({ name = "keyPress", window = screen.window, key = key, modifiers = modifiers } --[[@as beat.AppEvent]]) end
		screen:click(at(state, "text"))
		press("left")
		press("down", { shift = true })
		test.equal(state.chosen?.x, -1)
		test.equal(state.chosen?.y, 10)
		press("delete")
		test.equal(named(state.layouts.playerBar?.left), "cover")
		press("z", { ctrl = true })
		test.equal(named(state.layouts.playerBar?.left), "cover text")
		press("y", { ctrl = true })
		test.equal(named(state.layouts.playerBar?.left), "cover")
		press("f", { ctrl = true })
		test.equal(#App.overlays, 1, "nothing is opened under it")
		test.equal(App.navigator.page.kind, "library")
		local theme = App.services.appearance.theme
		App:act({ type = "barEdit", custom = true, action = "scene", value = "library" })
		screen:draw()
		test.equal(App.services.appearance.theme, theme, "the small one is only there while it is drawn")
		test.equal(theme.scale, 1)
		press("escape")
		screen:draw()
		test.equal(#App.overlays, 0)
		screen:close()
		App.services.appearance:flush()
		themes.setFiles({})
	end)

	test.it("a click picks a widget without moving it, and cancelling puts everything back", function()
		local screen, state = editing()
		screen:click(at(state, "text"))
		test.equal(state.chosen?.widget, "text")
		test.equal(#state.steps, 0)
		App:act({ type = "barEdit", custom = true, action = "set", key = "width", value = 200 })
		App:act({ type = "barEdit", custom = true, action = "set", key = "width", value = 210 })
		test.equal(#state.steps, 1, "one drag of a slider is one step")
		for kind = 1, #barEdit.KINDS do App:act({ type = "barEdit", custom = true, action = "add", kind = kind == 8 and 1 or kind }) screen:draw() end
		-- Whatever can be chosen has a panel, and what is written of it is what a file may say.
		for _, spot in ipairs(state.spots) do
			state.chosen = spot.widget
			screen:draw()
		end
		test.equal(files.parse("a.json", '{ "playerBar": ' .. widgets.write(assert(state.layouts.playerBar)) .. " }").problem, nil)
		App:act({ type = "barEdit", custom = true, action = "cancel" })
		test.equal(named(App.services.appearance.theme.playerBar?.left), "cover text")
		test.equal(App.services.appearance.theme.playerBar?.left?.[2]?.width, 120)
		test.equal(#App.overlays, 0)
		screen:close()
		App.services.appearance:flush()
		fs.delete(files.folder() .. "/bar.json")
		themes.setFiles({})
	end)
end

---@param text string # The fields of a skin
---@return beat.ThemeFile
local function skinOf(text) return files.parse("own.json", "{ " .. text .. " }") end

test.it("reads a top bar and a sidebar, and writes them as they were read", function()
	local made = skinOf('"topbarLayout": { "height": 56, "left": ["logo", { "widget": "links", "pages": ["home", "settings"], "labels": false }] }, "sidebarLayout": { "align": "start", "top": [{ "widget": "playlists", "count": 5, "create": false }], "bottom": ["cover"] }')
	test.equal(made.problem, nil)
	local again = skinOf('"topbarLayout": ' .. widgets.write(assert(made.topbarLayout)) .. ', "sidebarLayout": ' .. widgets.write(assert(made.sidebarLayout)))
	test.equal(again.problem, nil)
	test.equal(again.topbarLayout?.left?.[2]?.pages?.[2], "settings")
	test.equal(again.topbarLayout?.left?.[2]?.labels, false)
	test.equal(again.sidebarLayout?.align, "start")
	test.equal(again.sidebarLayout?.top?.[1]?.count, 5)
	test.equal(skinOf('"topbarLayout": { "left": ["playlists", "settings"] }').problem, '"playlists" can only be in the sidebar')
	test.equal(skinOf('"sidebarLayout": { "left": ["cover"] }').problem, 'The sidebar has no "left"')
end)

test.it("a skin that takes the settings out still has them", function()
	test.equal(named(skinOf('"topbarLayout": { "left": ["search"] }').topbarLayout?.right), "settings")
	test.equal(skinOf('"topbarLayout": { "left": ["search"] }, "sidebarLayout": { "top": [{ "widget": "links", "pages": ["settings"] }] }').topbarLayout?.right, nil)
end)

test.it("keeps the sidebar in itself however low or narrow it is", function()
	local layout = assert(skinOf('"sidebarLayout": { "top": ["logo", "links", "cover", { "widget": "row", "items": ["controls", "volume"] }, { "widget": "text", "width": 400 }, "playlists"], "bottom": ["visualizer", "settings"] }').sidebarLayout)
	local theme = themed(nil)
	for _, width in ipairs({ 76, 200, 264, 360 }) do
		for height = 420, 1000, 20 do
			local placed = places.column(theme, width, height, layout, { playlists = 3 })
			local hasSettings, below = false, 0
			local list = placed.list
			table.sort(list, |a, b| -> a.y < b.y)
			for _, place in ipairs(list) do
				local kind = place.widget.widget
				test.truthy(place.x >= 0 and place.x + place.width <= width, kind .. " is wider than " .. width)
				test.truthy(place.y >= 0 and place.y + place.height <= height, kind .. " is lower than " .. height)
				if kind ~= "volume" and kind ~= "controls" then
					test.truthy(place.y >= below, kind .. " is over another at " .. width .. " by " .. height)
					below = place.y + place.height
				end
				if kind == "settings" then hasSettings = true end
			end
			test.truthy(hasSettings, "the settings are never what goes")
		end
	end
end)

if canRender then
	--- Opens the editor on a skin that says nothing, as the one above does on a bar.
	---@return wonderland.Headless
	---@return beat.SkinEditorState
	local function editingPlain()
		local screen = open(1280, 720)
		local service = App.services.appearance
		fs.mkdirAll(files.folder())
		fs.write(files.folder() .. "/whole.json", '{ "name": "Whole" }')
		service:readFiles()
		App:act({ type = "theme", name = "file:whole" })
		App:act({ type = "open", overlay = "skin_editor" })
		screen:draw()
		screen:draw()
		return screen, assert(App.overlays[1]).state --[[@as beat.SkinEditorState]]
	end

	---@param screen wonderland.Headless
	local function done(screen)
		App.services.appearance:flush()
		screen:close()
		fs.delete(files.folder() .. "/whole.json")
		themes.setFiles({})
	end

	---@param state beat.SkinEditorState
	---@param area beat.WidgetArea
	---@param kind string
	---@return number x
	---@return number y
	local function middle(state, area, kind)
		for _, spot in ipairs(state.spots) do
			if spot.area == area and spot.widget?.widget == kind then return math.floor(state.sceneX + spot.x + spot.width / 2), math.floor(state.sceneY + spot.y + spot.height / 2) end
		end
		error("no " .. kind .. " in the " .. area)
	end

	---@param screen wonderland.Headless
	---@param key string
	---@param modifiers table?
	local function press(screen, key, modifiers)
		App:event({ name = "keyPress", window = screen.window, key = key, modifiers = modifiers } --[[@as beat.AppEvent]])
		screen:draw()
	end

	test.it("a page is taken from another skin, with its fonts, and undone", function()
		fs.mkdirAll(files.folder())
		local other = files.folder() .. "/other.json"
		fs.write(other, '{ "name": "Other", "fonts": { "pop": "Serif" }, "pages": { "library": { "gap": 7, "items": [{ "widget": "text", "show": "{page}", "font": "pop" }, { "widget": "part", "part": "songs" }] } } }')
		local screen, state = editingPlain()
		App:act({ type = "barEdit", custom = true, action = "scene", value = "library" })
		screen:draw()
		local before = named(state.layouts["page:library"]?.items)
		App:act({ type = "barEdit", custom = true, action = "taking", value = true, part = "page" })
		screen:draw()
		local sources = require("beat.app.components.skin_editor.options").sources(App, "page:library")
		local isThere = false
		for _, source in ipairs(sources) do
			isThere = isThere or source.name == "Other"
			test.truthy(source.id ~= "file:whole")
		end
		test.truthy(isThere)
		App:act({ type = "barEdit", custom = true, action = "takeFrom", id = "file:other" })
		screen:draw()
		test.equal(state.isTaking, true)
		test.equal(named(state.layouts["page:library"]?.items), "text part")
		test.equal(state.layouts["page:library"]?.gap, 7)
		App.services.appearance:flush()
		local saved = files.parse("whole.json", assert(fs.read(files.folder() .. "/whole.json")))
		test.equal(saved.problem, nil)
		test.equal(saved.fonts?.pop?.file, "Serif")
		test.equal(saved.pages?.library?.gap, 7)
		test.equal(App.services.appearance:fileFor("file:other")?.pages?.library?.items?.[1] ~= saved.pages?.library?.items?.[1], true)
		press(screen, "z", { ctrl = true })
		test.equal(named(state.layouts["page:library"]?.items), before)
		App.services.appearance:flush()
		saved = files.parse("whole.json", assert(fs.read(files.folder() .. "/whole.json")))
		test.equal(saved.pages, nil)
		test.equal(saved.fonts, nil)
		fs.delete(other)
		done(screen)
	end)

	test.it("a widget goes from one part of the window to another, and only what changed is written", function()
		local screen, state = editingPlain()
		local x, y = middle(state, "playerBar", "cover")
		local toX, toY = middle(state, "sidebarLayout", "logo")
		screen:drag(x, y, toX, toY + 12)
		screen:draw()
		test.equal(state.layouts.sidebarLayout?.top?.[2]?.widget, "cover")
		App.services.appearance:flush()
		local file = assert(App.services.appearance.file)
		test.equal(file.problem, nil)
		test.equal(file.sidebarLayout?.top?.[2]?.widget, "cover")
		test.equal(file.topbarLayout, nil)
		-- The playlists stay where there is room for them.
		x, y = middle(state, "sidebarLayout", "playlists")
		toX, toY = middle(state, "topbarLayout", "search")
		screen:drag(x, y, toX, toY)
		screen:draw()
		test.equal(state.layouts.sidebarLayout?.top?.[7]?.widget, "playlists")
		done(screen)
	end)

	test.it("the settings can't be taken out, and there is only one search box", function()
		local screen, state = editingPlain()
		local x, y = middle(state, "topbarLayout", "settings")
		screen:drag(x, y, 640, 330)
		screen:draw()
		test.equal(named(state.layouts.topbarLayout?.right), "tasks settings")
		for at, kind in ipairs(barEdit.KINDS) do
			if kind.make.widget == "search" then App:act({ type = "barEdit", custom = true, action = "add", kind = at }) end
		end
		test.equal(#(state.layouts.playerBar?.center or {}), 1)
		x, y = middle(state, "topbarLayout", "search")
		screen:drag(x, y, 640, 330)
		screen:draw()
		test.equal(named(state.layouts.topbarLayout?.left), "back forward")
		done(screen)
	end)

	test.it("a color and the corners are changed and undone like everything else", function()
		local screen, state = editingPlain()
		local service = App.services.appearance
		screen:click(state.sceneX + 30, state.sceneY + math.floor(screen.window.height * 0.45))
		test.equal(state.part, "sidebarLayout", "what is under a click is what is changed")
		local before = service.theme.colors.sidebar
		App:act({ type = "barEdit", custom = true, action = "color", token = "sidebar", label = "Sidebar" })
		test.equal(#App.overlays, 2)
		App:act({ type = "themeColor", token = "sidebar", value = "#123456" })
		App:act({ type = "dismiss" })
		test.equal(#App.overlays, 1)
		App:act({ type = "barEdit", custom = true, action = "style", key = "corners", message = { type = "roundness", value = "square" } })
		screen:draw()
		test.equal(service.theme.corners, 0)
		App:act({ type = "barEdit", custom = true, action = "undo" })
		test.equal(service.theme.corners, 1)
		test.equal(service.theme.colors.sidebar, "#123456")
		App:act({ type = "barEdit", custom = true, action = "undo" })
		test.equal(service.theme.colors.sidebar, before)
		App:act({ type = "barEdit", custom = true, action = "redo" })
		test.equal(service.theme.colors.sidebar, "#123456")
		-- Every panel there is can be drawn.
		for name in pairs(require("beat.app.components.skin_editor.options").PARTS) do
			App:act({ type = "barEdit", custom = true, action = "part", value = name })
			screen:draw()
		end
		App:act({ type = "barEdit", custom = true, action = "cancel" })
		test.equal(service.theme.colors.sidebar, before)
		test.equal(fs.read(files.folder() .. "/whole.json"), '{ "name": "Whole" }')
		done(screen)
	end)

	test.it("what a skin has in the sidebar and the top bar works, with nothing playing as well", function()
		local screen = open(1280, 720)
		local service = App.services.appearance
		service.files = { files.parse("bar.json", '{ "sidebarLayout": { "top": ["logo", "cover", "text", "progress", "controls", "playlists"], "bottom": [{ "widget": "links", "pages": ["settings"] }] }, "topbarLayout": { "left": [{ "widget": "links", "pages": ["home", "library"] }], "right": ["search", "back"] } }') }
		themes.setFiles(service.files)
		service.settings.values.theme = "file:bar"
		service:screenChanged()
		service.filesAt = math.huge
		screen:draw()
		screen:draw()
		local found = {} ---@type table<string, { x: number, y: number }>
		boxes(screen, function(element, x, y, width, height)
			local message = elements.messages[element.onclick]
			local kind = type(message) == "table" and message.page?.kind
			if kind and width > 0 then found[kind] = { x = x + width / 2, y = y + height / 2 } end
		end)
		local home, settings = assert(found.home), assert(found.settings)
		test.truthy(home.y < 64, "the pages are in the top bar")
		test.truthy(settings.x < 264 and settings.y > 500, "and the settings at the end of the sidebar")
		screen:click(settings.x, settings.y)
		test.equal(App.navigator.page.kind, "settings")
		App.services.playback.player.queue = nil
		screen:draw()
		screen:draw()
		screen:close()
		themes.setFiles({})
	end)

	test.it("the arrow keys move the slider that was moved last, and a widget once one is pressed", function()
		local screen, state = editingPlain()
		---@param key string
		---@param modifiers table?
		local function press(key, modifiers)
			App:event({ name = "keyPress", window = screen.window, key = key, modifiers = modifiers } --[[@as beat.AppEvent]])
			screen:draw()
		end
		screen:click(middle(state, "playerBar", "cover"))
		screen:draw()
		local cover = assert(state.chosen)
		-- As the slider says it when it is dragged.
		App:act(assert(assert(state.sliders.size)(20)))
		screen:draw()
		test.equal(cover.size, 60)
		press("right")
		press("up", { shift = true })
		press("left")
		test.equal(cover.size, 70)
		test.equal(cover.x, nil, "the one under it is left alone")
		for _ = 1, 10 do press("right", { shift = true }) end
		test.equal(cover.size, 120, "no further than the slider goes")
		screen:click(middle(state, "playerBar", "cover"))
		press("right")
		test.equal(cover.size, 120)
		test.equal(cover.x, 1)
		-- With no widget: the song does not move under it either.
		App:act({ type = "barEdit", custom = true, action = "part", value = "sidebarLayout" })
		screen:draw()
		test.equal(state.slider, nil)
		App:act(assert(assert(state.sliders.sidebar)(1)))
		screen:draw()
		press("right")
		test.equal(App.services.appearance.theme.sidebar, 266)
		done(screen)
	end)

	test.it("what is held is drawn where it would go, and nothing is changed until it is let go of", function()
		local screen, state = editingPlain()
		local x, y = middle(state, "playerBar", "cover")
		local toX, toY = middle(state, "sidebarLayout", "logo")
		screen:event({ name = "mousePress", window = screen.window, x = x, y = y, button = 1 })
		screen:draw()
		for step = 1, 4 do
			screen:event({ name = "mouseMove", window = screen.window, x = x + (toX - x) * step / 4, y = y + (toY + 12 - y) * step / 4 })
			screen:draw()
		end
		local trial = assert(state.trial)
		test.truthy(trial.shown[assert(trial.layouts.sidebarLayout?.top?.[2])])
		test.equal(App.services.appearance.file?.sidebarLayout, nil)
		test.equal(state.layouts.sidebarLayout?.top?.[2]?.widget, "divider")
		local covers = 0
		for _, spot in ipairs(state.spots) do covers = covers + (spot.widget?.widget == "cover" and 1 or 0) end
		test.equal(covers, 1)
		-- Over the page it would be gone.
		screen:event({ name = "mouseMove", window = screen.window, x = 640, y = 330 })
		screen:draw()
		test.equal(widgets.first(assert(assert(state.trial).layouts.playerBar), |widget| -> widget.widget == "cover"), nil)
		screen:event({ name = "mouseMove", window = screen.window, x = toX, y = toY + 12 })
		screen:draw()
		screen:event({ name = "mouseRelease", window = screen.window, x = toX, y = toY + 12, button = 1 })
		screen:draw()
		test.equal(state.trial, nil)
		test.equal(state.layouts.sidebarLayout?.top?.[2]?.widget, "cover")
		done(screen)
	end)

	test.it("editing a skin that comes with beat makes a copy, with nothing playing as well", function()
		local screen = open(1280, 720)
		App.services.playback.player.queue = nil
		App:act({ type = "theme", name = "night" })
		App:act({ type = "roundness", value = "square" })
		test.truthy(App.services.appearance:isChanged())
		App.navigator.page = App.navigator:pageFor({ kind = "settings", section = "appearance" })
		screen:draw()
		App:act({ type = "editSkin" })
		screen:draw()
		screen:draw()
		test.equal(App.overlays[1]?.name, "skin_editor")
		local file = assert(App.services.appearance.file)
		test.equal(file.corners, 0, "as it looked")
		local state = assert(App.overlays[1]).state --[[@as beat.SkinEditorState]]
		middle(state, "playerBar", "cover")
		test.equal(App.services.playback:current(), nil, "what is seen in it is not playing")
		App:act({ type = "dismiss" })
		App:act({ type = "theme", name = "night" })
		App:act({ type = "resetLook" })
		test.falsy(App.services.appearance:isChanged())
		test.equal(App.services.appearance.theme.corners, 1)
		screen:close()
		fs.delete(files.folder() .. "/" .. file.file)
		themes.setFiles({})
	end)
end

test.it("puts what is in a free box where each says, and its buttons pause and stop", function()
	local made = skinOf('"playerBar": { "height": 116, "padding": 0, "left": [{ "widget": "free", "width": 275, "height": 116, "items": [{ "widget": "controls", "buttons": ["stop"], "size": 18, "keyWidth": 23, "x": 85, "y": 88 }, { "widget": "volume", "slider": "open", "icon": false, "width": 68, "x": 107, "y": 57 }] }] }')
	test.equal(made.problem, nil)
	local again = skinOf('"playerBar": ' .. widgets.write(assert(made.playerBar)))
	test.equal(again.playerBar?.left?.[1]?.items?.[2]?.icon, false)
	local theme = require("beat.app.services.appearance.theme").new("night", "lime", 1)
	theme.playerBar = made.playerBar
	local placed = require("beat.app.components.chrome.bar_places").of(theme, 1200, made.playerBar)
	local seen = {} ---@type table<string, string>
	for _, place in ipairs(placed.list) do seen[place.widget.widget] = place.x .. " " .. place.y .. " " .. place.width end
	test.equal(seen.free, "0 0 275")
	test.equal(seen.controls, "85 88 23")
	test.equal(seen.volume, "107 57 68")

	App:init({ scan = false })
	local player, asked = App.services.playback.player, {}
	player.pause, player.stop = function() asked[#asked + 1] = "pause" end, function() asked[#asked + 1] = "stop" end
	-- As a press on each of them does it.
	local styles = require("beat.app.components.chrome.player_bar")
	for _, name in ipairs({ "stop", "pause" }) do App:act(assert(styles.CLICKS[name])) end
	test.equal(table.concat(asked, ", "), "stop, pause")
end)

test.it("leaves the bar out only where the sidebar has the player, and keeps that sidebar open", function()
	local metrics = require("beat.app.components.helpers.metrics")
	local made = skinOf('"playerBar": { "isHidden": true }, "sidebar": 275, "sidebarLayout": { "isFixed": true, "padding": 0, "top": [{ "widget": "free", "width": 275, "height": 232, "items": ["controls"] }, { "widget": "tree", "pad": 14 }] }')
	test.equal(made.problem, nil)
	local again = skinOf('"playerBar": ' .. widgets.write(assert(made.playerBar)) .. ', "sidebarLayout": ' .. widgets.write(assert(made.sidebarLayout)))
	test.truthy(again.playerBar?.isHidden)
	test.truthy(again.sidebarLayout?.isFixed)
	test.equal(skinOf('"playerBar": { "isHidden": true }, "sidebarLayout": { "top": ["tree"] }').playerBar?.isHidden, nil, "the music could not be stopped")
	test.equal(skinOf('"playerBar": { "isHidden": true }').playerBar?.isHidden, nil)

	App:init({ scan = false })
	local theme = App.services.appearance.theme
	theme.playerBar, theme.sidebarLayout, theme.sidebar = made.playerBar, made.sidebarLayout, 275
	App.services.settings.values.sidebarCollapsed = true
	test.falsy(metrics.hasBar(App, 900))
	test.equal(metrics.sidebarWidth(App, 900), theme:px(275))
	local placed = require("beat.app.components.chrome.bar_places").column(theme, 275, 700, assert(made.sidebarLayout), {})
	local tree = assert(placed.list[#placed.list])
	test.equal(tree.widget.widget .. " " .. tree.x .. " " .. tree.width, "tree 14 247")
	test.equal(placed.list[1]?.y, 0)
end)

test.it("gives up the desktop's title bar only for a skin that can be moved and closed", function()
	local drag, close = '{ "widget": "drag", "width": 200 }', '{ "widget": "controls", "buttons": ["close"], "isHidden": true }'
	local function titleBar(items)
		local made = skinOf('"titleBar": false, "topbarLayout": { "left": [' .. items .. "] }")
		test.equal(made.problem, nil)
		return made.titleBar ~= false or not widgets.canLoseFrame(made.topbarLayout, made.sidebarLayout)
	end
	test.falsy(titleBar(drag .. ", " .. close))
	test.truthy(titleBar(drag), "it could not be closed")
	test.truthy(titleBar(close), "it could not be moved")
	test.truthy(titleBar('{ "widget": "drag", "edge": "corner" }, ' .. close), "an edge moves nothing")
end)

test.it("keeps all of what is in a box of its own size, however short the window is", function()
	local made = skinOf('"playerBar": { "isHidden": true }, "sidebar": 275, "sidebarLayout": { "isFixed": true, "padding": 0, "top": [{ "widget": "free", "width": 275, "height": 232, "items": ["controls", { "widget": "text", "show": "title" }] }, "links", "tree"] }')
	local theme = require("beat.app.services.appearance.theme").new("night", "lime", 1)
	local placed = require("beat.app.components.chrome.bar_places").column(theme, 275, 300, assert(made.sidebarLayout), {})
	local hasText = false
	for _, place in ipairs(placed.list) do hasText = hasText or place.widget.widget == "text" end
	test.truthy(hasText)
end)

test.it("clearing the queue leaves the song that is on", function()
	App:init({ scan = false })
	local Queue = require("beat.app.services.playback.queue")
	local playback = App.services.playback
	local tracks = {} ---@type beat.Track[]
	for at = 1, 5 do tracks[at] = { id = at, path = "/" .. at, title = "Song " .. at, artist = "", album = "", duration = 60 } --[[@as beat.Track]] end
	playback.player.queue = Queue.new(tracks, 3)
	playback.current = function() return tracks[3] end
	App:act({ type = "queueClear" })
	playback.current = nil
	local queue = assert(playback.player.queue)
	test.equal(#queue.order, 1)
	test.equal(assert(queue.tracks[assert(queue.order[queue.position])]).title, "Song 3")
end)
