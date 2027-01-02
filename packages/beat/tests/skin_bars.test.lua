-- What skins put in their bars, where nothing else of the full player is there.
require("tests.support.sandbox")
local test = require("lde-test")
local App = require("beat.app")
local widgets = require("beat.app.services.appearance.widgets")
local places = require("beat.app.components.chrome.bar_places")
local windowFrame = require("beat.app.services.system.window_frame")
local menuTitles = require("beat.app.components.helpers.menu_titles")

test.it("the equalizer, the queue and the rest open from a bar, and close again", function()
	App:init({ scan = false })
	App:act({ type = "toggleEqualizer" })
	test.truthy(App:overlay("equalizer"))
	test.equal(App:overlay("now_playing"), nil)
	App:act({ type = "toggleEqualizer" })
	test.equal(App:overlay("equalizer"), nil)
	for message, name in pairs({ toggleQueue = "queue", toggleMore = "more", toggleVolume = "volume" }) do
		App:act({ type = message })
		test.truthy(App:overlay(name), name)
		test.truthy(App:overlay("now_playing"), "it is drawn by the full player")
		App:act({ type = message })
		test.equal(App:overlay(name), nil, name)
		App:close(assert(App:overlay("now_playing")))
	end
	App.services.playback.player:close()
end)

test.it("the window's buttons are left out where the desktop has them already", function()
	local widget = { widget = "controls", buttons = { "play", "minimize", "close" } }
	local drawn = { widget = "controls", buttons = { "play", "close" }, pictures = { play = "a.png" } }
	local was = windowFrame.isSupported
	windowFrame.isSupported = true
	test.equal(#places.buttonsOf(widget), 3)
	windowFrame.isSupported = false
	test.deepEqual(places.buttonsOf(widget), { "play" })
	test.equal(#places.buttonsOf(drawn), 2)
	windowFrame.isSupported = was
end)

test.it("the menu with everything in it is only there when a skin asks", function()
	local theme = App.services.appearance.theme
	for _, title in ipairs((menuTitles.of(theme, nil))) do test.truthy(title.id ~= "beat") end
	local one = menuTitles.of(theme, { "beat" })
	test.equal(#one, 1)
	App:act({ type = "open", overlay = "menu_bar", menu = "beat", menus = { "beat" }, x = 0, y = 0, height = 24 })
	test.truthy(#assert(App:overlay("menu_bar")).state.entries > 15)
end)

test.it("Hive, which comes with beat, is right and has a title bar of its own", function()
	local found
	for _, file in ipairs(App.services.appearance.files) do found = found or file.name == "Hive" and file end
	local hive = assert(found, "it is there")
	test.equal(hive.problem, nil)
	test.truthy(widgets.canLoseFrame(hive.topbarLayout, hive.sidebarLayout))
end)
