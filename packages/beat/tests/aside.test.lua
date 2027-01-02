-- A player in the top bar, a top bar over the sidebar, and what is on the right of the page.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local wonderland = require("wonderland")
local elements = require("wonderland.element")
local App = require("beat.app")
local Queue = require("beat.app.services.playback.queue")
local files = require("beat.app.services.appearance.files")
local metrics = require("beat.app.components.helpers.metrics")
local paths = require("beat.paths")

local canRender = (pcall(function()
	wonderland.headless.new(function() return wonderland.div() end, { width = 8, height = 8 }):close()
end))

---@param text string
local function skinOf(text) return files.parse("own.json", "{ " .. text .. " }") end

test.it("the player bar is left out only where the music can be stopped somewhere else", function()
	test.equal(skinOf('"playerBar": { "isHidden": true }, "topbarLayout": { "left": [{ "widget": "controls", "buttons": ["next", "play"] }] }').playerBar.isHidden, true)
	test.equal(skinOf('"playerBar": { "isHidden": true }, "topbarLayout": { "left": ["controls"] }').playerBar.isHidden, true)
	test.equal(skinOf('"playerBar": { "isHidden": true }, "topbarLayout": { "left": [{ "widget": "controls", "buttons": ["home"] }] }').playerBar.isHidden, nil)
end)

test.it("a list that is as tall as there is room for is only beside the page", function()
	test.equal(skinOf('"asideLayout": { "top": ["queue"] }, "sidebarLayout": { "top": ["artists"] }').problem, nil)
	test.equal(skinOf('"topbarLayout": { "left": ["queue"] }').problem, '"queue" can only be beside the page')
	test.equal(skinOf('"asideLayout": { "top": ["tree"] }').problem, '"tree" can only be in the sidebar')
end)

---@param screen wonderland.Headless
---@param value string
---@return { x: number, y: number }?
local function textAt(screen, value)
	local ctx, found = assert(screen.layoutPlugin.contexts[screen.window]), nil
	local tree = assert(ctx.screen)
	local function walk(index, parentX, parentY)
		local node = tree:node(index)
		local x, y = parentX + node.x, parentY + node.y
		local element = elements.pointers[node.element]
		if element ~= nil and elements.textOf(element) == value then found = { x = x + 5, y = y + node.height / 2 } end
		for child = 0, node.childCount - 1 do
			local at = tree.childIndices[node.firstChild + child - 1]
			if at ~= nil then walk(at, x, y) end
		end
	end
	walk(assert(ctx.root), 0, 0)
	return found
end

test.skipIf(not canRender)("shows what comes next beside the page, and plays what is pressed", function()
	App:init({ scan = false })
	local library = App.services.library
	library:replace("/music")
	for at = 1, 30 do
		library:add({ format = "FLAC", sampleRate = 44100, channels = 2, duration = 9, hasPicture = false, tags = { title = "Song " .. at, artist = "Somebody", albumArtist = "Somebody", album = "All", trackNumber = at } }, { path = "/music/" .. at .. ".flac", dir = "/music", name = at .. ".flac", ext = "flac", modifyTime = 1 })
	end
	library.current:finish()
	App.services.settings.values.root = "/music"
	fs.write(paths.file("themes") .. "/right.json", '{ "asideLayout": { "width": 300, "top": [{ "widget": "text", "show": "{album}!" }, "queue"] }, "sidebarLayout": { "top": ["artists"] }, "topbarLayout": { "height": 60, "isWide": true, "left": ["controls"], "right": ["settings"] }, "playerBar": { "isHidden": true } }')
	App.services.appearance:readFiles()
	App.services.motion.clock.reduce = true
	App:act({ type = "theme", name = "file:right" })
	local sent = {}
	local screen = wonderland.headless.new(function(window, assets)
		App.window, App.assets = window, assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1300, height = 800, onMessage = function(message) sent[#sent + 1] = message end })
	App.layoutPlugin, App.window = screen.layoutPlugin, screen.window
	App.navigator:go({ kind = "home" })
	screen:draw()
	local scale = App.services.appearance.theme.scale
	test.equal(metrics.asideWidth(App, 1300), 0, "nothing plays")
	test.equal(textAt(screen, "All!"), nil)
	local whole = metrics.contentWidth(App, 1300)

	App.services.playback.player.queue = Queue.new(library.current.albums[1].tracks, 3)
	screen:draw()
	test.equal(metrics.asideWidth(App, 1300), math.floor(300 * scale + 0.5))
	test.equal(whole - metrics.contentWidth(App, 1300), metrics.asideWidth(App, 1300))
	test.equal(metrics.bottomHeight(App, 1300), 0)
	test.equal(metrics.asideWidth(App, 900), 0, "there is no room for it")
	test.truthy(assert(textAt(screen, "All!")).x > 1000)
	test.truthy(assert(textAt(screen, "Somebody")).y > 60 * scale, "the sidebar is under the top bar")
	local now, following = assert(textAt(screen, "Song 3")), assert(textAt(screen, "Song 5"))
	test.truthy(following.y > now.y)
	test.equal(textAt(screen, "Song 2"), nil)
	test.equal(textAt(screen, "Song 30"), nil, "what isn't seen isn't made")
	screen:click(following.x, following.y)
	test.equal(sent[#sent].type, "jumpTrack")
	test.equal(sent[#sent].trackId, library.current.albums[1].tracks[5].id)
	screen:close()
end)

test.skipIf(not canRender)("the skins beat comes with say nothing wrong, and can be edited", function()
	App:init({ scan = false })
	App.services.appearance:readFiles()
	App.services.motion.clock.reduce = true
	for _, id in ipairs({ "stream", "jukebox", "hive" }) do
		App:act({ type = "theme", name = "file:" .. id })
		test.equal(assert(App.services.appearance.file).id, "file:" .. id)
		test.equal(App.services.appearance.file.problem, nil)
		local screen = wonderland.headless.new(function(window, assets)
			App.window, App.assets = window, assets
			App.services.covers:use(assets)
			return App:view(window, assets)
		end, { width = 1300, height = 800, onMessage = function(message) App:act(message) end })
		App.layoutPlugin, App.window = screen.layoutPlugin, screen.window
		App:act({ type = "editSkin", id = "file:" .. id })
		screen:draw()
		screen:draw()
		test.equal(App.overlays[#App.overlays].name, "skin_editor")
		App:close(App.overlays[#App.overlays])
		screen:close()
	end
end)
