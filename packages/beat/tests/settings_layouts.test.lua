-- The settings in each of their layouts: nothing is lost in any of them, and everything can be scrolled to.
require("tests.support.sandbox")
local test = require("lde-test")
local wonderland = require("wonderland")
local Library = require("beat.music.library")
local App = require("beat.app")

local canRender = pcall(function()
	wonderland.headless.new(function() return wonderland.div() end, { width = 8, height = 8 }):close()
end)

test.skipIf(not canRender)("settings layouts: each has everything, at every size", function()
	App:init({ scan = false })
	App.services.library.current = Library.new("/beat-fixtures")
	App.services.library.current:finish()
	App.services.settings.values.root = "/beat-fixtures"
	App.services.scan.job = nil
	App.services.motion.clock.reduce = true
	App.navigator:go({ kind = "settings" })
	local realWindow = App.window
	for _, size in ipairs({ { 390, 844 }, { 844, 390 }, { 1000, 700 }, { 1280, 800 }, { 2200, 1200 } }) do
		local screen = wonderland.headless.new(function(window, assets) return App:view(window, assets) end, { width = size[1], height = size[2] })
		App.layoutPlugin, App.uiPlugin, App.window = screen.plugins.layout, screen.plugins.ui, screen.window
		local key = App.navigator:key()
		--- What there is to press, from the top of the page to its end.
		---@return table<string, boolean>
		local function all()
			local marks, offset = {}, 0
			while true do
				App:act({ type = "scroll", key = key, to = offset })
				screen:draw()
				screen:draw()
				App.keyNav.scanned = nil
				local limit = assert(App.services.scroll:limit(key))
				for _, target in ipairs(assert(App.keyNav:scan()).targets) do
					if target.pane ~= nil and target.isSeen then
						marks[target.mark] = true
						test.truthy(target.right <= size[1], ("%s ends at %d of %d in %s"):format(target.mark, target.right, size[1], App.services.settings.values.settingsLayout))
						if offset >= limit then test.truthy(target.bottom <= size[2], target.mark .. " ends where the page does") end
					end
				end
				if offset >= limit then return marks end
				offset = math.min(limit, offset + size[2] * 0.4)
			end
		end
		App:act({ type = "settingsLayout", value = "list" })
		local wanted = all()
		for _, layout in ipairs({ "sections", "board", "folded" }) do
			App:act({ type = "settingsLayout", value = layout })
			local found = {}
			local function take()
				for mark in pairs(all()) do found[mark] = true end
			end
			for _, id in ipairs({ "appearance", "keyboard", "library", "audio", "battery", "lastfm", "plugins", "backup", "about" }) do
				if layout == "sections" then
					App:act({ type = "settingsSection", id = id })
					take()
				elseif layout == "folded" then
					App:act({ type = "settingsFold", id = id })
				end
			end
			take()
			for mark in pairs(wanted) do
				-- How many pictures of skins fit is up to how wide it is.
				if not mark:find("type=theme", 1, true) then test.truthy(found[mark], ("%s is missing from %s at %d"):format(mark, layout, size[1])) end
			end
			App.navigator.page.state.folds = nil
			App:act({ type = "settingsSection" })
		end
		App:act({ type = "settingsSearch", value = "last account" })
		local few = all()
		local count = 0
		for _ in pairs(few) do count += 1 end
		test.truthy(few["type=lastfmConnect"] and count < 9, "only what matches")
		App:act({ type = "settingsSearch", value = "" })
		screen:close()
	end
	App.services.settings.values.settingsLayout = "list"
	App.window, App.layoutPlugin, App.uiPlugin = realWindow, nil, nil
	App.services.playback.player:close()
end)
