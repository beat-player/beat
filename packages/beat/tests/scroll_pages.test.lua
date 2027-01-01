-- How far each page scrolls, against what is really there once it is laid out: a page that says too
-- much scrolls on past its end, where every notch down is one to undo, and one that says too little
-- cannot show its last row.
require("tests.support.sandbox")
local test = require("lde-test")
local wonderland = require("wonderland")
local elements = require("wonderland.element")
local Library = require("beat.music.library")
local App = require("beat.app")
local shell = require("beat.app.shell")

local canRender = pcall(function()
	wonderland.headless.new(function() return wonderland.div() end, { width = 8, height = 8 }):close()
end)

---@param albums number
---@return beat.Library
local function fixture(albums)
	local library = Library.new("/beat-fixtures")
	for album = 1, albums do
		local dir = ("/beat-fixtures/Artist %02d/Album %03d"):format(album % 15, album)
		for at = 1, 6 do
			library:add(
				{ format = "flac", duration = 100, sampleRate = 44100, channels = 2, hasPicture = false, tags = {
					title = ("Song %d of %d"):format(at, album), artist = ("Artist %02d"):format(album % 15), album = ("Album %03d"):format(album), track = at
				} } --[[@as treble.audio.Inspect]],
				{ path = dir .. "/" .. at .. ".flac", dir = dir, name = at .. ".flac", ext = "flac" }
			)
		end
	end
	library:finish()
	return library
end

---@param albums number
---@param width number
---@param height number
---@param run fun(screen: wonderland.Headless)
local function withScreen(albums, width, height, run)
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.library.current = fixture(albums)
	App.services.scan.job = nil
	App.services.motion.clock.reduce = true
	local screen = wonderland.headless.new(function(window, assets)
		App.window, App.assets = window, assets
		App.services.covers:use(assets)
		return shell.view(App, window)
	end, { width = width, height = height })
	App.uiPlugin, App.layoutPlugin = screen.plugins.ui, screen.plugins.layout
	run(screen)
	App.services.playback.player:close()
	screen:close()
	App.uiPlugin, App.layoutPlugin, App.window = nil, nil, nil
end

--- Turns the wheel over the page as a hand does, and lets it come to rest.
---@param screen wonderland.Headless
---@param notches number
---@return number offset
local function wheel(screen, notches)
	local scroll, key = App.services.scroll, App.navigator:key()
	for _ = 1, math.abs(notches) do App:act({ type = "scroll", key = key, by = notches < 0 and -1 or 1 }) end
	local now = wonderland.time.now()
	for at = 1, 200 do scroll:step(now + at / 60) end
	scroll.lastAt = wonderland.time.now()
	screen:draw()
	return scroll:offset(key)
end

--- How far the box that scrolls furthest really goes, as the layout solved it.
---@param screen wonderland.Headless
---@return number
local function solved(screen)
	local laid = assert(assert(screen.plugins.layout.contexts[screen.window]).screen)
	local furthest = 0
	for at = 1, laid.count do
		if laid.nodes[at - 1].scrolls == 1 then furthest = math.max(furthest, laid.bars[at - 1].max) end
	end
	return furthest
end

---@param node wonderland.Element
---@param found string[]
local function texts(node, found)
	local value = elements.textOf(node)
	if value ~= nil and value ~= "" then found[#found + 1] = value end
	local child = node.childFirst
	for _ = 1, node.childCount do
		local element = assert(elements.pointers[child])
		texts(element, found)
		child = element.nextSibling
	end
	return found
end

test.it("comes straight back from the end of any page", function()
	if not canRender then return end
	for _, size in ipairs({ { 1280, 800 }, { 2400, 1300 }, { 420, 860 } }) do
		for _, albums in ipairs({ 1, 60 }) do
			withScreen(albums, size[1], size[2], function(screen)
				local library = assert(App.services.library.current)
				for _, route in ipairs({
					{ kind = "home" }, { kind = "library" }, { kind = "playlists" }, { kind = "settings" }, { kind = "settings", section = "plugins" }, { kind = "settings", section = "appearance" },
					{ kind = "album", id = assert(library.albums[1]).id }, { kind = "artist", id = assert(library.artists[1]).id },
					{ kind = "album", id = 99999 }, { kind = "search" }, { kind = "folders" }
				}) do
					App.navigator:go(route)
					screen:draw()
					local about = ("%s, %d albums, %d wide"):format(route.kind, albums, size[1])
					local limit = App.services.scroll:limit(App.navigator:key())
					test.truthy(limit ~= nil, about .. " says where it ends")
					test.truthy(math.abs(limit - solved(screen)) <= 1, ("%s: says %d, is %d"):format(about, limit, solved(screen)))
					test.equal(wheel(screen, 300), limit, about)
					local back = wheel(screen, -1)
					test.truthy(limit == 0 or back < limit, about .. " moves at the first notch up")
				end
			end)
		end
	end
end)

test.it("shows every result as a search is scrolled, to the last", function()
	if not canRender then return end
	for _, size in ipairs({ { 1280, 800 }, { 420, 860 } }) do
		withScreen(60, size[1], size[2], function(screen)
			App.navigator:go({ kind = "search" })
			App:act({ type = "search", value = "song" })
			screen:draw()
			local _, _, tracks = App.services.search:results()
			local last = math.min(#tracks, 100)
			local rowPitch = App.services.appearance.theme:px(size[1] < 700 and 64 or 48) + App.services.appearance.theme:space(16)
			local limit = assert(App.services.scroll:limit("search"))
			test.truthy(math.abs(limit - solved(screen)) <= 1, ("the page says %d, is %d"):format(limit, solved(screen)))
			local seen = {}
			for offset = 0, limit, rowPitch * 3 do
				App.services.scroll.offsets.search = offset
				local shown = 0
				for _, value in ipairs(texts(shell.view(App, assert(App.window)), {})) do
					if value:find("^Song ") ~= nil then
						shown += 1
						seen[value] = true
					end
				end
				-- The rows the window has room for, less the headings at the top of the page.
				if offset > size[2] then test.truthy(shown * rowPitch >= size[2] - 300, ("%d rows at %d"):format(shown, offset)) end
			end
			App.services.scroll.offsets.search = limit
			texts(shell.view(App, assert(App.window)), {})
			for at = 1, last do test.truthy(seen[assert(tracks[at]).title], "result " .. at) end
		end)
	end
end)

test.it("starts from where it can be seen to be when a page became shorter", function()
	App:init({ scan = false })
	local scroll = App.services.scroll
	scroll:setLimit("box", 5000)
	App:act({ type = "scroll", key = "box", to = 5000 })
	scroll:setLimit("box", 100)
	App:act({ type = "scroll", key = "box", by = -0.5 })
	test.truthy(scroll:offset("box") < 100, "the first move shows")
	App.services.playback.player:close()
end)
