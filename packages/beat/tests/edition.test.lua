-- A store build is the same app with two answers changed: it does not update itself, and it runs no
-- plugin that did not come with it, however one got into the folder.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local json = require("json")
local path = require("path")
local files = require("beat.files")
local paths = require("beat.paths")
local edition = require("beat.edition")
local App = require("beat.app")
local wonderland = require("wonderland")
local elements = require("wonderland.element")

local canRender = pcall(function()
	wonderland.headless.new(function() return wonderland.div() end, { width = 8, height = 8 }):close()
end)

local scratch = os.tmpname() .. "-beat-edition"
os.remove(scratch)
local realDirectory = paths.directory
local realUpdates, realPlugins = edition.updatesItself, edition.outsidePlugins

local BUNDLE = [[
	_G.beatEditionRan = (_G.beatEditionRan or 0) + 1
	return { name = "outsider", version = "1.0.0", setup = function() end }
]]

---@param store boolean
local function launch(store)
	edition.updatesItself, edition.outsidePlugins = not store, not store
	_G.beatEditionRan = nil
	local dir = path.join(scratch, store and "store" or "own")
	fs.mkdirAll(path.join(dir, "plugins"))
	fs.write(path.join(dir, "plugins", "outsider.lua"), BUNDLE)
	paths.directory = function() return dir end
	App:init({ scan = false })
	return dir
end

test.afterEach(function()
	files.drain()
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
	App.layoutPlugin, App.uiPlugin = nil, nil
	paths.directory = realDirectory
	edition.updatesItself, edition.outsidePlugins = realUpdates, realPlugins
	_G.beatEditionRan = nil
end)

---@param text string
---@return boolean
local function said(text)
	for _, toast in ipairs(App.services.toasts.list) do
		if tostring(toast.text):find(text, 1, true) then return true end
	end
	return false
end

--- Every line of text a page draws.
---@param page beat.Route
---@return string
local function drawn(page)
	App.navigator.page = App.navigator:pageFor(page)
	local module = require("beat.app.pages." .. page.kind)
	local window = { width = 1200, height = 720 }
	---@cast module beat.PageSurface
	local screen = wonderland.headless.new(function() return module.view(App, App.navigator.page, window) end, { width = 1200, height = 4000 })
	screen:draw()
	local layout = screen:getPlugin("layout")
	if type(layout) ~= "table" or type(layout.contexts) ~= "table" then return "" end
	local lines = {}
	for _, context in pairs(layout.contexts) do
		---@cast context wonderland.plugin.Layout.Context
		local tree, root = context.screen, context.root
		if tree == nil or root == nil then break end
		---@param index number
		local function walk(index)
			local node = assert(tree):node(index)
			local element = elements.pointers[node.element]
			local label = element ~= nil and elements.textOf(element) or nil
			if label ~= nil then lines[#lines + 1] = label end
			for child = 0, node.childCount - 1 do
				local nextIndex = assert(tree).childIndices[node.firstChild + child - 1]
				if nextIndex ~= nil then walk(nextIndex) end
			end
		end
		walk(root)
	end
	screen:close()
	return table.concat(lines, "\n")
end

test.it("is not a store build unless it was made as one", function()
	test.equal(edition.store, nil)
	test.equal(edition.updatesItself, true)
	test.equal(edition.outsidePlugins, true)
end)

test.it("runs no plugin from the folder, and installs none", function()
	launch(false)
	test.equal(_G.beatEditionRan, 1, "a GitHub build runs it")

	local dir = launch(true)
	test.equal(_G.beatEditionRan, nil, "a store build does not")
	for _, entry in ipairs(App.pluginStates) do test.truthy(entry.builtin, tostring(entry.name) .. " is beat's own") end

	local source = path.join(scratch, "dropped.lua")
	fs.write(source, BUNDLE)
	App:act({ type = "pluginImport", path = source })
	App:act({ type = "pluginInstall", url = "https://example.test/linked.lua" })
	App:act({ type = "pluginPick" })
	files.drain()
	test.truthy(said("does not install plugins"))
	test.falsy(fs.exists(path.join(dir, "plugins", "dropped.lua")))
	test.falsy(fs.exists(path.join(dir, "plugins", "linked.lua")))
	test.equal(App.services.pluginInstall.pick, nil)
end)

test.it("restores a backup without its plugins, and leaves the folder alone", function()
	local dir = launch(true)
	App.services.backup.pending = {
		manifest = { created = "2026-12-01", plugins = true },
		files = {
			["settings.json"] = json.encode({ theme = "day" }),
			["plugins/carried.lua"] = BUNDLE
		},
		replaced = { "outsider.lua" }
	} --[[@as beat.BackupContents]]
	App.services.backup:restore()
	files.drain()
	-- The app is built again once the last file is written, and says so then.
	for _ = 1, 50 do
		files.poll()
		if said("Restored the backup") then break end
	end

	test.equal(App.services.settings.values.theme, "day", "the settings came back")
	test.falsy(fs.exists(path.join(dir, "plugins", "carried.lua")), "the plugin did not")
	test.truthy(fs.exists(path.join(dir, "plugins", "outsider.lua")), "and nothing was deleted for it")
	test.truthy(said("without its plugins"))

	App:act({ type = "backupIncludePlugins", value = true })
	test.equal(App.services.backup.includePlugins, false)
end)

test.it("does not look for updates", function()
	launch(true)
	local update = App.services.update
	test.equal(update.unsupported, true)
	update:check(true)
	test.equal(update.request, nil)
end)

test.skipIf(not canRender)("shows neither updates nor installing where they are not there", function()
	launch(false)
	local own = drawn({ kind = "settings", section = "about" }) .. drawn({ kind = "settings", section = "backup" })
	test.truthy(own:find("Update channel", 1, true))
	test.truthy(own:find("Include plugins", 1, true))
	test.truthy(drawn({ kind = "settings", section = "plugins" }):find("Installed plugins", 1, true))

	launch(true)
	local store = drawn({ kind = "settings", section = "about" }) .. drawn({ kind = "settings", section = "backup" })
	test.truthy(store:find("Restore backup", 1, true))
	test.truthy(store:find("Project", 1, true))
	test.truthy(store:find("Privacy", 1, true), "Play wants it reachable inside the app")
	for _, gone in ipairs({ "Update channel", "Check automatically", "Include plugins" }) do
		test.falsy(store:find(gone, 1, true), gone)
	end
	local plugins = drawn({ kind = "settings", section = "plugins" })
	test.truthy(plugins:find("Built-in", 1, true))
	test.falsy(plugins:find("Installed plugins", 1, true))
	test.falsy(plugins:find("plugins folder", 1, true))
end)
