-- The app builds and draws every page with no window. The music rules have their own tests; this is
-- the smoke test that says the screens they feed still come out as elements.
require("tests.support.sandbox")
local test = require("lde-test")
local wonderland = require("wonderland")
local paths = require("beat.paths")
local Library = require("beat.music.library")
local names = require("beat.music.names")
local Queue = require("beat.app.services.playback.queue")
local PlayerService = require("beat.app.services.playback.player")
local Taxonomy = require("beat.app.services.collections.taxonomy")
local App = require("beat.app")

---@class AppTest.PageState: beat.PageState
local rows = require("beat.app.services.library.rows")
local fs = require("fs")
local style = require("wonderland.style")
local treble = require("treble")

--- A message the app or a screen emitted, with the fields these tests read.
---@class TestMessage
---@field type string
---@field id number?
---@field shuffle boolean?
---@field shuffleMode beat.ShuffleMode?
---@field overlay string?
---@field menu string?
---@field smart boolean?
---@field by string?
---@field albumId number?

--- Whether a value is a message: a table that names its kind, which is what the app itself checks.
---@param value unknown
---@return value is TestMessage
local function isTestMessage(value)
	if type(value) ~= "table" then return false end
	return type(value.type) == "string"
end

--- The message a screen's event answered with, when there was one.
---@param value unknown
local function asMessage(value)
	if not isTestMessage(value) then return nil end
	return value
end

--- The message a value must be: an overlay's own list is only as typed as the overlay says.
---@param value unknown
local function messageOf(value)
	if not isTestMessage(value) then error("the overlay holds something that is not a message") end
	return value
end

--- Whether a plugin is the one that lays the window out, which is where a drawn frame is read from.
---@param plugin unknown
---@return plugin is wonderland.plugin.Layout
local function isLayout(plugin)
	if type(plugin) ~= "table" then return false end
	return type(plugin.contexts) == "table"
end

--- The layout plugin of a screen, where a frame is read from.
---@param screen wonderland.Headless
---@return wonderland.plugin.Layout
local function layoutOf(screen)
	local plugin = screen:getPlugin("layout")
	if not isLayout(plugin) then error("the screen has no layout plugin") end
	return plugin
end

--- The layout's context for the window: where the last frame's tree and pointer state are kept.
---@param screen wonderland.Headless
local function frameContext(screen)
	local plugin = assert(layoutOf(screen))
	---@type wonderland.plugin.Layout.Context?
	local ctx
	for _, context in pairs(plugin.contexts) do ctx = context end
	if ctx == nil then error("the layout has no context for the window") end
	return assert(ctx)
end

--- The frame the window last built, and its root box.
---@param screen wonderland.Headless
---@return wonderland.Layout.Screen
---@return number
local function frameTree(screen)
	local ctx = frameContext(screen)
	local tree = ctx.screen
	local root = ctx.root
	if tree == nil or root == nil then error("the frame has not been laid out") end
	return tree, root
end

local canRender = true
do
	local ok = pcall(function()
		wonderland.headless.new(|| -> wonderland.div(), { width = 8, height = 8 }):close()
	end)
	canRender = ok
end

-- The app writes settings, tags and the library cache through `paths.directory`. A test
-- that finishes a scan would otherwise replace the user's library cache with its fixtures -- and
-- the next real launch, whose root no longer matched, would scan the whole folder again.
local configDirectory = os.tmpname() .. "-beat-config"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local realDirectory = paths.directory
paths.directory = || -> configDirectory

test.afterAll(function()
	paths.directory = realDirectory
	fs.rmdir(configDirectory)
end)

local function fixture()
	local library = Library.new("/beat-fixtures")
	for albumAt = 1, 3 do
		local artist = "Artist " .. albumAt
		local dir = "/beat-fixtures/" .. artist .. "/Album " .. albumAt
		for trackAt = 1, 3 do
			library:add(
				{
					format = "FLAC",
					sampleRate = 44100,
					channels = 2,
					duration = 180,
					hasPicture = false,
					tags = {
						title = "Track " .. trackAt,
						artist = artist,
						album = "Album " .. albumAt,
						albumArtist = artist,
						track = trackAt
					}
				},
				{ path = dir .. "/" .. trackAt .. ".flac", dir = dir, name = trackAt .. ".flac", ext = "flac" },
				nil
			)
		end
	end
	library:finish()
	return library
end

-- What a test reads and writes on the audio player's state. Every field is optional, so a test
-- only names what its own case is about.
---@class TestAudioState
---@field playing boolean?
---@field at number?
---@field duration number?
---@field seeks number[]?
---@field closes number?
---@field applied treble.Equalizer.Bands?
---@field deviceCalls number?
---@field deviceCleared boolean?

--- A treble player that makes no sound. Every method treble declares is here, so the playback
--- service can be driven without a device, and `state` is where the test watches what it did.
---@param state TestAudioState?
---@return beat.AudioBackend
local function fakeAudio(state)
	state = state or {}

	return {
		onTrackEnd = nil,
		onError = nil,
		setVolume = function() end,
		close = function() state.closes = (state.closes or 0) + 1 end,
		enqueue = function() end,
		play = function() state.playing = true end,
		pause = function() state.playing = false end,
		stop = function() state.playing = false end,
		seek = function(_, seconds)
			state.seeks = state.seeks or {}
			state.seeks[#state.seeks + 1] = seconds
		end,
		position = || -> state.at or 0,
		duration = || -> state.duration or 0,
		setEqualizer = function(_, bands) state.applied = bands end,
		setDevice = function(_, value)
			state.deviceCalls = (state.deviceCalls or 0) + 1
			state.deviceCleared = value == nil
		end,
		setBackground = function() end,
		isPlaying = || -> state.playing or false,
		playedFrames = || -> 0,
		update = function() end
	}
end

test.skipIf(not canRender)("draws every page the app has", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	local library = fixture()
	App.services.library.current = library
	App.services.scan.job = nil
	App.services.playback.player.queue = Queue.new(assert(library.albums[1]).tracks, 1, { repeatMode = "all" })
	App.services.playback.player.loaded = true
	local audioState = { playing = true, at = 12, duration = 180 }
	App.services.playback.player.player = fakeAudio(audioState)

	---@type wonderland.Headless
	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 720 })

	---@type beat.Route[]
	local pages = { { kind = "home" }, { kind = "library" }, { kind = "album", id = assert(library.albums[1]).id }, { kind = "artist", id = assert(library.artists[1]).id }, { kind = "search" }, { kind = "playlists" }, { kind = "settings" }, { kind = "settings", section = "plugins" }, { kind = "folders" } }

	for _, page in ipairs(pages) do
		App.navigator.page = App.navigator:pageFor(page)
		App.services.search.query = page.kind == "search" and "track" or ""
		screen:draw()
		test.truthy(screen.window.width > 0)
	end

	App.services.search.query = "night"
	App.navigator.page = App.navigator:pageFor({ kind = "searchAll", category = "tracks" })
	screen:draw()
	test.truthy(true, "the see-all tracks page draws")
	App.services.search.query = ""

	App:open("now_playing")
	App.services.motion.clock:set("overlay.now_playing", 1)
	screen:draw()
	test.truthy(true, "the expanded now playing view draws")

	App:close("now_playing")
	App.navigator.page = App.navigator:pageFor({ kind = "library" })
	App.services.settings.values.view = "list"
	screen:draw()
	test.truthy(true, "the library list view draws")
	App.services.settings.values.view = "grid"

	local styles = style.count()
	for at = 1, 20 do
		audioState.at = 12 + at / 10
		screen:draw()
	end
	test.equal(style.count(), styles, "a moving playhead does not intern a style a frame")

	screen:close()
	App.services.playback.player:close()
end)

test.skipIf(not canRender)("shows a full-page drop overlay on the pages that take a drop while files are dragged over the window", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	local library = fixture()
	App.services.library.current = library
	App.services.scan.job = nil
	local album = assert(library.albums[1])
	App.navigator.page = App.navigator:pageFor({ kind = "settings", section = "plugins" })

	---@type wonderland.Headless
	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 720 })

	local elements = require("wonderland.element")
	---@param wanted string
	---@return number
	local function countText(wanted)
		local tree, root = frameTree(screen)
		local count = 0
		local function walk(index)
			local node = tree:node(index)
			local element = elements.pointers[node.element]
			if element ~= nil and elements.textOf(element) == wanted then
				count += 1
			end
			for child = 0, node.childCount - 1 do
				local nextIndex = tree.childIndices[node.firstChild + child - 1]
				if nextIndex ~= nil then walk(nextIndex) end
			end
		end
		walk(root)
		return count
	end

	screen:draw()
	test.equal(countText("Drop to install plugin"), 0, "the plugins page has no static drop target before a drag")
	test.equal(App.fileDrag, nil)

	App:event({ name = "fileDragEnter", x = 20, y = 30 })
	test.equal(App.fileDrag, true, "entering a file drag reaches the app")
	screen:draw()
	test.equal(countText("Drop to install plugin"), 1, "the drag adds the full-page overlay")

	App:event({ name = "fileDragMove", x = 40, y = 50 })
	screen:draw()
	test.equal(countText("Drop to install plugin"), 1, "moving keeps the overlay")

	App:event({ name = "fileDragLeave" })
	test.equal(App.fileDrag, nil, "leaving ends the drag state")
	screen:draw()
	test.equal(countText("Drop to install plugin"), 0, "leaving removes the overlay")

	App:event({ name = "fileDragEnter", x = 20, y = 30 })
	screen:draw()
	test.equal(countText("Drop to install plugin"), 1)
	App:event({ name = "fileDrop", paths = {} })
	test.equal(App.fileDrag, nil, "a drop ends the drag state")
	screen:draw()
	test.equal(countText("Drop to install plugin"), 0, "a drop removes the overlay")

	App.navigator.page = App.navigator:pageFor({ kind = "album", id = album.id })
	screen:draw()
	test.equal(countText("Drop to set cover"), 0)
	App:event({ name = "fileDragEnter", x = 20, y = 30 })
	screen:draw()
	test.equal(countText("Drop to set cover"), 1, "an album page says what a drop will set")
	App:event({ name = "fileDragLeave" })
	screen:draw()
	test.equal(countText("Drop to set cover"), 0)

	App.navigator.page = App.navigator:pageFor({ kind = "home" })
	App:event({ name = "fileDragEnter", x = 20, y = 30 })
	screen:draw()
	test.equal(countText("Drop to install plugin"), 0, "a page that takes no drop shows no overlay")
	test.equal(countText("Drop to set cover"), 0)
	App:event({ name = "fileDragLeave" })
	screen:draw()

	screen:close()
	App.services.playback.player:close()
end)

test.skipIf(not canRender)("the phone's tabs open and close without interning a style a frame", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.library.current = fixture()
	App.services.scan.job = nil
	App.navigator.page = App.navigator:pageFor({ kind = "home" })
	local clock = App.services.motion.clock
	clock.reduce = false

	---@type wonderland.Headless
	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 390, height = 844 })
	screen:draw()

	local function visit(kind)
		App.navigator.page = App.navigator:pageFor({ kind = kind })
		screen:draw()
		local at = clock.now
		for step = 1, 40 do
			clock:update(at + step * 0.01)
			screen:draw()
		end
	end
	for _ = 1, 2 do
		visit("search")
		visit("home")
	end
	local warm = style.count()
	visit("search")
	visit("home")
	test.equal(style.count(), warm)

	screen:close()
	App.services.playback.player:close()
end)

test.skipIf(not canRender)("reuses the page-transition styles", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	local library = fixture()
	App.services.library.current = library
	App.services.scan.job = nil
	App.navigator.page = App.navigator:pageFor({ kind = "home" })
	App.services.motion.clock.reduce = false

	---@type wonderland.Headless
	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 720 })

	screen:draw()
	-- The clock stands still, so that each frame is the step of the slide it was asked for however
	-- long the drawing takes: a slide read from a clock that runs passes the steps at other moments
	-- the second time round, and comes to one the first did not.
	local clock = wonderland.time.now
	local started = clock()
	wonderland.time.now = function() return started end
	local function slide()
		for step = 0, 64 do
			App.services.motion:slide(1, started - step / 64 * 0.28)
			screen:draw()
		end
	end
	slide()
	local warm = style.count()
	slide()
	wonderland.time.now = clock
	test.equal(style.count(), warm, "a transition does not intern a style every frame")

	screen:close()
	App.services.playback.player:close()
end)

test.it("wakes the ticker when navigation starts an animation", function()
	-- Made here rather than left from the test before: that one draws, and is skipped where no
	-- GPU device can be made, which left this one with no app at all.
	App:init({ scan = false })
	local ticker = App.ticker
	App.navigator.page = App.navigator:pageFor({ kind = "home" })
	---@type wonderland.plugin.UI.Ticker
	local dueTicker = { due = 99, fn = function() return nil end, cancel = function() end, present = function() end }
	App.ticker = dueTicker
	App.services.motion:slide(1)
	App.navigator:go({ kind = "home" })
	test.equal(App.ticker.due, 0, "a repeat click wakes a transition already in flight")
	App.ticker.due = 99
	App.navigator:go({ kind = "settings" })
	test.equal(App.ticker.due, 0, "a page transition asks for its first frame now")
	App.ticker = ticker
end)

test.it("closes the playing view when its album or artist link points at the page already showing", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	App.services.scan.job = nil
	local album = assert(library.albums[1])
	---@type AppTest.PageState
	local albumState = {}
	---@type beat.PageInstance<AppTest.PageState>
	local albumPage = { kind = "album", id = album.id, state = albumState }
	App.navigator.page = albumPage
	App:open("now_playing")
	test.truthy(App:overlay("now_playing") ~= nil, "the playing view is open")

	App:act({ type = "navigate", page = { kind = "album", id = album.id } })

	test.equal(App:overlay("now_playing"), nil, "the link to the page underneath closes the playing view")
	test.equal(App.navigator.page.kind, "album", "and the album is what is left showing")
	test.equal(App.navigator.page.id, album.id)

	local artist = assert(library.artists[1])
	---@type AppTest.PageState
	local artistState = {}
	---@type beat.PageInstance<AppTest.PageState>
	local artistPage = { kind = "artist", id = artist.id, state = artistState }
	App.navigator.page = artistPage
	App:open("now_playing")
	App:act({ type = "navigate", page = { kind = "artist", id = artist.id } })
	test.equal(App:overlay("now_playing"), nil, "the artist link closes it over the artist page too")
	test.equal(App.navigator.page.kind, "artist")
end)

test.it("opens the About link through the system service", function()
	local system = App.services.system
	local open, opened = system.open, nil
	system.open = function(_, url)
		opened = url
		return true
	end

	---@type AppTest.PageState
	local settingsState = {}
	---@type beat.PageInstance<AppTest.PageState>
	local settingsPage = { kind = "settings", state = settingsState }
	App.navigator.page = settingsPage
	App:act({ type = "openURL", url = "https://github.com/bycruz/beat" })
	system.open = open
	test.equal(opened, "https://github.com/bycruz/beat", "the GitHub button asks the desktop to open its URL")
end)

test.it("logs an error toast where the app keeps its files", function()
	App:init({ scan = false })
	App.services.toasts:show("a test failure", "error")

	local logFile = paths.file("beat.log")
	local contents = fs.read(logFile)

	test.truthy(contents ~= nil, "the error is written to beat.log")
	test.truthy(contents and contents:find("a test failure") ~= nil, "and it names the error")
end)

test.it("keeps an error toast the pointer moves over", function()
	App:init({ scan = false })
	local now = wonderland.time.now()

	App.services.toasts:show("still here", "error")
	local toast = App.services.toasts.list[#App.services.toasts.list]
	assert(toast).expires = now - 1

	local toasts = App.services.toasts
	App:act({ type = "toastHold", at = toast.at })

	local oldWindow = App.window
	App.window = { width = 1200, height = 720 }
	App:tick(now, App.window)
	App.window = oldWindow

	test.equal(#toasts.list, 1, "the toast was not removed")
	test.greater(assert(toasts.list[1]).expires, now, "its expiry moved forward")
end)

test.skipIf(not canRender)("sends a hold from the toast the pointer moves over", function()
	App:init({ scan = false })
	App.services.toasts:show("look here")
	local toast = App.services.toasts.list[#App.services.toasts.list]
	assert(toast).expires = 0

	local held
	---@type wonderland.Headless
	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 720, onMessage = function(message)
		if type(message) == "table" and message.type == "toastHold" then held = message end
		App:act(message)
	end })
	screen:draw()

	local theme = App.services.appearance.theme
	local width = math.min(320, screen.window.width - theme:space(16))
	local x = math.max(theme:space(8), screen.window.width - width - theme:space(24))
	screen:event({ name = "mouseMove", window = screen.window, x = x + width / 2, y = theme:px(76) + 20 })

	test.truthy(held ~= nil, "the toast's own handler answered the pointer")
	test.equal(held.at, toast.at)
	test.greater(toast.expires, 0, "and its hold message kept the toast")

	screen:close()
end)

test.it("ticks at the smallest rate a service asks for", function()
	App:init({ scan = false })
	local realOrder = App.serviceCollection.order
	local window = { width = 1200, height = 720, visible = true, shouldRedraw = false }

	App.serviceCollection.order = { { step = function() return false, 0.1, false end } }
	test.equal(App:tick(10, window), 0.1, "a service's wait in seconds is the tick's own wait")

	App.serviceCollection.order = { { step = function() return false, true, false end } }
	test.equal(App:tick(11, window), App:frameInterval(window) / 2,
		"true asks for the display's rate, as half a frame the frame's own wait for the display paces")

	App.serviceCollection.order = { { step = function() return false, 2, false end }, { step = function() return false, 0.25, false end } }
	test.equal(App:tick(12, window), 0.25, "the smallest request wins")

	App.serviceCollection.order = { { step = function() return false, false, false end } }
	test.equal(App:tick(13, window), 1, "with no request the ticker sleeps a second")

	window.visible = false
	App.serviceCollection.order = { { step = function() return false, true, false end } }
	test.equal(App:tick(14, window), 1, "a hidden window ticks at least a second apart")

	App.serviceCollection.order = realOrder
	App.wasHidden = nil
	App.services.playback.player:close()
end)

test.it("does not rebuild or repaint a hidden window, and presents the current screen when shown", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	local library = fixture()
	App.services.library.current = library
	App.services.scan.job = nil
	local audioState = { playing = true, at = 0, duration = 180 }
	local player = App.services.playback.player
	player.player = fakeAudio(audioState)
	player:playTracks(assert(library.albums[1]).tracks, 1)
	-- Mark a clock and a visualiser as drawn in the last view, so hidden gating is tested for
	-- everything that can otherwise ask for a repaint.
	App.services.playback:beginView()
	App.services.playback:markSpectrum()
	App.services.playback:markClock()

	local window = { width = 1200, height = 720, visible = true, shouldRedraw = false }
	App:tick(10, window)
	local realPresent, realRepaint = App.present, App.repaint
	local presents, repaints = 0, 0
	App.present = function(self, win)
		presents += 1
		return realPresent(self, win)
	end
	App.repaint = function(self, win)
		repaints += 1
		return realRepaint(self, win)
	end
	window.visible = false
	window.shouldRedraw = false
	local ok, err = pcall(function()
		for second = 1, 5 do
			audioState.at = second
			App:tick(10 + second, window)
		end
	end)
	App.present, App.repaint = realPresent, realRepaint
	if not ok then error(err) end

	test.equal(presents, 0, "a hidden window is not rebuilt")
	test.equal(repaints, 0, "and asks for no repaint")
	test.falsy(window.shouldRedraw, "nothing asks the hidden window to draw")

	window.visible = true
	window.shouldRedraw = false
	App:tick(16, window)
	test.truthy(window.shouldRedraw, "showing the window presents the screen from the current state")
	App.wasHidden = nil
	App.services.playback.player:close()
end)

test.it("keeps the covers through a short hide and gives them back after five minutes", function()
	App:init({ scan = false })
	local window = { width = 1200, height = 720, visible = true, shouldRedraw = false }
	App:tick(10, window)

	local covers = App.services.covers
	local realRelease = covers.releaseAll
	if realRelease == nil then error("the covers service has no releaseAll") end
	local released = 0
	covers.releaseAll = function(self)
		released += 1
		return realRelease(self)
	end

	window.visible = false
	window.shouldRedraw = false
	App:tick(11, window)
	test.equal(released, 0, "a window that was just hidden keeps its pictures")

	App:tick(310, window)
	test.equal(released, 0, "and still has them after 299 seconds")

	App:tick(311, window)
	test.equal(released, 1, "five minutes away gives the GPU textures back")

	window.visible = true
	window.shouldRedraw = false
	App:tick(312, window)
	test.truthy(window.shouldRedraw, "coming back asks for a full frame")

	covers.releaseAll = realRelease
	App.wasHidden = nil
	App.services.playback.player:close()
end)

test.it("makes every ticker of a window shown again due at once", function()
	local UI = require("wonderland.plugin.ui")
	local window, other = { width = 800, height = 600, displayRate = 60 }, { width = 800, height = 600, displayRate = 60 }
	---@type wonderland.plugin.UI.Ticker
	local mine = { window = window, due = 50, fn = function() return nil end, cancel = function() end, present = function() end }
	---@type wonderland.plugin.UI.Ticker
	local elsewhere = { window = other, due = 50, fn = function() return nil end, cancel = function() end, present = function() end }
	---@type wonderland.plugin.UI.Ticker
	local cancelled = { window = window, due = 50, cancelled = true, fn = function() return nil end, cancel = function() end, present = function() end }
	---@type wonderland.plugin.UI
	local ui = setmetatable({ tickers = { mine, elsewhere, cancelled } }, UI)
	ui:resume(window)

	test.equal(mine.due, 0, "the window that came back is due at once")
	test.equal(elsewhere.due, 50, "another window's ticker is left as it was")
	test.equal(cancelled.due, 50, "and a cancelled one is not woken")
end)

test.it("wakes the ticker and resumes playback on the show edge", function()
	App:init({ scan = false })
	local window = { width = 1200, height = 720, visible = true, shouldRedraw = false }
	App:tick(10, window)

	window.visible = false
	App:tick(11, window)

	local player = App.services.playback.player
	-- The player is where the background flag shows: a hidden tick leaves it set, and the show
	-- tick is what clears it. The meter's resume flag is what says it will not analyse the stale
	-- ring before the tap has fed a window of the new timeline.
	player.background = true
	local spectrum = App.services.playback.spectrum
	spectrum.resumePending = nil

	local realTicker = App.ticker
	---@type wonderland.plugin.UI.Ticker
	local wakeTicker = { due = 50, fn = function() return nil end, cancel = function() end, present = function() end }
	App.ticker = wakeTicker

	window.visible = true
	App:tick(12, window)

	test.equal(player.background, false, "the audio thread is told it is in the foreground again")
	test.truthy(spectrum.resumePending, "the meter resyncs its timeline on the show edge")
	test.equal(App.ticker.due, 0, "the ticker is woken at once, not up to a second later")

	App.ticker = realTicker
	App.wasHidden = nil
	App.services.playback.player:close()
end)

test.skipIf(not canRender)("focuses the new tag field for typing", function()
	App:init({ scan = false })
	App.services.motion.clock.reduce = true
	App.services.settings.values.root = "/beat-fixtures"
	App.services.collections.taxonomy = Taxonomy.new()
	App.navigator.page = App.navigator:pageFor({ kind = "playlists" })
	App.services.search.query = ""
	local previousLayout = App.layoutPlugin

	---@type wonderland.Headless
	local screen
	screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 720, onMessage = function(message)
		App:act(message)
		if screen ~= nil then screen:draw() end
	end })
	local layout = assert(layoutOf(screen))
	App.layoutPlugin = layout
	screen:draw()

	App:act({ type = "open", overlay = "tag_dialog" })
	screen:draw()
	test.equal(layout:getFocusedId(screen.window), "newTag")
	local function key(name, ctrl)
		screen:event({ name = "keyPress", key = name, modifiers = { ctrl = ctrl == true, alt = false, shift = false, lock = false, super = false }, window = screen.window })
		screen:draw()
	end
	key("x")
	test.equal(assert(App:overlay("tag_dialog")).state.draft, "x", "typing lands in the tag name without a click")
	key("backspace")
	key("H")
	key("i")
	key("g")
	key("h")
	key("a", true)
	local _, _, _, from, to = layout:getCaret(screen.window)
	test.equal(from, 0)
	test.equal(to, 4)
	key("c", true)
	test.equal(assert(layout.clipboard):getText(), "High")
	key("x", true)
	test.equal(assert(App:overlay("tag_dialog")).state.draft, "")
	key("v", true)
	test.equal(assert(App:overlay("tag_dialog")).state.draft, "High")

	local elements = require("wonderland.element")
	local tree, root = frameTree(screen)
	local fieldX, fieldY, fieldWidth, fieldHeight
	local function findField(index, parentX, parentY)
		local node = tree:node(index)
		local x, y = parentX + node.x, parentY + node.y
		local element = elements.pointers[node.element]
		if element ~= nil and elements.nameOf(element) == "newTag" then
			fieldX, fieldY, fieldWidth, fieldHeight = x, y, node.width, node.height
		end
		for child = 0, node.childCount - 1 do
			local nextIndex = tree.childIndices[node.firstChild + child - 1]
			if nextIndex ~= nil then findField(nextIndex, x, y) end
		end
	end
	findField(root, 0, 0)
	if fieldX == nil then error("the tag field's x is missing") end
	if fieldY == nil then error("the tag field's y is missing") end
	if fieldWidth == nil then error("the tag field's width is missing") end
	if fieldHeight == nil then error("the tag field's height is missing") end
	if fieldWidth <= 0 then error("the tag field has no width") end
	if fieldX ~= nil then
		local y = fieldY + fieldHeight / 2
		screen:event({ name = "mousePress", window = screen.window, x = fieldX + 12, y = y, button = 1 })
		screen:event({ name = "mouseMove", window = screen.window, x = fieldX + fieldWidth - 20, y = y })
		screen:event({ name = "mouseRelease", window = screen.window, x = fieldX + fieldWidth - 20, y = y, button = 1 })
		screen:draw()
		local _, _, _, mouseFrom, mouseTo = layout:getCaret(screen.window)
		test.equal(mouseFrom, 0)
		test.equal(mouseTo, 4, "a drag selects the whole name")

		-- A single click clears that selection; two presses in the same place select the word.
		screen:event({ name = "mousePress", window = screen.window, x = fieldX + 40, y = y, button = 1 })
		screen:event({ name = "mouseRelease", window = screen.window, x = fieldX + 40, y = y, button = 1 })
		screen:draw()
		local _, _, _, singleFrom, singleTo = layout:getCaret(screen.window)
		test.equal(singleFrom, nil)
		test.equal(singleTo, nil, "a click leaves the caret without a selection")
		for _ = 1, 2 do
			screen:event({ name = "mousePress", window = screen.window, x = fieldX + 12, y = y, button = 1 })
			screen:event({ name = "mouseRelease", window = screen.window, x = fieldX + 12, y = y, button = 1 })
		end
		screen:draw()
		local _, _, _, doubleFrom, doubleTo = layout:getCaret(screen.window)
		test.equal(doubleFrom, 0)
		test.equal(doubleTo, 4, "a double click selects the word")
	end

	screen:close()
	App.layoutPlugin = previousLayout
	App.services.playback.player:close()
end)

test.skipIf(not canRender)("opens an empty playlist and adds an album", function()
	App:init({ scan = false })
	local library = fixture()
	---@type wonderland.Headless
	local screen
	screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 720 })
	App.services.collections.taxonomy = Taxonomy.new()
	App.services.collections.save = function() end
	App.services.library.current = library
	local playlist = assert(App.services.collections.taxonomy:addPlaylist("Empty", false))
	App.navigator.page = App.navigator:pageFor({ kind = "playlist", id = playlist.id })

	screen:draw()
	test.truthy(screen.window.width > 0)
	App:act({ type = "open", overlay = "playlist_adder", playlistId = playlist.id })
	screen:draw()
	App:act({ type = "playlistAddAlbum", id = assert(library.albums[1]).id })
	screen:draw()
	test.equal(#App.services.collections.taxonomy:playlistTracks(playlist, library), 3, "an album can be added from the empty playlist")

	App:act({ type = "dismiss" })
	screen:close()
	App.services.playback.player:close()
end)

test.it("starts a playlist from its page with shuffle", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	App.services.collections.taxonomy = Taxonomy.new()
	App.services.collections.save = function() end
	local playlist = assert(App.services.collections.taxonomy:addPlaylist("Mix", false))
	App.services.collections.taxonomy:setPlaylistAlbum(playlist, assert(library.albums[1]))
	App.navigator.page = App.navigator:pageFor({ kind = "playlist", id = playlist.id })

	local capturedTracks, capturedIndex, capturedShuffle, capturedSource
	local real = App.services.playback.player
	local capture = PlayerService.new()
	---@param _ beat.Player
	---@param tracks beat.Track[]
	---@param index number?
	---@param opts { repeatMode: string?, shuffle: boolean?, source: string? }?
	capture.playTracks = function(_, tracks, index, opts)
		capturedTracks, capturedIndex = tracks, index
		capturedShuffle = opts and opts.shuffle
		capturedSource = opts and opts.source
	end
	App.services.playback.player = capture
	App:act({ type = "playPlaylist", id = playlist.id, shuffle = true })
	App.services.playback.player = real

	test.truthy(capturedTracks ~= nil, "the page starts the playlist")
	test.equal(#assert(capturedTracks), #assert(library.albums[1]).tracks)
	test.equal(capturedIndex, nil, "a shuffle picks its own first track")
	test.equal(capturedShuffle, true, "the shuffle control reaches the queue")
	test.equal(capturedSource, "playlist:" .. tostring(playlist.id))
	real:close()
end)

test.it("starts a built-in smart playlist through the playlist messages", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	App.services.collections.taxonomy = Taxonomy.new()
	App.services.collections.save = function() end
	local heard = assert(assert(library.albums[1]).tracks[1])
	App.services.collections.taxonomy:recordListen(heard, library, nil, 500)
	App.navigator.page = App.navigator:pageFor({ kind = "playlist", id = -1 })

	local capturedTracks, capturedIndex, capturedShuffle, capturedSource
	local real = App.services.playback.player
	local capture = PlayerService.new()
	---@param _ beat.Player
	---@param tracks beat.Track[]
	---@param index number?
	---@param opts { repeatMode: string?, shuffle: boolean?, source: string? }?
	capture.playTracks = function(_, tracks, index, opts)
		capturedTracks, capturedIndex = tracks, index
		capturedShuffle = opts and opts.shuffle
		capturedSource = opts and opts.source
	end
	App.services.playback.player = capture
	App:act({ type = "playPlaylist", id = -1, shuffle = true })
	App.services.playback.player = real

	test.truthy(capturedTracks ~= nil, "a built-in list reaches the queue like a saved one")
	test.equal(#assert(capturedTracks), 1, "it holds the one song that has been heard")
	test.equal(capturedIndex, nil, "a shuffle picks its own first track")
	test.equal(capturedShuffle, true)
	test.equal(capturedSource, "playlist:-1", "the queue remembers which built-in list it is")
	real:close()
end)

test.skipIf(not canRender)("draws smart and own playlist tiles at phone width", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	local library = fixture()
	App.services.library.current = library
	App.services.scan.job = nil
	App.services.collections.taxonomy = Taxonomy.new()
	App.services.collections.save = function() end
	local own = assert(App.services.collections.taxonomy:addPlaylist("Road trip", false))
	App.navigator.page = App.navigator:pageFor({ kind = "playlists" })
	App.services.search.query = ""

	---@type wonderland.Headless
	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 390, height = 844 })
	screen:draw()

	-- A tile is a page-destination and nothing else: playing and shuffling are on the playlist's
	-- page. The scan looks for each message rather than trusting one guessed pixel.
	local function find(matches)
		for y = 180, 830, 6 do
			for x = 8, 382, 6 do
				local candidate = screen:event({ name = "mousePress", window = screen.window, x = x, y = y, button = 1 })
				if candidate ~= nil and matches(candidate) then return candidate end
			end
		end
		return nil
	end

	local opened = find(|message| -> message.type == "navigate" and message.page ~= nil and message.page.kind == "playlist" and message.page.id == -1)
	test.truthy(opened ~= nil, "a smart playlist tile opens its page on a phone")

	test.falsy(find(|message| -> message.type == "playPlaylist"), "a tile has no playback controls of its own; the playlist's page does")

	-- The own lists sit below the five smart tiles, so the page is taken to its end the way a
	-- wheel does before the tile is looked for.
	App:act({ type = "scroll", key = App.navigator:key(), to = 100000 })
	screen:draw()
	local ownOpened = find(|message| -> message.type == "navigate" and message.page ~= nil and message.page.kind == "playlist" and message.page.id == own.id)
	test.truthy(ownOpened ~= nil, "an own playlist tile opens its page too")

	screen:close()
	App.services.playback.player:close()
end)

test.it("sends the default output device through when it is cleared", function()
	App:init({ scan = false })
	local state = {}
	local player = App.services.playback.player
	player.player = fakeAudio(state)
	player:setDevice("Speakers")
	player:setDevice(nil)
	test.equal(state.deviceCalls, 2, "both choices reach the backend")
	test.equal(state.deviceCleared, true, "nil is the default device, not a dropped call")
end)

test.it("records a listen when playback starts a track", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	App.services.collections.taxonomy = Taxonomy.new()
	App.services.collections.save = function() end
	App.services.playback.lastListenedTrackId = nil
	App.services.playback.player.queue = Queue.new(assert(library.albums[1]).tracks, 1, { source = "playlist:9" })
	App.services.playback.player.loaded = true
	App.services.playback.player.player = fakeAudio({ playing = true, at = 1, duration = 180 })

	App:tick(10, { width = 1200, height = 720, shouldRedraw = false })
	local track = assert(assert(library.albums[1]).tracks[1])
	test.equal(assert(App.services.collections.taxonomy.metrics.tracks[names.trackKey(track)]).count, 1)
	test.equal(assert(App.services.collections.taxonomy.metrics.albums[assert(library.albums[1]).key]).count, 1)
	test.equal(assert(App.services.collections.taxonomy.metrics.playlists[9]).count, 1)
	App.services.playback.player:close()
end)

test.it("starts an album from its menu even while it is the one playing", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	App.navigator.page = App.navigator:pageFor({ kind = "home" })
	local album = assert(library.albums[1])
	local player = App.services.playback.player
	---@type TestAudioState
	local audioState = {}
	player.player = fakeAudio(audioState)
	player:playTracks(assert(album).tracks, 2)
	local before = audioState.closes or 0

	local play
	for _, action in ipairs(App.registry:actions("album", { album = album })) do
		if action.title == "Play album" then play = action.message end
	end
	App:act(assert(play))
	test.truthy(player:isPlaying(), "the menu's play does not pause the album that is playing")
	test.equal(audioState.closes, before + 1, "it starts it again")
	test.equal(assert(player:current()).id, assert(album.tracks[1]).id, "from its first track")
	player:close()
end)

test.it("asks the window for the media keys once, as one of its own methods", function()
	App:init({ scan = false })
	App.mediaKeysTaken = nil
	local asked = 0
	local window = { width = 800, height = 600 }
	function window:captureMediaKeys()
		asked = asked + 1
		test.equal(self, window, "the window is the method's own")
		return { "stop" }
	end

	App:takeMediaKeys(window)
	App:takeMediaKeys(window)
	test.equal(asked, 1, "the keys are taken once")

	local warned = false
	for _, toast in ipairs(App.services.toasts.list) do
		if toast.text:find("stop", 1, true) then warned = true end
	end
	test.truthy(warned, "a key another program holds is named in a toast")
end)

test.it("plays, pauses, stops and skips from the media keys", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	App.navigator.page = App.navigator:pageFor({ kind = "home" })
	local player = App.services.playback.player
	player.queue = Queue.new(assert(library.albums[1]).tracks, 1)
	player.loaded = true
	player.player = fakeAudio({ playing = false, duration = 180 })
	local first = assert(assert(player.queue):current()).id

	App:event({ name = "mediaKey", action = "playPause" })
	test.truthy(player:isPlaying(), "play/pause starts what is queued")
	App:event({ name = "mediaKey", action = "playPause" })
	test.falsy(player:isPlaying(), "and pauses it again")
	App:event({ name = "mediaKey", action = "play" })
	test.truthy(player:isPlaying())
	App:event({ name = "mediaKey", action = "pause" })
	test.falsy(player:isPlaying())
	App:event({ name = "mediaKey", action = "play" })
	App:event({ name = "mediaKey", action = "stop" })
	test.falsy(player:isPlaying(), "stop silences")
	test.equal(assert(assert(player.queue):current()).id, first, "and keeps the track")
	App:event({ name = "mediaKey", action = "next" })
	test.truthy(assert(assert(player.queue):current()).id ~= first, "next moves the queue on")
	App:event({ name = "mediaKey", action = "previous" })
	test.equal(assert(assert(player.queue):current()).id, first, "previous comes back")

	-- What the desktop's controls set is what it is then, however often they say it.
	local queue = assert(player.queue)
	for _ = 1, 2 do
		App:event({ name = "mediaShuffle", shuffle = true })
		test.equal(queue.shuffleMode, "tracks")
	end
	queue:setShuffleMode("albums")
	App:event({ name = "mediaShuffle", shuffle = true })
	test.equal(queue.shuffleMode, "albums", "a shuffle that keeps albums together is one already")
	App:event({ name = "mediaShuffle", shuffle = false })
	test.equal(queue.shuffleMode, "off")
	App:event({ name = "mediaLoop", loop = "track" })
	test.equal(queue.repeatMode, "one")
	App:event({ name = "mediaLoop", loop = "all" })
	test.equal(queue.repeatMode, "all")
	App:event({ name = "mediaLoop", loop = "none" })
	test.equal(queue.repeatMode, "off")

	player:close()
end)

test.it("opens an album's cover over the page when it is clicked, and closes it with another click", function()
	if not canRender then return end
	App:init({ scan = false })
	local library = fixture()
	App.services.settings.values.root = "/music"
	App.services.library.current = library
	App.services.scan.job = nil
	App.services.motion.clock.reduce = true
	App.navigator.page = App.navigator:pageFor({ kind = "album", id = assert(library.albums[1]).id })
	local shell = require("beat.app.shell")
	--- What a press comes to is handed to the app, as the window's loop does.
	---@param screen wonderland.Headless<beat.AnyMessage>
	---@param x number
	---@param y number
	local function press(screen, x, y)
		for _, name in ipairs({ "mousePress", "mouseRelease" }) do
			local message = screen:event({ name = name, window = screen.window, x = x, y = y, button = 1 })
			if type(message) == "table" then App:act(message) end
		end
	end
	for _, size in ipairs({ { 1200, 720 }, { 412, 892 } }) do
		local screen = wonderland.headless.new(function(window, assets)
			App.window, App.assets = window, assets
			App.services.covers:use(assets)
			return shell.view(App, window)
		end, { width = size[1], height = size[2] })
		App.uiPlugin, App.layoutPlugin = screen.plugins.ui, screen.plugins.layout
		screen:draw()
		-- On a phone the cover is in the middle, and beside the title everywhere else.
		local metrics = require("beat.app.components.helpers.metrics")
		local theme = App.services.appearance.theme
		local x = size[1] < 760 and size[1] / 2 or size[1] - metrics.contentWidth(App, size[1]) + theme:px(40)
		press(screen, x, theme:px(200))
		test.truthy(App:overlay("cover_view") ~= nil, ("the cover opens at %d wide"):format(size[1]))
		screen:draw()
		press(screen, size[1] / 2, size[2] / 2)
		test.truthy(App:overlay("cover_view") == nil, "and closes")
		screen:close()
	end
	App.uiPlugin, App.layoutPlugin, App.window = nil, nil, nil
	App.services.playback.player:close()
end)

test.it("carries on after a restart from the track and the place it was left at", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	local tracks = assert(library.albums[2]).tracks
	local player = App.services.playback.player
	player.queue = Queue.new(tracks, 2, { repeatMode = "all" })
	player.loaded = true
	player.player = fakeAudio({ playing = true, at = 42, duration = 180 })
	App:event({ name = "windowClose" })
	player:close()

	-- The next launch: its playback service is made once the library cache has been loaded.
	local Playback = require("beat.app.services.playback")
	local on = assert(Playback.on)
	local again = Playback.new({ settings = App.services.settings, library = App.services.library, collections = App.services.collections, toasts = App.services.toasts, emit = function() end })
	test.equal(assert(again:current()).path, assert(tracks[2]).path, "the same track is current")
	test.falsy(again.player:isPlaying(), "it comes back paused")
	test.equal(again.player:position(), 42, "where it was left")
	test.equal(assert(again.player.queue).repeatMode, "all")

	local audioState = { seeks = {} }
	again.player.player = fakeAudio(audioState)
	on.togglePlay(again, { type = "togglePlay" })
	test.truthy(again.player:isPlaying())
	test.equal(audioState.seeks[1], 42, "play goes on from there")
	again:close()
end)

test.it("renames and deletes tags without changing their ids", function()
	App:init({ scan = false })
	App.services.collections.taxonomy = Taxonomy.new()
	App.services.collections.save = function() end
	local tag = assert(App.services.collections.taxonomy:addTag("Focus"))
	local auto = App.services.collections.taxonomy.playlists[1]
	App.navigator.page = App.navigator:pageFor({ kind = "playlists" })
	App:act({ type = "editTag", id = tag.id })
	App:act({ type = "tagEditDraft", value = "Deep Focus" })
	App:act({ type = "renameTag" })
	test.equal(assert(App.services.collections.taxonomy.tagById[tag.id]).name, "Deep Focus")
	test.equal(assert(auto).name, "Deep Focus")
	test.equal(App.navigator.page.state.tagEditId, nil)

	App:act({ type = "deleteTag", id = tag.id })
	test.equal(App.services.collections.taxonomy.tagById[tag.id], nil)
	test.equal(App.services.collections.taxonomy:playlist(assert(auto).id), nil)
end)

test.it("asks before deleting a playlist from its row menu and leaves its page", function()
	App:init({ scan = false })
	App.services.collections.taxonomy = Taxonomy.new()
	App.services.collections.save = function() end
	local playlist = assert(App.services.collections.taxonomy:addPlaylist("Temporary", false))
	App.navigator.page = App.navigator:pageFor({ kind = "playlist", id = playlist.id })
	App:act({ type = "open", overlay = "menu", menu = "playlist", id = playlist.id, x = 20, y = 20 })
	test.truthy(App:overlay("menu") ~= nil, "the row opens a playlist menu")

	App:act({ type = "deletePlaylist", id = playlist.id })
	test.equal(App.services.collections.taxonomy:playlist(playlist.id), playlist, "the list waits for confirmation")
	test.equal(App:overlay("menu"), nil, "the menu closes as the confirmation opens")
	test.equal(assert(App:overlay("playlist_delete")).state.id, playlist.id)

	App:act({ type = "cancelDeletePlaylist" })
	test.equal(App.services.collections.taxonomy:playlist(playlist.id), playlist, "cancelling keeps the list")
	test.equal(App:overlay("playlist_delete"), nil)

	App:act({ type = "deletePlaylist", id = playlist.id })
	App:act({ type = "confirmDeletePlaylist" })
	test.equal(App.services.collections.taxonomy:playlist(playlist.id), nil, "confirming removes the list")
	test.equal(App.services.collections.taxonomy.tagById[assert(playlist.hiddenTagId)], nil, "and its hidden tag")
	test.equal(App:overlay("playlist_delete"), nil)
	test.equal(App.navigator.page.kind, "playlists", "an open playlist page leaves for the playlists screen")
	for _, page in ipairs(App.navigator.history) do
		test.falsy(page.kind == "playlist" and page.id == playlist.id, "the deleted page is not left in the history")
	end
end)

test.it("cleans playlist references when deleting one", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	App.services.collections.taxonomy = Taxonomy.new()
	App.services.collections.save = function() end
	local taxonomy = App.services.collections.taxonomy
	local playlist = assert(taxonomy:addPlaylist("Temporary", false))
	local album = assert(library.albums[1])
	taxonomy:setPlaylistAlbum(playlist, album)
	taxonomy:recordListen(assert(album.tracks[1]), library, playlist.id, 100)

	local recent = App.services.collections:recentPlaylists(5)
	local listed = false
	for _, item in ipairs(recent) do
		if item.id == playlist.id then listed = true end
	end
	test.truthy(listed, "the recent list names the playlist before it is deleted")
	App.services.playback.player.queue = Queue.new(album.tracks, 1, { source = "playlist:" .. tostring(playlist.id) })

	App:act({ type = "deletePlaylist", id = playlist.id })
	App:act({ type = "confirmDeletePlaylist" })
	test.equal(taxonomy:playlist(playlist.id), nil)
	for _, item in ipairs(App.services.collections:recentPlaylists(5)) do
		test.truthy(item.id ~= playlist.id, "the recent list no longer names the deleted playlist")
	end
	test.equal(assert(App.services.playback.player.queue).source, "library", "the queue drops the deleted source")
	test.equal(taxonomy.metrics.playlists[playlist.id], nil, "no metrics refer to the deleted playlist")
end)

test.it("confirms deleting a tag only when it has been applied", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	App.services.collections.taxonomy = Taxonomy.new()
	App.services.collections.save = function() end

	local unused = assert(App.services.collections.taxonomy:addTag("Unused"))
	App.navigator.page = App.navigator:pageFor({ kind = "playlists" })
	App:act({ type = "deleteTag", id = unused.id })
	test.equal(App.services.collections.taxonomy.tagById[unused.id], nil, "an unused tag goes immediately")
	test.equal(App:overlay("tag_delete"), nil)

	local used = assert(App.services.collections.taxonomy:addTag("Used"))
	local auto = App.services.collections.taxonomy.playlists[#App.services.collections.taxonomy.playlists]
	App.services.collections.taxonomy:setTag(names.trackKey(assert(assert(library.albums[1]).tracks[1])), used.id, true)
	test.equal(used.count, 1)
	App:act({ type = "deleteTag", id = used.id })
	test.truthy(App.services.collections.taxonomy.tagById[used.id] ~= nil, "a used tag waits for confirmation")
	test.equal(assert(App:overlay("tag_delete")).state.id, used.id)

	App:act({ type = "cancelDeleteTag" })
	test.truthy(App.services.collections.taxonomy.tagById[used.id] ~= nil, "cancelling keeps the tag")
	test.equal(App:overlay("tag_delete"), nil)

	App:act({ type = "deleteTag", id = used.id })
	App:act({ type = "confirmDeleteTag" })
	test.equal(App.services.collections.taxonomy.tagById[used.id], nil, "confirming removes the used tag")
	test.equal(App.services.collections.taxonomy:playlist(assert(auto).id), nil, "and its automatic playlist")
	test.equal(App:overlay("tag_delete"), nil)
end)

test.it("filters search results with selected tags", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	App.services.collections.taxonomy = Taxonomy.new()
	local high = assert(App.services.collections.taxonomy:addTag("High Energy"))
	App.services.collections.taxonomy:setTag(names.trackKey(assert(assert(library.albums[1]).tracks[1])), high.id, true)
	local search = App.services.search
	search.query = "Artist"

	search.tagFilter = { [high.id] = true }
	search.match = "all"
	local albums, artists, tracks = search:results()
	test.equal(#tracks, 1, "only the tagged track survives")
	test.equal(assert(tracks[1]).albumId, assert(library.albums[1]).id)
	test.equal(#albums, 1, "an album survives when one of its tracks matches")
	test.equal(#artists, 1, "an artist survives when one of its tracks matches")

	local late = assert(App.services.collections.taxonomy:addTag("Late Night"))
	App.services.collections.taxonomy:setTag(names.trackKey(assert(assert(library.albums[1]).tracks[2])), late.id, true)
	search.tagFilter = { [high.id] = true, [late.id] = true }
	search.match = "all"
	local _, _, allTags = search:results()
	test.equal(#allTags, 0, "all tags means a track must carry both")
	search.match = "any"
	local _, _, anyTag = search:results()
	test.equal(#anyTag, 2, "any tag means either tag qualifies")

	search.tagFilter = {}
	local _, _, restored = search:results()
	test.equal(#restored, 9, "clearing the filter restores the search")
end)

test.it("drops tags that no longer exist from the search filter", function()
	App:init({ scan = false })
	local taxonomy = Taxonomy.new()
	App.services.collections.taxonomy = taxonomy
	local gone = assert(taxonomy:addTag("Gone"))
	local kept = assert(taxonomy:addTag("Kept"))
	local search = App.services.search
	search.tagFilter = { [gone.id] = true, [kept.id] = true }

	taxonomy:removeTag(gone.id)
	App.services.collections.changed:fire()

	test.equal(search.tagFilter[gone.id], nil, "a deleted tag stops filtering")
	test.truthy(search.tagFilter[kept.id], "a tag that still exists stays selected")
end)

test.it("clears the typed search when the library is replaced", function()
	App:init({ scan = false })
	local search = App.services.search
	search.query = "quiet"
	search.tagFilter = { [1] = true }

	App.services.library:replace("/beat-fixtures")

	test.equal(search.query, "", "the field starts empty for the new library")
	test.equal(next(search.tagFilter), nil, "and so does the tag filter")
end)

test.it("searches the library again after a track is added", function()
	App:init({ scan = false })
	App.services.library.current = fixture()
	local search = App.services.search
	search.query = "Artist"
	local _, _, before = search:results()
	test.equal(#before, 9, "the first search sees the fixture")

	---@type treble.audio.Inspect
	local info = { format = "FLAC", sampleRate = 44100, channels = 2, duration = 180, hasPicture = false, tags = { title = "Track 4", artist = "Artist Extra", album = "Album Extra", albumArtist = "Artist Extra", track = 4 } }
	App.services.library:add(info, { path = "/beat-fixtures/Artist Extra/Album Extra/4.flac", dir = "/beat-fixtures/Artist Extra/Album Extra", name = "4.flac", ext = "flac" }, nil)

	local _, _, after = search:results()
	test.equal(#after, 10, "the kept results were dropped when the library changed")
end)

test.it("builds the search index a slice a tick and stops asking for ticks when it is ready", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	local search = App.services.search
	search:keepIndex()

	local original = library.prepareSearch
	library.prepareSearch = function(self, _deadline)
		return original(self, 0)
	end
	local ticks = 0
	local busy = true
	while busy do
		local _, wants = search:step(0)
		busy = wants == true
		ticks += 1
		assert(ticks < 100, "the index finishes over ticks")
	end
	test.truthy(ticks > 1, "the index took more than one tick")
	test.truthy(library.searchIndex ~= nil, "the folded tracks are in")
	local _, wants = search:step(0)
	test.truthy(wants ~= true, "a finished index asks for no tick")
end)

test.it("builds the search index while the search field is focused and drops it on blur", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	local search = App.services.search
	local previousLayout, previousWindow = App.layoutPlugin, App.window
	local focused = "search"
	App.layoutPlugin = { getFocusedId = function() return focused end } --[[@as wonderland.plugin.Layout]]
	App.window = { width = 1200, height = 720 }
	local busy = true
	while busy do
		local _, wants = search:step(0)
		busy = wants == true
	end
	test.truthy(library.searchIndex ~= nil, "focusing the field folds the library")
	focused = nil
	search:step(0)
	test.equal(library.searchIndex, nil, "leaving the field drops the index")
	App.layoutPlugin = previousLayout
	App.window = previousWindow
end)

test.it("keeps the search index while the search page is open and drops it when left", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	local search = App.services.search
	App.navigator.page = App.navigator:pageFor({ kind = "search" })
	test.truthy(search.keeping, "opening the search page keeps the index")
	while not library:prepareSearch(0) do end

	search.query = "track"
	local _, _, tracks = search:results()
	test.equal(#tracks, 9)
	search:clear()
	test.equal(search.query, "")
	test.truthy(library.searchIndex ~= nil, "clearing the query keeps the folded text")

	App.navigator:go({ kind = "home" })
	test.equal(library.searchIndex, nil, "leaving the page drops the folded text")
	test.equal(search.keeping, false)
end)

test.it("persists tags and playlists beside settings", function()
	local dir = os.tmpname() .. "-beat-tags"
	fs.mkdirAll(dir)
	local library = Library.new("/music")
	library:add({ format = "WAV", sampleRate = 44100, channels = 2, duration = 180, hasPicture = false, tags = { title = "A", artist = "Artist", album = "Album", albumArtist = "Artist", track = 1 } }, { path = "/music/a.flac", dir = "/music", name = "a.flac", ext = "flac" }, nil)
	library:add({ format = "WAV", sampleRate = 44100, channels = 2, duration = 180, hasPicture = false, tags = { title = "B", artist = "Artist", album = "Album", albumArtist = "Artist", track = 2 } }, { path = "/music/b.flac", dir = "/music", name = "b.flac", ext = "flac" }, nil)
	library:finish()
	local a, b = names.trackKey(assert(library.tracks[1])), names.trackKey(assert(library.tracks[2]))

	local taxonomy = Taxonomy.new()
	local high = assert(taxonomy:addTag("High Energy"))
	local smart = assert(taxonomy:addPlaylist("High", true, { high.id }, "all"))
	local manual = assert(taxonomy:addPlaylist("Manual", false))
	taxonomy:setTag(a, high.id, true)
	taxonomy:setPlaylistTrack(manual, b, true)

	local saved = taxonomy:save(dir)
	test.truthy(saved)
	local loaded = Taxonomy.load(dir)
	test.equal(#loaded:visibleTags(), 1)
	test.truthy(loaded:isTagged(a, assert(loaded:visibleTags()[1]).id))
	test.equal(#loaded:playlistTracks(assert(loaded:playlist(smart.id)), library), 1)
	test.equal(#loaded:playlistTracks(assert(loaded:playlist(manual.id)), library), 1)
	fs.rmdir(dir)
end)

test.it("creates tags and playlists from the app actions", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	App.services.collections.taxonomy = Taxonomy.new()
	App.services.collections.save = function() end

	App:act({ type = "open", overlay = "tag_dialog" })
	App:act({ type = "tagDraft", value = "High Energy" })
	App:act({ type = "createTag" })
	local tag = App.services.collections.taxonomy:visibleTags()[1]
	test.truthy(tag ~= nil)
	test.equal(tag.name, "High Energy")
	test.falsy(App:overlay("tag_dialog"), "creating a tag closes its dialog")

	App:act({ type = "open", overlay = "playlist_dialog", smart = true })
	App:act({ type = "playlistDraft", value = "Night" })
	App:act({ type = "playlistDraftTag", id = tag.id })
	App:act({ type = "createPlaylist" })
	local smart
	for _, playlist in ipairs(App.services.collections.taxonomy.playlists) do
		if playlist.name == "Night" then smart = playlist end
	end
	test.truthy(smart ~= nil)
	test.equal(smart.name, "Night")
	test.truthy(smart.smart)
	test.equal(#smart.tagIds, 1)

	App.services.collections.taxonomy:setTag(names.trackKey(assert(assert(library.albums[1]).tracks[1])), tag.id, true)
	test.equal(#App.services.collections.taxonomy:playlistTracks(smart, library), 1, "the smart playlist follows the tag")

	App:act({ type = "open", overlay = "playlist_dialog", smart = false })
	App:act({ type = "playlistDraft", value = "Favourites" })
	App:act({ type = "createPlaylist" })
	local manual
	for _, playlist in ipairs(App.services.collections.taxonomy.playlists) do
		if playlist.name == "Favourites" then manual = playlist end
	end
	test.truthy(manual ~= nil)
	App:act({ type = "open", overlay = "playlist_picker", kind = "album", id = assert(library.albums[2]).id })
	App:act({ type = "addToPlaylist", playlistId = manual.id })
	test.equal(#App.services.collections.taxonomy:playlistTracks(manual, library), 3, "an album is added by hand")
	App:act({ type = "open", overlay = "playlist_picker", kind = "track", id = assert(assert(library.albums[1]).tracks[1]).id })
	App:act({ type = "addToPlaylist", playlistId = manual.id })
	test.equal(#App.services.collections.taxonomy:playlistTracks(manual, library), 4, "a track is added by hand")
end)

test.it("tags the item a picker was opened for and toggles its rows", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	local taxonomy = Taxonomy.new()
	App.services.collections.taxonomy = taxonomy
	App.services.collections.save = function() end
	local collections = App.services.collections
	local track = assert(assert(library.albums[1]).tracks[1])

	-- The empty state's button and the create row lead to the same dialog, carrying the picker's
	-- item with them; the tag it makes is already on that item when it closes.
	App:act({ type = "open", overlay = "tag_picker", kind = "track", id = track.id })
	local picker = assert(App:overlay("tag_picker"))
	test.equal(#taxonomy:visibleTags(), 0, "the picker opens empty")
	App:act(picker.state.create)
	test.falsy(App:overlay("tag_picker"), "the new-tag dialog replaces the picker")
	test.truthy(App:overlay("tag_dialog"))
	App:act({ type = "tagDraft", value = "Focus" })
	App:act({ type = "createTag" })
	local focus = assert(taxonomy:visibleTags()[1])
	test.equal(focus.name, "Focus")
	test.truthy(taxonomy:isTagged(names.trackKey(track), focus.id), "the new tag lands on the track the picker was for")
	test.falsy(App:overlay("tag_dialog"), "creating it closes the dialog")

	-- A tag row is a toggle: one press takes the tag off the item and the next puts it back.
	App:act({ type = "open", overlay = "tag_picker", kind = "track", id = track.id })
	App:act({ type = "toggleItemTag", id = focus.id })
	test.falsy(taxonomy:isTagged(names.trackKey(track), focus.id), "a press takes the tag off the track")
	App:act({ type = "toggleItemTag", id = focus.id })
	test.truthy(taxonomy:isTagged(names.trackKey(track), focus.id), "the next press puts it back")
	App:close("tag_picker")

	-- An album is tagged on every track it holds, and its check means all of them.
	local album = assert(library.albums[2])
	App:act({ type = "open", overlay = "tag_picker", kind = "album", id = album.id })
	picker = assert(App:overlay("tag_picker"))
	App:act(picker.state.create)
	App:act({ type = "tagDraft", value = "Live" })
	App:act({ type = "createTag" })
	local live = assert(taxonomy:visibleTags()[2])
	for at = 1, #assert(album).tracks do
		test.truthy(taxonomy:isTagged(names.trackKey(assert(assert(album).tracks[at])), live.id), "the new tag lands on the whole album")
	end

	-- Toggling the album's row takes the tag off all of it, and adding it back puts it on all.
	App:act({ type = "open", overlay = "tag_picker", kind = "album", id = album.id })
	App:act({ type = "toggleItemTag", id = live.id })
	test.falsy(collections:itemHasTag("album", album.id, live.id), "the whole album loses the tag")
	for at = 1, #album.tracks do
		test.falsy(taxonomy:isTagged(names.trackKey(assert(album.tracks[at])), live.id))
	end
	-- One tagged track is not an album that has the tag: a press completes the album rather than
	-- taking the tag off the track it was already on.
	taxonomy:setTag(names.trackKey(assert(album.tracks[1])), live.id, true)
	test.falsy(collections:itemHasTag("album", album.id, live.id), "a partly tagged album is not checked")
	App:act({ type = "toggleItemTag", id = live.id })
	test.truthy(collections:itemHasTag("album", album.id, live.id), "a press tags the rest of the album")
	App:close("tag_picker")
end)

test.it("makes a playlist around the item from an empty picker", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	App.services.collections.taxonomy = Taxonomy.new()
	App.services.collections.save = function() end

	local track = assert(assert(library.albums[2]).tracks[2])
	App:act({ type = "open", overlay = "playlist_picker", kind = "track", id = track.id })
	test.truthy(App:overlay("playlist_picker"))
	App:act({ type = "newPlaylistWithItem" })
	test.falsy(App:overlay("playlist_picker"), "the picker closes once the playlist is made")
	local made = assert(App.services.collections.taxonomy.playlists[1])
	test.equal(made.name, "Track 2", "it takes the track's name")
	test.equal(#App.services.collections.taxonomy:playlistTracks(made, library), 1, "the track is in it")
	test.equal(names.trackKey(assert(App.services.collections.taxonomy:playlistTracks(made, library)[1])), names.trackKey(track))

	App:act({ type = "open", overlay = "playlist_picker", kind = "album", id = assert(library.albums[3]).id })
	App:act({ type = "newPlaylistWithItem" })
	local albumPlaylist = assert(App.services.collections.taxonomy.playlists[2])
	test.equal(albumPlaylist.name, "Album 3", "an album's playlist takes the album's name")
	test.equal(#App.services.collections.taxonomy:playlistTracks(albumPlaylist, library), 3, "the whole album is in it")

	App:act({ type = "open", overlay = "playlist_picker", kind = "track", id = track.id })
	App:act({ type = "newPlaylistWithItem" })
	test.equal(assert(App.services.collections.taxonomy.playlists[3]).name, "Track 2 2", "a name already taken gets a number")
end)

test.skipIf(not canRender)("types into the search field and opens search", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.library.current = fixture()
	App.services.scan.job = nil
	App.navigator.page = App.navigator:pageFor({ kind = "home" })
	App.services.search.query = ""

	---@type wonderland.Headless
	local screen
	screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 720, onMessage = function(message)
		App:act(message)
		if screen ~= nil then screen:draw() end
	end })
	local previousLayout = App.layoutPlugin
	local layout = assert(layoutOf(screen))
	App.layoutPlugin = layout

	screen:draw()
	screen:click(500, 35)

	local function key(name)
		screen:event({ name = "keyPress", key = name, modifiers = { ctrl = false, alt = false, shift = false, lock = false, super = false }, window = screen.window })
	end

	key("n")
	test.equal(layout:getFocusedId(screen.window), "search", "the first key keeps the search field")
	key("i")
	key("g")
	screen:draw()

	test.equal(App.services.search.query, "nig")
	test.equal(App.navigator.page.kind, "search")
	test.equal(layout:getFocusedId(screen.window), "search")

	screen:close()
	App.layoutPlugin = previousLayout
	App.services.playback.player:close()
end)

test.skipIf(not canRender)("windows the library as it scrolls", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	local library = Library.new("/beat-fixtures")
	for albumAt = 1, 40 do
		local name = string.format("Album %03d", albumAt)
		for trackAt = 1, 2 do
			library:add({ format = "WAV", sampleRate = 44100, channels = 2, duration = 180, hasPicture = false, tags = { title = name .. " " .. trackAt, artist = "Artist", album = name, albumArtist = "Artist", track = trackAt } }, { path = "/beat-fixtures/" .. albumAt .. "/" .. trackAt .. ".wav", dir = "/beat-fixtures/" .. albumAt, name = trackAt .. ".wav", ext = "wav" })
		end
	end
	library:finish()
	App.services.library.current = library
	App.services.scan.job = nil
	App.services.settings.values.sort = "title"
	App.services.settings.values.view = "grid"
	App.services.settings.values.sidebarWidth = 264
	App.services.settings.values.sidebarCollapsed = false
	App.navigator.page = App.navigator:pageFor({ kind = "library" })

	---@type wonderland.Headless
	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 720 })

	local elements = require("wonderland.element")
	local function albumTitles()
		local tree, root = frameTree(screen)
		---@type { text: string, x: number, y: number }[]
		local found = {}
		local function walk(index, parentX, parentY)
			local node = tree:node(index)
			local x, y = parentX + node.x, parentY + node.y
			local element = elements.pointers[node.element]
			local value = element ~= nil and elements.textOf(element) or nil
			if value ~= nil and value:match("^Album %d+$") and x > 290 then
				found[#found + 1] = { text = value, x = x, y = y }
			end
			for child = 0, node.childCount - 1 do
				local nextIndex = tree.childIndices[node.firstChild + child - 1]
				if nextIndex ~= nil then walk(nextIndex, x, y) end
			end
		end
		walk(root, 0, 0)
		table.sort(found, function(a, b)
			if a.y ~= b.y then return a.y < b.y end
			return a.x < b.x
		end)
		---@type string[]
		local values = {}
		for _, entry in ipairs(found) do values[#values + 1] = entry.text end
		return values
	end

	screen:draw()
	local before = albumTitles()
	test.truthy(#before > 0, "the first window holds albums")
	test.truthy(assert(before[1]):match("^Album %d+$"), "the first window holds album titles")

	App:act({ type = "scroll", key = App.navigator:key(), to = 1200 })
	screen:draw()
	local after = albumTitles()
	test.truthy(#after > 0, "the next window holds albums")
	test.truthy(after[1] ~= before[1], "the visible slice moved to the scroll offset")
	test.truthy(after[1] ~= "Album 001", "the first album scrolled out of the window")

	local limit = App.services.scroll:limit(App.navigator:key())
	test.truthy(limit ~= nil and limit > 0, "the library publishes a scroll limit")
	App:act({ type = "scroll", key = App.navigator:key(), to = 1000000 })
	test.equal(App.services.scroll:offset(App.navigator:key()), limit, "the library stops at its last row")

	screen:close()
	App.services.playback.player:close()
end)

test.skipIf(not canRender)("builds only the search results in view", function()
	local metrics = require("beat.app.components.helpers.metrics")
	local albumCard = require("beat.app.components.album_card")
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.settings.values.sidebarWidth = 264
	App.services.settings.values.sidebarCollapsed = false
	local library = Library.new("/beat-fixtures")
	for albumAt = 1, 40 do
		local albumName = string.format("Night Album %03d", albumAt)
		local artistName = string.format("Night Artist %03d", albumAt)
		for trackAt = 1, 3 do
			local dir = "/beat-fixtures/" .. albumAt
			library:add({
				format = "WAV",
				sampleRate = 44100,
				channels = 2,
				duration = 180,
				hasPicture = false,
				tags = {
					title = string.format("Night Track %03d %d", albumAt, trackAt),
					artist = artistName,
					album = albumName,
					albumArtist = artistName,
					track = trackAt
				}
			}, { path = dir .. "/" .. trackAt .. ".wav", dir = dir, name = trackAt .. ".wav", ext = "wav" })
		end
	end
	library:finish()
	App.services.library.current = library
	App.services.scan.job = nil
	App.services.search.query = "night"
	App.navigator.page = App.navigator:pageFor({ kind = "search" })

	---@type wonderland.Headless
	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 720 })

	local elements = require("wonderland.element")
	local _, _, tracks = App.services.search:results()
	local indexByTitle = {}
	for at, track in ipairs(tracks) do
		if at <= 100 then indexByTitle[track.title] = at end
	end

	local function trackTitles()
		local tree, root = frameTree(screen)
		---@type { index: number, text: string, y: number }[]
		local found = {}
		local function walk(index, parentX, parentY)
			local node = tree:node(index)
			local x, y = parentX + node.x, parentY + node.y
			local element = elements.pointers[node.element]
			local value = element ~= nil and elements.textOf(element) or nil
			local rowIndex = value ~= nil and indexByTitle[value] or nil
			if rowIndex ~= nil then
				found[#found + 1] = { index = rowIndex, text = value, y = y }
			end
			for child = 0, node.childCount - 1 do
				local nextIndex = tree.childIndices[node.firstChild + child - 1]
				if nextIndex ~= nil then walk(nextIndex, x, y) end
			end
		end
		walk(root, 0, 0)
		table.sort(found, function(a, b) return a.y < b.y end)
		return found
	end

	local theme = App.services.appearance.theme
	local width = screen.window.width
	local content = metrics.contentWidth(App, width)
	local columns = metrics.gridColumns(App, content)
	local gap = theme:space(16)
	local cardWidth = math.max(120, math.floor((content - gap * (columns - 1)) / columns))
	local cardHeight = albumCard.height(App, cardWidth)
	local albumRows = math.ceil(math.min(#library.albums, columns * 2) / columns)
	local height = theme:px(18)
		+ theme:space(16) + theme:px(24) + theme:space(16) + albumRows * cardHeight + math.max(0, albumRows - 1) * theme:space(16)
		+ theme:space(16) + theme:px(24) + theme:space(16) + 10 * theme:px(56) + 9 * gap
		+ theme:space(16) + theme:px(24) + theme:space(16) + 100 * theme:px(48) + 99 * gap
		+ theme:space(24)
	local expectedLimit = metrics.pageScrollLimit(App, screen.window, height)

	screen:draw()
	test.equal(App.services.scroll:limit(App.navigator:key()), expectedLimit, "the page keeps its full scroll height")
	local base = trackTitles()
	test.truthy(#base > 0, "the search builds the first track rows")
	local baseY = assert(base[1]).y
	local rowHeight = theme:px(48)
	local stride = rowHeight + gap
	local topbar = metrics.topbarHeight(App, width)
	local bottom = screen.window.height - metrics.bottomHeight(App, width)

	for _, offset in ipairs({ baseY - topbar + 100, baseY - topbar + 900, baseY - topbar + 1700 }) do
		App:act({ type = "scroll", key = App.navigator:key(), to = offset })
		local scroll = App.services.scroll:offset(App.navigator:key())
		screen:draw()
		local rows = trackTitles()
		local shown = 0
		for _, row in ipairs(rows) do
			if row.y >= topbar and row.y < bottom then
				shown = shown + 1
				local expected = baseY + (row.index - 1) * stride - scroll
				test.equal(row.y, expected, "track row " .. row.index .. " stays at its unvirtualized y at scroll " .. scroll)
			end
		end
		test.truthy(shown > 0, "a track row is in the window at scroll " .. scroll)
		test.equal(App.services.scroll:limit(App.navigator:key()), expectedLimit, "the limit does not change with the slice")
	end

	screen:close()
	App.services.playback.player:close()
end)

test.it("switches to the phone shell at narrow widths", function()
	App:init({ scan = false })
	local metrics = require("beat.app.components.helpers.metrics")
	test.truthy(metrics.mobile(App, 390))
	test.equal(metrics.sidebarWidth(App, 390), 0, "the rail is gone")
	test.equal(metrics.pad(App, 390), App.services.appearance.theme:space(16))
	test.equal(metrics.bottomHeight(App, 390), App.services.appearance.theme:px(58), "the bottom tabs fit")

	App.services.playback.player.queue = Queue.new(assert(fixture().albums[1]).tracks, 1)
	test.equal(metrics.bottomHeight(App, 390), App.services.appearance.theme:px(64 + 58), "a track adds the mini player above the tabs")
end)

test.skipIf(not canRender)("draws the phone shell and switches tabs", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.settings.values.sidebarWidth = 264
	App.services.settings.values.sidebarCollapsed = false
	local library = fixture()
	App.services.library.current = library
	App.services.scan.job = nil
	App.navigator.page = App.navigator:pageFor({ kind = "home" })
	App.services.search.query = ""

	---@type wonderland.Headless
	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 390, height = 844 })
	local previousLayout = App.layoutPlugin
	local layout = assert(layoutOf(screen))
	App.layoutPlugin = layout
	screen:draw()

	-- The second row of the phone shell is the tab bar; Search is the fourth of five tabs.
	App.services.search.query = "night"
	local message = screen:event({ name = "mousePress", window = screen.window, x = 273, y = 815, button = 1 })
	test.truthy(message ~= nil, "the bottom tab is a touch target")
	App:act(message)
	test.equal(App.navigator.page.kind, "search", "the tab switches the page")
	test.equal(App.services.search.query, "", "the tab starts a new search")
	screen:draw()
	test.equal(layout:getFocusedId(screen.window), "pageSearch", "the page's own field has the keyboard")

	-- Going into a page and coming back is the same search, so its words are still there.
	App.services.search.query = "night"
	App:act({ type = "navigate", page = { kind = "library" } })
	test.equal(App.navigator.page.kind, "library")
	App:act({ type = "back" })
	test.equal(App.navigator.page.kind, "search")
	test.equal(App.services.search.query, "night", "back returns to the same search")
	screen:draw()

	-- The fifth tab opens the menu the top bar's settings control moved into.
	local more = screen:event({ name = "mousePress", window = screen.window, x = 351, y = 815, button = 1 })
	test.truthy(more ~= nil, "the More tab is a touch target")
	App:act(more)
	test.truthy(App:overlay("mobile_menu") ~= nil, "the More tab opens the menu")
	screen:draw()

	screen:close()
	App.layoutPlugin = previousLayout
	App.services.playback.player:close()
end)

test.it("orders sidebar playlists by their latest play", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	App.services.collections.taxonomy = Taxonomy.new()
	local first = assert(App.services.collections.taxonomy:addPlaylist("First", false))
	local second = assert(App.services.collections.taxonomy:addPlaylist("Second", false))
	local third = assert(App.services.collections.taxonomy:addPlaylist("Third", false))
	local fourth = assert(App.services.collections.taxonomy:addPlaylist("Fourth", false))
	App.services.collections.taxonomy:recordListen(assert(assert(library.albums[1]).tracks[1]), library, second.id, 300)
	App.services.collections.taxonomy:recordListen(assert(assert(library.albums[2]).tracks[1]), library, first.id, 200)
	App.services.collections.taxonomy:recordListen(assert(assert(library.albums[3]).tracks[1]), library, third.id, 100)

	local recent = App.services.collections:recentPlaylists(3)
	test.equal(#recent, 3, "the sidebar keeps three shortcuts")
	test.equal(assert(recent[1]).id, second.id, "the latest playlist comes first")
	test.equal(assert(recent[2]).id, first.id)
	test.equal(assert(recent[3]).id, third.id)
	test.falsy(fourth == nil, "the never-played playlist exists but does not make the cut")
end)

test.it("drops the sidebar tooltip on the next message that is not a hover", function()
	App:init({ scan = false })
	local playlist = assert(App.services.collections.taxonomy:addPlaylist("Tooltip Test", false))

	App:act({ type = "hoverPlaylist", id = playlist.id, y = 40, height = 40 })
	test.truthy(App.services.sidebar.hover ~= nil, "the row's hover is kept")

	-- Anything else means the pointer left the row or something was pressed.
	App:act({ type = "keep" })
	test.equal(App.services.sidebar.hover, nil, "another message puts the tooltip away")
	App.services.playback.player:close()
end)

test.skipIf(not canRender)("shows a sidebar playlist's name, and in a tooltip where its row has no room for it", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.settings.values.sidebarWidth = 264
	App.services.settings.values.sidebarCollapsed = false
	local library = fixture()
	App.services.library.current = library
	App.services.scan.job = nil
	App.navigator.page = App.navigator:pageFor({ kind = "home" })
	App.services.collections.taxonomy = Taxonomy.new()
	local playlist = assert(App.services.collections.taxonomy:addPlaylist("Night Mix", false))

	---@type wonderland.Headless
	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 720 })

	local elements = require("wonderland.element")
	local function hasText(value)
		local tree, root = frameTree(screen)
		local found = false
		local function walk(index)
			local node = tree:node(index)
			local element = elements.pointers[node.element]
			if element ~= nil and elements.textOf(element) == value then
				found = true
			end
			if not found then
				for child = 0, node.childCount - 1 do
					local nextIndex = tree.childIndices[node.firstChild + child - 1]
					if nextIndex ~= nil then walk(nextIndex) end
				end
			end
		end
		walk(root)
		return found
	end

	screen:draw()
	test.truthy(hasText("Night Mix"), "the row says which playlist it is")

	App.services.motion.clock.reduce = true
	App.services.settings.values.sidebarCollapsed = true
	App:refresh()
	screen:draw()
	test.falsy(hasText("Night Mix"), "the narrow rail has no room for it")

	local message
	for y = 100, 500, 4 do
		local candidate = asMessage(screen:event({ name = "mouseMove", window = screen.window, x = 38, y = y }))
		if candidate ~= nil and candidate.type == "hoverPlaylist" and candidate.id == playlist.id then
			message = candidate
			break
		end
	end
	test.truthy(message ~= nil, "the sidebar row answers the pointer")
	test.equal(message.type, "hoverPlaylist", "the sidebar row answers the pointer")
	test.equal(message.id, playlist.id)
	App:act(message)
	screen:draw()
	test.truthy(hasText("Night Mix"), "the tooltip names the playlist under the pointer")

	message = asMessage(screen:event({ name = "mouseMove", window = screen.window, x = 800, y = 500 }))
	if message == nil then error("the pointer leaving the row sent no message") end
	test.equal(message.type, "hoverPlaylist")
	test.equal(message.id, nil, "the page clears the tooltip when the pointer leaves")
	App:act(message)
	screen:draw()
	test.falsy(hasText("Night Mix"), "the label goes away with the hover")

	screen:close()
	App.services.playback.player:close()
end)

test.skipIf(not canRender)("opens the playlist dialog from the sidebar tile", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.settings.values.sidebarWidth = 264
	App.services.settings.values.sidebarCollapsed = false
	App.services.library.current = fixture()
	App.services.scan.job = nil
	App.navigator.page = App.navigator:pageFor({ kind = "home" })
	App.services.collections.taxonomy = Taxonomy.new()

	---@type wonderland.Headless
	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 720 })
	screen:draw()

	local message
	for y = 100, 600, 4 do
		local candidate = asMessage(screen:event({ name = "mousePress", window = screen.window, x = 60, y = y, button = 1 }))
		if candidate ~= nil and candidate.type == "open" and candidate.overlay == "playlist_dialog" and candidate.smart == nil then
			message = candidate
			break
		end
	end
	test.truthy(message ~= nil, "the empty playlist tile is a button")
	App:act(message)
	local dialog = App:overlay("playlist_dialog")
	test.truthy(dialog ~= nil, "it opens the create-playlist dialog")

	screen:close()
	App.services.playback.player:close()
end)

test.skipIf(not canRender)("draws every row of a phone album", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	local library = Library.new("/beat-fixtures")
	for trackAt = 1, 4 do
		library:add({ format = "WAV", sampleRate = 44100, channels = 2, duration = 180, hasPicture = false, tags = { title = "Phone Song " .. trackAt, artist = "Phone Artist", album = "Phone Album", albumArtist = "Phone Artist", track = trackAt } }, { path = "/beat-fixtures/Phone/" .. trackAt .. ".wav", dir = "/beat-fixtures/Phone", name = trackAt .. ".wav", ext = "wav" }, nil)
	end
	library:finish()
	App.services.library.current = library
	App.services.scan.job = nil
	App.navigator.page = App.navigator:pageFor({ kind = "album", id = assert(library.albums[1]).id })

	---@type wonderland.Headless
	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 390, height = 844 })
	screen:draw()

	local elements = require("wonderland.element")
	local tree, root = frameTree(screen)
	local numbers = {}

	local function walk(index, parentX, parentY)
		local node = tree:node(index)
		local x, y = parentX + node.x, parentY + node.y
		local element = elements.pointers[node.element]
		local value = element ~= nil and elements.textOf(element) or nil
		if value ~= nil and value:match("^%d+$") and x < 120 then
			numbers[#numbers + 1] = { value = value, y = y }
		end
		for child = 0, node.childCount - 1 do
			local nextIndex = tree.childIndices[node.firstChild + child - 1]
			if nextIndex ~= nil then walk(nextIndex, x, y) end
		end
	end
	walk(root, 0, 0)

	test.equal(#numbers, 4, "a four-track album draws four numbered rows")
	for at = 1, 4 do
		test.equal(numbers[at].value, tostring(at), "the rows are numbered in order")
		if at > 1 then
			test.truthy(numbers[at].y > numbers[at - 1].y, "each row is laid out below the one before it")
		end
	end

	-- The three dots are a button of their own on each row: a press on it sends the track menu
	-- rather than playing the row. The dots sit at the row's right end, past the duration.
	local theme = App.services.appearance.theme
	local menu
	for y = numbers[1].y - theme:px(20), numbers[#numbers].y + theme:px(40), theme:px(4) do
		for x = theme:px(300), screen.window.width - theme:px(8), theme:px(4) do
			local candidate = asMessage(screen:event({ name = "mousePress", window = screen.window, x = x, y = y, button = 1 }))
			if candidate ~= nil and candidate.type == "open" and candidate.overlay == "menu" and candidate.menu == "track" then
				menu = candidate
				break
			end
		end
		if menu ~= nil then break end
	end
	test.truthy(menu ~= nil, "a row's menu button opens the track menu")

	screen:close()
	App.services.playback.player:close()
end)

test.skipIf(not canRender)("windows a long album as it scrolls", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.settings.values.sidebarWidth = 264
	App.services.settings.values.sidebarCollapsed = false
	local library = Library.new("/beat-fixtures")
	for trackAt = 1, 100 do
		library:add({ format = "WAV", sampleRate = 44100, channels = 2, duration = 180, hasPicture = false, tags = { title = string.format("Song %03d", trackAt), artist = "Artist", album = "Long Album", albumArtist = "Artist", track = trackAt } }, { path = "/beat-fixtures/Long/" .. trackAt .. ".wav", dir = "/beat-fixtures/Long", name = trackAt .. ".wav", ext = "wav" })
	end
	library:finish()
	App.services.library.current = library
	App.services.scan.job = nil
	App.navigator.page = App.navigator:pageFor({ kind = "album", id = assert(library.albums[1]).id })

	---@type wonderland.Headless
	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 720 })

	local elements = require("wonderland.element")
	local function songTitles()
		local tree, root = frameTree(screen)
		---@type string[]
		local found = {}
		local function walk(index, parentX, parentY)
			local node = tree:node(index)
			local x, y = parentX + node.x, parentY + node.y
			local element = elements.pointers[node.element]
			local value = element ~= nil and elements.textOf(element) or nil
			if value ~= nil and value:match("^Song %d+$") and x > 290 then found[#found + 1] = value end
			for child = 0, node.childCount - 1 do
				local nextIndex = tree.childIndices[node.firstChild + child - 1]
				if nextIndex ~= nil then walk(nextIndex, x, y) end
			end
		end
		walk(root, 0, 0)
		return found
	end

	screen:draw()
	test.equal(songTitles()[1], "Song 001")

	App:act({ type = "scroll", key = App.navigator:key(), to = 2000 })
	screen:draw()
	local after = songTitles()
	test.truthy(#after > 0, "the scrolled track table is not empty")
	test.truthy(after[1] ~= "Song 001", "the visible slice moved")

	screen:close()
	App.services.playback.player:close()
end)

test.skipIf(not canRender)("gives a longer album the height its tracks need", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.settings.values.sidebarWidth = 264
	App.services.settings.values.sidebarCollapsed = false
	local library = Library.new("/beat-fixtures")
	for trackAt = 1, 2 do
		library:add({ format = "WAV", sampleRate = 44100, channels = 2, duration = 180, hasPicture = false, tags = { title = "Short " .. trackAt, artist = "Artist", album = "Short Album", albumArtist = "Artist", track = trackAt } }, { path = "/beat-fixtures/Short/" .. trackAt .. ".wav", dir = "/beat-fixtures/Short", name = trackAt .. ".wav", ext = "wav" })
	end
	for trackAt = 1, 60 do
		library:add({ format = "WAV", sampleRate = 44100, channels = 2, duration = 180, hasPicture = false, tags = { title = string.format("Long %02d", trackAt), artist = "Artist", album = "Long Album", albumArtist = "Artist", track = trackAt } }, { path = "/beat-fixtures/Long/" .. trackAt .. ".wav", dir = "/beat-fixtures/Long", name = trackAt .. ".wav", ext = "wav" })
	end
	library:finish()

	local short, long
	for _, album in ipairs(library.albums) do
		if album.title == "Short Album" then short = album end
		if album.title == "Long Album" then long = album end
	end
	test.truthy(short ~= nil, "the short album is in the library")
	test.truthy(long ~= nil, "the long album is in the library")
	App.services.library.current = library
	App.services.scan.job = nil

	App.navigator.page = App.navigator:pageFor({ kind = "album", id = short.id })
	---@type wonderland.Headless
	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 720 })

	-- The page shares the collection record with the album opened after it at the same width.
	screen:draw()
	App.navigator.page = App.navigator:pageFor({ kind = "album", id = long.id })
	screen:draw()

	local limit = App.services.scroll:limit(App.navigator:key())
	test.truthy(limit ~= nil and limit > 0, "the longer album publishes a scroll limit")

	local elements = require("wonderland.element")

	-- The tallest box on the path to the first track's title is the collection's own column: its
	-- height must be the long album's, not the height the short one left in the shared record.
	local function columnHeight()
		local tree, root = frameTree(screen)
		---@param index number
		---@return number
		local function walk(index)
			local node = tree:node(index)
			local element = elements.pointers[node.element]
			local value = element ~= nil and elements.textOf(element) or nil
			if value == "Long 01" then return node.height end
			local found = 0
			for child = 0, node.childCount - 1 do
				local nextIndex = tree.childIndices[node.firstChild + child - 1]
				if nextIndex ~= nil then
					local height = walk(nextIndex)
					if height > found then found = height end
				end
			end
			if found > 0 and node.height > found then return node.height end
			return found
		end
		return walk(root)
	end

	local theme = App.services.appearance.theme
	local metrics = require("beat.app.components.helpers.metrics")
	local viewport = metrics.viewportHeight(App, screen.window.width, screen.window.height)
	local contentHeight = limit + viewport - theme:space(20) - theme:space(32)
	test.truthy(columnHeight() >= contentHeight - 1, "the rendered column is as tall as the long album's tracks need")

	App:act({ type = "scroll", key = App.navigator:key(), to = 1000000 })
	screen:draw()
	test.equal(App.services.scroll:offset(App.navigator:key()), limit, "the page stops at its last row")

	local function hasText(wanted)
		local tree, root = frameTree(screen)
		local found = false
		local function walk(index)
			local node = tree:node(index)
			local element = elements.pointers[node.element]
			if element ~= nil and elements.textOf(element) == wanted then found = true end
			for child = 0, node.childCount - 1 do
				local nextIndex = tree.childIndices[node.firstChild + child - 1]
				if nextIndex ~= nil and not found then walk(nextIndex) end
			end
		end
		walk(root)
		return found
	end
	test.truthy(hasText("Long 60"), "the last row is drawn at the scroll limit")

	screen:close()
	App.services.playback.player:close()
end)

--- A scan job whose tracks are already there, so a test drives the service's ingestion without
--- waiting for a folder to be walked or a thread to start.
---@param events table[] # What the job still has to hand over
---@param progress beat.ScanProgress
---@return beat.ScanJob
local function scriptedJob(events, progress)
	local job = setmetatable({
		root = "",
		walkDone = true,
		walkReported = false,
		shardCursor = 0,
		workers = {},
		latest = progress,
		known = {},
		files = 0,
		enumSkipped = 0,
		enumErrors = {},
		usedCovers = {},
		done = false,
		changed = false,
	}, require("beat.app.services.scan.job"))

	---@param self beat.ScanJob
	---@param limit number?
	function job:poll(limit)
		local batch = {}
		local count = math.min(limit or 32, #events)
		for at = 1, count do batch[at] = table.remove(events, 1) end
		local changed = count > 0 or self.changed
		self.changed = false
		return batch, changed
	end

	function job:isDone() return self.done == true end
	function job:hasPending() return #events > 0 end
	function job:progress() return self.latest end
	function job:cancel() self.done = true end
	function job:close() end

	return job
end

test.it("adds tracks from a background scan as they arrive", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.library.current = Library.new("/beat-fixtures")
	App.navigator.page = App.navigator:pageFor({ kind = "home" })

	---@type table[]
	local queued = { { type = "track", info = { format = "WAV", sampleRate = 44100, channels = 2, duration = 180, hasPicture = false, tags = { title = "First", artist = "Artist", album = "Album", albumArtist = "Artist", track = 1 } }, entry = { path = "/beat-fixtures/1.wav", dir = "/beat-fixtures", name = "1.wav", ext = "wav" }, coverCache = "/tmp/beat-test-cover.jpg" } }
	local progress = { phase = "inspect", files = 2, inspected = 1, tracks = 1, skipped = 0, errors = {}, current = "/beat-fixtures/1.wav" }
	local job = scriptedJob(queued, progress)
	job.changed = true
	local closed = false
	function job:close() closed = true end
	App.services.scan.job = job

	local window = { width = 1200, height = 720, shouldRedraw = false }
	App:tick(10, window)
	test.equal(#App.services.library.current.tracks, 1, "the row is usable before the scan finishes")
	test.equal(assert(App.services.library.current.tracks[1]).title, "First")
	test.equal(assert(App.services.library.current.tracks[1]).coverCache, "/tmp/beat-test-cover.jpg")
	test.equal(assert(App.services.library.current.albums[1]).coverCache, "/tmp/beat-test-cover.jpg")
	test.truthy(App.services.scan.job ~= nil)

	job.done = true
	job.latest.phase = "done"
	App:tick(11, window)
	test.equal(App.services.scan.job, nil)
	test.equal(closed, true)
	local summary = App.services.scan.summary
	test.truthy(summary ~= nil, "the completed scan is summarised")
	if summary ~= nil then
		test.equal(summary.tracks, 1)
		test.equal(summary.albums, 1)
		test.equal(summary.skipped, 0)
	end
	App:act({ type = "dismissScanSummary" })
	test.equal(App.services.scan.summary, nil, "the summary can be dismissed")

	App.services.playback.player:close()
end)

test.it("coalesces a running scan's rebuilt views instead of one every tick", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.library.current = Library.new("/beat-fixtures")

	local progress = { phase = "inspect", files = 100, inspected = 0, tracks = 0, skipped = 0, errors = {}, current = nil }
	local job = scriptedJob({}, progress)
	-- A scan whose threads move every tick: ingest is what a running scan reports.
	---@param self beat.ScanJob
	---@param limit number?
	function job:poll(limit)
		self.changed = true
		return {}, true
	end
	App.services.scan.job = job

	local reports = 0
	for tick = 1, 12 do
		if App.services.scan:step(tick / 60) then reports += 1 end
	end

	test.truthy(reports >= 1, "the page is shown the scan's progress")
	test.truthy(reports <= 3, "a scan's progress is rebuilt at most eight times a second")

	App.services.scan.job = nil
	App.services.playback.player:close()
end)

test.it("leaves the ticker idle while a folder dialog is open", function()
	App:init({ scan = false })
	local file = os.tmpname() .. "-beat-pending-pick"
	fs.delete(file)
	App.services.scan.pick = { file = file, platform = "test" }

	local changed, busy = App.services.scan:step(1)
	test.falsy(changed, "nothing moved while the dialog waits")
	test.equal(busy, 0.25, "the dialog is looked at four times a second, not sixty")

	fs.delete(file)
	App.services.scan.pick = nil
	App.services.playback.player:close()
end)

test.it("adds a reused track from a background scan without reading it", function()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.library.current = Library.new("/beat-fixtures")

	local row = rows.of({ path = "/beat-fixtures/2.wav", key = "single\0/beat-fixtures/2.wav", title = "Second", artist = "Artist", album = "Second", albumArtist = "Artist", duration = 180, format = "WAV", sampleRate = 44100, channels = 2, hasPicture = false, modified = 0 })
	local job = scriptedJob({ { type = "reused", record = row } }, { phase = "inspect", files = 1, inspected = 1, tracks = 1, skipped = 0, errors = {}, current = "/beat-fixtures/2.wav" })
	job.changed = true

	test.truthy(App.services.scan:ingest(job, nil), "the reused record changed the library")
	local track = App.services.library.current.tracks[1]
	test.equal(assert(track).path, "/beat-fixtures/2.wav")
	test.equal(assert(track).title, "Second", "the record is taken as the scan found it")
	job:close()

	App.services.playback.player:close()
end)

test.skipIf(not canRender)("changes theme without rebuilding the whole app", function()
	App:init({ scan = false })
	App.services.library.current = fixture()
	App.services.settings.values.root = "/beat-fixtures"
	App.navigator.page = App.navigator:pageFor({ kind = "home" })

	---@type wonderland.Headless
	local screen = wonderland.headless.new(function(window, assets)
		App.window = window
		App.assets = assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = 1000, height = 640 })

	screen:draw()
	App.services.settings.values.theme = "day"
	App.services.appearance:change()
	screen:draw()
	App.services.settings.values.theme = "amoled"
	App.services.settings.values.accent = "violet"
	App.services.appearance:change()
	screen:draw()

	test.equal(App.services.appearance.theme.name, "amoled")
	test.equal(App.services.appearance.theme.accent, "violet")

	App:act({ type = "sidebarWidth", width = 320 })
	test.equal(App.services.settings.values.sidebarWidth, 320)
	App:act({ type = "sidebarWidth", width = 900 })
	test.equal(App.services.settings.values.sidebarWidth, 360, "the sidebar width is clamped")

	screen:close()
	App.services.playback.player:close()
end)

test.it("sorts albums by the newest file they contain", function()
	App:init({ scan = false })
	local library = Library.new("/modified-fixtures")
	local function add(album, modified)
		library:add({ format = "FLAC", sampleRate = 44100, channels = 2, duration = 120, hasPicture = false, tags = { title = album .. " track", artist = "Artist", album = album, albumArtist = "Artist", track = 1 } }, { path = "/modified-fixtures/" .. album .. "/1.flac", dir = "/modified-fixtures/" .. album, name = "1.flac", ext = "flac", modifyTime = modified }, nil)
	end
	add("Old", 100)
	add("New", 900)
	add("Middle", 500)
	library:finish()
	App.services.library.current = library
	App.services.settings.values.sort = "modified"

	local albums = App.services.library:sorted(App.services.settings.values.sort)
	test.equal(assert(albums[1]).title, "New")
	test.equal(assert(albums[2]).title, "Middle")
	test.equal(assert(albums[3]).title, "Old")
	App.services.playback.player:close()
end)

test.it("drops the album order it kept when the library changes", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library

	local first = App.services.library:sorted("title")
	test.truthy(App.services.library.sortedAlbums == first, "the order is kept between frames")

	App.services.library:finish()
	test.equal(App.services.library.sortedAlbums, nil, "a finished scan drops the old order")
	test.truthy(App.services.library:sorted("title") ~= first, "the next frame builds it again")
	App.services.playback.player:close()
end)

test.it("keeps the album order it built until the library's version changes", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	local service = App.services.library

	local first = service:sorted("title")
	test.truthy(service:sorted("title") == first, "the same version is not sorted again")
	local version = library.version

	-- What a scan's ingest does: raise the version. The order is not dropped per track; the next
	-- frame that asks for it builds the new one once, and keeps it until the next change.
	library:add(
		{
			format = "FLAC",
			sampleRate = 44100,
			channels = 2,
			duration = 180,
			hasPicture = false,
			tags = { title = "Late", artist = "Solo", album = "Late Album", albumArtist = "Solo", track = 1 }
		},
		{ path = "/beat-fixtures/Solo/Late Album/1.flac", dir = "/beat-fixtures/Solo/Late Album", name = "1.flac", ext = "flac" },
		nil
	)
	test.truthy(library.version > version)
	test.truthy(service.sortedAlbums == first, "an add does not drop the order")

	local second = service:sorted("title")
	test.equal(#second, 4, "the new album is in the order")
	test.truthy(second ~= first)
	test.truthy(service:sorted("title") == second, "and that version is not sorted twice")
	test.equal(service.sortedVersion, library.version)
	App.services.playback.player:close()
end)

test.it("lets the albums of a replaced library go after a sort", function()
	App:init({ scan = false })
	local service = App.services.library
	local held = setmetatable({}, { __mode = "v" })
	;(function()
		local library = fixture()
		service.current = library
		service:sorted("title")
		held[1] = library.albums[1]
		service:sorted("artist")
	end)()
	service:replace("/beat-fixtures")
	collectgarbage()
	collectgarbage()
	test.equal(held[1], nil)
	App.services.playback.player:close()
end)

test.it("sets the logo as the window icon", function()
	App:init({ scan = false })
	---@type { width: number, height: number, rgba: string }?
	local icon
	local window = { width = 1200, height = 720, setIcon = function(_, width, height, rgba)
		icon = { width = width, height = height, rgba = rgba }
	end }

	App:setIcon(window)

	if icon == nil then error("the backend was not given an icon") end
	test.truthy(true, "the backend was given an icon")
	test.equal(icon.width, 256)
	test.equal(icon.height, 256)
	test.equal(#icon.rgba, 256 * 256 * 4)
	App.services.playback.player:close()
end)

test.it("keeps the decoded logo only while the tray shows it", function()
	App:init({ scan = false })
	local held = setmetatable({ require("beat.app.logo")() }, { __mode = "v" })
	test.truthy(held[1] ~= nil)
	collectgarbage()
	collectgarbage()
	test.equal(held[1], nil, "the window system has its own copy")
	App.services.playback.player:close()
end)

test.it("only hides a window behind an icon that is there", function()
	App:init({ scan = false })
	local tray = App.services.tray
	App.services.settings.values.minimizeToTray = true
	local hasPanel, isHidden, hasIcon = false, false, false
	local window = {
		setTray = function() hasIcon = hasPanel return hasPanel end, removeTray = function() hasIcon = false end,
		hide = function() isHidden = true end, show = function() isHidden = false end
	}
	test.falsy(tray:minimize(window))
	test.falsy(isHidden, "a desktop without a panel keeps the window")

	hasPanel = true
	test.truthy(tray:minimize(window))
	test.truthy(isHidden)
	tray:show(window)
	test.falsy(isHidden)
	test.falsy(hasIcon)
	App.services.playback.player:close()
end)

test.it("stops a page at the scroll limit it was given", function()
	App:init({ scan = false })
	local key = App.navigator:key()
	App.services.scroll:setLimit(key, 200)

	App:act({ type = "scroll", key = App.navigator:key(), by = 1000 })
	test.equal(App.services.scroll.targets[key], 200, "the wheel cannot carry the page past its bottom")

	App:act({ type = "scroll", key = App.navigator:key(), to = 999 })
	test.equal(App.services.scroll.offsets[key], 200, "and the bar cannot either")
	App.services.playback.player:close()
end)

test.it("keeps easing through a wheel notch that lands mid-scroll", function()
	App:init({ scan = false })
	local key = App.navigator:key()
	local scroll = App.services.scroll
	scroll:setLimit(key, 100000)

	App:act({ type = "scroll", key = key, by = 1 })
	local started = scroll.lastAt
	scroll:step(started + 1 / 144)
	local first = scroll:offset(key)
	test.truthy(first > 0, "the first frame after a notch moves the list")

	-- Another notch while the list is still easing keeps the clock the frames step it on: the next
	-- frame moves a frame's worth, not the sliver between the notch and that frame.
	App:act({ type = "scroll", key = key, by = 1 })
	test.equal(scroll.lastAt, started + 1 / 144, "a notch mid-scroll does not restart the easing clock")
	scroll:step(started + 2 / 144)
	test.truthy(scroll:offset(key) - first > first * 0.5, "the frame after a second notch still moves a frame's worth")
	App.services.playback.player:close()
end)

test.it("opens and confirms a custom accent colour", function()
	App:init({ scan = false })

	App:act({ type = "theme", name = "midnight" })
	App:act({ type = "open", overlay = "accent_picker" })
	test.truthy(App:overlay("accent_picker"), "the Custom button opens the picker")

	App:act({ type = "pickHsv", h = 0.25 })
	App:act({ type = "pickHsv", s = 0.5 })
	App:act({ type = "pickHsv", v = 1 })
	test.equal(assert(App:overlay("accent_picker")).state.draft, "#bfff80", "choosing a hue, saturation and brightness only changes the draft")

	App:act({ type = "pickAccent", value = "f7" })
	test.equal(assert(App:overlay("accent_picker")).state.draft, "#bfff80", "half a code is not a colour yet")
	App:act({ type = "pickAccent", value = "f76" })
	test.equal(assert(App:overlay("accent_picker")).state.draft, "#ff7766", "and a short one is")
	App:act({ type = "pickAccent", value = "BFFF80" })

	App:act({ type = "confirmAccent" })
	test.equal(App.services.settings.values.accent, "#bfff80")
	test.equal(App.services.appearance.theme.accentColour, "#bfff80")
	test.equal(App:overlay("accent_picker"), nil)
	App.services.playback.player:close()
end)

test.it("opens an album context menu and dispatches its actions", function()
	App:init({ scan = false })
	App.services.library.current = fixture()
	local album = assert(App.services.library.current.albums[1])
	local queued

	App:act({ type = "open", overlay = "menu", menu = "album", id = album.id, x = 40, y = 50 })
	test.truthy(App:overlay("menu"), "the right click opened a menu")
	test.equal(assert(App:overlay("menu")).state.id, album.id)

	local real = App.services.playback.player
	local capture = PlayerService.new()
	---@param _ beat.Player
	---@param tracks beat.Track[]
	capture.playNext = function(_, tracks)
		queued = #tracks
	end
	App.services.playback.player = capture
	App:act({ type = "queueAlbum", id = album.id, next = true })
	test.equal(queued, #assert(album).tracks, "Play next receives the album's tracks")
	test.equal(App:overlay("menu"), nil, "and the menu closes")
	App.services.playback.player = real

	App.services.playback.player:close()
end)

test.it("opens the shuffle menu from the player and applies a mode", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	local player = App.services.playback.player
	player:playTracks(assert(library.albums[1]).tracks, 1)

	App:act({ type = "open", overlay = "menu", menu = "shuffle", x = 20, y = 20 })
	test.truthy(App:overlay("menu"), "the shuffle button's right click opens a menu")
	local state = assert(App:overlay("menu")).state
	test.equal(state.menu, "shuffle")
	local messages = assert(state.messages)
	test.equal(#messages, 3, "the three modes, without the off row")
	test.equal(assert(messages[1]).mode, "tracks")
	test.equal(assert(messages[2]).mode, "albums")
	test.equal(assert(messages[3]).mode, "artists")

	App:act({ type = "shuffleMode", mode = "albums" })
	test.equal(assert(player.queue).shuffleMode, "albums")
	test.equal(App:overlay("menu"), nil, "choosing a mode closes the menu")
	player:close()
end)

test.it("starts a playlist in the shuffle mode its menu chose", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	App.services.collections.taxonomy = Taxonomy.new()
	App.services.collections.save = function() end
	local playlist = assert(App.services.collections.taxonomy:addPlaylist("Mix", false))
	App.services.collections.taxonomy:setPlaylistAlbum(playlist, assert(library.albums[1]))

	App:act({ type = "open", overlay = "menu", menu = "shuffle", source = "playlist", id = playlist.id, x = 20, y = 20 })
	local overlay = assert(App:overlay("menu"))
	local messages = overlay.state.messages
	if type(messages) ~= "table" then error("the menu has no messages") end
	test.equal(#messages, 3, "the menu has the three shuffle modes")
	for _, raw in ipairs(messages) do
		local message = messageOf(raw)
		test.equal(message.type, "playPlaylist")
		test.equal(message.id, playlist.id)
		test.equal(message.shuffle, true)
		test.truthy(message.shuffleMode ~= "off", "there is no off row")
	end
	test.equal(assert(messages[2]).shuffleMode, "albums", "the second row is the album shuffle")

	local capturedMode, capturedSource
	local real = App.services.playback.player
	local capture = PlayerService.new()
	---@param _ beat.Player
	---@param _tracks beat.Track[]
	---@param _index number?
	---@param opts { repeatMode: string?, shuffle: boolean?, source: string?, shuffleMode: beat.ShuffleMode? }?
	capture.playTracks = function(_, _tracks, _index, opts)
		capturedMode = opts and opts.shuffleMode
		capturedSource = opts and opts.source
	end
	App.services.playback.player = capture
	App:act(messages[2])
	App.services.playback.player = real

	test.equal(capturedMode, "albums", "the chosen row's mode reaches the queue")
	test.equal(capturedSource, "playlist:" .. tostring(playlist.id))
	test.equal(App:overlay("menu"), nil, "choosing a mode closes the page's menu")
	real:close()
end)

test.it("starts an album in the shuffle mode its menu chose", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	local album = assert(library.albums[1])

	App:act({ type = "open", overlay = "menu", menu = "shuffle", source = "album", id = album.id, x = 20, y = 20 })
	local overlay = assert(App:overlay("menu"))
	local messages = assert(overlay.state.messages)
	test.equal(#messages, 3, "the album's button opens the same three modes")

	local capturedMode, capturedSource
	local real = App.services.playback.player
	local capture = PlayerService.new()
	---@param _ beat.Player
	---@param _tracks beat.Track[]
	---@param _index number?
	---@param opts { repeatMode: string?, shuffle: boolean?, source: string?, shuffleMode: beat.ShuffleMode? }?
	capture.playTracks = function(_, _tracks, _index, opts)
		capturedMode = opts and opts.shuffleMode
		capturedSource = opts and opts.source
	end
	App.services.playback.player = capture
	App:act(messages[3])
	App.services.playback.player = real

	test.equal(capturedMode, "artists", "the chosen row's mode reaches the queue")
	test.equal(capturedSource, "album")
	test.equal(App:overlay("menu"), nil, "choosing a mode closes the album's menu")
	real:close()
end)

test.it("opens the skip menu from the next button and skips the album playing", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	local queueTracks = {}
	for _, album in ipairs(library.albums) do
		for _, track in ipairs(album.tracks) do queueTracks[#queueTracks + 1] = track end
	end
	local player = App.services.playback.player
	player:playTracks(queueTracks, 1)

	App:act({ type = "open", overlay = "menu", menu = "skip", x = 20, y = 20 })
	local overlay = assert(App:overlay("menu"))
	local messages = assert(overlay.state.messages)
	test.equal(#messages, 2, "the menu offers the two groups")
	test.equal(assert(messages[1]).type, "skipGroup")
	test.equal(assert(messages[1]).by, "album")
	test.equal(assert(messages[2]).by, "artist")

	App:act(messages[1])
	test.equal(assert(assert(player.queue):current()).albumId, assert(library.albums[2]).id, "the next album begins")
	test.equal(App:overlay("menu"), nil, "the menu closes as it acts")
	player:close()
end)

test.it("stores equalizer presets and custom band gains", function()
	App:init({ scan = false })
	---@type TestAudioState
	local audioState = {}
	App.services.playback.player.player = fakeAudio(audioState)

	App:open("equalizer")
	App:act({ type = "equalizerPreset", id = "club" })
	test.truthy(App:overlay("equalizer") ~= nil, "the panel stays open while a preset is chosen")
	test.equal(App.services.settings.values.equalizerPreset, "club")
	local gains = assert(App.services.settings.values.equalizerGains)
	test.equal(gains[1], 5)
	test.equal(assert(assert(audioState.applied)[1]).gain, 5, "the audio player receives the preset bands")

	App:act({ type = "equalizerGain", band = 2, value = 99 })
	test.equal(App.services.settings.values.equalizerPreset, "custom")
	local adjusted = assert(App.services.settings.values.equalizerGains)
	test.equal(adjusted[2], 12, "a band is held to the gain range")
	test.equal(assert(assert(audioState.applied)[2]).gain, 12, "and the change reaches the player immediately")

	App.services.playback.player.player = nil
end)

test.it("creates, renames and deletes custom equalizer presets", function()
	App:init({ scan = false })
	App.services.settings.values.equalizerCustomPresets = {}
	App.services.settings.values.equalizerPreset = "flat"
	App.services.settings.values.equalizerGains = { 0, 0, 0, 0, 0 }
	App.services.playback.player.player = fakeAudio({})

	App:open("equalizer")
	App:act({ type = "equalizerGain", band = 1, value = 6 })
	App:act({ type = "newEqualizerPreset" })
	test.equal(App.services.settings.values.equalizerPreset, "Custom")
	test.equal(#App.services.settings.values.equalizerCustomPresets, 1)
	test.equal(assert(assert(App.services.settings.values.equalizerCustomPresets)[1]).gains[1], 6)

	App:act({ type = "equalizerGain", band = 2, value = 4 })
	test.equal(App.services.settings.values.equalizerPreset, "Custom", "editing keeps the saved preset selected")
	test.equal(assert(assert(App.services.settings.values.equalizerCustomPresets)[1]).gains[2], 4, "editing a saved preset updates the preset itself")

	App:act({ type = "newEqualizerPreset" })
	test.equal(App.services.settings.values.equalizerPreset, "Custom 2", "the second preset gets a number")

	App:act({ type = "editEqualizerPreset", name = "Custom 2" })
	App:act({ type = "equalizerEditDraft", value = "Warm" })
	App:act({ type = "saveEqualizerPresetRename", name = "Custom 2", value = "Warm" })
	test.equal(App.services.settings.values.equalizerPreset, "Warm", "a rename follows the selected preset")
	test.equal(assert(assert(App.services.settings.values.equalizerCustomPresets)[2]).name, "Warm")

	App:act({ type = "editEqualizerPreset", name = "Warm" })
	App:act({ type = "deleteEqualizerPreset", name = "Warm" })
	test.equal(#App.services.settings.values.equalizerCustomPresets, 1)
	test.equal(App.services.settings.values.equalizerPreset, "flat", "deleting the selected preset falls back to Flat")
	test.equal(App.services.settings.values.equalizerGains[1], 0)

	App.services.playback.player.player = nil
end)

test.it("takes at most two initials from a playlist name", function()
	local PlaylistArt = require("beat.app.components.playlist_art")
	test.equal(PlaylistArt.initials("Maximum Overdrive"), "MO")
	test.equal(PlaylistArt.initials("Favourites"), "F")
	test.equal(PlaylistArt.initials("  night   drive  "), "ND")
	test.equal(PlaylistArt.initials("🎵"), "🎵")
	test.equal(PlaylistArt.initials("🎧 DJ Set"), "🎧D")
	test.equal(PlaylistArt.initials("🇺🇸"), "🇺🇸")
end)

test.it("uses only a playlist's real tracks in its mosaic", function()
	local PlaylistArt = require("beat.app.components.playlist_art")
	local all = fixture().tracks
	local tracks = { assert(all[1]), assert(all[2]), assert(all[3]), assert(all[4]), assert(all[5]) }

	local one = PlaylistArt.mosaicTracks({ tracks[1] })
	test.equal(#one, 1, "one track is not repeated")
	test.equal(assert(one[1]).id, 1)

	local two = PlaylistArt.mosaicTracks({ tracks[1], tracks[2] })
	test.equal(#two, 2, "two tracks leave the other slots empty")

	local five = PlaylistArt.mosaicTracks(tracks)
	test.equal(#five, 4)
	test.equal(assert(five[1]).id, 1)
	test.equal(assert(five[4]).id, 5)
end)
