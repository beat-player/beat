-- The sections of the settings: nothing runs off the side at any size, a plugin has one of its own, and the search field at
-- the top looks through them.
require("tests.support.sandbox")
local test = require("lde-test")
local wonderland = require("wonderland")
local Library = require("beat.music.library")
local App = require("beat.app")
local beat = require("beat")

local canRender = pcall(function()
	wonderland.headless.new(function() return wonderland.div() end, { width = 8, height = 8 }):close()
end)

---@class SectionsTest.Screen
---@field headless wonderland.Headless
---@field all fun(): table<string, boolean>
---@field key fun(name: string, typed: string?)

local given = beat.plugin({ name = "tester", version = "1.0.0", description = "Something to try", setup = function(handle)
	handle.settings({
		title = "A tester", keywords = "zebra", defaults = {},
		view = function(_, ctx) return wonderland.div():style(wonderland.sty():size(ctx.width, 40)):onClick({ type = "tester:press", custom = true }) end,
		height = function() return 40 end
	})
end })

---@param size number[]
---@param run fun(screen: SectionsTest.Screen)
local function withSettings(size, run)
	App:init({ scan = false, plugins = { given } })
	App.services.library.current = Library.new("/beat-fixtures")
	App.services.library.current:finish()
	App.services.settings.values.root = "/beat-fixtures"
	App.services.scan.job = nil
	App.services.motion.clock.reduce = true
	App.navigator:go({ kind = "settings" })
	local realWindow = App.window
	local headless = wonderland.headless.new(function(window, assets) return App:view(window, assets) end, { width = size[1], height = size[2], onMessage = function(message) App:act(message) end })
	App.layoutPlugin, App.uiPlugin, App.window = headless.plugins.layout, headless.plugins.ui, headless.window
	local key = App.navigator:key()
	local ok, err = xpcall(run, debug.traceback, {
		headless = headless,
		-- What there is to press, from the top of the page to its end.
		all = function()
			local marks, offset = {}, 0
			while true do
				App:act({ type = "scroll", key = key, to = offset })
				headless:draw()
				headless:draw()
				App.keyNav.scanned = nil
				local limit = assert(App.services.scroll:limit(key))
				for _, target in ipairs(assert(App.keyNav:scan()).targets) do
					if target.pane ~= nil and target.isSeen then
						marks[target.mark] = true
						test.truthy(target.right <= size[1], ("%s ends at %d of %d"):format(target.mark, target.right, size[1]))
						if offset >= limit and target.pane.max == limit then test.truthy(target.bottom <= size[2], target.mark .. " ends where the page does") end
					end
				end
				if offset >= limit then return marks end
				offset = math.min(limit, offset + size[2] * 0.4)
			end
		end,
		key = function(name, typed)
			headless:event({ name = "keyPress", window = headless.window, key = name, modifiers = { alt = false, ctrl = false, lock = false, shift = false, super = false }, text = typed })
			headless:draw()
		end
	})
	headless:close()
	App.window, App.layoutPlugin, App.uiPlugin = realWindow, nil, nil
	App.services.playback.player:close()
	if not ok then error(err, 0) end
end

-- One thing of each section, and that it is there is enough to know that it was drawn.
local WANTED = {
	appearance = "type=theme", general = "type=reduceMotion", library = "type=rescan", audio = "slider", backup = "type=backupExport", plugins = "pluginsInstall", about = "type=openURL",
	["plugin:lastfm"] = "type=lastfmConnect", ["plugin:keyboard"] = "type=keyTemplate", ["plugin:tester"] = "tester:press"
}

test.skipIf(not canRender)("settings: each section is all there at every size, and can be gone to", function()
	for _, size in ipairs({ { 390, 844 }, { 844, 390 }, { 1000, 700 }, { 1280, 800 }, { 2200, 1200 } }) do
		withSettings(size, function(screen)
			local ways = screen.all()
			for id, wanted in pairs(WANTED) do
				test.truthy(ways["id=" .. id .. ";type=settingsSection"], ("%s is among the sections at %d"):format(id, size[1]))
				App:act({ type = "settingsSection", id = id })
				local hasIt = false
				for mark in pairs(screen.all()) do hasIt = hasIt or mark:find(wanted, 1, true) ~= nil end
				test.truthy(hasIt, ("%s has %s at %d"):format(id, wanted, size[1]))
				App:act({ type = "settingsSection" })
			end
		end)
	end
end)

test.skipIf(not canRender)("settings: the list of sections stays in sight, and is scrolled by itself where it is too long", function()
	local WAY = "^id=(%S+);type=settingsSection$"
	for _, size in ipairs({ { 1280, 520 }, { 1280, 1000 } }) do
		withSettings(size, function(screen)
			local scroll = App.services.scroll
			---@return table<string, number>
			local function seen()
				screen.headless:draw()
				screen.headless:draw()
				App.keyNav.scanned = nil
				local found = {} ---@type table<string, number>
				for _, target in ipairs(assert(App.keyNav:scan()).targets) do
					local id = target.mark:match(WAY)
					if id ~= nil and target.isSeen then found[id] = target.y end
				end
				return found
			end
			local isLong = size[2] < 600
			local before = seen()
			test.truthy(before.appearance)
			test.equal((scroll:limit("settings.nav") or 0) > 0, isLong)
			-- However far down the page is, the first of them is there, and where it was but for the title.
			for _, to in ipairs({ 300, 100000 }) do
				App:act({ type = "scroll", key = "settings", to = to })
				local now = seen()
				test.truthy(now.appearance and now.appearance > 64 and now.appearance <= before.appearance, "the first is in sight at " .. to)
			end
			test.truthy(scroll:offset("settings") > 300)
			-- The list goes by itself and the page stays.
			if isLong then
				local page = scroll:offset("settings")
				App:act({ type = "scroll", key = "settings.nav", to = 100000 })
				local now = seen()
				test.truthy(now["plugin:tester"], "the last can be come to")
				test.equal(now.appearance, nil)
				test.equal(scroll:offset("settings"), page)
			end
			-- Another section begins at its top, with the list as it was.
			local list = scroll:offset("settings.nav")
			App:act({ type = "settingsSection", id = "plugin:tester" })
			test.truthy(seen()["plugin:tester"])
			test.equal(scroll:offset("settings"), 0)
			if isLong then test.truthy(scroll:offset("settings.nav") >= list - 1) end
			-- And one that was come to another way is in sight in the list.
			App:act({ type = "settingsSection", id = "appearance" })
			test.truthy(seen().appearance)
		end)
	end
end)

test.skipIf(not canRender)("settings: the field at the top looks through them, and Esc is done with that", function()
	withSettings({ 1280, 800 }, function(screen)
		App:act({ type = "openSearch" })
		screen.headless:draw()
		for letter in ("last acc"):gmatch(".") do screen.key(letter == " " and "space" or letter, letter) end
		test.equal(App.navigator.page.kind, "settings", "it is the settings that are searched")
		test.equal(App.services.search.query, "", "and not the library")
		test.truthy(screen.all()["type=lastfmConnect"])
		test.falsy(screen.all()["type=rescan"])
		-- A plugin is found by words of its own, and is a press away.
		App:act({ type = "settingsSearch", value = "zebra" })
		test.truthy(screen.all()["id=plugin:tester;type=settingsSection"])
		App:act({ type = "escape" })
		test.equal(App.navigator.page.state.query, nil)
		test.equal(App.navigator.page.kind, "settings")
		-- Anywhere else it is the library's.
		App.navigator:go({ kind = "home" })
		App:act({ type = "openSearch" })
		test.equal(App.navigator.page.kind, "search")
	end)
end)

test.skipIf(not canRender)("settings: a plugin in the list has the way to its section, and what every beat has is folded away", function()
	withSettings({ 1280, 2600 }, function(screen)
		App.navigator:go({ kind = "settings", section = "plugins" })
		screen.headless:draw()
		local core = 0
		for _, entry in ipairs(App.pluginStates) do core += entry.required and 1 or 0 end
		---@return number
		local function height() return assert(App.services.scroll:limit("settings")) end
		App:act({ type = "pluginsCore", custom = true })
		screen.headless.window.height = 400
		screen.headless:draw()
		local open = height()
		App:act({ type = "pluginsCore", custom = true })
		screen.headless:draw()
		test.greater(open - height(), core * 30)
		screen.headless.window.height = 2600
		screen.headless:draw()
		App.keyNav.scanned = nil
		local found = {} ---@type table<string, number>
		for _, target in ipairs(assert(App.keyNav:scan()).targets) do
			local id = target.mark:match("^id=(%S+);type=settingsSection$")
			if id ~= nil then found[id] = (found[id] or 0) + 1 end
		end
		test.equal(found["plugin:keyboard"], 2, "in the menu and in the list")
		test.equal(found.general, 1)
	end)
end)

test.skipIf(not canRender)("settings: a button is as wide as what it says, and never says it outside of itself", function()
	withSettings({ 1280, 800 }, function(screen)
		local ui = require("beat-ui")
		local ctx = App:ui(screen.headless.window)
		local own = ui.buttonWidth(ctx, "Choose folder…", false, 10)
		test.equal(ui.buttonWidth(ctx, "Choose folder…", false, 900), 900)
		local measured = assert(ctx.measure)("Choose folder…", ctx:s():text(ctx:type("sm")):weight("bold"))
		test.truthy(own > measured)
		-- In half of that, what is drawn has an end.
		local button = ui.button(ctx, { label = "Choose folder…", onClick = { type = "keep" }, width = own / 2 })
		local words = require("wonderland.element").at(button.childFirst)
		test.equal(require("wonderland.style").at(words.baseStyle).ellipsis, 1)
	end)
end)

-- The pointer moves whenever it wants, also between a picture of the skin and the next frame.
test.skipIf(not canRender)("settings: the pointer can move right after a picture of the skin was drawn", function()
	withSettings({ 1280, 800 }, function(screen)
		App.renderPlugin = screen.headless.plugins.render
		screen.headless:draw()
		for _, isKept in ipairs({ false, true }) do
			local drawn = App.services.skinPreviews:draw(isKept)
			test.equal(drawn ~= nil, isKept)
			for x = 20, 1260, 124 do
				for y = 20, 780, 95 do screen.headless:event({ name = "mouseMove", window = screen.headless.window, x = x, y = y }) end
			end
			if drawn ~= nil then App.renderPlugin:destroy(drawn) end
		end
		App.renderPlugin = nil
	end)
end)

test.skipIf(not canRender)("settings: every section is as wide, and the list of them stays where it is while the page moves", function()
	withSettings({ 1500, 560 }, function(screen)
		local key, scroll = App.navigator:key(), App.services.scroll
		---@return number left
		---@return number bottom
		local function last()
			App.keyNav.scanned = nil
			local left, bottom = nil, 0
			for _, target in ipairs(assert(App.keyNav:scan()).targets) do
				if target.mark:find("type=settingsSection", 1, true) ~= nil and target.right - target.left < 250 then
					left = left or target.left
					if target.isSeen then bottom = math.max(bottom, target.bottom) end
				end
			end
			return assert(left), bottom
		end
		local first
		for _, section in ipairs({ "appearance", "general", "audio", "plugins", "about", "plugin:keyboard", "plugin:tester" }) do
			App:act({ type = "settingsSection", id = section })
			screen.headless:draw()
			local left = last()
			first = first or left
			test.equal(left, first, section)
		end
		App:act({ type = "settingsSection", id = "plugin:keyboard" })
		screen.headless:draw()
		-- The wheel is the list's over the list, where that is longer than there is room for, and the page's beside it.
		for x, wanted in pairs({ [first + 40] = "settings.nav", [first + 500] = key }) do
			screen.headless:event({ name = "mouseMove", window = screen.headless.window, x = x, y = 400 })
			local message = screen.headless:event({ name = "mouseScroll", window = screen.headless.window, dx = 0, dy = 3 })
			test.equal(type(message) == "table" and message.key, wanted)
		end
		App:act({ type = "scroll", key = key, to = assert(scroll:limit(key)) / 2 })
		screen.headless:draw()
		local _, bottom = last()
		App:act({ type = "scroll", key = key, to = assert(scroll:limit(key)) * 0.7 })
		screen.headless:draw()
		test.equal(select(2, last()), bottom, "and it stays")
		test.truthy(bottom > 400 and bottom <= 560, "where it is seen")
	end)
end)
