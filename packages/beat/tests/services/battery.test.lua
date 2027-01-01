-- The battery profiles: what each one does, the settings control that chooses one, and the
-- visualiser the saver profile leaves out.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local element = require("wonderland.element")
local style = require("wonderland.style")
local paths = require("beat.paths")
local battery = require("beat.app.battery")
local App = require("beat.app")
local spectrumBackground = require("beat.app.components.spectrum_background")
local settingsPage = require("beat.app.pages.settings")

local configDirectory = os.tmpname() .. "-beat-battery-config"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local realDirectory = paths.directory
paths.directory = function() return configDirectory end

test.afterAll(function()
	paths.directory = realDirectory
	fs.rmdir(configDirectory)
end)

test.it("maps each profile to its background cadences and visualiser", function()
	local performance = battery.policy("performance")
	test.equal(performance.hiddenMediaCommand, 0.1)
	test.equal(performance.backgroundWake, 75)
	test.equal(performance.coverBusy, 1 / 60)
	test.equal(performance.hiddenCoverRelease, math.huge)
	test.truthy(performance.visualiser)

	local balanced = battery.policy("balanced")
	test.equal(balanced.hiddenMediaCommand, 0.25)
	test.equal(balanced.backgroundWake, 100)
	test.equal(balanced.coverBusy, 1 / 30)
	test.equal(balanced.hiddenCoverRelease, 300)
	test.truthy(balanced.visualiser)

	local saver = battery.policy("saver")
	test.equal(saver.hiddenMediaCommand, 0.5)
	test.equal(saver.backgroundWake, 125)
	test.equal(saver.coverBusy, 1 / 30)
	test.equal(saver.hiddenCoverRelease, 30)
	test.falsy(saver.visualiser)

	test.equal(battery.policy(nil), balanced, "an unknown profile takes the balanced default")
	test.equal(battery.policy("turbo"), balanced)
end)

test.it("shows the three battery profiles on the settings page and marks the chosen one", function()
	App:init({ scan = false })
	local values = App.services.settings.values
	values.sidebarCollapsed = true -- the sidebar's own Balanced option would share the label
	local window = { width = 1200, height = 720 }
	---@type table<string, boolean>
	local wanted = { ["Performance"] = true, ["Balanced"] = true, ["Battery saver"] = true }
	---@class BatteryTest.PageState: beat.PageState
	local state = { section = "general" }
	---@type beat.PageInstance<BatteryTest.PageState>
	local page = { kind = "settings", state = state }

	for _, profile in ipairs({ "performance", "balanced", "saver" }) do
		values.batteryProfile = profile
		element.beginFrame()
		local root = settingsPage.view(App, page, window)
		---@type table<string, boolean>
		local seen = {}
		---@type table<string, boolean>
		local active = {}
		local activeCount = 0
		local function walk(node, parent)
			local label = element.textOf(node)
			if label ~= nil and wanted[label] then
				seen[label] = true
				if parent ~= nil and style.at(parent.baseStyle).bgA > 0 then
					active[label] = true
					activeCount += 1
				end
			end
			local child = node.childFirst
			while child ~= 0 do
				local nextNode = element.at(child)
				walk(nextNode, node)
				child = nextNode.nextSibling
			end
		end
		walk(root, nil)
		for label in pairs(wanted) do
			test.truthy(seen[label], "the " .. label .. " option is on the page")
		end
		local chosen = profile == "performance" and "Performance" or (profile == "balanced" and "Balanced" or "Battery saver")
		test.equal(activeCount, 1, "one battery option is chosen in " .. profile)
		test.truthy(active[chosen], chosen .. " is the chosen option")
	end
	App.services.playback.player:close()
end)

test.it("leaves the visualiser out in the saver profile", function()
	App:init({ scan = false })
	local playback = App.services.playback
	local values = App.services.settings.values

	values.batteryProfile = "balanced"
	playback:beginView()
	element.beginFrame()
	local drawn = spectrumBackground.view(App)
	test.truthy(drawn.oncanvas ~= 0, "balanced draws a visualiser strip")
	test.truthy(playback.spectrumDrawn, "and marks the frame as having one")

	values.batteryProfile = "saver"
	playback:beginView()
	element.beginFrame()
	local off = spectrumBackground.view(App)
	test.equal(off.oncanvas, 0, "saver returns an element with no visualiser draw")
	test.falsy(playback.spectrumDrawn, "so the frame draws no visualiser for the meter to analyse")
	App.services.playback.player:close()
end)
