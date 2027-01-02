-- What a plugin can add to beat from outside, and what happens when it cannot: menu entries,
-- message hooks, overlays, versions that do not match, names that are not its own, and a mistake
-- that must not take the app with it. The app is built headlessly, so nothing here needs a window.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local files = require("beat.files")
local wonderland = require("wonderland")
local path = require("path")
local json = require("json")
local paths = require("beat.paths")
local Library = require("beat.music.library")
local App = require("beat.app")
local beat = require("beat")
local settingsPage = require("beat.app.pages.settings")
local Picker = require("beat.app.services.system.picker")
local settingsModel = require("beat.app.services.settings.model")
local elements = require("wonderland.element")

local canRender = true
do
	local ok = pcall(function()
		wonderland.headless.new(function() return wonderland.div() end, { width = 8, height = 8 }):close()
	end)
	canRender = ok
end

local realPickStart, realPickPoll = Picker.start, Picker.poll

-- Settings, tags and the library cache are written under `paths.directory`; a test must not put
-- its fixtures where the person's real library cache lives.
local configDirectory = os.tmpname() .. "-beat-plugins"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local realDirectory = paths.directory
paths.directory = function() return configDirectory end

test.afterAll(function()
	files.drain()
	paths.directory = realDirectory
	fs.rmdir(configDirectory)
end)

test.afterEach(function()
	files.drain()
	Picker.start, Picker.poll = realPickStart, realPickPoll
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
	-- The folder and the settings file are this test's fixtures, not the person's. A switch test
	-- reads the file back, so it must not leak into the next test or into a real launch.
	local folder = paths.file("plugins")
	if fs.isdir(folder) then fs.rmdir(folder) end
	fs.delete(paths.file("settings.json"))
end)

local function fixture()
	local library = Library.new("/beat-plugin-fixtures")
	local dir = "/beat-plugin-fixtures/Artist/Album"
	for at = 1, 2 do
		library:add(
			{
				format = "FLAC",
				sampleRate = 44100,
				channels = 2,
				duration = 180,
				hasPicture = false,
				tags = { title = "Track " .. at, artist = "Artist", album = "Album", albumArtist = "Artist", track = at }
			},
			{ path = dir .. "/" .. at .. ".flac", dir = dir, name = at .. ".flac", ext = "flac" },
			nil
		)
	end
	library:finish()
	return library
end

---@class TestAction
---@field title string
---@field icon string?
---@field message beat.Message
---@field tone string?

---@param actions beat.MenuAction[]
---@param title string
local function action(actions, title)
	for _, entry in ipairs(actions) do
		if entry.title == title then return entry end
	end
	return nil
end

---@class TestFolderMessage: beat.MessageFields
---@field type "bandcamp:folder"
---@field path string?

---@param message beat.AnyMessage
---@return message is TestFolderMessage
local function isFolderMessage(message)
	return message.type == "bandcamp:folder"
end

---@class TestPingMessage: beat.MessageFields
---@field type "counter:ping"
---@field by number

---@param message beat.AnyMessage
---@return message is TestPingMessage
local function isPingMessage(message)
	return message.type == "counter:ping"
end

---@class TestProbePrivate
---@field answer number
---@field host unknown

---@param value unknown
---@return value is TestProbePrivate
local function isProbePrivate(value)
	if type(value) ~= "table" then return false end
	return type(value.answer) == "number"
end

---@param text string
---@return boolean
local function reported(text)
	for _, toast in ipairs(App.services.toasts.list) do
		if toast.text:find(text, 1, true) ~= nil then return true end
	end
	-- What a plugin raised is on the plugins page and behind the toast rather than on it.
	for _, plugin in ipairs(App.pluginStates) do
		if plugin.reason ~= nil and plugin.reason:find(text, 1, true) ~= nil then return true end
	end
	return false
end

---@param ctx beat.MenuContext
---@return beat.Message
local function openInRateYourMusic(ctx)
	local album = assert(ctx.album)
	return { type = "openURL", url = "https://rateyourmusic.com/album/" .. album.id }
end

---@param name string
---@return beat.PluginStatus?
local function entry(name)
	for _, value in ipairs(App.pluginStates or {}) do
		if value.name == name then return value end
	end
	return nil
end

--- Writes one plugin bundle into the config directory's plugins folder and returns its path.
---@param name string
---@param body string
local function writePlugin(name, body)
	local folder = paths.file("plugins")
	fs.mkdirAll(folder)
	local file = path.join(folder, name)
	test.truthy(fs.write(file, body), "the plugin fixture was written")
	return file
end

-- A file in the shape `lde bundle` writes: a private module and a bundled copy of `json` in
-- `package.preload`, then the entry module, whose return value is the plugin table. The copy of
-- json must not replace the host's.
local PROBE = [[
package.preload["probe.private"] = function()
	return { answer = 42, host = require("json") }
end
package.preload["json"] = function()
	return { tampered = true }
end
package.preload["probe"] = function()
	return {
		name = "probe",
		version = "2.3.4",
		setup = function(beat)
			local private = require("probe.private")
			beat.action({
				menu = "album",
				title = "Private answer",
				message = { type = "toast", text = "answer " .. private.answer },
			})
		end,
	}
end
return package.preload["probe"](...)
]]
test.it("adds an album action whose message reaches the service it names", function()
	local plugin = beat.plugin({ name = "rym", version = "1.0.0", setup = function(handle)
		handle.action({ menu = "album", title = "Open in Rate Your Music", message = openInRateYourMusic })
	end })
	App:init({ scan = false, plugins = { plugin } })
	App.services.library.current = fixture()
	local album = assert(App.services.library.current.albums[1])

	---@type TestAction[]
	local actions = App.registry:actions("album", { album = album })
	local entry = assert(action(actions, "Open in Rate Your Music"))
	test.truthy(entry ~= nil, "the plugin's entry is in the album menu")
	test.equal(entry.message.type, "openURL")

	local opened
	App.services.system.open = function(_, url)
		opened = url
		return true
	end

	App:act({ type = "open", overlay = "menu", menu = "album", id = album.id, x = 30, y = 30 })
	test.truthy(App:overlay("menu") ~= nil, "the album menu opens")
	App:act(entry.message)
	test.equal(opened, "https://rateyourmusic.com/album/" .. album.id, "the system service got the URL")
	test.equal(App:overlay("menu"), nil, "the menu closes as the message passes")
end)

test.it("lets an interceptor cancel a message and send another one", function()
	local replayed = 0
	---@param message beat.AnyMessage
	---@param app beat.App
	---@param proceed fun(message: beat.AnyMessage?)
	local function shuffleFirst(message, app, proceed)
		if message.type ~= "playAlbum" then error("a playAlbum interceptor saw " .. message.type) end
		if message.shuffle ~= true then
			replayed = replayed + 1
			app:act({ type = "playAlbum", id = message.id, shuffle = true })
			return
		end
		proceed(message)
	end
	local plugin = beat.plugin({ name = "shuffler", version = "1.0.0", setup = function(handle)
		handle.intercept("playAlbum", shuffleFirst)
	end })
	App:init({ scan = false, plugins = { plugin } })
	App.services.library.current = fixture()
	local album = assert(App.services.library.current.albums[1])

	local calls = {}
	App.services.playback.playAlbum = function(_, id, shuffle)
		calls[#calls + 1] = { id = id, shuffle = shuffle }
	end

	App:act({ type = "playAlbum", id = album.id })
	test.equal(replayed, 1, "the interceptor saw the original")
	test.equal(#calls, 1, "the original was cancelled and only the replay arrived")
	test.equal(calls[1].id, album.id)
	test.equal(calls[1].shuffle, true, "the replay is the shuffled one the interceptor made")
end)

test.it("delivers a plugin's own message through its overlay, page, service and listener", function()
	local seen = {}
	local plugin = beat.plugin({ name = "courier", version = "1.0.0", setup = function(handle)
		handle.page("courier:page", {
			new = function() return {} end,
			---@param app beat.App
			---@param page beat.PageInstance
			---@param message beat.AnyMessage
			update = function(app, page, message)
				if app ~= nil and page ~= nil and message.type == "courier:note" then seen[#seen + 1] = "page" end
				return false
			end,
			view = function() return wonderland.div() end
		})
		handle.overlay("courier:card", {
			new = function() return {} end,
			---@param app beat.App
			---@param overlay beat.OverlayInstance<beat.OverlayState>
			---@param message beat.AnyMessage
			update = function(app, overlay, message)
				if app ~= nil and overlay ~= nil and message.type == "courier:note" then seen[#seen + 1] = "overlay" end
				return false
			end
		})
		---@param _ beat.ServiceInstance
		---@param message beat.AnyMessage
		local function onNote(_, message)
			if message.type == "courier:note" then seen[#seen + 1] = "service" end
		end
		handle.service("courier:service", { needs = {}, on = { ["courier:note"] = onNote }, new = function() return {} end })
		handle.on("courier:note", function(message, _)
			if message.type == "courier:note" then seen[#seen + 1] = "listener" end
		end)
	end })
	App:init({ scan = false, plugins = { plugin } })

	App:act({ type = "navigate", page = { kind = "courier:page" } })
	App:act({ type = "open", overlay = "courier:card" })
	App:act({ type = "courier:note", custom = true })
	test.equal(table.concat(seen, ","), "overlay,page,service,listener")
end)

test.it("tells listeners about a message after it has been delivered", function()
	local heard = {}
	---@param message { type: string, track: { title: string } }
	---@param app beat.App
	local function noteStart(message, app)
		heard[#heard + 1] = message.track.title .. "@" .. tostring(app ~= nil)
	end
	local plugin = beat.plugin({ name = "listener", version = "1.0.0", setup = function(handle)
		handle.on("trackStarted", noteStart)
	end })
	App:init({ scan = false, plugins = { plugin } })

	App:act({ type = "trackStarted", track = { title = "A Track" }, position = 0 })
	test.equal(#heard, 1)
	test.equal(heard[1], "A Track@true", "the listener saw the delivered message and the app")
end)

---@class TestPanelState: beat.OverlayState
---@field value unknown

---@param _ beat.App
---@param params beat.OverlayParams
---@return TestPanelState
local function panelCard(_, params) return { value = params.value } end

test.it("opens an overlay a plugin named after itself", function()
	local plugin = beat.plugin({ name = "panel", version = "1.0.0", setup = function(handle)
		handle.overlay("panel:card", { new = panelCard })
	end })
	App:init({ scan = false, plugins = { plugin } })

	App:act({ type = "open", overlay = "panel:card", value = 7 })
	local overlay = App:overlay("panel:card")
	test.truthy(overlay ~= nil, "the namespaced overlay opens")
	test.equal(overlay.state.value, 7, "it was given the message that opened it")
end)

test.it("leaves out a plugin whose version requirement does not match", function()
	local baseRan, needsRan = false, false
	---@type beat.PluginModule
	local base = { name = "base", version = "1.0.0", setup = function() baseRan = true end }
	---@type beat.PluginModule
	local needs = { name = "needs", version = "1.0.0", requires = { base = "^2.0.0" }, setup = function() needsRan = true end }
	App:init({ scan = false, plugins = { base, needs } })

	test.truthy(baseRan, "the plugin it wanted was loaded")
	test.falsy(needsRan, "the plugin that wanted the wrong version never set up")
	test.truthy(reported("needs plugin base ^2.0.0"), "and the mismatch was reported")
end)

--- A complete album for a registry visibility test: the context's album field is a real Album.
---@param id number
---@return beat.Album
local function albumStub(id)
	return { id = id, key = "album-" .. id, title = "Album", artist = "Artist", tracks = {}, artistId = id, modified = 0, trackCount = 0, duration = 0 }
end

test.it("refuses a page that is not named after its plugin", function()
	local plugin = beat.plugin({ name = "sloppy", version = "1.0.0", setup = function(handle)
		handle.action({ menu = "album", title = "Should be rolled back", message = { type = "toast", text = "never" } })
		handle.page("home", { view = function() return wonderland.div() end })
	end })
	App:init({ scan = false, plugins = { plugin } })

	test.equal(action(App.registry:actions("album", { album = albumStub(1) }), "Should be rolled back"), nil, "the registrations made before the bad page were taken back")
	test.equal(App.registry:page("home"), require("beat.app.pages.home"), "the built-in page is still there")
	test.truthy(reported("must be named"), "the reason was reported")
end)

test.it("adds a page a plugin named after itself", function()
	local plugin = beat.plugin({ name = "panel", version = "1.0.0", setup = function(handle)
		handle.page("panel:page", { new = function() return { hello = true } end, view = function() return wonderland.div() end })
	end })
	App:init({ scan = false, plugins = { plugin } })

	App:act({ type = "navigate", page = { kind = "panel:page" } })
	test.equal(App.navigator.page.kind, "panel:page", "the namespaced page is navigated to")
	test.equal(App.navigator.page.state.hello, true, "it was given the state its surface starts with")
end)

test.it("puts a plugin's destination in the sidebar model and reaches its page", function()
	---@type beat.PluginModule
	local plugin = {
		name = "bandcamp",
		version = "1.0.0",
		---@param handle beat.PluginHandle
		setup = function(handle)
			handle.page("bandcamp:search", { new = function() return { hello = true } end, view = function() return wonderland.div() end })
			handle.nav({ id = "bandcamp:search", title = "Bandcamp", icon = "search", page = { kind = "bandcamp:search" } })
		end
	}
	App:init({ scan = false, plugins = { plugin } })

	local entries = App.registry:nav()
	test.equal(#entries, 1)
	test.equal(assert(entries[1]).id, "bandcamp:search")
	test.equal(assert(entries[1]).title, "Bandcamp")
	test.equal(assert(entries[1]).page.kind, "bandcamp:search")

	App:act({ type = "navigate", page = entries[1].page })
	test.equal(App.navigator.page.kind, "bandcamp:search", "the sidebar entry's page is reachable")
	test.equal(App.navigator.page.state.hello, true)
end)

test.it("refuses a nav entry that is not named after its plugin, and rolls back the rest", function()
	---@type beat.PluginModule
	local plugin = {
		name = "sloppy",
		version = "1.0.0",
		---@param handle beat.PluginHandle
		setup = function(handle)
			handle.action({ menu = "album", title = "Should be rolled back", message = { type = "toast", text = "never" } })
			handle.nav({ id = "search", title = "Sloppy", icon = "search", page = { kind = "home" } })
		end
	}
	App:init({ scan = false, plugins = { plugin } })

	test.equal(#App.registry:nav(), 0, "the un-namespaced entry is not in the sidebar")
	test.equal(action(App.registry:actions("album", { album = albumStub(1) }), "Should be rolled back"), nil, "the registrations made before the bad nav entry were taken back")
	test.truthy(reported("must be named"), "the reason was reported")
end)

--- Whether a value is the More tab's open message.
---@param value unknown
---@return value is beat.OpenMessage
local function isMoreMenu(value)
	if type(value) ~= "table" then return false end
	return value.type == "open" and value.overlay == "mobile_menu"
end

--- Whether the frame drew a line of this text.
---@param screen wonderland.Headless
---@param value string
---@return boolean
local function hasText(screen, value)
	local layout = screen:getPlugin("layout")
	if type(layout) ~= "table" or type(layout.contexts) ~= "table" then return false end
	---@type wonderland.plugin.Layout.Context?
	local ctx
	for _, context in pairs(layout.contexts) do ctx = context end
	if ctx == nil then return false end
	local tree = ctx.screen
	local root = ctx.root
	if tree == nil or root == nil then return false end
	local found = false
	local function walk(index)
		if found then return end
		local node = tree:node(index)
		local element = elements.pointers[node.element]
		local label = element ~= nil and elements.textOf(element) or nil
		if label ~= nil and label:find(value, 1, true) ~= nil then
			found = true
			return
		end
		for child = 0, node.childCount - 1 do
			local nextIndex = tree.childIndices[node.firstChild + child - 1]
			if nextIndex ~= nil then walk(nextIndex) end
		end
	end
	walk(root)
	return found
end

--- Whether the frame has a box whose click message navigates to this page kind.
---@param screen wonderland.Headless
---@param kind string
---@return boolean
local function navigatesTo(screen, kind)
	local layout = screen:getPlugin("layout")
	if type(layout) ~= "table" or type(layout.contexts) ~= "table" then return false end
	---@type wonderland.plugin.Layout.Context?
	local ctx
	for _, context in pairs(layout.contexts) do ctx = context end
	if ctx == nil then return false end
	local tree = ctx.screen
	local root = ctx.root
	if tree == nil or root == nil then return false end
	local found = false
	local function walk(index)
		if found then return end
		local node = tree:node(index)
		local element = elements.pointers[node.element]
		if element ~= nil and element.onclick ~= 0 then
			local message = elements.messages[element.onclick]
			if type(message) == "table" and message.type == "navigate" and type(message.page) == "table"
				and message.page.kind == kind then
				found = true
				return
			end
		end
		for child = 0, node.childCount - 1 do
			local nextIndex = tree.childIndices[node.firstChild + child - 1]
			if nextIndex ~= nil then walk(nextIndex) end
		end
	end
	walk(root)
	return found
end

test.skipIf(not canRender)("keeps plugin destinations in the desktop sidebar and the phone's More menu", function()
	local plugin = beat.plugin({
		name = "bandcamp",
		version = "1.0.0",
		setup = function(handle)
			handle.page("bandcamp:search", { new = function() return {} end, view = function() return wonderland.div() end })
			handle.nav({ id = "bandcamp:search", title = "Bandcamp", icon = "search", page = { kind = "bandcamp:search" }, order = 50 })
		end
	})
	App:init({ scan = false, plugins = { plugin } })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.scan.job = nil
	App.navigator.page = App.navigator:pageFor({ kind = "home" })
	local previousLayout = App.layoutPlugin

	local desktop = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 720 })
	App.layoutPlugin = desktop.plugins.layout
	desktop:draw()
	test.truthy(hasText(desktop, "Home"), "the desktop sidebar keeps its built-in destinations")
	test.truthy(hasText(desktop, "Bandcamp"), "the plugin destination is in the desktop sidebar")
	test.truthy(navigatesTo(desktop, "bandcamp:search"), "its row opens the plugin page")
	desktop:close()

	local phone = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 390, height = 844 })
	App.layoutPlugin = phone.plugins.layout
	phone:draw()
	test.truthy(hasText(phone, "Home"), "the phone bar names the tab that is showing")
	test.falsy(hasText(phone, "More"), "and no other")
	test.truthy(navigatesTo(phone, "library"), "the others are its icons: Library")
	test.truthy(navigatesTo(phone, "playlists"), "Playlists")
	test.truthy(navigatesTo(phone, "search"), "and Search")
	test.falsy(hasText(phone, "Bandcamp"), "the plugin destination is not a bottom tab")
	test.falsy(navigatesTo(phone, "bandcamp:search"), "and no bottom tab opens the plugin page")

	-- The More tab is still the fifth of the five fixed tabs.
	local more = phone:event({ name = "mousePress", window = phone.window, x = 351, y = 815, button = 1 })
	test.truthy(isMoreMenu(more), "the More tab is a touch target")
	if not isMoreMenu(more) then return end
	test.equal(more.type, "open")
	test.equal(more.overlay, "mobile_menu")
	App:act(more)
	phone:draw()
	test.truthy(App:overlay("mobile_menu") ~= nil, "the More menu opens")
	test.truthy(hasText(phone, "Bandcamp"), "the plugin destination is in the More menu")
	test.truthy(navigatesTo(phone, "bandcamp:search"), "its More row opens the plugin page")

	phone:close()
	App.layoutPlugin = previousLayout
end)

--- Whether the frame has a box sending this click message, optionally for this file.
---@param screen wonderland.Headless
---@param kind string
---@param file string?
---@return boolean
local function hasClick(screen, kind, file)
	local layout = screen:getPlugin("layout")
	if type(layout) ~= "table" or type(layout.contexts) ~= "table" then return false end
	---@type wonderland.plugin.Layout.Context?
	local ctx
	for _, context in pairs(layout.contexts) do ctx = context end
	if ctx == nil then return false end
	local tree = ctx.screen
	local root = ctx.root
	if tree == nil or root == nil then return false end
	local found = false
	local function walk(index)
		if found then return end
		local node = tree:node(index)
		local element = elements.pointers[node.element]
		if element ~= nil and element.onclick ~= 0 then
			local message = elements.messages[element.onclick]
			if type(message) == "table" and (message.sends or message).type == kind and (file == nil or (message.sends or message).file == file) then
				found = true
				return
			end
		end
		for child = 0, node.childCount - 1 do
			local nextIndex = tree.childIndices[node.firstChild + child - 1]
			if nextIndex ~= nil then walk(nextIndex) end
		end
	end
	walk(root)
	return found
end

test.skipIf(not canRender)("lists only installed folder plugins with name, version, status and Remove", function()
	writePlugin("installed.lua", [[
return {
	name = "installed",
	version = "2.1.0",
	author = "Riley",
	description = "An installed test plugin",
	setup = function() end,
}
]])
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.settings:save()
	App.navigator.page = App.navigator:pageFor({ kind = "settings", section = "plugins" })
	local previousLayout = App.layoutPlugin

	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 1800 })
	App.layoutPlugin = screen.plugins.layout
	App.window = screen.window
	App.assets = screen.assets
	screen:draw()

	test.truthy(hasText(screen, "Installed"), "the installed plugin is listed by name")
	test.truthy(hasText(screen, "v2.1.0"), "with its version")
	test.falsy(hasText(screen, "Loaded"), "and not that it runs, which is what one does")
	test.truthy(hasClick(screen, "pluginRemove", "installed.lua"), "with a Remove control")
	test.falsy(hasClick(screen, "pluginEnabled", "installed.lua"), "the installed row has no switch")
	test.falsy(hasClick(screen, "pluginRemove", "ratings"), "built-ins are not in the installed list")
	test.truthy(hasClick(screen, "pluginsInstall"), "the Add a plugin card has the URL Install button")
	test.truthy(hasClick(screen, "pluginPick"), "and Import file")
	test.truthy(hasClick(screen, "openPluginsFolder"), "and the plugins folder button")

	screen:close()
	App.layoutPlugin = previousLayout
end)

test.it("asks the folder dialog for a plugin and answers with the path or nil", function()
	local replies = {}
	---@type beat.PluginModule
	local plugin = {
		name = "bandcamp",
		version = "1.0.0",
		---@param handle beat.PluginHandle
		setup = function(handle)
			handle.on("bandcamp:folder", function(message)
				if not isFolderMessage(message) then return end
				replies[#replies + 1] = { path = message.path }
			end)
		end
	}
	App:init({ scan = false, plugins = { plugin } })

	---@type { title: string? }?
	local started
	---@param _ unknown
	---@param opts { title: string? }?
	Picker.start = function(_, opts)
		started = opts
		return { file = "stand-in", platform = "test" }
	end
	Picker.poll = function() return "/music/Downloaded" end

	App:act({ type = "pickFolder", reply = "bandcamp:folder" })
	if started == nil then error("the folder picker never started") end
	test.equal(started.title, "Choose a folder")
	local window = { width = 1200, height = 720, shouldRedraw = false }
	App:tick(10, window)
	test.equal(replies[1].path, "/music/Downloaded", "the chosen folder came back as the reply")

	Picker.poll = function() return nil, "cancelled" end
	App:act({ type = "pickFolder", reply = "bandcamp:folder" })
	App:tick(11, window)
	test.equal(#replies, 2)
	test.equal(replies[2].path, nil, "a cancelled dialog answers with no path")
end)

test.it("builds a service a plugin added and lets it answer its own messages", function()
	local answered = 0
	---@param _ beat.ServiceInstance
	---@param message beat.Message
	local function onPing(_, message)
		if not isPingMessage(message) then error("a counter:ping service saw " .. message.type) end
		answered = answered + message.by
	end
	---@type beat.Service
	local service = { needs = {}, on = { ["counter:ping"] = onPing }, new = function() return {} end }

	local plugin = beat.plugin({ name = "counter", version = "1.0.0", setup = function(handle) handle.service("counter:service", service) end })
	App:init({ scan = false, plugins = { plugin } })

	App:act({ type = "counter:ping", by = 2 })
	test.equal(answered, 2, "the service was built and owns the message it handles")
end)

test.it("passes every value a plugin service's step returns on to the tick", function()
	---@type beat.ServiceInstance?
	local made = nil
	---@type beat.Service
	local service = {
		needs = {},
		on = {},
		new = function()
			made = {}
			return made
		end,
		-- Nothing to build again, back at the frame rate, a repaint of what a canvas draws, and a
		-- wake-up while hidden: a spinner turning in a dialog.
		step = function() return nil, true, true, 0.5 end
	}
	local plugin = beat.plugin({ name = "spinner", version = "1.0.0", setup = function(handle) handle.service("spinner:service", service) end })
	App:init({ scan = false, plugins = { plugin } })

	local instance = assert(made, "the plugin's service was built")
	local step = assert(instance.step, "the guard put its step on the instance")
	local changed, busy, repaint, hidden = step(instance, 1)
	test.equal(changed, nil)
	test.equal(busy, true)
	test.equal(repaint, true, "the repaint reaches the tick")
	test.equal(hidden, 0.5, "and the hidden wake-up")
end)

test.it("switches off a service whose handler raises", function()
	local calls = 0
	---@param _ beat.ServiceInstance
	---@param _message beat.Message
	local function explode(_, _message)
		calls = calls + 1
		error("the service exploded")
	end
	---@type beat.Service
	local service = { needs = {}, on = { ["bad:ping"] = explode }, new = function() return {} end }

	local plugin = beat.plugin({ name = "bad", version = "1.0.0", setup = function(handle) handle.service("bad:service", service) end })
	App:init({ scan = false, plugins = { plugin } })

	App:act({ type = "bad:ping" })
	test.equal(calls, 1)
	test.truthy(reported("Plugin bad crashed and was switched off"), "the failure was reported")

	App:act({ type = "bad:ping" })
	test.equal(calls, 1, "the switched-off service does not answer again")
	App:act({ type = "toast", text = "after the failure" })
	test.truthy(reported("after the failure"), "the rest of the app still delivers messages")
end)

test.it("switches off a plugin whose hook raises, after one report, and carries on", function()
	local calls = 0
	local plugin = beat.plugin({ name = "broken", version = "1.0.0", setup = function(handle)
		handle.wrap("page:home", function()
			calls = calls + 1
			error("the hook exploded")
		end)
	end })
	App:init({ scan = false, plugins = { plugin } })

	local home = App.registry:page("home")
	test.equal(calls, 1, "the hook was called once")
	test.equal(type(home.view), "function", "the page it wrapped still works")

	App.registry:page("home")
	test.equal(calls, 1, "the switched-off plugin is not called again")
	test.truthy(reported("Plugin broken crashed and was switched off"), "the failure was reported")

	local reports = 0
	for _, toast in ipairs(App.services.toasts.list) do
		if toast.text:find("Plugin broken", 1, true) ~= nil then reports = reports + 1 end
	end
	test.equal(reports, 1, "it was reported once, not once per frame")

	App:act({ type = "toast", text = "still working" })
	test.truthy(reported("still working"), "the rest of the app still delivers messages")
end)

local pointers = elements.pointers

local function findText(node, value)
	if elements.textOf(node) == value then return node end
	local child = node.childFirst
	for _ = 1, node.childCount do
		local nextChild = assert(pointers[child])
		local found = findText(nextChild, value)
		if found ~= nil then return found end
		child = nextChild.nextSibling
	end
	return nil
end

--- An app with one outside plugin, on a screen that shows its page.
---@param setup fun(handle: beat.PluginHandle)
local function withPlugin(setup)
	App:init({ scan = false, plugins = { beat.plugin({ name = "bad", version = "1.0.0", setup = setup }) } })
	App.services.settings.values.root = "/beat-plugin-fixtures"
	App.services.library.current = fixture()
	App.services.scan.job = nil
end

---@return wonderland.Element
local function shown() return require("beat.app.shell").view(App, assert(App.window)) end

test.it("shows a page that raises as stopped, and stays usable", function()
	if not canRender then return end
	local views = 0
	withPlugin(function(handle)
		handle.page("bad:page", { view = function(app)
			views += 1
			return app:aMethodAnOlderBeatHad()
		end })
	end)
	local screen = wonderland.headless.new(function(window, assets)
		App.window, App.assets = window, assets
		App.services.covers:use(assets)
		return shown()
	end, { width = 900, height = 600 })
	App.uiPlugin, App.layoutPlugin = screen.plugins.ui, screen.plugins.layout

	App:act({ type = "navigate", page = { kind = "bad:page" } })
	screen:draw()
	screen:draw()
	test.equal(views, 1, "it is not asked again")
	test.equal(App.navigator.page.kind, "bad:page")
	test.truthy(findText(shown(), "bad stopped working") ~= nil, "the page says so")
	test.truthy(reported("Plugin bad crashed and was switched off"))
	test.truthy(assert(assert(entry("bad")).reason):find("aMethodAnOlderBeatHad", 1, true) ~= nil, "and why is kept for the plugins page")

	App:act({ type = "navigate", page = { kind = "home" } })
	screen:draw()
	test.equal(App.navigator.page.kind, "home")
	App:act({ type = "back" })
	screen:draw()
	test.equal(App.navigator.page.kind, "bad:page", "its page is still one to come back to")
	screen:close()
	App.uiPlugin, App.layoutPlugin, App.window = nil, nil, nil
end)

test.it("draws a page that works, and stops one that draws nothing", function()
	withPlugin(function(handle)
		handle.page("bad:page", { view = || -> wonderland.div() })
		handle.page("bad:empty", { view = || -> nil --[[@as wonderland.Element]] })
	end)
	App.window = { width = 900, height = 600 }
	App.navigator:go({ kind = "bad:page" })
	App.registry:page("bad:page").view(App, App.navigator.page, assert(App.window))
	test.equal(assert(entry("bad")).state, "loaded")
	test.truthy(App.registry:page("bad:empty").view(App, App.navigator.page, assert(App.window)) ~= nil)
	test.equal(assert(entry("bad")).state, "switched off")
	App.window = nil
end)

test.it("survives every other call into a page and an overlay", function()
	for _, call in ipairs({ "key", "new", "update", "leave", "save", "drop", "dropHint" }) do
		withPlugin(function(handle)
			handle.page("bad:page", { view = || -> wonderland.div(), [call] = function() error("in " .. call) end })
		end)
		App.navigator:go({ kind = "bad:page" })
		App:act({ type = "bad:unheard", custom = true })
		local surface = App.registry:page("bad:page")
		if surface.drop ~= nil then surface.drop(App, App.navigator.page, {}) end
		if surface.dropHint ~= nil then surface.dropHint(App, App.navigator.page) end
		App.navigator:go({ kind = "home" })
		test.equal(App.navigator.page.kind, "home")
		test.truthy(reported("in " .. call), call)
	end
	for _, call in ipairs({ "new", "update", "close", "gone" }) do
		withPlugin(function(handle)
			handle.overlay("bad:panel", { new = || -> {}, view = || -> nil, [call] = function() error("in " .. call) end })
		end)
		App:open("bad:panel")
		App:act({ type = "bad:unheard", custom = true })
		App:closeOverlays(true)
		test.equal(#App.overlays, 0)
		test.truthy(reported("in " .. call), call)
	end
end)

test.it("opens what a plugin raised from its toast, and copies it", function()
	if not canRender then return end
	withPlugin(function(handle)
		handle.page("bad:page", { view = function(app)
			return app:aMethodAnOlderBeatHad(("long"):rep(80))
		end })
	end)
	local screen = wonderland.headless.new(function(window, assets)
		App.window, App.assets = window, assets
		App.services.covers:use(assets)
		return shown()
	end, { width = 900, height = 600 })
	App.uiPlugin, App.layoutPlugin, App.clipboard = screen.plugins.ui, screen.plugins.layout, screen.clipboard
	App:act({ type = "navigate", page = { kind = "bad:page" } })
	screen:draw()

	local toast = assert(App.services.toasts.list[1])
	test.equal(toast.text:find("aMethodAnOlderBeatHad", 1, true), nil, "the toast is a sentence")
	screen:draw()
	test.truthy(findText(shown(), "Click for details") ~= nil)
	local opens = assert(toast.opens)
	test.truthy(toast.expires - toast.at > 10, "it waits to be reached")
	App:act(opens)
	screen:draw()
	test.equal(#App.services.toasts.list, 0, "it is put away once it is open")
	test.truthy(App:overlay("crash") ~= nil)
	test.truthy(findText(shown(), "bad crashed") ~= nil)

	App:act({ type = "copyCrash" })
	local copied = screen.clipboard:getText() or ""
	for _, part in ipairs({ "beat ", "plugin bad 1.0.0", "aMethodAnOlderBeatHad", "stack traceback:", "plugins.test.lua" }) do
		test.truthy(copied:find(part, 1, true) ~= nil, part)
	end
	screen:draw()
	test.truthy(findText(shown(), "Copied") ~= nil)

	App:act({ type = "dismiss" })
	test.equal(App:overlay("crash"), nil)
	App:act(opens)
	test.truthy(App:overlay("crash") ~= nil, "the page's button and the plugins page open it again")
	App:open("crash", { name = "core" })
	test.equal(#App.overlays, 1, "a plugin that works has nothing to open")
	screen:close()
	App.uiPlugin, App.layoutPlugin, App.window, App.clipboard = nil, nil, nil, nil
end)

test.it("keeps where a plugin's setup raised", function()
	withPlugin(function() error("not set up") end)
	local failed = assert(entry("bad"))
	test.equal(failed.state, "failed")
	test.equal(assert(failed.reason):find("stack traceback", 1, true), nil)
	test.truthy(assert(failed.trace):find("stack traceback", 1, true) ~= nil)
	test.truthy(assert(assert(App.services.toasts.list[1]).opens).name == "bad")
end)

test.it("puts back a page a plugin wrapped badly", function()
	withPlugin(function(handle)
		handle.wrap("page:home", || -> { view = function() error("the wrap exploded") end })
	end)
	App.window = { width = 900, height = 600 }
	local home = App.registry:page("home")
	test.truthy(home.view(App, App.navigator.page, assert(App.window)) ~= nil, "beat's own page is drawn in the same frame")
	test.truthy(reported("the wrap exploded"))
	App.window = nil
end)

test.it("starts without a service that cannot be made", function()
	local setups = {
		["aServiceAnOlderBeatHad"] = { needs = { "aServiceAnOlderBeatHad" }, new = || -> {} },
		["cannot be made"] = { new = function() error("cannot be made") end },
		["was not made"] = { new = function() end }
	}
	for reason, module in pairs(setups) do
		withPlugin(function(handle) handle.service("bad:service", module) end)
		test.truthy(reported(reason), reason)
		App:act({ type = "toast", text = "still here" })
		test.truthy(reported("still here"))
	end
end)

test.it("saves and closes past a service that cannot", function()
	withPlugin(function(handle)
		handle.service("bad:service", { new = || -> {
			flush = function() error("cannot flush") end,
			close = function() error("cannot close") end
		} })
	end)
	App.serviceCollection:callEach("flush")
	test.truthy(reported("cannot flush"))
	App:init({ scan = false })
end)

test.it("draws a settings card that raises as nothing", function()
	withPlugin(function(handle)
		handle.settings({ defaults = {}, view = function() error("no card") end, height = function() error("no height") end })
	end)
	local card
	for _, candidate in ipairs(App.registry:settings()) do
		if candidate.plugin.name == "bad" then card = candidate end
	end
	local ctx = { plugin = "bad", values = {}, width = 100, set = || -> { type = "keep" } } --[[@as beat.PluginSettingsContext]]
	card = assert(card)
	test.equal(card.height(App, ctx), 0)
	test.truthy(card.view(App, ctx) ~= nil)
	test.truthy(reported("no height"))
end)

test.it("goes on after an error in what a plugin left behind, but not after one of beat's own", function()
	writePlugin("clicky.lua", [[
		return { name = "clicky", version = "1.0.0", setup = function()
			_G.__beat_click = function() local _ = nil; return _.x end
		end }
	]])
	App:init({ scan = false })
	local plugins, handler = App.plugins, { setMode = function() end } --[[@as winit.EventManager]]
	App.plugins = { { event = function() return _G.__beat_click() end } }
	App.delivering = true
	App:dispatch({ name = "aboutToWait" }, handler)
	test.truthy(reported("Plugin clicky crashed and was switched off"))
	test.equal(assert(entry("clicky")).state, "switched off")
	App:act({ type = "toast", text = "still delivering" })
	test.truthy(reported("still delivering"), "what it was in the middle of does not block the next message")

	App.plugins = { { event = function() error("beat's own mistake") end } }
	local ok, err = pcall(App.dispatch, App, { name = "aboutToWait" }, handler)
	App.plugins = plugins
	_G.__beat_click = nil
	test.equal(ok, false)
	test.truthy(tostring(err):find("beat's own mistake", 1, true) ~= nil)
	test.truthy(tostring(err):find("stack traceback", 1, true) ~= nil, "with where it was raised")
end)

test.it("loads a bundle from the plugins folder and keeps the host's copy of a bundled module", function()
	writePlugin("probe.lua", PROBE)
	App:init({ scan = false })

	local probe = entry("probe")
	test.truthy(probe ~= nil, "the bundle is listed")
	test.equal(probe.state, "loaded")
	test.equal(probe.version, "2.3.4")
	test.equal(probe.builtin, false)
	test.equal(probe.source, path.join(paths.file("plugins"), "probe.lua"))

	local actions = App.registry:actions("album", { album = albumStub(1) })
	test.truthy(action(actions, "Private answer") ~= nil, "the plugin's own module was resolvable and its action was registered")

	-- The bundle's private module is loaded under a name only known at run time; require cannot
	-- resolve it statically, and what it returns is checked like any other outside value.
	local privateName = "probe.private"
	local rawPrivate = require(privateName)
	if not isProbePrivate(rawPrivate) then error("the bundle's private module did not load") end
	local private = (rawPrivate --[[@as TestProbePrivate]])
	test.equal(private.answer, 42, "the plugin's private module is the one it shipped")
	test.equal(type(require("json").encode), "function", "beat's json is still beat's")
	test.equal(require("json").tampered, nil, "the bundle's bundled copy of json did not replace it")
	test.equal(private.host, require("json"), "the plugin sees the host module too")

	-- The answer for every module the bundle asked is kept beside the settings, under the file's
	-- stamp, so the next launch does not look for each of them on disk again.
	files.drain()
	local kept = fs.read(paths.file("plugin_files.json"))
	test.truthy(kept ~= nil, "the module answers are kept in the config directory")
	test.truthy(kept:find("probe.lua", 1, true) ~= nil, "under the bundle file's stamp")
	App:init({ scan = false })
	test.equal(assert(entry("probe")).state, "loaded", "a launch with the answers loads the bundle again")
	test.equal(require("json").tampered, nil, "and the host's copy is still the one in use")
end)

-- What `lde bundle` writes since 0.12: the modules are not listed in `package.preload`, but found in it.
local LAZY_BUNDLE = [[
local modules, around = {}, (getmetatable(package.preload) or {}).__index
setmetatable(package.preload, { __index = function(preload, name)
	local load = modules[name]
	if load then return load() end
	return around and around(preload, name)
end })
modules["NAME"] = function() return function()
	local own = require("NAME.own")
	return { name = "NAME", version = "1.0.0", setup = function()
		_G.__beat_lazy = { own = own, late = require("NAME.late"), host = require("json"), shared = require("shared.lazy") }
	end }
end end
modules["NAME.own"] = function() return function() return "own" end end
modules["NAME.late"] = function() return function() return "late" end end
modules["shared.lazy"] = function() return function() return "NAME" end end
modules["json"] = function() return function() return { tampered = true } end end
for name in pairs(modules) do package.preload[name] = nil end
package.preload["NAME"] = modules["NAME"]()
return package.preload["NAME"](...)
]]
test.it("loads a bundle which only finds its modules when they are asked for", function()
	writePlugin("one.lua", (LAZY_BUNDLE:gsub("NAME", "one")))
	App:init({ scan = false })
	test.equal(assert(entry("one")).state, "loaded")
	local seen = _G.__beat_lazy
	test.equal(seen.own, "own")
	test.equal(seen.late, "late")
	test.equal(seen.host.tampered, nil, "the host's copy of json is still the one in use")

	writePlugin("two.lua", (LAZY_BUNDLE:gsub("NAME", "two")))
	App:init({ scan = false })
	test.equal(assert(entry("one")).state, "loaded")
	test.equal(assert(entry("two")).state, "loaded")
	test.equal(_G.__beat_lazy.shared, "one", "the first plugin provides what both have")
	_G.__beat_lazy = nil
end)

test.it("keeps the host's copy of a module that a compiled program finds but does not list", function()
	writePlugin("lazy.lua", [[
package.preload["compiled.module"] = function() return { from = "plugin" } end
return { name = "lazy", version = "1.0.0", setup = function() end }
]])
	local previous = getmetatable(package.preload)
	setmetatable(package.preload, {
		__index = function(_, name)
			if name == "compiled.module" then return function() return { from = "host" } end end
			return nil
		end
	})
	-- Only known at run time, like the names of a bundle.
	local name = "compiled.module"
	local ok, found = pcall(function()
		App:init({ scan = false })
		return require(name)
	end)
	setmetatable(package.preload, previous)
	package.loaded[name] = nil
	if not ok then error(found) end
	test.equal(assert(entry("lazy")).state, "loaded")
	test.equal((found --[[@as { from: string }]]).from, "host")
end)

test.it("resolves the modules of a bundle that finds them through its own preload metatable", function()
	-- The shape `lde bundle` writes: a lookup set on `package.preload`, its entries cleared, and the
	-- entry module run from there; its other modules are only required once setup runs.
	writePlugin("lazybundle.lua", [[
local modules, around = {}, (getmetatable(package.preload) or {}).__index
setmetatable(package.preload, { __index = function(preload, name)
	local load = modules[name]
	if load then return load() end
	return around and around(preload, name)
end })
modules["lazybundle"] = function() return function()
	return {
		name = "lazybundle",
		version = "1.0.0",
		setup = function(beat)
			local answer = require("lazybundle.answer")
			beat.action({ menu = "album", title = "Lazy answer " .. answer, message = { type = "toast", text = "lazy" } })
		end
	}
end end
modules["lazybundle.answer"] = function() return function() return 7 end end
modules["json"] = function() return function() return { tampered = true } end end
for name in pairs(modules) do package.preload[name] = nil end
package.preload["lazybundle"] = modules["lazybundle"]()
return package.preload["lazybundle"](...)
]])
	App:init({ scan = false })

	test.equal(assert(entry("lazybundle")).state, "loaded")
	local actions = App.registry:actions("album", { album = albumStub(1) })
	test.truthy(action(actions, "Lazy answer 7") ~= nil, "setup required a module only the bundle's lookup finds")
	test.equal(require("json").tampered, nil, "the lookup does not replace the host's json")

	App:init({ scan = false })
	test.equal(package.preload["lazybundle.answer"] ~= nil, true, "a rebuilt app still finds it")
end)

test.it("keeps the host's cpath ahead of entries a bundle adds", function()
	local original = package.cpath
	writePlugin("nativecpath.lua", [[
package.cpath = "/plugin-native/?.so;" .. package.cpath
return {
	name = "nativecpath",
	version = "1.0.0",
	setup = function() end,
}
]])

	---@type string?
	local result
	local ok, err = pcall(function()
		App:init({ scan = false })
		result = package.cpath
	end)
	package.cpath = original
	if not ok then error(err) end
	result = assert(result)

	local entries = {}
	for entry in result:gmatch("[^;]+") do entries[#entries + 1] = entry end
	local host = {}
	for entry in original:gmatch("[^;]+") do host[#host + 1] = entry end
	for index, entry in ipairs(host) do
		test.equal(entries[index], entry, "host cpath entries come first")
	end
	test.equal(entries[#host + 1], "/plugin-native/?.so", "the bundle's entry moved to the end")
	test.equal(#entries, #host + 1, "the bundle's entry is kept once")
end)

test.it("gives a folder plugin the bundle path as handle.file and a built-in nil", function()
	_G.__beat_where_file = nil
	local file = writePlugin("where.lua", [[
return {
	name = "where",
	version = "1.0.0",
	setup = function(handle)
		_G.__beat_where_file = handle.file
	end,
}
]])
	local seenBuiltin = "unset"
	-- Ratings is switched off on a fresh install; turn it on so its setup, and the handle it is
	-- given, run.
	test.truthy(fs.write(paths.file("settings.json"), '{"disabledPlugins":[]}'))
	local realRatings = package.loaded["beat.plugins.ratings"]
	package.loaded["beat.plugins.ratings"] = {
		name = "ratings",
		version = "1.0.0",
		---@param handle beat.PluginHandle
		setup = function(handle) seenBuiltin = handle.file end
	}
	local ok, err = pcall(function() App:init({ scan = false }) end)
	package.loaded["beat.plugins.ratings"] = realRatings
	if not ok then error(err) end

	test.equal(_G.__beat_where_file, file, "the folder plugin was given its bundle file")
	test.equal(seenBuiltin, nil, "a built-in was given no file")
end)

test.it("reports a module clash with the other plugin file that provides it", function()
	writePlugin("first.lua", [[
package.preload["shared.thing"] = function()
	return { from = "first" }
end
return {
	name = "first",
	version = "1.0.0",
	setup = function() end,
}
]])
	writePlugin("second.lua", [[
package.preload["shared.thing"] = function()
	return { from = "second" }
end
return {
	name = "second",
	version = "1.0.0",
	setup = function() end,
}
]])
	App:init({ scan = false })

	test.equal(assert(entry("first")).state, "loaded", "the first file loaded")
	test.equal(assert(entry("second")).state, "loaded", "the second file still loaded")
	test.truthy(reported("shared.thing"), "the clash names the module")
	test.truthy(reported("second.lua"), "the report names the file that clashed")
	test.truthy(reported("first.lua"), "and the other plugin file that already provided the module")
end)

test.it("keeps starting when a plugin file raises, and lets a broken file be switched off", function()
	_G.__beat_broken_runs = nil
	writePlugin("broken.lua", '_G.__beat_broken_runs = (_G.__beat_broken_runs or 0) + 1\nerror("the bundle exploded")')
	App:init({ scan = false })

	local broken = entry("broken.lua")
	test.truthy(broken ~= nil, "the file is listed by its file name")
	test.equal(broken.state, "failed")
	test.truthy(broken.reason ~= nil and broken.reason:find("the bundle exploded", 1, true) ~= nil, "the error is kept for the page")
	test.truthy(reported("broken.lua was not loaded"), "the failure was reported")
	local core = assert(entry("core"))
	test.equal(core.state, "loaded", "the app still loaded its own plugins")
	test.equal(_G.__beat_broken_runs, 1, "the file ran once")

	-- A file that cannot load is the one most worth switching off, and the switch is its name.
	App:act({ type = "pluginEnabled", file = "broken.lua", enabled = false })
	App.services.settings:flush()
	files.drain()
	App:init({ scan = false })

	local brokenOff = assert(entry("broken.lua"))
	test.equal(brokenOff.state, "off", "the next start lists it as off")
	test.equal(_G.__beat_broken_runs, 1, "and does not run the file again")
	_G.__beat_broken_runs = nil
end)

test.it("names bytecode from another LuaJIT as the likely reason it would not load", function()
	writePlugin("other.lua", "\27LJ\1\0not bytecode for this LuaJIT")
	App:init({ scan = false })

	local other = entry("other.lua")
	test.truthy(other ~= nil, "the file is listed by its file name")
	test.equal(other.state, "failed")
	local reason = assert(other.reason)
	test.truthy(reason:find("bytecode", 1, true) ~= nil, "the error says the file is bytecode")
	test.truthy(reason:find("same LuaJIT", 1, true) ~= nil, "and names the likely cause")
end)

test.it("lists a disabled file as off without running it", function()
	fs.write(paths.file("settings.json"), json.encode({ disabledPlugins = { "sleeper.lua" } }))
	writePlugin("sleeper.lua", [[
_G.__beat_sleeper_ran = true
package.preload["sleeper"] = function()
	return {
		name = "sleeper",
		version = "1.0.0",
		setup = function(beat)
			beat.action({
				menu = "album",
				title = "Sleeper action",
				message = { type = "toast", text = "woke" },
			})
		end,
	}
end
return package.preload["sleeper"](...)
]])
	App:init({ scan = false })

	local sleeper = entry("sleeper.lua")
	test.truthy(sleeper ~= nil, "the switched-off file is still listed by its file name")
	test.equal(sleeper.state, "off")
	test.equal(sleeper.disabled, true)
	test.equal(sleeper.version, nil, "the file was not run to learn its version")
	test.equal(sleeper.source, path.join(paths.file("plugins"), "sleeper.lua"))
	test.equal(_G.__beat_sleeper_ran, nil, "the disabled file was never executed")
	test.equal(action(App.registry:actions("album", { album = albumStub(1) }), "Sleeper action"), nil, "its setup never ran")
	test.equal(package.loaded["sleeper"], nil, "its modules were not kept")
	test.equal(package.preload["sleeper"], nil, "and cannot be required later")
	_G.__beat_sleeper_ran = nil
end)

test.it("saves a switch in disabledPlugins by file name and honours it on the next start", function()
	writePlugin("toggle.lua", [[
package.preload["toggle"] = function()
	return {
		name = "toggle",
		version = "1.0.0",
		setup = function(beat)
			beat.action({
				menu = "album",
				title = "Toggle action",
				message = { type = "toast", text = "toggled" },
			})
		end,
	}
end
return package.preload["toggle"](...)
]])
	App:init({ scan = false })
	local toggleLoaded = assert(entry("toggle"))
	test.equal(toggleLoaded.state, "loaded")

	App:act({ type = "pluginEnabled", file = "toggle.lua", enabled = false })
	App.services.settings:flush()
	files.drain()

	local bytes = assert(fs.read(paths.file("settings.json")))
	local rawSaved = json.decode(bytes):unpack()
	local saved = (rawSaved --[[@as Partial<beat.Settings>]])
	local disabled = {}
	for _, name in ipairs(assert(saved.disabledPlugins)) do disabled[name] = true end
	test.equal(disabled["toggle.lua"], true, "the switch was written to the settings file by file name")

	App:init({ scan = false })
	local toggleOff = assert(entry("toggle.lua"))
	test.equal(toggleOff.state, "off", "the next start reads the switch")
	test.equal(entry("toggle"), nil, "the disabled file is listed by its file name, not its plugin name")
	test.equal(action(App.registry:actions("album", { album = albumStub(1) }), "Toggle action"), nil, "and the plugin is out of the app")
end)

test.it("starts with the ratings plugin off and the app's own plugins on", function()
	App:init({ scan = false })

	local ratings = assert(entry("ratings"))
	test.equal(ratings.builtin, true)
	test.equal(ratings.author, "beat")
	test.equal(ratings.description, "Stars on tracks and albums")
	test.equal(ratings.state, "off", "a fresh install has ratings off")
	test.equal(ratings.required, false, "ratings is the optional one")
	test.equal(App.registry:hasPlugin("ratings"), false, "and nothing can draw its stars")
	test.equal(assert(entry("debug")).required, false, "the performance overlay is optional too")
	test.equal(App.registry:hasPlugin("debug"), false, "and starts out of the way")

	local core = assert(entry("core"))
	test.equal(core.state, "loaded")
	test.equal(core.required, true, "the app cannot run without core")
	test.equal(App.registry:hasPlugin("core"), true)
	test.equal(assert(entry("library")).required, true)
	test.equal(assert(entry("beat-ui")).required, true)
end)

test.it("starts with MusicBrainz matching on, and leaves an old bundle of it out", function()
	writePlugin("beat-musicbrainz.lua", [[
return {
	name = "musicbrainz",
	version = "0.1.0",
	setup = function() error("the old copy ran") end,
}
]])
	---@param state string
	local function check(state)
		App:init({ scan = false })
		local states = {}
		for _, found in ipairs(App.pluginStates) do
			if found.name == "musicbrainz" then states[#states + 1] = found.source .. " " .. found.state end
		end
		test.equal(#states, 2)
		test.equal(states[1], "built-in " .. state)
		test.truthy(assert(states[2]):find("beat-musicbrainz.lua skipped", 1, true))
		test.equal(#App.services.toasts.list, 0, "nothing is reported about the old copy")
		test.equal(App.registry:hasPlugin("musicbrainz"), state == "loaded")
	end
	check("loaded")
	test.truthy(action(App.registry:actions("album", { album = albumStub(1) }), "Match on MusicBrainz"))

	test.truthy(fs.write(paths.file("settings.json"), '{"disabledPlugins":["musicbrainz"]}'))
	check("off")
end)

test.it("leaves MusicBrainz matching out when the metadata plugin it writes with is off", function()
	test.truthy(fs.write(paths.file("settings.json"), '{"disabledPlugins":["metadata"]}'))
	App:init({ scan = false })
	local musicbrainz = assert(entry("musicbrainz"))
	test.equal(musicbrainz.state, "doesn't fit")
	test.truthy(assert(musicbrainz.reason):find("metadata", 1, true))
	test.equal(App.registry:hasPlugin("musicbrainz"), false)
	test.equal(#App.services.toasts.list, 0)
end)

test.it("lists an outside plugin's author and description", function()
	writePlugin("meta.lua", [[
return {
	name = "meta",
	version = "2.0.0",
	author = "Riley",
	description = "Makes a nice sound",
	setup = function() end,
}
]])
	App:init({ scan = false })

	local meta = assert(entry("meta"))
	test.equal(meta.state, "loaded")
	test.equal(meta.author, "Riley")
	test.equal(meta.description, "Makes a nice sound")
	test.equal(meta.version, "2.0.0")
end)

test.it("turns ratings back on and keeps that switch in a settings file", function()
	App:init({ scan = false })
	App:act({ type = "pluginEnabled", file = "ratings", enabled = true })
	App.services.settings:flush()
	files.drain()

	local rawSaved = json.decode(assert(fs.read(paths.file("settings.json")))):unpack()
	local saved = (rawSaved --[[@as Partial<beat.Settings>]])
	local disabledPlugins = assert(saved.disabledPlugins)
	test.equal(#disabledPlugins, 2, "the file names its switches, and ratings is not one of them")
	test.equal(disabledPlugins[1], "debug", "the performance overlay is still off")
	test.equal(disabledPlugins[2], "discord", "and so is Discord")

	App:init({ scan = false })
	test.equal(assert(entry("ratings")).state, "loaded", "the next start honours the list")
	test.equal(App.registry:hasPlugin("ratings"), true, "and the stars come back")
end)

test.it("builds the app again in this process when a plugin switch is applied", function()
	fs.write(paths.file("settings.json"), '{"disabledPlugins":[]}')
	App:init({ scan = false })
	test.equal(App.registry:hasPlugin("ratings"), true, "ratings starts loaded")

	App:act({ type = "pluginEnabled", file = "ratings", enabled = false })
	local disabled = false
	for _, name in ipairs(App.services.settings.values.disabledPlugins) do
		if name == "ratings" then disabled = true end
	end
	test.equal(disabled, true, "the switch is recorded")
	test.equal(assert(entry("ratings")).state, "loaded", "but the running app still has the plugin")

	-- The page says a restart is pending rather than pretending the switch already happened.
	local view = settingsPage.view(App, App.navigator:pageFor({ kind = "settings", section = "plugins" }), { width = 1200, height = 720 })
	test.truthy(view ~= nil, "the plugins page still draws with a switch waiting")

	App:act({ type = "restartApp" })
	test.equal(assert(entry("ratings")).state, "off", "the rebuilt app read the switch")
	test.equal(App.registry:hasPlugin("ratings"), false, "and the plugin is gone from it")

	-- Put the switch back so the tests after this one see the app as they expect.
	App:act({ type = "pluginEnabled", file = "ratings", enabled = true })
	App:act({ type = "restartApp" })
	test.equal(assert(entry("ratings")).state, "loaded")
	test.equal(App.registry:hasPlugin("ratings"), true)
end)

test.it("fills in switches a settings file was written before", function()
	fs.write(paths.file("settings.json"), "{}")
	local fresh = settingsModel.load()
	test.equal(#fresh.disabledPlugins, 3)
	test.equal(fresh.disabledPlugins[1], "ratings")
	test.equal(fresh.disabledPlugins[2], "debug")
	test.equal(fresh.disabledPlugins[3], "discord")

	fs.write(paths.file("settings.json"), '{"disabledPlugins":[],"pluginDefaultsVersion":3}')
	local chosen = settingsModel.load()
	test.equal(#chosen.disabledPlugins, 0, "a file that names the switches keeps them, even an empty list")

	-- A file from before these existed had no way to say no to them, so the new switches start off.
	fs.write(paths.file("settings.json"), '{"disabledPlugins":[]}')
	local older = settingsModel.load()
	test.equal(#older.disabledPlugins, 2)
	test.equal(older.disabledPlugins[1], "debug")
	test.equal(older.disabledPlugins[2], "discord")
	test.equal(older.pluginDefaultsVersion, 3, "and the file is brought up to date when it is next written")
end)

test.it("shows a plugin's button in the search field, and only one", function()
	local message = { type = "one:talk", custom = true }
	local one = beat.plugin({ name = "one", version = "1.0.0", setup = |handle| -> handle.searchButton({ icon = "microphone", message = message }) })
	local two = beat.plugin({ name = "two", version = "1.0.0", setup = |handle| -> handle.searchButton({ icon = "search", message = message }) })
	App:init({ scan = false, plugins = { two } })
	test.equal(assert(App.registry:searchButton()).icon, "microphone", "voice control is there first")
	-- Without that there is room for another's.
	fs.write(paths.file("settings.json"), '{ "disabledPlugins": ["voice"], "pluginDefaultsVersion": 2 }')
	App:init({ scan = false, plugins = { two, one } })
	test.equal(assert(App.registry:searchButton()).icon, "search")
	App:init({ scan = false })
	test.equal(App.registry:searchButton(), nil)
	fs.delete(paths.file("settings.json"))
end)

test.it("sends the message of a plugin's key, but never takes one of the app's own", function()
	local heard = {} ---@type string[]
	local module = {
		new = function() return {} end,
		on = { ["keys:pressed"] = function(_, message) heard[#heard + 1] = message.name end }
	}
	---@type beat.PluginModule
	local plugin = {
		name = "keys",
		version = "1.0.0",
		---@param handle beat.PluginHandle
		setup = function(handle)
			handle.service("keys:service", module)
			handle.key("b", { type = "keys:pressed", custom = true, name = "b" })
			handle.key("ctrl+m", { type = "keys:pressed", custom = true, name = "ctrl+m" })
			handle.key("/", { type = "keys:pressed", custom = true, name = "/" })
		end
	}
	App:init({ scan = false, plugins = { plugin } })

	App:event({ name = "keyPress", key = "b" })
	App:event({ name = "keyPress", key = "m" })
	App:event({ name = "keyPress", key = "m", modifiers = { ctrl = true } })
	App:event({ name = "keyPress", key = "/" })
	test.equal(table.concat(heard, " "), "b ctrl+m")
end)
