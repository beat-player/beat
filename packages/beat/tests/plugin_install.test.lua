-- Installing, removing and reloading outside plugins: the Plugins page's install field and Remove
-- button reach a service that downloads a bundle with the shared http service, rebuilds the app
-- (the same reload the restart button does), and reports what the bundle became. The download is
-- driven through the http service's curl stand-in, so no network is touched.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local files = require("beat.files")
local path = require("path")
local paths = require("beat.paths")
local App = require("beat.app")
local wonderland = require("wonderland")
local elements = require("wonderland.element")
local threading = require("threading")
local image = require("image")
local Library = require("beat.music.library")
local time = require("wonderland.time")
local Picker = require("beat.app.services.system.picker")

local realStartFile = Picker.startFile

local canRender = true
do
	local ok = pcall(function()
		wonderland.headless.new(function() return wonderland.div() end, { width = 8, height = 8 }):close()
	end)
	canRender = ok
end

local configDirectory = os.tmpname() .. "-beat-plugin-install"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local realDirectory = paths.directory
paths.directory = function() return configDirectory end

---@param dir string
local function removeTree(dir)
	if not fs.isdir(dir) then return end
	local iterator = fs.readdir(dir)
	if iterator ~= nil then
		for entry in iterator do
			local full = path.join(dir, entry.name)
			if entry.type == "dir" then
				removeTree(full)
			else
				fs.delete(full)
			end
		end
	end
	fs.rmdir(dir)
end

test.afterEach(function()
	files.drain()
	Picker.startFile = realStartFile
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
	App.layoutPlugin = nil
	App.uiPlugin = nil
	removeTree(paths.file("plugins"))
	fs.delete(paths.file("settings.json"))
end)

test.afterAll(function()
	files.drain()
	paths.directory = realDirectory
	removeTree(configDirectory)
end)

---@class PluginInstallTest.State
---@field url string
---@field opts { path: string? }
---@field httpStatus number
---@field result { ok: boolean?, status: number?, err: string? }?

---@class PluginInstallTest.Batch
---@field order PluginInstallTest.State[]
---@field content string
local FakeBatch = {}
FakeBatch.__index = FakeBatch

---@param self PluginInstallTest.Batch
---@param url string
---@param opts { path: string? }
---@return number
function FakeBatch:add(url, opts)
	local state = { url = url, opts = opts, httpStatus = 200 }
	self.order[#self.order + 1] = state
	if opts.path ~= nil then fs.write(opts.path, self.content) end
	return #self.order
end

---@param self PluginInstallTest.Batch
---@return number
function FakeBatch:pump() return 0 end

---@param self PluginInstallTest.Batch
function FakeBatch:close() end

---@class PluginInstallTest.Curl
---@field content string
---@field batches PluginInstallTest.Batch[]
---@field batch fun(self: PluginInstallTest.Curl): PluginInstallTest.Batch

---@param content string
---@return PluginInstallTest.Curl
local function fakeCurl(content)
	---@type PluginInstallTest.Curl
	local curl = {
		content = content,
		batches = {},
		---@param self PluginInstallTest.Curl
		batch = function(self)
			---@type PluginInstallTest.Batch
			local batch = setmetatable({ order = {}, content = self.content }, FakeBatch)
			self.batches[#self.batches + 1] = batch
			return batch
		end
	}
	return curl
end

---@param text string
---@return boolean
local function reported(text)
	for _, toast in ipairs(App.services.toasts.list) do
		if toast.text:find(text, 1, true) ~= nil then return true end
	end
	return false
end

---@param file string
---@return beat.PluginStatus?
local function entryAt(file)
	for _, entry in ipairs(App.pluginStates) do
		if entry.file == file then return entry end
	end
	return nil
end

local WINDOW = { width = 1200, height = 720, shouldRedraw = false }

--- The bundle a URL test installs: a plugin table with nothing but a name and a setup.
---@param name string
---@return string
local function bundle(name)
	return table.concat({
		'return {',
		'	name = "' .. name .. '",',
		'	version = "1.0.0",',
		'	setup = function(_handle) end,',
		'}'
	}, "\n")
end

test.it("rejects a URL whose file name is not a .lua file", function()
	App:init({ scan = false })
	local curl = fakeCurl(bundle("ignored"))
	App.services.http.curl = curl

	App:act({ type = "pluginInstall", url = "https://example.test/plugin.zip" })
	App:tick(1, WINDOW)

	test.equal(#curl.batches, 0, "nothing was downloaded")
	test.truthy(reported("must end in a .lua file"), "the refusal was shown as a toast")
	test.falsy(fs.isdir(paths.file("plugins")), "nothing was written to the plugins folder")
end)

test.it("refuses to install over a built-in plugin's name", function()
	App:init({ scan = false })
	local curl = fakeCurl(bundle("core"))
	App.services.http.curl = curl

	App:act({ type = "pluginInstall", url = "https://example.test/core.lua" })
	App:tick(1, WINDOW)

	test.equal(#curl.batches, 0, "the built-in was not replaced")
	test.truthy(reported("built-in plugin core"), "the clash was shown as a toast")
end)

test.it("downloads, installs and loads a bundle from a URL", function()
	App:init({ scan = false })
	local curl = fakeCurl(bundle("where"))
	App.services.http.curl = curl
	local target = path.join(paths.file("plugins"), "where.lua")

	local url = "https://example.test/downloads/where.lua?raw=1"
	App:act({ type = "pluginInstall", url = url })
	test.falsy(fs.isfile(target), "the plugin is not there before the download finishes")

	App:tick(1, WINDOW)
	local batch = assert(curl.batches[1])
	local state = assert(batch.order[1])
	test.equal(state.url, url, "the whole URL, query included, was downloaded")
	test.equal(state.opts.path, target .. ".part", "libcurl writes the part file")
	test.truthy(fs.isfile(target .. ".part"), "the download is in progress")
	test.falsy(fs.isfile(target), "the final name waits for the transfer to finish")

	state.result = { ok = true, status = 200 }
	App:tick(2, WINDOW)

	test.truthy(fs.isfile(target), "the bundle was moved into the plugins folder")
	test.equal(fs.read(target), bundle("where"))
	test.falsy(fs.isfile(target .. ".part"))
	local entry = entryAt(target)
	test.truthy(entry ~= nil, "the app was rebuilt and reads the new bundle")
	if entry == nil then return end
	test.equal(entry.state, "loaded")
	test.equal(entry.name, "where")
	test.truthy(reported("Installed where"), "success was shown as a toast")
end)

test.it("reports a bundle that fails to load after it is installed", function()
	App:init({ scan = false })
	local curl = fakeCurl('error("the bundle exploded")')
	App.services.http.curl = curl
	local target = path.join(paths.file("plugins"), "broken.lua")

	App:act({ type = "pluginInstall", url = "https://example.test/broken.lua" })
	App:tick(1, WINDOW)
	assert(assert(curl.batches[1]).order[1]).result = { ok = true, status = 200 }
	App:tick(2, WINDOW)

	local entry = entryAt(target)
	test.truthy(entry ~= nil, "the failed bundle is listed")
	if entry == nil then return end
	test.equal(entry.state, "failed")
	test.truthy(reported("the bundle exploded"), "the load error was shown as a toast")
end)

test.it("removes a plugin file from the plugins folder and reloads", function()
	local folder = paths.file("plugins")
	fs.mkdirAll(folder)
	local file = path.join(folder, "removable.lua")
	test.truthy(fs.write(file, bundle("removable")))
	App:init({ scan = false })
	test.equal(assert(entryAt(file)).state, "loaded")

	App:act({ type = "pluginRemove", file = "removable.lua" })
	files.drain()

	test.falsy(fs.isfile(file), "the Remove message deleted the bundle")
	test.truthy(reported("Removed removable.lua"), "the removal was shown as a toast")
	test.equal(entryAt(file), nil, "the rebuilt app no longer lists the plugin")
end)

--- A bundle whose own preloaded module returns `value`, so a reinstall can tell old and new code
--- apart through the module's package.loaded entry.
---@param name string
---@param version string
---@param value number
---@return string
local function versionedBundle(name, version, value)
	return table.concat({
		'package.preload["reload.value"] = function() return { value = ' .. tostring(value) .. ' } end',
		'return {',
		'	name = "' .. name .. '",',
		'	version = "' .. version .. '",',
		'	setup = function(_handle) _G.__beat_reload_value = require("reload.value").value end,',
		'}'
	}, "\n")
end

--- A bundle with a version, for installs that replace an older copy.
---@param name string
---@param version string
---@return string
local function bundleAt(name, version)
	return table.concat({
		'return {',
		'	name = "' .. name .. '",',
		'	version = "' .. version .. '",',
		'	setup = function(_handle) end,',
		'}'
	}, "\n")
end

--- Sets a file's modification time, so which of two copies is newer does not depend on how fast
--- the test wrote them.
---@param file string
---@param seconds number
local function stamp(file, seconds)
	-- The one way of saying a time that every system's touch takes, and quotes that every shell does.
	local done = os.execute("touch -t " .. os.date("%Y%m%d%H%M.%S", seconds) .. ' "' .. file .. '"')
	test.equal(done, 0, "the file time was set")
end

---@param url string
---@param content string
local function installFrom(url, content)
	local curl = fakeCurl(content)
	App.services.http.curl = curl
	App:act({ type = "pluginInstall", url = url })
	App:tick(1, WINDOW)
	assert(assert(curl.batches[1]).order[1]).result = { ok = true, status = 200 }
	App:tick(2, WINDOW)
	files.drain()
end

test.it("replaces an installed plugin when its update comes under another file name", function()
	local folder = paths.file("plugins")
	fs.mkdirAll(folder)
	local old = path.join(folder, "beat-ytdl.lua")
	test.truthy(fs.write(old, bundleAt("ytdl", "1.0.0")))
	stamp(old, 1000000)
	App:init({ scan = false })
	test.equal(assert(entryAt(old)).state, "loaded")
	local settings = App.services.settings
	settings.values.plugins.ytdl = { quality = "best" }
	settings:changed()

	installFrom("https://example.test/beat-ytdl-android-aarch64.lua", bundleAt("ytdl", "1.1.0"))

	local new = path.join(folder, "beat-ytdl-android-aarch64.lua")
	test.falsy(fs.isfile(old), "the old copy was removed")
	test.truthy(fs.isfile(new), "the new copy took its place")
	local entry = assert(entryAt(new))
	test.equal(entry.state, "loaded")
	test.equal(entry.version, "1.1.0")
	local copies = 0
	for _, listed in ipairs(App.pluginStates) do
		if listed.name == "ytdl" then copies += 1 end
	end
	test.equal(copies, 1, "only one copy of the plugin is listed")
	test.truthy(reported("Updated ytdl to 1.1.0"), "the update was shown as a toast")
	test.equal(assert(App.services.settings.values.plugins.ytdl).quality, "best", "the plugin kept its settings")
	for _, disabled in ipairs(App.services.settings.values.disabledPlugins) do
		test.falsy(disabled:find("ytdl", 1, true), "the plugin was not switched off")
	end
end)

test.it("keeps a replaced plugin switched off when its old copy was off", function()
	local folder = paths.file("plugins")
	fs.mkdirAll(folder)
	local old = path.join(folder, "beat-ytdl.lua")
	test.truthy(fs.write(old, bundleAt("ytdl", "1.0.0")))
	App:init({ scan = false })
	test.equal(assert(entryAt(old)).state, "loaded")
	App.services.settings.values.disabledPlugins = { "beat-ytdl.lua" }
	App.services.settings:changed()
	App:restart()
	test.equal(assert(entryAt(old)).state, "off")

	installFrom("https://example.test/ytdl-new.lua", bundleAt("ytdl", "1.0.0"))

	local new = path.join(folder, "ytdl-new.lua")
	test.falsy(fs.isfile(old), "the old copy was removed")
	test.equal(assert(entryAt(new)).state, "off", "the new copy is off, as the old one was")
	local switched = {}
	for _, disabled in ipairs(App.services.settings.values.disabledPlugins) do switched[disabled] = true end
	test.truthy(switched["ytdl-new.lua"], "the switch moved to the new file")
	test.falsy(switched["beat-ytdl.lua"], "the old file's switch is gone")
	test.truthy(reported("Replaced ytdl"), "an install of the same version says it replaced the plugin")
end)

test.it("removes only the file of the plugin that was removed", function()
	local folder = paths.file("plugins")
	fs.mkdirAll(folder)
	local gone = path.join(folder, "gone.lua")
	local kept = path.join(folder, "kept.lua")
	test.truthy(fs.write(gone, bundleAt("gone", "1.0.0")))
	test.truthy(fs.write(kept, bundleAt("kept", "1.0.0")))
	App:init({ scan = false })

	App:act({ type = "pluginRemove", file = "gone.lua" })
	files.drain()

	test.falsy(fs.isfile(gone))
	test.truthy(fs.isfile(kept), "the other plugin's file is still there")
	test.equal(assert(entryAt(kept)).state, "loaded")
end)

test.it("loads the newer of two files declaring the same plugin and lists the other as removable", function()
	local folder = paths.file("plugins")
	fs.mkdirAll(folder)
	-- The older copy sorts last, so it runs after the newer one would and must not win by order.
	local newer = path.join(folder, "a-twin.lua")
	local older = path.join(folder, "b-twin.lua")
	test.truthy(fs.write(newer, versionedBundle("twin", "2.0.0", 2)))
	test.truthy(fs.write(older, versionedBundle("twin", "1.0.0", 1)))
	stamp(older, 1000000)
	stamp(newer, 2000000)
	_G.__beat_reload_value = nil
	App:init({ scan = false })

	test.equal(assert(entryAt(newer)).state, "loaded")
	test.equal(_G.__beat_reload_value, 2, "the newer copy runs its own modules")
	local skipped = assert(entryAt(older))
	test.equal(skipped.state, "skipped")
	test.equal(skipped.name, "twin")
	for _, toast in ipairs(App.services.toasts.list) do
		test.falsy(toast.text:find("twin", 1, true), "no clash was reported: " .. toast.text)
	end

	App:act({ type = "pluginRemove", file = "b-twin.lua" })
	files.drain()
	test.falsy(fs.isfile(older), "the skipped copy was removed")
	test.truthy(fs.isfile(newer), "the loaded copy stayed")
	test.equal(assert(entryAt(newer)).state, "loaded")
	_G.__beat_reload_value = nil
end)

test.it("keeps the newer copy when the older one sorts first", function()
	local folder = paths.file("plugins")
	fs.mkdirAll(folder)
	local older = path.join(folder, "a-twin.lua")
	local newer = path.join(folder, "b-twin.lua")
	test.truthy(fs.write(older, versionedBundle("twin", "1.0.0", 1)))
	test.truthy(fs.write(newer, versionedBundle("twin", "2.0.0", 2)))
	stamp(older, 1000000)
	stamp(newer, 2000000)
	_G.__beat_reload_value = nil
	App:init({ scan = false })

	test.equal(assert(entryAt(newer)).state, "loaded")
	test.equal(assert(entryAt(older)).state, "skipped")
	test.equal(_G.__beat_reload_value, 2, "the newer copy uses its own module, not the older copy's")
	_G.__beat_reload_value = nil
end)

--- The middle of a box whose click message has this type, as the frame drew it.
---@param screen wonderland.Headless
---@param kind string
---@return { x: number, y: number }?
local function clickCentre(screen, kind)
	local layout = screen:getPlugin("layout")
	if type(layout) ~= "table" or type(layout.contexts) ~= "table" then return nil end
	---@type wonderland.plugin.Layout.Context?
	local ctx
	for _, context in pairs(layout.contexts) do ctx = context end
	if ctx == nil then return nil end
	local tree = ctx.screen
	local root = ctx.root
	if tree == nil or root == nil then return nil end
	local found
	local function walk(index, parentX, parentY)
		if found ~= nil then return end
		local node = tree:node(index)
		local x, y = parentX + node.x, parentY + node.y
		local element = elements.pointers[node.element]
		if element ~= nil and element.onclick ~= 0 then
			local message = elements.messages[element.onclick]
			if type(message) == "table" and message.type == kind then
				found = { x = x + node.width / 2, y = y + node.height / 2 }
				return
			end
		end
		for child = 0, node.childCount - 1 do
			local nextIndex = tree.childIndices[node.firstChild + child - 1]
			if nextIndex ~= nil then walk(nextIndex, x, y) end
		end
	end
	walk(root, 0, 0)
	return found
end

---@param screen wonderland.Headless
---@param url string
local function clickInstall(screen, url)
	App.navigator.page = App.navigator:pageFor({ kind = "plugins" })
	App.navigator.page.state.installUrl = url
	screen:draw()
	local button = assert(clickCentre(screen, "pluginsInstall"), "the Install button is drawn")
	screen:click(button.x, button.y)
end

---@param id number
---@param cover string
---@return beat.Library
local function fixtureLibrary(id, cover)
	local library = Library.new("/beat-fixtures")
	library:add(
		{
			format = "FLAC",
			sampleRate = 44100,
			channels = 2,
			duration = 180,
			hasPicture = false,
			tags = { title = "Track", artist = "Artist", album = "Album", albumArtist = "Artist", track = id }
		},
		{ path = "/beat-fixtures/Artist/Album/" .. id .. ".flac", dir = "/beat-fixtures/Artist/Album", name = id .. ".flac", ext = "flac" },
		cover,
		cover
	)
	library:finish()
	return library
end

---@param screen wonderland.Headless
local function uiTick(screen)
	local ticker = App.ticker
	if ticker ~= nil then ticker.due = 0 end
	screen.plugins.ui:tick(screen.window, screen.handler)
end

test.skipIf(not canRender)("installs from the Install button and removes from Remove with real clicks", function()
	App.uiPlugin = nil
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.settings:save()
	local target = path.join(paths.file("plugins"), "clicked.lua")
	local curl = fakeCurl(bundle("clicked"))
	App.services.http.curl = curl

	local screen
	screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, {
		width = 1200,
		height = 1800,
		onMessage = function(message) App:act(message) end
	})
	App.layoutPlugin = screen.plugins.layout
	App.window = screen.window
	App.assets = screen.assets

	clickInstall(screen, "https://example.test/clicked.lua")
	App:tick(1, screen.window)
	local state = assert(assert(curl.batches[1]).order[1])
	test.equal(state.url, "https://example.test/clicked.lua", "the Install click started the download")
	state.result = { ok = true, status = 200 }
	App:tick(2, screen.window)
	test.truthy(fs.isfile(target), "the clicked Install button installed the bundle")
	test.equal(assert(entryAt(target)).state, "loaded")

	App.navigator.page = App.navigator:pageFor({ kind = "plugins" })
	screen:draw()
	local remove = assert(clickCentre(screen, "pluginRemove"), "the installed plugin has a Remove button")
	screen:click(remove.x, remove.y)
	files.drain()
	test.falsy(fs.isfile(target), "the clicked Remove button deleted the bundle")
	test.equal(entryAt(target), nil, "and the rebuilt app no longer lists it")

	screen:close()
end)

test.skipIf(not canRender)("keeps ticking and stepping services after a URL install rebuilds the app", function()
	local screen
	screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, {
		width = 1200,
		height = 720,
		onMessage = function(message) App:act(message) end
	})
	App.layoutPlugin = screen.plugins.layout
	App.uiPlugin = screen.plugins.ui
	App.window = screen.window
	App.assets = screen.assets
	App:init({ scan = false })

	local curl = fakeCurl(bundle("ticked"))
	App.services.http.curl = curl
	App.services.settings.values.root = "/beat-fixtures"
	App.services.settings:save()

	local coverPath = path.join(configDirectory, "cover.png")
	local picture = image.new(16, 16, 4)
	picture:fill(10, 20, 30, 255)
	test.truthy(fs.write(coverPath, assert(picture:encode("png"))))
	picture:close()
	local library = fixtureLibrary(1, coverPath)
	local album = assert(library.albums[1])
	App.services.library.current = library

	App.navigator.page = App.navigator:pageFor({ kind = "plugins" })
	App.navigator.page.state.installUrl = "https://example.test/ticked.lua"
	screen:draw()
	App:act({ type = "pluginsInstall", custom = true })
	uiTick(screen)
	local state = assert(assert(curl.batches[1]).order[1])
	test.equal(state.url, "https://example.test/ticked.lua")
	state.result = { ok = true, status = 200 }
	uiTick(screen)

	local target = path.join(paths.file("plugins"), "ticked.lua")
	test.equal(assert(entryAt(target)).state, "loaded", "the bundle loaded")
	test.truthy(reported("Installed ticked"), "success was reported")

	-- The ticker that ran the install must still be the screen's ticker, or nothing steps again.
	local alive = false
	for _, ticker in ipairs(screen.plugins.ui.tickers) do
		if ticker == App.ticker and not ticker.cancelled then alive = true end
	end
	test.truthy(alive, "the app's ticker survives the restart")
	test.truthy(App.ticker ~= nil and not App.ticker.cancelled, "and was not cancelled")

	-- A toast expires on the next tick.
	local toasts = App.services.toasts.list
	test.truthy(#toasts > 0, "the install left a toast")
	if toasts[#toasts] ~= nil then toasts[#toasts].expires = 0 end
	uiTick(screen)
	test.falsy(reported("Installed ticked"), "the next tick expired the toast")

	-- A cover requested by the rebuilt view decodes through the ticker.
	App.navigator.page = App.navigator:pageFor({ kind = "album", id = album.id })
	screen:draw()
	local decoded = false
	local deadline = time.now() + 5
	while time.now() < deadline do
		uiTick(screen)
		local byTier = App.services.covers.entries[album.id]
		if byTier ~= nil then
			for _, cover in pairs(byTier) do
				if cover.asset ~= nil then decoded = true end
			end
		end
		if decoded then break end
		threading.sleep(2)
	end
	test.truthy(decoded, "a cover decoded after the install")

	-- A page navigation's slide finishes on the ticker.
	App:act({ type = "navigate", page = { kind = "settings" } })
	test.truthy(App.services.motion.pageSlide ~= nil, "the navigation started a slide")
	local slideDone = false
	deadline = time.now() + 2
	while time.now() < deadline do
		uiTick(screen)
		if App.services.motion.pageSlide == nil then
			slideDone = true
			break
		end
		threading.sleep(5)
	end
	test.truthy(slideDone, "the page slide completed")

	-- Typed text reaches the topbar search field.
	App.navigator.page = App.navigator:pageFor({ kind = "home" })
	App.services.search.query = ""
	screen:draw()
	screen:click(500, 35)
	local function key(name)
		screen:event({
			name = "keyPress",
			key = name,
			modifiers = { ctrl = false, alt = false, shift = false, lock = false, super = false },
			window = screen.window
		})
		screen:draw()
	end
	key("a")
	key("b")
	key("c")
	test.equal(App.services.search.query, "abc", "typed text reached the field")

	if App.ticker ~= nil then App.ticker.cancel() end
	screen:close()
end)

test.skipIf(not canRender)("imports a plugin bundle from the file picker", function()
	App.uiPlugin = nil
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.settings:save()
	local source = path.join(configDirectory, "picked.lua")
	test.truthy(fs.write(source, bundle("picked")))
	local requested = nil
	Picker.startFile = function(_window, opts)
		requested = opts
		local answer = os.tmpname() .. "-beat-plugin-pick"
		test.truthy(fs.write(answer, source .. "\n"))
		return { file = answer, platform = "test", kind = "file" }
	end

	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, {
		width = 1200,
		height = 1800,
		onMessage = function(message) App:act(message) end
	})
	App.layoutPlugin = screen.plugins.layout
	App.window = screen.window
	App.assets = screen.assets
	App.navigator.page = App.navigator:pageFor({ kind = "plugins" })
	screen:draw()

	local importButton = assert(clickCentre(screen, "pluginPick"), "the Import file button is drawn")
	screen:click(importButton.x, importButton.y)
	test.truthy(requested ~= nil, "the file picker opened")
	if requested ~= nil then
		test.equal(requested.title, "Choose a plugin bundle")
		local filter = requested.filters and requested.filters[1]
		test.truthy(filter ~= nil and filter.extensions ~= nil and filter.extensions[1] == "lua", "the picker asks for .lua bundles")
	end

	App:tick(1, screen.window)
	files.drain()
	local target = path.join(paths.file("plugins"), "picked.lua")
	test.truthy(fs.isfile(target), "the chosen bundle was copied into the plugins folder")
	test.equal(fs.read(target), bundle("picked"))
	test.truthy(fs.isfile(source), "the original file is left where it was")
	test.equal(assert(entryAt(target)).state, "loaded")
	test.truthy(reported("Installed picked"), "the import was reported")

	screen:close()
end)

test.it("installs a dropped .lua bundle while the Plugins page is open", function()
	App.uiPlugin = nil
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.settings:save()
	local source = path.join(configDirectory, "dropped.lua")
	test.truthy(fs.write(source, bundle("dropped")))
	App.navigator.page = App.navigator:pageFor({ kind = "plugins" })

	App:event({ name = "fileDrop", paths = { source } })
	files.drain()

	local target = path.join(paths.file("plugins"), "dropped.lua")
	test.truthy(fs.isfile(target), "the dropped bundle was copied into the plugins folder")
	test.equal(fs.read(target), bundle("dropped"))
	test.truthy(fs.isfile(source), "the original file is left where it was")
	test.equal(assert(entryAt(target)).state, "loaded")
	test.truthy(reported("Installed dropped"), "the drop was reported")
end)

test.it("refuses a non-.lua file dropped on the Plugins page", function()
	App.uiPlugin = nil
	App:init({ scan = false })
	App.navigator.page = App.navigator:pageFor({ kind = "plugins" })
	local source = path.join(configDirectory, "notes.txt")
	test.truthy(fs.write(source, "not a plugin"))
	App:event({ name = "fileDrop", paths = { source } })
	test.truthy(reported("Drop a .lua plugin bundle"), "the refusal was shown as a toast")
	test.falsy(fs.isdir(paths.file("plugins")), "nothing was copied")
end)

---@class PluginInstallTest.ReloadValue
---@field value number

---@param value unknown
---@return value is PluginInstallTest.ReloadValue
local function isReloadValue(value)
	return type(value) == "table" and type(value.value) == "number"
end

---@return PluginInstallTest.ReloadValue
local function reloadModule()
	local name = "reload.value"
	local raw = require(name)
	if not isReloadValue(raw) then error("reload.value did not return its value table") end
	return raw
end

test.it("replaces a plugin's own modules when a newer bundle is installed over it", function()
	_G.__beat_reload_value = nil
	App.uiPlugin = nil
	App:init({ scan = false })
	local target = path.join(paths.file("plugins"), "reloadable.lua")
	local first = fakeCurl(versionedBundle("reloadable", "1.0.0", 1))
	App.services.http.curl = first
	App:act({ type = "pluginInstall", url = "https://example.test/reloadable.lua" })
	App:tick(1, WINDOW)
	assert(assert(first.batches[1]).order[1]).result = { ok = true, status = 200 }
	App:tick(2, WINDOW)
	test.equal(assert(entryAt(target)).version, "1.0.0", "the first bundle loaded")
	test.equal(_G.__beat_reload_value, 1, "the first bundle's module ran")
	test.equal(reloadModule().value, 1, "and its module is loaded")

	local second = fakeCurl(versionedBundle("reloadable", "2.0.0", 2))
	App.services.http.curl = second
	App:act({ type = "pluginInstall", url = "https://example.test/reloadable.lua" })
	App:tick(1, WINDOW)
	assert(assert(second.batches[1]).order[1]).result = { ok = true, status = 200 }
	App:tick(2, WINDOW)

	local entry = assert(entryAt(target))
	test.equal(entry.state, "loaded", "the reinstalled bundle loaded")
	test.equal(entry.version, "2.0.0", "the new version replaced the old one")
	test.equal(_G.__beat_reload_value, 2, "the new bundle's module ran")
	test.equal(reloadModule().value, 2, "the old module is gone from package.loaded")
	test.falsy(reported("brought modules"), "the reinstall did not clash with its own old modules")
	test.falsy(reported("Could not load"), "and it loaded without an error")
	_G.__beat_reload_value = nil
end)
