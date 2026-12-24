-- A plugin's own settings: the defaults its view starts from, the card the Plugins page draws,
-- and the message that changes one value and saves it. The app is built with the plugin supplied,
-- so nothing here reads the person's plugins folder.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local files = require("beat.files")
local json = require("json")
local wonderland = require("wonderland")
local paths = require("beat.paths")
local App = require("beat.app")
local beat = require("beat")
local settingsModel = require("beat.app.services.settings.model")
local elements = require("wonderland.element")

local configDirectory = os.tmpname() .. "-beat-plugin-settings"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local realDirectory = paths.directory
paths.directory = function() return configDirectory end

test.afterEach(function()
	files.drain()
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
	App.layoutPlugin = nil
	fs.delete(paths.file("settings.json"))
end)

test.afterAll(function()
	files.drain()
	paths.directory = realDirectory
	fs.rmdir(configDirectory)
end)

local canRender = true
do
	local ok = pcall(function()
		wonderland.headless.new(function() return wonderland.div() end, { width = 8, height = 8 }):close()
	end)
	canRender = ok
end

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

--- What the card's view was given on its last draw, so the test can send the message it made.
---@type beat.PluginSettingsContext?
local seen

local function settingsPlugin()
	seen = nil
	return beat.plugin({
		name = "tester",
		version = "1.0.0",
		setup = function(handle)
			handle.settings({
				title = "Tester settings",
				defaults = { volume = 1, enabled = true },
				---@param app beat.App
				---@param ctx beat.PluginSettingsContext
				view = function(app, ctx)
					seen = ctx
					local theme = app.services.appearance.theme
					local on = ctx.values.enabled == true
					return div()
						:style(sty():row():w(ctx.width):h(40):gap(theme:px(10)):align("center"))
						:children(
							{
								text("Volume " .. tostring(ctx.values.volume))
									:style(theme:s():text(theme:type("sm")):fg(theme:color("text"))),
								div()
									:style(
										sty()
											:size(theme:px(90), theme:px(26)):radius(theme:radius("sm"))
											:bg(theme:color(on and "accent" or "elevated")):align("center"):justify("center")
									):onClick(ctx.set("enabled", not on))
									:children(
										text(on and "On" or "Off")
											:style(theme:s():text(theme:type("xs")):weight("semibold"):fg(theme:color("text")))
									)
							}
						)
				end,
				height = function() return 40 end
			})
		end
	})
end

test.it("fills in a plugin's defaults and keeps the same values table", function()
	App:init({ scan = false, plugins = { settingsPlugin() } })

	local values = App.services.settings:plugin("tester")
	test.equal(values.volume, 1)
	test.equal(values.enabled, true)
	test.truthy(values == App.services.settings:plugin("tester"), "reading again is the same table")
end)

test.it("saves one plugin setting and reads it back after a reload", function()
	App:init({ scan = false, plugins = { settingsPlugin() } })
	App:act({ type = "pluginSetting", plugin = "tester", key = "volume", value = 0.25 })
	App.services.settings:flush()

	local saved = settingsModel.load()
	test.equal(assert(saved.plugins.tester).volume, 0.25)

	App:init({ scan = false, plugins = { settingsPlugin() } })
	test.equal(App.services.settings:plugin("tester").volume, 0.25, "the next start sees the saved value")
end)

test.it("refuses a value JSON cannot hold", function()
	App:init({ scan = false, plugins = { settingsPlugin() } })

	App:act({ type = "pluginSetting", plugin = "tester", key = "volume", value = function() end })
	test.equal(App.services.settings:plugin("tester").volume, 1, "the refused value did not replace the default")

	App:act({ type = "pluginSetting", plugin = "tester", key = "volume", value = { nested = function() end } })
	test.equal(App.services.settings:plugin("tester").volume, 1)
end)

test.it("loads a malformed plugin entry as empty and keeps the rest", function()
	fs.write(
		paths.file("settings.json"),
		'{"plugins":{"good":{"volume":2},"bad":"not a table","alsoBad":{"x":null}}}'
	)

	local loaded = settingsModel.load()
	test.equal(assert(loaded.plugins.good).volume, 2, "a valid entry is kept")
	test.deepEqual(loaded.plugins.bad, {}, "an entry that is not a table is empty")
	test.deepEqual(loaded.plugins.alsoBad, {}, "an entry with a value JSON cannot read back as a setting is empty")
	test.equal(loaded.plugins.removed, nil, "a plugin that is not loaded is not invented")

	fs.write(paths.file("settings.json"), json.encode({ plugins = "not a table" }))
	test.deepEqual(settingsModel.load().plugins, {}, "a malformed plugins field is empty")
end)

--- Whether a plugin is the one that lays the window out, which is where a drawn frame is read from.
---@param plugin unknown
---@return plugin is wonderland.plugin.Layout
local function isLayout(plugin)
	if type(plugin) ~= "table" then return false end
	return type(plugin.contexts) == "table"
end

---@param screen wonderland.Headless
---@param value string
local function hasText(screen, value)
	local layout = screen:getPlugin("layout")
	if not isLayout(layout) then return false end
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
		-- A plugin's row joins its state and its description into one line, so a check for the
		-- description alone matches inside it.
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

--- Where the first line with this text starts in the frame, for checking section order.
---@param screen wonderland.Headless
---@param value string
---@return number?
local function textTop(screen, value)
	local layout = screen:getPlugin("layout")
	if not isLayout(layout) then return nil end
	local ctx
	for _, context in pairs(layout.contexts) do ctx = context end
	if ctx == nil then return nil end
	local tree = ctx.screen
	local root = ctx.root
	if tree == nil or root == nil then return nil end
	local found
	local function walk(index, parentY)
		if found ~= nil then return end
		local node = tree:node(index)
		local y = parentY + node.y
		local element = elements.pointers[node.element]
		local label = element ~= nil and elements.textOf(element) or nil
		if label ~= nil and label == value then
			found = y
			return
		end
		for child = 0, node.childCount - 1 do
			local nextIndex = tree.childIndices[node.firstChild + child - 1]
			if nextIndex ~= nil then walk(nextIndex, y) end
		end
	end
	walk(root, 0)
	return found
end

---@param width number
---@param height number
local function screen(width, height)
	return wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = width, height = height })
end

---@param name string
local function shotPath(name)
	local folder = (os.getenv("TEMP") or os.getenv("TMP") or "/tmp") .. "/beat-ui"
	fs.mkdirAll(folder)
	return folder .. "/" .. name
end

test.skipIf(not canRender)("draws a plugin's settings card and its set message changes the value", function()
	App:init({ scan = false, plugins = { settingsPlugin() } })
	App.services.settings.values.root = "/beat-fixtures"
	---@class PluginSettingsTest.PageState: beat.PageState
	---@type PluginSettingsTest.PageState
	local pluginsState = {}
	---@type beat.PageInstance<PluginSettingsTest.PageState>
	local pluginsPage = { kind = "plugins", state = pluginsState }
	App.navigator.page = pluginsPage

	local rendered = screen(1200, 760)
	rendered:draw()

	test.truthy(hasText(rendered, "Tester settings"), "the card's title is on the page")
	test.truthy(hasText(rendered, "Built-in"), "the built-in section is on the page")
	test.truthy(hasText(rendered, "Installed plugins"), "the installed section is on the page")
	test.truthy(hasText(rendered, "Add a plugin"), "the Add a plugin card is on the page")
	test.truthy(hasText(rendered, "Install from URL"), "the URL install control is in the card")
	test.truthy(hasText(rendered, "Import file…"), "the import control is in the card")
	test.truthy(hasText(rendered, "Open folder"), "the plugins folder button is in the card")
	test.falsy(hasText(rendered, "Drop to install plugin"), "the card has no static drop target")
	test.truthy(hasText(rendered, "Plugins folder"), "the plugins folder row is in the card")
	test.truthy(hasText(rendered, "Plugin Settings"), "the settings section has its own heading")
	test.truthy(hasText(rendered, "ratings"), "the built-in ratings plugin is listed")
	test.truthy(hasText(rendered, "Stars on tracks and albums"), "with its one-line description")
	test.truthy(hasText(rendered, "Volume 1"), "the plugin's view is on the card")
	local addTop = textTop(rendered, "Add a plugin")
	local installedTop = textTop(rendered, "Installed plugins")
	test.truthy(addTop ~= nil and installedTop ~= nil and addTop < installedTop, "Add a plugin sits above the installed list")
	local settingsTop = textTop(rendered, "Plugin Settings")
	local cardTop = textTop(rendered, "Tester settings")
	test.truthy(settingsTop ~= nil and cardTop ~= nil and settingsTop < cardTop, "the card starts under the Plugin Settings heading")
	local ctx = seen --[[@as beat.PluginSettingsContext]]
	if ctx == nil then error("the card was not drawn") end
	test.equal(ctx.plugin, "tester")
	test.equal(ctx.values.volume, 1)

	local message = ctx.set("volume", 7)
	test.equal(message.type, "pluginSetting")
	test.equal(message.plugin, "tester")
	test.equal(message.key, "volume")
	test.equal(message.value, 7)
	App:act(message)
	test.equal(App.services.settings:plugin("tester").volume, 7, "the set message reached the settings service")

	rendered:draw()
	test.truthy(hasText(rendered, "Volume 7"), "the card redraws from the new value")

	local ok, err = rendered:save(shotPath("beat-plugins-1200x760.png"))
	test.truthy(ok, tostring(err))
	rendered:close()

	local phone = screen(520, 760)
	phone:draw()
	test.truthy(hasText(phone, "Tester settings"), "the card is drawn at phone width")
	local saved, saveErr = phone:save(shotPath("beat-plugins-520x760.png"))
	test.truthy(saved, tostring(saveErr))
	phone:close()
end)
