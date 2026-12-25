-- Where a dialog goes while the on-screen keyboard is up, measured on the laid out screen: whatever is
-- typed in has to be seen while it is typed.
require("tests.support.sandbox")
local test = require("lde-test")
local wonderland = require("wonderland")
local elements = require("wonderland.element")
local platform = require("beat.platform")
local Library = require("beat.music.library")
local App = require("beat.app")
local shell = require("beat.app.shell")

local canRender = pcall(function()
	wonderland.headless.new(function() return wonderland.div() end, { width = 8, height = 8 }):close()
end)

--- The top and the bottom of the element with this name.
---@param screen wonderland.Headless
---@param name string
---@return number? top
---@return number? bottom
local function edges(screen, name)
	local tree = assert(assert(screen.plugins.layout.contexts[screen.window]).screen)
	local function walk(index, top)
		local node = tree:node(index)
		local y = top + node.y
		local element = elements.pointers[node.element]
		if element ~= nil and elements.nameOf(element) == name then return y, y + node.height end
		for child = 0, node.childCount - 1 do
			local first, last = walk(assert(tree.childIndices[node.firstChild + child - 1]), y)
			if first ~= nil then return first, last end
		end
	end
	return walk(tree.root, 0)
end

test.it("shows the field that is typed in above the on-screen keyboard, in every dialog", function()
	if not canRender then return end
	local checked = 0
	for _, size in ipairs({ { 412, 892, 340 }, { 360, 640, 290 }, { 892, 412, 220 } }) do
		App:init({ scan = false })
		local library = Library.new("/beat-fixtures")
		library:add(
			{ format = "flac", duration = 100, sampleRate = 44100, channels = 2, hasPicture = false, tags = { title = "Song", artist = "Artist", album = "Album", track = 1 } } --[[@as treble.audio.Inspect]],
			{ path = "/beat-fixtures/a/1.flac", dir = "/beat-fixtures/a", name = "1.flac", ext = "flac" }
		)
		library:finish()
		App.services.collections.save = function() end
		App.services.settings.values.root = "/beat-fixtures"
		App.services.library.current = library
		App.services.scan.job = nil
		App.services.motion.clock.reduce = true
		App.navigator:go({ kind = "home" })
		local album = assert(library.albums[1])
		local playlist = assert(App.services.collections.taxonomy:addPlaylist("Mine", false))
		local screen = wonderland.headless.new(function(window, assets)
			App.window, App.assets = window, assets
			App.services.covers:use(assets)
			return shell.view(App, window)
		end, { width = size[1], height = size[2] })
		App.uiPlugin, App.layoutPlugin = screen.plugins.ui, screen.plugins.layout

		for _, one in ipairs({
			{ { overlay = "accent_picker" }, { "accentCode" } },
			{ { overlay = "playlist_dialog" }, { "playlistName" } },
			{ { overlay = "tag_dialog" }, { "newTag" } },
			{ { overlay = "metadata_editor", kind = "album", id = album.id }, "metadata" },
			{ { overlay = "playlist_adder", playlistId = playlist.id }, { "playlistAddSearch" } }
		}) do
			local message = { type = "open" }
			for key, value in pairs(one[1]) do message[key] = value end
			App:act(message)
			screen:draw()
			local overlay = assert(App.overlays[#App.overlays], one[1].overlay .. " opens")
			local names = one[2]
			if names == "metadata" then
				names = {}
				local state = overlay.state --[[@as beat.MetadataEditorState]]
				for at, field in ipairs(state.fields) do names[at] = "metadata:" .. field.key end
			end
			for _, name in ipairs(names --[[@as string[] ]]) do
				screen.plugins.layout:setFocus(screen.window, name)
				platform.keyboard = size[3]
				App:refresh()
				screen:draw()
				local top, bottom = edges(screen, name)
				local about = ("%s in %s at %dx%d: %s to %s"):format(name, one[1].overlay, size[1], size[2], tostring(top), tostring(bottom))
				test.truthy(top ~= nil and top >= 0 and bottom <= size[2] - size[3], about)
				checked = checked + 1
			end
			platform.keyboard = 0
			App:close(overlay)
			screen:draw()
		end
		App.services.playback.player:close()
		screen:close()
		App.uiPlugin, App.layoutPlugin, App.window = nil, nil, nil
	end
	test.truthy(checked >= 24, checked .. " fields were looked at")
end)
