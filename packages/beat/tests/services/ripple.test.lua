-- The clock side of the press marks: the app is kept awake while one is growing and let back to
-- sleep when it is gone, the reduced-motion setting is what the marks read, and a mark held by a
-- place in the screen goes when the screen does.
require("tests.support.sandbox")
local test = require("lde-test")

local wonderland = require("wonderland")
local ripple = require("beat-ui.ripple")
local App = require("beat.app")
local Navigator = require("beat.app.navigator")
local Ripple = require("beat.app.services.ripple")
local SettingsService = require("beat.app.services.settings")

---@class RippleTest.HomeState: beat.PageState
---@class RippleTest.LibraryState: beat.PageState
---@class RippleTest.OverlayState: beat.OverlayState

--- The settings values every service reads, with each field the file holds.
---@param reduceMotion boolean
---@return beat.Settings
local function settingsValues(reduceMotion)
	return {
		root = nil,
		theme = "night",
		accent = "lime",
		volume = 1,
		isMuted = false,
		pauseForOtherAudio = true,
		batteryProfile = "balanced",
		sort = "title",
		view = "grid",
		sidebarWidth = 264,
		sidebarCollapsed = false,
		uiScale = 1,
		roundness = "soft",
		roundArtists = true, trackArtists = false, compactLists = false, coverPlay = true, press = "ripple", border = 2, fontSize = 1, density = 1, glass = 0, glassPage = 60, glassTint = 100, autoBy = "time", autoLight = "day", autoDark = "night", autoFrom = 420, autoTo = 1140,
		reduceMotion = reduceMotion,
		minimizeToTray = false,
		checkUpdates = false,
		lastfmSessionKey = "",
		lastfmUsername = "",
		lastfmEnabled = false,
		equalizerPreamp = 0,
		disabledPlugins = {},
		pluginDefaultsVersion = 0,
		plugins = {}
	}
end

---@param reduceMotion boolean?
---@return beat.RippleService, beat.SettingsService, beat.App
local function service(reduceMotion)
	local settings = SettingsService.new({ settingsValues = settingsValues(reduceMotion == true) })
	---@type RippleTest.HomeState
	local homeState = {}
	---@type beat.PageInstance<RippleTest.HomeState>
	local homePage = { kind = "home", state = homeState }
	App.navigator = setmetatable({ app = App, page = homePage, history = {}, future = {} }, Navigator)
	App.overlays = {}

	return Ripple.new({ settings = settings, app = App }), settings, App
end

--- A control that is only a press mark, as a component hands one over.
---@param key beat.ui.RippleKey
local function control(key)
	return ripple.attach(wonderland.div(), key, "#f4f6f9")
end

test.afterEach(function()
	ripple.reset()
end)

test.it("a tick with nothing pressed asks for nothing", function()
	local clock = 100.0
	local subject = service()
	local changed, busy = subject:step(clock)
	test.equal(changed, nil)
	test.equal(busy, nil, "an idle app is not woken at the frame rate")
end)

test.it("a running mark keeps the tick at the frame rate, and the frame that ends it is drawn", function()
	local clock = 100.0
	local subject = service()
	control("keyed")
	assert(ripple.press("keyed", 4, 4, 80, 40, true, clock))

	local changed, busy, repaint = subject:step(clock + 0.05)
	test.equal(changed, true, "the press is the frame the mark's draw is attached on")
	test.equal(busy, true, "and the ticker comes back at the frame rate")
	test.equal(repaint, nil)

	changed, busy, repaint = subject:step(clock + 0.1)
	test.equal(changed, false, "a frame of the same screen is not built again")
	test.equal(busy, true)
	test.equal(repaint, true, "the draw of the mark is what moves")

	clock = clock + 0.6
	changed, busy = subject:step(clock)
	test.equal(changed, true, "the frame that frees the slot is owed a rebuild")
	test.equal(busy, false, "and nothing is moving after it")

	changed, busy = subject:step(clock + 3)
	test.equal(changed, nil, "then the app sleeps again")
	test.equal(busy, nil)
end)

test.it("the reduced-motion setting is what the marks read", function()
	local subject, settings = service(true)
	test.equal(ripple.reduced, true, "a service made with the setting on starts that way")

	control("flat")
	assert(ripple.press("flat", 4, 4, 80, 40, true, 100.0))
	test.equal(assert(ripple.slot("flat")).flat, true)

	settings.values.reduceMotion = false
	subject:step(100.05)
	test.equal(ripple.reduced, false, "a change of the setting is picked up on the next tick")
end)

test.it("a mark held by a place in the screen goes when the page does, a named one stays", function()
	local clock = 100.0
	local subject = service()
	subject:step(clock)

	local placed = wonderland.div()
	ripple.attach(placed, nil, "#f4f6f9")
	control("sidebar.home")

	assert(ripple.press(placed.index, 2, 2, 40, 20, true, clock))
	assert(ripple.press("sidebar.home", 2, 2, 40, 20, true, clock))

	local app = subject.app
	---@type RippleTest.LibraryState
	local libraryState = {}
	---@type beat.PageInstance<RippleTest.LibraryState>
	local libraryPage = { kind = "library", state = libraryState }
	app.navigator.page = libraryPage
	subject:step(clock + 0.05)

	test.equal(ripple.slot(placed.index), nil, "another page has another control in that place")
	test.truthy(ripple.slot("sidebar.home") ~= nil, "the rail is still the rail")
end)

test.it("opening a panel clears the marks drawn under it", function()
	local clock = 100.0
	local subject = service()
	subject:step(clock)

	local row = wonderland.div()
	ripple.attach(row, nil, "#f4f6f9")
	assert(ripple.press(row.index, 2, 2, 40, 20, true, clock))

	---@type RippleTest.OverlayState
	local menuState = {}
	subject.app.overlays[1] = { name = "menu", state = menuState }
	subject:step(clock + 0.05)

	test.equal(ripple.slot(row.index), nil, "the mark of a control under a panel is not the panel's")
end)

test.it("a press looks as the skin says", function()
	control("look")
	ripple.look = "none"
	test.equal(ripple.press("look", 5, 5, 40, 40, false), nil, "nothing is drawn for one that is to look like nothing")
	ripple.look = "glow"
	local lit = assert(ripple.press("look", 5, 5, 40, 40, false))
	test.equal(lit.flat, true, "the control is lit and no circle grows")
	local strong = lit.alpha
	ripple.reset()
	control("look")
	test.truthy(assert(ripple.press("look", 5, 5, 40, 40, false)).alpha < strong)
end)

test.it("a key stays pushed in for as long as it is held", function()
	control("key")
	ripple.look = "sink"
	local held = assert(ripple.press("key", 5, 5, 40, 20, false, 100))
	ripple.advance(103)
	test.equal(held.free, false, "it is still down")
	ripple.release("key", 104)
	ripple.advance(104.1)
	test.equal(held.free, true, "and up again once it is let go")
	control("key")
	local quick = assert(ripple.press("key", 5, 5, 40, 20, false, 200))
	ripple.release("key", 200.01)
	ripple.advance(200.03)
	test.equal(quick.free, false, "a quick one is seen as well")
end)
