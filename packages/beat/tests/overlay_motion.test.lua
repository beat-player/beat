-- Overlays coming and going, on a clock of the test's own: a panel that is closed is closed at once
-- and only drawn for a moment more, the full player rises out of the bar with its cover, a phone
-- drags it back down, and a seek's playhead catches up.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local wonderland = require("wonderland")
local elements = require("wonderland.element")
local style = require("wonderland.style")
local paths = require("beat.paths")
local platform = require("beat.platform")
local Library = require("beat.music.library")
local Taxonomy = require("beat.app.services.collections.taxonomy")
local Queue = require("beat.app.services.playback.queue")
local App = require("beat.app")

local configDirectory = os.tmpname() .. "-beat-overlay-motion"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)
local realDirectory, realNow, realScreen = paths.directory, wonderland.time.now, platform.screen
paths.directory = || -> configDirectory
local now = 1000
wonderland.time.now = || -> now

test.afterEach(function()
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
	App.layoutPlugin = nil
	platform.screen = realScreen
	fs.delete(paths.file("settings.json"))
end)
test.afterAll(function()
	paths.directory, wonderland.time.now = realDirectory, realNow
	fs.rmdir(configDirectory)
end)

local canRender = (pcall(function()
	wonderland.headless.new(function() return wonderland.div() end, { width = 8, height = 8 }):close()
end))

---@return beat.Library
local function fixture()
	local library = Library.new("/beat-fixtures")
	for at = 1, 12 do
		local dir = "/beat-fixtures/Artist/Album " .. at
		library:add({
			format = "FLAC", sampleRate = 44100, channels = 2, duration = 180, hasPicture = false,
			tags = { title = "Song " .. at, artist = "Artist", album = "Album " .. at, albumArtist = "Artist", track = 1 }
		}, { path = dir .. "/1.flac", dir = dir, name = "1.flac", ext = "flac" }, nil)
	end
	library:finish()
	return library
end

---@param width number
---@param height number
---@param density number?
---@return wonderland.Headless
---@return beat.Library
local function open(width, height, density)
	if density ~= nil then platform.screen = function() return { density = density, top = 60, bottom = 40 } end end
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	local library = fixture()
	App.services.library.current = library
	App.services.scan.job = nil
	App.services.collections.taxonomy = Taxonomy.new()
	App.services.collections.save = function() end
	App.services.playback.player.queue = Queue.new(library.tracks, 1)
	App.navigator.page = App.navigator:pageFor({ kind = "library" })
	local screen = wonderland.headless.new(function(window, assets)
		App.window, App.assets = window, assets
		App.services.covers:use(assets)
		return require("beat.app.shell").view(App, window)
	end, { width = width, height = height, onMessage = function(message) App:act(message) end })
	App.layoutPlugin, App.window = screen.layoutPlugin, screen.window
	screen:draw()
	App.services.appearance.theme.styleCache = nil
	screen:draw()
	return screen, library
end

--- Lets time pass a frame at a time, as the window loop does.
---@param screen wonderland.Headless
---@param seconds number
---@param each fun()?
local function pass(screen, seconds, each)
	for _ = 1, math.max(1, math.floor(seconds * 60 + 0.5)) do
		now = now + 1 / 60
		App:tick(now, screen.window)
		screen:draw()
		if each ~= nil then each() end
	end
end

--- Every box on the last frame, with where it is.
---@param screen wonderland.Headless
---@param each fun(element: wonderland.Element, x: number, y: number, width: number, height: number)
local function boxes(screen, each)
	local ctx = assert(screen.layoutPlugin.contexts[screen.window])
	local tree, root = assert(ctx.screen), assert(ctx.root)
	---@param index number
	---@param parentX number
	---@param parentY number
	local function walk(index, parentX, parentY)
		local node = tree:node(index)
		local x, y = parentX + node.x, parentY + node.y
		local element = elements.pointers[node.element]
		if element ~= nil then each(element, x, y, node.width, node.height) end
		for child = 0, node.childCount - 1 do
			local at = tree.childIndices[node.firstChild + child - 1]
			if at ~= nil then walk(at, x, y) end
		end
	end
	walk(root, 0, 0)
end

---@param screen wonderland.Headless
---@param value string
---@return { x: number, y: number }?
local function textAt(screen, value)
	local found
	boxes(screen, function(element, x, y, width, height)
		if elements.textOf(element) == value then found = { x = x + math.min(width / 2, 20), y = y + height / 2 } end
	end)
	return found
end

---@param x number
---@param y number
local function openMenu(library, x, y)
	App:act({ type = "open", overlay = "menu", menu = "album", id = assert(library.albums[1]).id, x = x, y = y })
end

test.skipIf(not canRender)("a menu that is closed is drawn while it folds away, and does nothing", function()
	local screen, library = open(1200, 720)
	openMenu(library, 300, 200)
	pass(screen, 0.3)
	local entry = assert(textAt(screen, "Add to playlist") or textAt(screen, "Add album to playlist") or textAt(screen, "Play"), "the menu has its entries")
	local queued = #App.services.toasts.list

	App:act({ type = "dismiss" })
	test.falsy(App:overlay("menu"), "it is closed at once")
	pass(screen, 0.03)
	test.equal(#App.leaving, 1, "and still drawn")
	screen:event({ name = "mousePress", window = screen.window, x = entry.x, y = entry.y, button = 1 })
	screen:event({ name = "mouseRelease", window = screen.window, x = entry.x, y = entry.y, button = 1 })
	test.equal(#App.overlays, 0, "a press where an entry was is not that entry")
	test.equal(#App.services.toasts.list, queued)
	pass(screen, 0.2)
	test.equal(#App.leaving, 0, "then it is gone")
	test.falsy(textAt(screen, "Go to artist"))
	screen:close()
end)

test.skipIf(not canRender)("the page answers beside a dialog that is leaving", function()
	local screen, library = open(1200, 720)
	App:act({ type = "open", overlay = "tag_picker", id = assert(library.tracks[1]).id })
	pass(screen, 0.3)
	App:act({ type = "dismiss" })
	pass(screen, 0.03)
	test.equal(#App.leaving, 1)
	local home = assert(textAt(screen, "Home"))
	screen:event({ name = "mousePress", window = screen.window, x = home.x, y = home.y, button = 1 })
	test.equal(App.navigator.page.kind, "home", "its dim does not swallow the press")
	screen:close()
end)

test.skipIf(not canRender)("an overlay opened again on its way out comes back from where it was", function()
	local screen, library = open(1200, 720)
	openMenu(library, 300, 200)
	pass(screen, 0.3)
	App:act({ type = "dismiss" })
	pass(screen, 0.05)
	local clock = App.services.motion.clock
	local before = clock:get("overlay.menu")
	test.truthy(before > 0 and before < 1)
	openMenu(library, 300, 200)
	test.equal(clock:get("overlay.menu"), before, "neither from the start nor all at once")
	test.equal(#App.leaving, 0, "and there is one of it")
	pass(screen, 0.3)
	test.equal(clock:get("overlay.menu"), 1)
	screen:close()
end)

test.skipIf(not canRender)("reduced motion closes everything at once", function()
	local screen, library = open(1200, 720)
	App.services.motion.clock.reduce = true
	for _, name in ipairs({ "now_playing", "tag_picker" }) do
		App:act({ type = "open", overlay = name, id = assert(library.tracks[1]).id })
		screen:draw()
		test.equal(App.services.motion.clock:get("overlay." .. name), 1)
		App:act({ type = "dismiss" })
		test.equal(#App.leaving, 0)
	end
	screen:close()
end)

test.skipIf(not canRender)("every overlay that folds away can be drawn after it was closed", function()
	local screen, library = open(1200, 720)
	local taxonomy = App.services.collections.taxonomy
	local playlist = assert(taxonomy:addPlaylist("Mix", false))
	local track, album = assert(library.tracks[1]), assert(library.albums[1])
	fs.mkdirAll(paths.directory() .. "/themes")
	fs.write(paths.directory() .. "/themes/reef.json", '{ "name": "Reef" }')
	App.services.appearance:readFiles()
	local tag = taxonomy:addTag("Quiet")
	---@type { [1]: string, [2]: table }[]
	local cases = {
		{ "accent_picker", {} }, { "confirm_leave", {} }, { "equalizer", {} }, { "playlist_dialog", {} },
		{ "tag_dialog", { kind = "track", id = track.id } }, { "tag_picker", { id = track.id } },
		{ "tag_delete", { id = tag?.id } }, { "sort_menu", {} }, { "tasks", {} },
		{ "playlist_picker", { kind = "album", id = album.id } }, { "playlist_delete", { id = playlist.id } },
		{ "theme_delete", { theme = "file:reef" } }, { "theme_rename", { theme = "file:reef" } },
		{ "track_delete", { kind = "track", id = track.id } }, { "cover_picker", { id = album.id } },
		{ "metadata_editor", { kind = "track", id = track.id } }, { "update", {} }, { "now_playing", {} },
		{ "mobile_menu", {} }
	}
	local left = 0
	for _, case in ipairs(cases) do
		if App:open(case[1], case[2]) ~= nil then
			pass(screen, 0.05)
			App:close(case[1])
			-- What it was about may be gone by the frame after, which is what going ahead with it does.
			if case[1] == "playlist_delete" then taxonomy:removePlaylist(playlist.id) end
			if #App.leaving > 0 then left = left + 1 end
			pass(screen, 0.3)
			test.equal(#App.leaving, 0, case[1] .. " leaves")
		end
	end
	test.truthy(left >= 15, "only " .. left .. " of them were drawn on their way out")
	screen:close()
end)

--- The largest square drawn with the cover's own place on the full player, at the end of its way.
---@param width number
---@param height number
---@param density number?
local function coverLands(width, height, density)
	local screen, library = open(width, height, density)
	pass(screen, 0.1)
	local mobile = require("beat.app.components.helpers.metrics").mobile(App, width)
	local theme = App.services.appearance.theme
	local x0, y0, size0 = require("beat.app.components.chrome.player_bar").artPlace(theme, width, mobile)
	local bar = height - require("beat.app.components.helpers.metrics").bottomHeight(App, width)
	-- The bar's own cover is where the way starts.
	local started = false
	boxes(screen, function(_, x, y, boxWidth, boxHeight)
		if boxWidth == size0 and boxHeight == size0 and math.abs(x - x0) <= 1 and math.abs(y - bar - y0) <= 1 then started = true end
	end)
	test.truthy(started, width .. " wide: the way starts at the bar's cover")

	App:act({ type = "open", overlay = "now_playing" })
	App.services.motion.clock:set("overlay.now_playing", 0.5)
	screen:draw()
	local half = false
	boxes(screen, function(_, _, y, boxWidth, boxHeight)
		if boxWidth == width and boxHeight == height and math.abs(y - bar / 2) <= 1 then half = true end
	end)
	test.truthy(half, width .. " wide: half way, the screen is half way up")
	App.services.motion.clock:set("overlay.now_playing", 0.999)
	screen:draw()
	---@type { x: number, y: number, size: number }[]
	local first = {}
	boxes(screen, function(_, x, y, boxWidth, boxHeight)
		if boxWidth == boxHeight and boxWidth > size0 * 2 then first[#first + 1] = { x = x, y = y, size = boxWidth } end
	end)
	App.services.motion.clock:set("overlay.now_playing", 1)
	screen:draw()
	local album = assert(library.albums[1])
	---@type { x: number, y: number, size: number }?
	local place
	boxes(screen, function(element, x, y, boxWidth, boxHeight)
		local message = elements.messages[element.onclick] --[[@as { type: string, page: { id: number? }? }?]]
		if message ~= nil and message.type == "navigate" and message.page?.id == album.id and boxWidth == boxHeight and boxWidth > size0 then
			place = { x = x, y = y, size = boxWidth }
		end
	end)
	local there = assert(place, "the cover is on the full player")
	local landed = false
	for _, box in ipairs(first) do
		if math.abs(box.x - there.x) <= 3 and math.abs(box.y - there.y) <= 6 and box.size == there.size then landed = true end
	end
	test.truthy(landed, width .. " wide: and ends at the full player's")
	screen:close()
end

test.skipIf(not canRender)("the cover travels from the bar's place to the full player's", function()
	coverLands(1200, 720)
	App.services.playback.player:close()
	coverLands(1920, 1080)
	App.services.playback.player:close()
	coverLands(1080, 2400, 2.625)
end)

test.skipIf(not canRender)("the page is uncovered as the full player goes, and its styles are bounded", function()
	local screen = open(1200, 720)
	App:act({ type = "open", overlay = "now_playing" })
	pass(screen, 0.1)
	test.truthy(textAt(screen, "Library"), "the page is under it on the way up")
	pass(screen, 0.4)
	test.falsy(textAt(screen, "Library"), "and is not drawn once it is covered")
	App:act({ type = "expandNowPlaying", open = false })
	test.falsy(App:overlay("now_playing"))
	pass(screen, 0.05)
	test.truthy(textAt(screen, "Library"))
	pass(screen, 0.4)
	test.equal(#App.leaving, 0)

	local function round()
		App:act({ type = "open", overlay = "now_playing" })
		pass(screen, 0.5)
		App:act({ type = "dismiss" })
		pass(screen, 0.4)
	end
	for _ = 1, 3 do round() end
	local kept = style.count()
	for _ = 1, 10 do round() end
	test.truthy(style.count() - kept < 40, "opening it again makes few styles, not " .. style.count() - kept)
	screen:close()
end)

---@param screen wonderland.Headless
---@param name "mousePress"|"mouseMove"|"mouseRelease"
---@param y number
local function finger(screen, name, y)
	screen:event({ name = name, window = screen.window, x = 540, y = y, button = 1 })
end

test.skipIf(not canRender)("a phone drags the full player down, and lets it go or not", function()
	local screen, library = open(1080, 2400, 2.625)
	local clock = App.services.motion.clock
	App:act({ type = "open", overlay = "now_playing" })
	pass(screen, 0.5)
	local place = assert(assert(App:overlay("now_playing")).state.coverPlace)
	local from = place.y + place.size / 2

	finger(screen, "mousePress", from)
	pass(screen, 0.02)
	finger(screen, "mouseMove", from + 60)
	pass(screen, 0.02)
	finger(screen, "mouseMove", from + 300)
	pass(screen, 0.02)
	local t = clock:get("overlay.now_playing")
	test.truthy(t > 0.8 and t < 0.9, "it is as far down as the finger went, not " .. t)
	-- Held still and let go of where it was, which no move says.
	pass(screen, 0.3)
	finger(screen, "mouseRelease", from + 300)
	pass(screen, 0.4)
	test.truthy(App:overlay("now_playing"), "not far enough: it goes back up")
	test.equal(clock:get("overlay.now_playing"), 1)

	finger(screen, "mousePress", from)
	for at = 1, 10 do
		finger(screen, "mouseMove", from + at * 90)
		pass(screen, 0.02)
	end
	pass(screen, 0.3)
	finger(screen, "mouseRelease", from + 900)
	pass(screen, 0.02)
	test.falsy(App:overlay("now_playing"), "far enough: it closes")
	pass(screen, 0.4)
	test.equal(App.held, nil)

	App:act({ type = "open", overlay = "now_playing" })
	pass(screen, 0.5)
	finger(screen, "mousePress", from)
	for at = 1, 4 do
		finger(screen, "mouseMove", from + at * 60)
		pass(screen, 0.017)
	end
	finger(screen, "mouseRelease", from + 240)
	pass(screen, 0.02)
	test.falsy(App:overlay("now_playing"), "a flick closes it from near the top")
	pass(screen, 0.4)

	App:act({ type = "open", overlay = "now_playing" })
	pass(screen, 0.5)
	finger(screen, "mousePress", from)
	finger(screen, "mouseRelease", from)
	pass(screen, 0.02)
	test.equal(App.navigator.page.kind, "album", "a tap on the cover is still its album")
	test.equal(App.navigator.page.id, assert(library.albums[1]).id)
	screen:close()
end)

test.it("the playhead catches up with a seek, and stays under a hand that drags it", function()
	App:init({ scan = false })
	local playback = App.services.playback
	local at = 30
	local player = playback.player
	player.queue = Queue.new(fixture().tracks, 1)
	player.loaded, player.startAt = true, nil
	local function nothing() end
	---@type beat.AudioBackend
	player.player = {
		position = function() return at end, duration = function() return 180 end, isPlaying = function() return false end,
		update = nothing, close = nothing, enqueue = nothing, play = nothing, pause = nothing, stop = nothing,
		seek = function(_, seconds) at = seconds end, playedFrames = function() return 0 end,
		setVolume = nothing, setEqualizer = nothing
	}
	local message = { type = "seek", seconds = 100 }
	App:act(message)
	test.equal(player:position(), 100, "what is heard is there at once")
	test.equal(playback:shownPosition(), 30)
	now = now + 0.05
	local shown = playback:shownPosition()
	test.truthy(shown > 60 and shown < 100, "and what is seen is on its way, at " .. shown)
	local _, busy, repaint = playback:step(now)
	test.truthy(busy == true and repaint, "a paused track is drawn while it is")
	App:act({ type = "seek", seconds = 110 })
	local near = playback:shownPosition()
	now = now + 0.15
	test.truthy(near > shown, "the next of a run moves with it")
	test.equal(playback:shownPosition(), 110)
	App:act({ type = "seek", seconds = 50 })
	test.equal(playback:shownPosition(), 50, "and does not start over")
	playback:step(now)
	now = now + 0.2
	playback:step(now)
	_, busy = playback:step(now)
	test.falsy(busy, "nothing is asked for once it is there")

	now = now + 1
	App.services.settings.values.reduceMotion = true
	App:act({ type = "seek", seconds = 90 })
	test.equal(playback:shownPosition(), 90, "reduced motion is there at once")
end)
