-- The app with nothing but a keyboard: what keys reach on the screens as they are laid out, and what they press.
require("tests.support.sandbox")
local test = require("lde-test")
local wonderland = require("wonderland")
local Library = require("beat.music.library")
local App = require("beat.app")

local canRender = pcall(function()
	wonderland.headless.new(function() return wonderland.div() end, { width = 8, height = 8 }):close()
end)

---@class KeyNavTest.Screen
---@field key fun(name: string, modifiers: table?, text: string?)
---@field draw fun()
---@field mark fun(): string?
---@field headless wonderland.Headless

---@param run fun(screen: KeyNavTest.Screen)
---@param width number?
local function withApp(run, width)
	App:init({ scan = false })
	local library = Library.new("/beat-fixtures")
	for album = 1, 30 do
		for track = 1, 12 do
			local name = ("%02d-%02d"):format(album, track)
			library:add(
				{ format = "flac", duration = 100, sampleRate = 44100, channels = 2, hasPicture = false, tags = { title = "Song " .. name, artist = "Artist " .. album, album = "Album " .. album, track = track } } --[[@as treble.audio.Inspect]],
				{ path = "/beat-fixtures/" .. name .. ".flac", dir = "/beat-fixtures/" .. album, name = name .. ".flac", ext = "flac" }
			)
		end
	end
	library:finish()
	App.services.settings.values.root = "/beat-fixtures"
	App:act({ type = "keyTemplate", value = "vim" })
	App.services.library.current = library
	App.services.scan.job = nil
	App.services.motion.clock.reduce = true
	App.services.collections.save = function() end
	App.services.playback.play = function() end
	App.navigator:go({ kind = "home" })
	local plugins, layoutPlugin, uiPlugin, window = App.plugins, App.layoutPlugin, App.uiPlugin, App.window
	local headless = wonderland.headless.new(function(window, assets) return App:view(window, assets) end, { width = width or 1200, height = 760 })
	App.layoutPlugin, App.uiPlugin, App.window = headless.plugins.layout, headless.plugins.ui, headless.window
	App.plugins = { headless.plugins.layout }
	local now = wonderland.time.now()
	local function draw()
		-- A page that glides is there after a second.
		for _ = 1, 30 do
			now += 1 / 30
			App.services.scroll:step(now)
			headless:draw()
			if App.keyNav.awaited ~= nil then App.keyNav:settle(App.services.scroll.animating) end
		end
		headless:draw()
	end
	local handler = { setMode = function() end } --[[@as winit.EventManager]]
	draw()
	---@type KeyNavTest.Screen
	local screen = {
		headless = headless, draw = draw,
		key = function(name, modifiers, typed)
			local message = App:dispatch({ name = "keyPress", window = headless.window, key = name, modifiers = modifiers or {}, text = typed } --[[@as winit.Event]], handler)
			if type(message) == "table" and message.type ~= "_inputRefresh" then App:act(message) end
			draw()
		end,
		mark = function()
			local target = App.keyNav:current()
			return App.keyNav.isShown and target ~= nil and target.mark or nil
		end
	}
	local ok, err = xpcall(run, debug.traceback, screen)
	headless:close()
	App.services.playback.player:close()
	App.plugins, App.layoutPlugin, App.uiPlugin, App.window = plugins, layoutPlugin, uiPlugin, window
	if not ok then error(err, 0) end
end

test.skipIf(not canRender)("keys: arrows alone get to everything there is to press, on every page", function()
	withApp(function(screen)
		local nav = App.keyNav
		for _, page in ipairs({ { kind = "home" }, { kind = "library" }, { kind = "playlists" }, { kind = "settings" }, { kind = "settings", section = "appearance" }, { kind = "album", id = App.services.library.current.albums[3].id } }) do
			App.navigator:go(page)
			App.keyNav.isShown = false
			screen.draw()
			screen.key("down")
			local all = {}
			for _, target in ipairs(assert(nav:scan()).targets) do
				if target.isSeen then all[#all + 1] = target end
			end
			-- From every thing reached so far, every way.
			local reached, queue, count = {}, { assert(nav:current()) }, 0
			while #queue > 0 do
				local from = table.remove(queue)
				if not reached[from] then
					reached[from] = true
					count += 1
					for _, way in ipairs({ "left", "right", "up", "down" }) do
						local to = nav.nextOf(assert(nav:scan()).targets, from, way)
						if to ~= nil and not reached[to] then queue[#queue + 1] = to end
					end
				end
			end
			local missing = {}
			for _, target in ipairs(all) do
				-- A play button on a cover is what Tab and the labels are for.
				local isOnCard = false
				for _, other in ipairs(all) do
					if other ~= target and target.left >= other.left and target.right <= other.right and target.top >= other.top and target.bottom <= other.bottom then isOnCard = true end
				end
				if not reached[target] and not isOnCard then missing[#missing + 1] = target.mark end
			end
			test.deepEqual(missing, {}, page.kind .. " has something the arrows do not reach")
			test.greater(#all, 5)
		end
	end)
end)

test.skipIf(not canRender)("keys: an album is opened, and coming back is on it again", function()
	withApp(function(screen)
		App.navigator:go({ kind = "library" })
		screen.draw()
		test.equal(screen.mark(), nil, "nothing is marked before a key is pressed")
		-- To an album, whatever is over the grid.
		for _ = 1, 12 do
			screen.key("j")
			if (screen.mark() or ""):find("kind=album", 1, true) then break end
		end
		screen.key("j")
		screen.key("l")
		local mark = assert(screen.mark())
		test.truthy(mark:find("kind=album", 1, true), mark)
		screen.key("return")
		test.equal(App.navigator.page.kind, "album")
		test.truthy(screen.mark() ~= mark)
		screen.key("H", { shift = true })
		test.equal(App.navigator.page.kind, "library")
		test.equal(screen.mark(), mark)
		-- Further down than the window is, with what is marked always in sight.
		for _ = 1, 8 do
			screen.key("j")
			test.truthy(assert(App.keyNav:current()).isSeen, "the page came along")
		end
		test.greater(App.services.scroll:offset(App.navigator:key()), 0)
		for _ = 1, 20 do
			screen.key("k")
			if not assert(screen.mark()):find("kind=album", 1, true) then break end
		end
		test.less(App.services.scroll:offset(App.navigator:key()), 200, "the albums end where the first of them is")
		for _ = 1, 8 do screen.key("j") end
		screen.key("g")
		screen.key("g")
		test.equal(App.services.scroll:offset(App.navigator:key()), 0)
		screen.key("G", { shift = true }, "G")
		test.equal(App.services.scroll:offset(App.navigator:key()), App.services.scroll:limit(App.navigator:key()))
		test.truthy(assert(App.keyNav:current()).isSeen)
	end)
end)

test.skipIf(not canRender)("keys: menus and labels are pressed, and the pointer puts the ring away", function()
	withApp(function(screen)
		App.navigator:go({ kind = "album", id = App.services.library.current.albums[3].id })
		screen.draw()
		for _ = 1, 8 do screen.key("j") end
		screen.key("m")
		test.equal(#App.overlays, 1)
		local pane = assert(App.keyNav:scan())
		for _, target in ipairs(pane.targets) do test.truthy(target.mark:find("kind=home", 1, true) == nil, "what is under the menu is out of reach") end
		screen.key("escape")
		test.equal(#App.overlays, 0)

		screen.key("f")
		local hints = assert(App.keyNav.hints)
		local labels = {}
		for _, hint in ipairs(hints) do
			test.equal(labels[hint.label], nil)
			labels[hint.label] = true
		end
		local home
		for _, hint in ipairs(hints) do
			if hint.target.mark:find("kind=home", 1, true) then home = hint end
		end
		for letter in assert(home).label:gmatch(".") do screen.key(letter) end
		test.equal(App.navigator.page.kind, "home")
		test.equal(App.keyNav.hints, nil)
		screen.key("f")
		screen.key("escape")
		test.equal(App.keyNav.hints, nil)
		test.equal(App.navigator.page.kind, "home", "that only put the labels away")

		test.truthy(App.keyNav.isShown)
		App:dispatch({ name = "mousePress", window = screen.headless.window, x = 1, y = 1, button = 1 } --[[@as winit.Event]], { setMode = function() end } --[[@as winit.EventManager]])
		test.falsy(App.keyNav.isShown)
	end)
end)

test.skipIf(not canRender)("keys: what is typed is typed, and the letters can be switched off", function()
	withApp(function(screen)
		screen.key("/")
		local field = App.layoutPlugin:getFocusedId(screen.headless.window)
		test.truthy(field ~= nil)
		for _, letter in ipairs({ "s", "o", "n", "g" }) do screen.key(letter, nil, letter) end
		test.equal(App.services.search.query, "song")
		test.equal(App.navigator.page.kind, "search")
		screen.key("down")
		test.equal(App.layoutPlugin:getFocusedId(screen.headless.window), nil)
		test.truthy(screen.mark() ~= nil)
		screen.key("tab")
		test.truthy(screen.mark() ~= nil)

		App:act({ type = "keyTemplate", value = "beat" })
		App.keyNav:pressed()
		App.navigator:go({ kind = "library" })
		screen.draw()
		for _, letter in ipairs({ "j", "f", "g" }) do screen.key(letter) end
		test.equal(screen.mark(), nil)
		-- The arrows to the sides are for the music until a ring is there.
		local seconds
		App.services.playback.seek = function() seconds = true end
		screen.key("right")
		test.equal(screen.mark(), nil)
		screen.key("down")
		test.truthy(screen.mark() ~= nil)
	end)
end)

test.skipIf(not canRender)("keys: a question mark shows all of them", function()
	withApp(function(screen)
		screen.key("/", { shift = true }, "?")
		test.equal(assert(App.overlays[1]).name, "keys")
		screen.key("escape")
		test.equal(#App.overlays, 0)
	end)
end)

test.skipIf(not canRender)("keys: the player's own screens are gone through too, and a slider is moved", function()
	withApp(function(screen)
		local player = App.services.playback.player
		player.queue = require("beat.app.services.playback.queue").new(App.services.library.current.albums[1].tracks, 1)
		for _, name in ipairs({ "now_playing", "queue", "equalizer" }) do
			if name == "queue" then
				screen.key("g")
				screen.key("q")
				test.truthy(App:overlay("queue") ~= nil)
			else
				App:act({ type = "open", overlay = name })
				screen.draw()
			end
			local seen = {}
			for _ = 1, 200 do
				screen.key("tab")
				local mark = assert(screen.mark(), name)
				local place = assert(App.keyNav.place)
				local at = mark .. ":" .. math.floor(place.x) .. ":" .. math.floor(place.y)
				if seen[at] then break end
				seen[at] = true
				if mark == "slider" and name == "equalizer" then
					local target = assert(App.keyNav:current())
					local before = target.element.sliderValue
					screen.key(target.right - target.left > target.bottom - target.top and "right" or "down")
					test.notEqual(assert(App.keyNav:current()).element.sliderValue, before)
				end
			end
			local count = 0
			for _ in pairs(seen) do count += 1 end
			test.greater(count, 4, name)
			if name == "queue" then
				-- What a hand does by dragging.
				local queue = assert(player.queue)
				for _ = 1, 30 do
					if (screen.mark() or ""):find("trackId=" .. assert(queue:upcomingAt(1)).id .. ";", 1, true) then break end
					screen.key("tab")
				end
				local mark, second = assert(screen.mark()), assert(queue:upcomingAt(2))
				test.truthy(mark:find("trackId=" .. assert(queue:upcomingAt(1)).id .. ";", 1, true), mark)
				screen.key("J", { shift = true }, "J")
				test.equal(assert(queue:upcomingAt(1)).id, second.id)
				test.equal(screen.mark(), mark, "the ring goes along with it")
				screen.key("x")
				test.truthy(assert(queue:upcomingAt(2)).id ~= second.id)
				test.notEqual(screen.mark(), mark)
			end
			while #App.overlays > 0 do screen.key("escape") end
		end
	end)
end)
