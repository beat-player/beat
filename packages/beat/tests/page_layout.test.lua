-- Pages as a skin arranges them: what its file may say, that nothing is worked out twice or made out of sight, and that they can
-- be arranged by hand.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local wonderland = require("wonderland")
local paths = require("beat.paths")
local platform = require("beat.platform")
local Library = require("beat.music.library")
local Taxonomy = require("beat.app.services.collections.taxonomy")
local Queue = require("beat.app.services.playback.queue")
local App = require("beat.app")

local configDirectory = os.tmpname() .. "-beat-page-layout"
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

local files = require("beat.app.services.appearance.files")
local widgets = require("beat.app.services.appearance.widgets")
local pageLayout = require("beat.app.components.page_layout")
local themes = require("beat.app.services.appearance.theme")

---@param text string
---@return beat.ThemeFile
local function skinOf(text) return files.parse("own.json", "{ " .. text .. " }") end

test.it("reads what is on each page, writes it as it was, and leaves the way back to the settings alone", function()
	local made = skinOf('"pages": { "home": { "gap": 10, "items": [{ "widget": "row", "items": [{ "widget": "part", "part": "added", "rows": 2, "width": "60%" }, "cover"] }] }, "player": { "align": "center", "visualizer": false, "items": ["rating"] } }')
	test.equal(made.problem, nil)
	local again = skinOf('"pages": ' .. widgets.writePages(assert(made.pages)))
	test.equal(again.problem, nil)
	test.equal(widgets.writePages(assert(again.pages)), widgets.writePages(assert(made.pages)))
	local part = again.pages?.home?.items?.[1]?.items?.[1]
	test.equal(tostring(part?.part) .. " " .. tostring(part?.rows) .. " " .. tostring(part?.width), "added 2 60%")
	test.equal(again.pages?.player?.visualizer, false)
	-- One page is changed in a file that has others.
	local edited = files.edited('{ "name": "A", "pages": { "home": { "items": ["cover"] } }, "colors": {} }', { key = "pages", value = widgets.writePages(assert(made.pages)), isRaw = true })
	test.equal(files.parse("a.json", edited).pages?.home?.gap, 10)

	local fixed = skinOf('"pages": { "settings": { "items": ["cover"] }, "home": { "items": [] } }')
	test.equal(fixed.pages, nil)
	test.equal(fixed.problem, 'The page "settings" stays as it is')
	test.equal(skinOf('"playerBar": { "left": [{ "widget": "part", "part": "added" }] }').problem, '"part" can only be on a page')
	test.equal(skinOf('"pages": { "home": { "items": ["tree"] } }').problem, '"tree" can only be in the sidebar')
end)

test.it("writes in a color that can be told from the page", function()
	---@param colors string
	---@return table<string, string>
	local function worn(colors)
		themes.setFiles({ files.parse("dim.json", '{ "name": "Dim", "colors": { ' .. colors .. " } }") })
		local made = themes.new("file:dim", "lime", 1)
		themes.setFiles({})
		return made.colors
	end
	test.equal(worn('"bg": "#202020", "text": "#242424"').text, "#f0f0f0")
	test.equal(worn('"bg": "#ffffff", "text": "#fefefe", "muted": "#ffffff"').muted, "#101010")
	test.equal(worn('"bg": "#202020", "text": "#777777"').text, "#777777", "what is only faint is as the skin says")
end)

if canRender then
	---@param pages table<string, beat.PlayerBarLayout?>
	---@param kind string
	local function wear(pages, kind)
		App.services.appearance.theme.pages = pages
		App.navigator.page = App.navigator:pageFor({ kind = kind } --[[@as unknown]] --[[@as beat.Route]])
	end

	--- A page with a part that is counted, a tall one over it, and all of it.
	---@return { views: number, heights: number, tall: number }
	local function counted()
		local count = { views = 0, heights = 0, tall = 3000 }
		App.registry.pages["test:page"] = { value = {
			view = function(app, _, window)
				app.services.scroll:setLimit(app.navigator:key(), require("beat.app.components.helpers.metrics").pageScrollLimit(app, window, 500))
				return wonderland.div():style(wonderland.sty():h(500))
			end,
			parts = {
				tall = { label = "Tall", height = || -> count.tall, view = || -> wonderland.div() },
				low = {
					label = "Low",
					height = function() count.heights = count.heights + 1 return 100 end,
					view = function() count.views = count.views + 1 return wonderland.div() end
				},
				none = { label = "None", height = || -> 0, view = function() error("it has nothing to show") end }
			}
		}, plugin = { name = "test", builtin = true } } --[[@as beat.Registration<beat.PageSurface|string>]]
		return count
	end

	---@param area beat.WidgetArea
	---@return beat.components.PagePlaced
	local function placedOf(area) return assert(App.services.appearance.theme:cache()["placed." .. area]) --[[@as beat.components.PagePlaced]] end

	test.it("places a page once, makes nothing that is out of sight, and follows a part that grows", function()
		local screen = open(1200, 700)
		local count = counted()
		wear({ ["test:page"] = { gap = 10, items = { { widget = "part", part = "none" }, { widget = "part", part = "tall" }, { widget = "part", part = "low" } } } }, "test:page")
		screen:draw()
		local placed = placedOf("page:test:page")
		local where = placed.places
		test.equal(where.height, 3110, "one with nothing to show takes no room, nor a gap")
		test.equal(count.views, 0)
		for _ = 1, 5 do
			App:refresh()
			screen:draw()
		end
		test.equal(placedOf("page:test:page").places, where, "the same places for as long as nothing is another height")
		test.equal(count.views, 0)
		local key = App.navigator:key()
		App.services.scroll.offsets[key] = App.services.scroll:limit(key)
		App:refresh()
		screen:draw()
		test.truthy(count.views > 0)
		count.tall = 200
		App:refresh()
		screen:draw()
		test.equal(placedOf("page:test:page").places.height, 310)
		screen:close()
	end)

	test.it("a page that says nothing of its parts is one that others go around", function()
		local screen = open(1200, 700)
		counted()
		wear({ ["test:page"] = { gap = 10, items = { { widget = "spacer", width = 90 }, { widget = "part", part = "page" }, { widget = "text", show = "Under it" } } } }, "test:page")
		screen:draw()
		local entry = assert(placedOf("page:test:page").entries[1])
		test.equal(entry.top, 100)
		test.equal(entry.height, 500)
		screen:close()
	end)

	test.it("the library is as long as it was with something over its list", function()
		local screen = open(1200, 700)
		App:refresh()
		screen:draw()
		local key = App.navigator:key()
		local before = assert(App.services.scroll:limit(key))
		wear({ library = { gap = 18, items = { { widget = "part", part = "head" }, { widget = "spacer", width = 100 }, { widget = "part", part = "list" } } } }, "library")
		screen:draw()
		test.equal(App.services.scroll:limit(key), before + 118)
		screen:close()
	end)

	test.it("an album, an artist, a playlist and a search have parts that can be anywhere", function()
		local screen, library = open(1200, 700)
		---@param kind string
		---@param route table
		---@param items table[]
		---@return table<string, beat.components.PageEntry>
		local function shown(kind, route, items)
			App.services.appearance.theme.pages = { [kind] = { gap = 10, items = items } }
			App.navigator.page = App.navigator:pageFor(route --[[@as beat.Route]])
			screen:draw()
			local found = {} ---@type table<string, beat.components.PageEntry>
			for _, entry in ipairs(assert(placedOf("page:" .. kind)).entries) do found[tostring(entry.widget.part)] = entry end
			return found
		end
		local tracks = { widget = "part", part = "tracks", lines = true }
		local head = { widget = "row", gap = 10, items = { { widget = "part", part = "cover", width = 88 }, { widget = "part", part = "title", size = "lg", align = "center" }, { widget = "part", part = "actions", width = 200 } } }
		local album = assert(library.albums[1])
		local page = shown("album", { kind = "album", id = album.id }, { tracks, head })
		test.equal(assert(page.cover).height, 88)
		test.equal(assert(page.actions).width, 200)
		test.truthy(assert(page.title).width > 300, "what is left is the title's")
		test.equal(assert(page.tracks).top, 0)
		test.truthy(assert(page.cover).top > assert(page.tracks).height, "the tracks are over the rest")

		page = shown("artist", { kind = "artist", id = assert(library.artists[1]).id }, { head, { widget = "part", part = "top", rows = 3 }, tracks, { widget = "part", part = "albums", rows = 1 } })
		local theme = App.services.appearance.theme
		test.equal(assert(page.tracks).height, 12 * require("beat.app.components.track_lines").height(theme))
		test.truthy(assert(page.top).height > 0 and assert(page.albums).height > 0)
		page = shown("playlist", { kind = "playlist", id = assert(require("beat.app.services.collections.smart").all()[1]).id }, { head, tracks })
		test.truthy(assert(page.title).height > 0 and assert(page.tracks).height > 0)
		page = shown("search", { kind = "search" }, { { widget = "part", part = "status" }, tracks, { widget = "part", part = "albums" } })
		test.truthy(assert(page.albums).height > 0, "what was added last, before anything is searched for")
		test.equal(assert(page.tracks).height, 0)

		-- One that is gone says so itself.
		App.services.appearance.theme.pages = { album = { items = { tracks } } }
		App.navigator.page = App.navigator:pageFor({ kind = "album", id = 9999 })
		screen:draw()
		screen:close()
	end)

	test.it("the equalizer of a skin moves the real one", function()
		local screen = open(1200, 700)
		wear({ home = { gap = 0, items = { { widget = "row", gap = 0, items = { { widget = "fader", band = 1, width = 20, height = 120 }, { widget = "fader", band = 0, width = 20, height = 120 }, { widget = "curve", width = 200, height = 60 } } } } } }, "home")
		App.navigator.page = App.navigator:pageFor({ kind = "home" })
		screen:draw()
		local spot = assert(assert(placedOf("page:home")).places.list[1])
		local metrics, theme = require("beat.app.components.helpers.metrics"), App.services.appearance.theme
		local x = metrics.sidebarWidth(App, 1200) + metrics.pad(App, 1200) + spot.x + 10
		local top = metrics.topbarHeight(App, 1200) + theme:space(20) + spot.y
		local function press(name, y)
			screen:event({ name = name, window = screen.window, button = 1, x = x, y = y })
			screen:draw()
		end
		press("mouseMove", top + 60) press("mousePress", top + 60) press("mouseMove", top + 8) press("mouseRelease", top + 8)
		local gain = assert(App.services.equalizer:gains()[1])
		test.truthy(gain > 9, "60 Hz is at " .. gain)
		test.equal(App.services.equalizer:preamp(), 0)
		screen:close()
	end)

	test.it("nobody is locked out by a skin", function()
		local screen = open(1200, 700)
		local metrics = require("beat.app.components.helpers.metrics")
		local topbar, sidebar = require("beat.app.components.chrome.topbar"), require("beat.app.components.chrome.sidebar")
		local theme = App.services.appearance.theme
		---@param layout beat.PlayerBarLayout
		---@return boolean
		local function reaches(layout)
			theme.topbarLayout, theme.styleCache = layout, nil
			App:refresh()
			screen:draw()
			return topbar.hasSettings(App) or sidebar.hasSettings(App)
		end
		test.truthy(topbar.hasSettings(App))
		test.truthy(reaches({ right = { { widget = "settings" } } }))
		-- Off the window, or so far up that there is nothing of it to press.
		for _, widget in ipairs({ { widget = "settings", x = 900 }, { widget = "settings", y = -60 } }) do
			test.falsy(reaches({ right = { widget --[[@as beat.Widget]] } }))
			-- beat's own is in the corner then.
			App.navigator.page = App.navigator:pageFor({ kind = "library" })
			App:refresh()
			screen:draw()
			screen:click(1200 - 8 - 18, 8 + 18)
			test.equal(App.navigator.page.kind, "settings")
		end

		-- A sidebar with the player in it that takes most of the window is folded, and the bar is back.
		theme.sidebarLayout = { isFixed = true, padding = 0, top = { { widget = "free", width = 550, height = 200, items = { { widget = "controls" } } } } }
		theme.sidebar, theme.playerBar, theme.styleCache = 550, { isHidden = true }, nil
		test.falsy(metrics.hasBar(App, 1200))
		test.truthy(metrics.hasBar(App, 780))
		test.truthy(metrics.sidebarWidth(App, 780) < 100)
		test.truthy(metrics.playerBarHeight(theme) > 0)
		screen:close()

		-- And the key for when it is the colors.
		App:act({ type = "theme", name = "file:gone" })
		App:event({ name = "keyPress", window = App.window, key = "D", modifiers = { ctrl = true, shift = true } } --[[@as beat.AppEvent]])
		test.equal(App.services.settings.values.theme, "night")
	end)

	test.it("the full player has what a skin puts in it, and what its buttons open is there", function()
		local screen = open(1200, 700)
		wear({ player = { align = "center", items = { { widget = "cover", size = 200 }, { widget = "controls", buttons = { "play", "queue", "more", "equalizer" } } } } }, "home")
		for _, message in ipairs({ { type = "open", overlay = "now_playing" }, { type = "toggleQueue" } }) do
			App:act(message --[[@as beat.AnyMessage]])
			pass(screen, 0.5)
		end
		test.equal(#placedOf("page:player").places.list, 2)
		test.truthy(App:overlay("queue"))
		screen:close()
	end)

	test.it("pages are gone through and arranged in the editor, undone, and put back", function()
		local screen = open(1280, 720)
		local service = App.services.appearance
		fs.mkdirAll(files.folder())
		local file = files.folder() .. "/pages.json"
		fs.write(file, '{ "name": "Pages" }')
		service:readFiles()
		App:act({ type = "theme", name = "file:pages" })
		App:act({ type = "open", overlay = "skin_editor" })
		screen:draw()
		screen:draw()
		local state = assert(App.overlays[1]).state --[[@as beat.SkinEditorState]]
		---@param action string
		---@param more table?
		local function act(action, more)
			local message = more or {}
			message.type, message.custom, message.action = "barEdit", true, action
			App:act(message)
			screen:draw()
		end
		---@param area string
		---@return string
		local function parts(area)
			local names = {} ---@type string[]
			for at, widget in ipairs(state.layouts[area]?.items or {}) do names[at] = widget.part or widget.widget end
			return table.concat(names, " ")
		end
		---@param area string
		---@param name string
		local function middle(area, name)
			for _, spot in ipairs(state.spots) do
				if spot.area == area and (spot.widget?.part or spot.widget?.widget) == name then return math.floor(state.sceneX + spot.x + spot.width / 2), math.floor(state.sceneY + spot.y + math.min(20, spot.height / 2)) end
			end
			error("no " .. name)
		end
		for _, page in ipairs({ "library", "playlists", "album", "artist", "player", "home" }) do
			act("scene", { value = page })
			test.truthy(state.layouts["page:" .. page], page)
		end
		service:flush()
		test.equal(assert(fs.read(file)), '{ "name": "Pages" }', "looking at a page writes nothing")

		-- The album list goes over the title, and a cover out of the bar onto the page.
		act("scene", { value = "library" })
		local x, y = middle("page:library", "list")
		local toX, toY = middle("page:library", "head")
		screen:drag(x, y, toX, toY - 18)
		screen:draw()
		test.equal(parts("page:library"), "list head")
		x, y = middle("playerBar", "cover")
		toX, toY = middle("page:library", "list")
		screen:drag(x, y, toX, toY - 18)
		screen:draw()
		test.equal(parts("page:library"), "cover list head")
		act("undo")
		test.equal(parts("page:library"), "list head")
		service:flush()
		local saved = files.parse("pages.json", assert(fs.read(file)))
		test.equal(saved.problem, nil)
		test.equal(saved.pages?.library?.items?.[1]?.part, "list")
		test.equal(saved.pages?.home, nil, "only what changed is written")
		-- The switch for a heading, as a press on it does it: off, and on again.
		act("scene", { value = "home" })
		local shelf = assert(state.layouts["page:home"]?.items?.[1])
		act("down", { widget = shelf })
		act("up")
		---@return beat.CustomMessage
		local function heading()
			local found ---@type beat.CustomMessage?
			local settingsList = require("beat.app.components.settings_list")
			local real = settingsList.toggle
			settingsList.toggle = function(app, props)
				if props.onClick.key == "heading" then found = props.onClick --[[@as beat.CustomMessage]] end
				return real(app, props)
			end
			App:refresh()
			screen:draw()
			settingsList.toggle = real
			return assert(found)
		end
		for _, isShown in ipairs({ false, true, false, true }) do
			App:act(heading())
			screen:draw()
			test.equal(shelf.heading ~= false, isShown)
		end
		act("scene", { value = "library" })
		act("scroll", { by = 3 })
		act("resetPage")
		test.equal(parts("page:library"), "head list")
		service:flush()
		test.equal(files.parse("pages.json", assert(fs.read(file))).pages?.library, nil)
		App:act({ type = "dismiss" })
		screen:close()
		fs.delete(file)
		themes.setFiles({})
	end)
end

test.it("a part of a plugin that breaks takes the plugin out, not the page", function()
	local off ---@type string?
	local guarded = require("beat.app.plugin_guard").page({ view = || -> wonderland.div(), parts = { bad = { label = "Bad", view = function() error("broken") end } } } --[[@as beat.PageSurface]],
		{ name = "other" } --[[@as beat.Plugin]], function(_, reason) off = reason end)
	local made, height = assert(pageLayout.part(guarded, "bad")).view(App, { kind = "a", state = {} }, { width = 1, height = 1 } --[[@as wonderland.RenderWindow]], 100, { widget = "part" }, 0)
	test.equal(made, nil)
	test.equal(height, 0)
	test.truthy(off?.find(off, "broken"))
	test.equal(assert(pageLayout.part(guarded, "bad")).label, "Bad")
end)

test.skipIf(not canRender)("a page does not say its name again where the bar of the skin does", function()
	local elements = require("wonderland.element")
	local function countOf(root, value, size)
		local count, stack = 0, { root }
		while #stack > 0 do
			local node = table.remove(stack)
			if elements.textOf(node) == value and (require("wonderland.style").at(node.baseStyle).fontSize or 0) >= size then count = count + 1 end
			local child = node.childFirst
			while child ~= 0 do stack[#stack + 1] = elements.at(child) child = elements.at(child).nextSibling end
		end
		return count
	end
	for _, case in ipairs({ { "night", 1200, 1 }, { "file:hive", 1200, 0 }, { "file:hive", 400, 1 } }) do
		local screen = open(case[2], 800)
		App:act({ type = "theme", name = case[1] })
		for kind, title in pairs({ playlists = "Playlists", settings = "Settings" }) do
			App:act({ type = "navigate", page = { kind = kind } })
			pass(screen, 0.5)
			elements.beginFrame()
			local big = App.services.appearance.theme:type("xxl")
			local page = App.navigator.page
			local view = App.registry:page(kind).view(App, page, screen.window)
			test.equal(countOf(view, title, big), case[3], title .. " in " .. case[1] .. " at " .. case[2])
		end
		screen:close()
	end
end)
