-- What a page remembers of how it is drawn is not more for every frame it is on.
require("tests.support.sandbox")
local test = require("lde-test")
local App = require("beat.app")
local settingsList = require("beat.app.components.settings_list")

test.it("a pill doesn't hold on to the lists it was given", function()
	App:init({ scan = false })
	local lists = setmetatable({}, { __mode = "k" })
	for at = 1, 50 do
		local options = {}
		for index, label in ipairs({ "Never", "Always" }) do options[index] = { label = label, message = { type = "keep" }, selected = index == at % 2 + 1 } end
		lists[options] = true
		settingsList.segmented(App, { options = options })
	end
	collectgarbage()
	collectgarbage()
	local left = 0
	for _ in pairs(lists) do left = left + 1 end
	test.truthy(left <= 1, left .. " of 50 are kept")
end)
