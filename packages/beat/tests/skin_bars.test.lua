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
	local overlay = assert(App:overlay("menu_bar"))
	local state, menu = overlay.state, App.registry:overlay("menu_bar")
	test.equal(#state.entries, 5)
	test.equal(state.sub, nil)
	-- The pointer on a name opens what is beside it, and on a line in that marks it.
	App:act({ type = "menuBarAt", at = 2 })
	test.equal(state.sub, "view")
	App:act({ type = "menuBarAt", at = 1, isSub = true })
	test.equal(state.subAt, 1)
	test.equal(menu.key(App, overlay, "enter").page.kind, "home")
	App:act({ type = "menuBarAt", at = 3 })
	test.equal(state.sub, "play")
	test.equal(state.subAt, nil)
	-- The arrow keys go the same ways.
	App:act(assert(menu.key(App, overlay, "right")))
	test.equal(state.subAt, 1)
	App:act(assert(menu.key(App, overlay, "left")))
	test.equal(state.subAt, nil)
	test.equal(state.at, 3)
	App:act({ type = "dismiss" })
end)

test.it("Hive, which comes with beat, is right and has a title bar of its own", function()
	local found
	for _, file in ipairs(App.services.appearance.files) do found = found or file.name == "Hive" and file end
	local hive = assert(found, "it is there")
	test.equal(hive.problem, nil)
	test.truthy(widgets.canLoseFrame(hive.topbarLayout, hive.sidebarLayout))
end)

test.it("a window without the desktop's frame is held by all of its edges and corners", function()
	local function at(x, y) return windowFrame.edgeAt(1000, 600, x, y, 6, 18) end
	test.equal(at(999, 300), "right")
	test.equal(at(0, 300), "left")
	test.equal(at(500, 0), "top")
	test.equal(at(500, 599), "bottom")
	test.equal(at(985, 598), "corner")
	test.equal(at(998, 585), "corner")
	test.equal(at(3, 10), "topLeft")
	test.equal(at(990, 3), "topRight")
	test.equal(at(10, 597), "bottomLeft")
	-- Near a corner is only a corner at the edge: what is there can still be pressed.
	test.equal(at(985, 585), nil)
	test.equal(at(500, 300), nil)
	test.equal(at(1000, 300), nil)
end)

test.it("albums with their songs are under their artists, and a letter goes to the first of them", function()
	local details = require("beat.app.components.album_details")
	local function album(artist, count)
		local tracks = {}
		for at = 1, count do tracks[at] = { id = at } end
		return { artist = artist, tracks = tracks }
	end
	local theme = App.services.appearance.theme
	local placed = details.place(App, { album("(2)", 1), album("Ábba", 2), album("Ábba", 40), album("Björk", 1) }, 900)
	test.equal(#placed.entries, 7)
	test.equal(placed.letters["#"], 0)
	test.equal(placed.letters.A, placed.entries[3].top)
	test.equal(placed.letters.B, placed.entries[6].top)
	test.truthy(placed.entries[5].height > placed.entries[4].height, "an album with many songs is as tall as they are")
	local last = placed.entries[7]
	test.equal(last.top + last.height, placed.height)
	test.equal(placed.cover, theme:px(206))
	test.equal(details.place(App, placed.albums, 400).cover, theme:px(120))
end)
