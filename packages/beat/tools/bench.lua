-- A repeatable run of the app's hot paths, headless, against a copy of the real config directory:
-- startup, the first frame of every page, steady redraws, a library scroll, search typing, a page
-- slide and the now-playing overlay. Each scenario prints milliseconds per frame (split into the
-- app's own view and wonderland's layout and draw) and the Lua heap it leaves behind.
--
--   lde run tools/bench.lua                 # timings
--   lde run --memprof tools/bench.lua       # with allocation sites and labelled heap snapshots
--   lde run --profile tools/bench.lua       # with the hottest functions
--
-- BEAT_BENCH_CONFIG names the config directory to copy (default: the real one).
--
-- BEAT_BENCH_MODE runs one scenario only, at a phone's geometry unless told otherwise, and prints
-- the bytes each frame allocates (`collectgarbage("count")` with the collector stopped), the frame
-- time's mean, p95, p99 and worst, and how many of the frames built the view and how many drew:
--
--   BEAT_BENCH_MODE=scroll BEAT_BENCH_PAGE=home lde run tools/bench.lua
--   BEAT_BENCH_MODE=idle|redraw|scroll|playing|now-playing
--                                         what the frames do: a page standing still, the same one
--                                         drawn again every frame, the page scrolled by 40 px a
--                                         frame, a track playing, or one playing under the
--                                         now-playing screen
--   BEAT_BENCH_PAGE=home|library|library-list|album|artist|playlists|search|settings
--   BEAT_BENCH_WIDTH / HEIGHT / DENSITY   window geometry (default a Pixel 7: 1080×2400 at 2.625)
--   BEAT_BENCH_FRAMES=240                 how many measured frames
--   BEAT_BENCH_STEP=40                    pixels the `scroll` mode moves per frame
--   BEAT_BENCH_COVERS=1                   also step the cover service every eighth frame, as the
--                                         ticker does; off by default so the numbers are the
--                                         frame's own allocations rather than image decoding
--   BEAT_BENCH_SLOW=<ms>                  lists each frame slower than this, with its trace events,
--                                         styles interned, heap growth and time in text, glyphs,
--                                         uploads and the cover sweep
--   BEAT_BENCH_GC=1                       leaves the collector running, as the app does
--   BEAT_BENCH_WL=<dir>                    run against a wonderland tree at <dir>/wonderland
--                                         instead of the published copy under target, for
--                                         measuring a fix before it is synced
local wonderlandRoot = os.getenv("BEAT_BENCH_WL")
if wonderlandRoot ~= nil then
	package.path = wonderlandRoot .. "/?.lua;" .. wonderlandRoot .. "/?/init.lua;" .. package.path
end
local fs = require("fs")
local path = require("path")
local wonderland = require("wonderland")
local paths = require("beat.paths")

local memprof = package.loaded["lde.memprof"] --[[@as { snapshot: fun(label: string) }?]]
local wonderlandElement = require("wonderland.element")
local wonderlandStyle = require("wonderland.style")
local now = wonderland.time.now

local source = os.getenv("BEAT_BENCH_CONFIG") or paths.directory()
-- The name asked for is a file by the time it is answered, and the directory is beside it.
local reserved = os.tmpname()
local config = reserved .. "-beat-bench"
os.remove(reserved)
fs.mkdirAll(config)
for _, name in ipairs({ "library.json", "settings.json", "tags.json", "session.json", "plugin_files.json" }) do
	local bytes = fs.read(path.join(source, name))
	if bytes ~= nil then fs.write(path.join(config, name), bytes) end
end
paths.directory = function() return config end

-- The bench draws the cached library and never walks the music folder: a cache an older scan wrote
-- is taken as current, and a scan that would start anyway is refused.
--
-- The version is the one field that changes, so the copy is bumped as text rather than read into
-- Lua tables and written back: the document is two megabytes, and decoding it compiled several
-- megabytes of traces and left tables the benchmark then measured as the app's own heap. The
-- function keeps the strings out of this chunk's locals so the read copy can be collected.
---@param file string
local function bumpCacheVersion(file)
	local bytes = assert(fs.read(file), "the bench needs a library cache in " .. source)
	assert(bytes:find('"version":%s*%d+') ~= nil, "the benchmark cache has no version")
	local bumped = bytes:gsub('"version":%s*%d+', '"version":7', 1)
	fs.write(file, bumped)
end
bumpCacheVersion(path.join(config, "library.json"))
require("beat.app.services.scan.job").start = function() error("the bench does not scan") end

local mode = os.getenv("BEAT_BENCH_MODE")
local phone = mode ~= nil
local benchWidth = tonumber(os.getenv("BEAT_BENCH_WIDTH") or "") or (phone and 1080 or 1440)
local benchHeight = tonumber(os.getenv("BEAT_BENCH_HEIGHT") or "") or (phone and 2400 or 900)

-- The phone's geometry: its display density makes a length in the theme's units 2.625 physical
-- pixels, and the system bars cover a strip of the window top and bottom. A desktop run keeps the
-- neutral screen `beat.platform` reports.
if phone then
	local density = tonumber(os.getenv("BEAT_BENCH_DENSITY") or "") or 2.625
	local inset = math.floor(24 * density + 0.5)
	local display = { density = density, top = inset, bottom = inset }
	require("beat.platform").screen = function() return display end
end

local results = {}

---@return number
local function heapKiB()
	collectgarbage()
	collectgarbage()
	return collectgarbage("count")
end

local function snapshot(label)
	if memprof then memprof.snapshot(label) end
end

local viewTime = 0
-- How many times the view was built and a frame was drawn: a page that is standing still should do
-- neither, and one that only repaints should not do the first.
local views, draws = 0, 0
-- What the view function alone allocated, when `BEAT_BENCH_SPLIT=1`: the frame's tables and
-- styles, without the layout solve and the draw a window also does.
local viewKiB = 0
local splitView = os.getenv("BEAT_BENCH_SPLIT") == "1"

---@param label string
---@param frames number
---@param before fun(frame: number)?
---@param draw fun()
local function scenario(label, frames, before, draw)
	viewTime = 0
	local started = now()
	for frame = 1, frames do
		if before then before(frame) end
		draw()
	end
	local total = (now() - started) * 1000
	results[#results + 1] = {
		label = label,
		frames = frames,
		perFrame = total / frames,
		viewPerFrame = viewTime * 1000 / frames,
		heap = heapKiB()
	}
	snapshot(label)
end

local baseline = heapKiB()
snapshot("start")

local startedAt = now()
local App = require("beat.app")
local requiredAt = now()
App:init({})
local initAt = now()
local heapAfterInit = heapKiB()
snapshot("init")

local screenAt = now()
---@type wonderland.Headless
local screen
screen = wonderland.headless.new(function(window, assets)
	local at = now()
	App.window = window
	App.assets = assets
	App.services.covers:use(assets)
	local before = splitView and collectgarbage("count") or 0
	local element = require("beat.app.shell").view(App, window)
	if splitView then viewKiB = viewKiB + (collectgarbage("count") - before) end
	viewTime = viewTime + (now() - at)
	views = views + 1
	return element
end, { width = benchWidth, height = benchHeight })
local screenMs = (now() - screenAt) * 1000
App.layoutPlugin = screen.plugins.layout
App.uiPlugin = screen.plugins.ui
App.window = screen.window

local ui = screen.plugins.ui
local render = screen.plugins.render
local drawFrame = render.draw

---@param self wonderland.plugin.Render<unknown>
---@param ctx wonderland.plugin.Render.Context
---@return boolean
function render.draw(self, ctx)
	draws = draws + 1
	return drawFrame(self, ctx)
end

-- A frame as the window loop makes one after an event: the screen is owed a frame, and the frame
-- is built, solved, walked and drawn.
local function draw()
	ui:requestRedraw(screen.window, true)
	screen.window.shouldRedraw = false
	ui:frame(screen.window)
end

local firstAt = now()
draw()
local firstFrame = (now() - firstAt) * 1000

-- The launch's cache is read after this frame, as it is in a window that draws before its first
-- tick; a page shows its empty-scanning state until it is in. The ticker is driven here the way
-- the window loop drives it -- a tick, then the frame it asks for -- so the load is measured per
-- tick rather than as one synchronous call: what the launcher reports as jank is the tick plus
-- its frame, and the split below says how much of a tick was the library getting through its
-- share (the records it was reading, then the sort that closes them) and how much was the frame
-- it asked for. The library the scenarios read is the one that load made.
local libraryService = App.services.library
local libraryLoad, loadTicks = 0, 0
local loadTickMean, loadTickMax = 0, 0
local loadIngestMean, loadIngestMax = 0, 0
local loadFrameMean, loadFrameMax = 0, 0
if libraryService:isLoading() then
	local loadAt = now()
	local sleep = require("threading").sleep
	---@type fun(self: beat.LibraryService, now: number): boolean?, boolean?
	local step = assert(libraryService.step, "the library service being loaded has no step")
	local ingest = 0
	---@param service beat.LibraryService
	---@param at number
	libraryService.step = function(service, at)
		local began = now()
		local changed, busy = step(service, at)
		ingest = ingest + (now() - began) * 1000
		return changed, busy
	end
	-- The load is not over when the last record is in: the sort that closes it runs a share of a
	-- tick at a time afterwards, so the loop follows that too rather than reporting the ingest
	-- alone. Those ticks draw nothing until the last slice, which is the one rebuild a page sees
	-- the final order in.
	local window = assert(App.window)
	while libraryService:isLoading() or libraryService.finishing do
		ingest = 0
		local tickBegan = now()
		App:tick(now(), window)
		local tickMs = (now() - tickBegan) * 1000
		local frameBegan = now()
		if window.shouldRedraw then
			window.shouldRedraw = false
			ui:frame(window)
		end
		local frameMs = (now() - frameBegan) * 1000
		-- The ticker sleeps until the next frame, and the load's cost per tick depends on that:
		-- a loop that ticks as fast as it can would take a batch every tick and measure a load a
		-- quarter longer than the one a launch runs. Sleeping keeps the measurement the launcher's.
		local spare = tickBegan + 1 / 60 - now()
		if spare > 0 then sleep(spare * 1000) end
		loadTicks = loadTicks + 1
		loadTickMean = loadTickMean + (tickMs - loadTickMean) / loadTicks
		loadTickMax = math.max(loadTickMax, tickMs)
		loadIngestMean = loadIngestMean + (ingest - loadIngestMean) / loadTicks
		loadIngestMax = math.max(loadIngestMax, ingest)
		loadFrameMean = loadFrameMean + (frameMs - loadFrameMean) / loadTicks
		loadFrameMax = math.max(loadFrameMax, frameMs)
	end
	libraryService.step = step
	libraryLoad = (now() - loadAt) * 1000
	App:refresh()
end
local heapAfterLoad = heapKiB()
snapshot("library")

print(string.format("require beat.app  %8.1f ms", (requiredAt - startedAt) * 1000))
print(string.format("App:init          %8.1f ms", (initAt - requiredAt) * 1000))
print(string.format("screen (gpu+font)%8.1f ms", screenMs))
print(string.format("first frame       %8.1f ms", firstFrame))
print(string.format(
	"library load      %8.1f ms  %d ticks  mean %5.2f ms  worst %5.2f ms",
	libraryLoad,
	loadTicks,
	loadTickMean,
	loadTickMax
))
print(string.format(
	"  of a tick       ingest mean %5.2f ms  worst %5.2f ms   frame mean %5.2f ms  worst %5.2f ms",
	loadIngestMean,
	loadIngestMax,
	loadFrameMean,
	loadFrameMax
))

-- Lets the cover service decode what the page asked for, as the ticker would between frames.
local function settleCovers()
	for _ = 1, 200 do
		local _, busy = App.services.covers:step(now())
		if not busy then break end
	end
	draw()
end

local library = assert(libraryService.current, "the bench needs a library cache in " .. source)

-- A stand-in for the audio player: a playhead that moves with the frame, and whatever the scenario
-- writes into the spectrum's levels. Both the full suite and a focused `playing` run drive one.
--- The method the stand-in does not name: one shared no-op, so a call it was not given does not make
--- a function per call (a fresh closure there is an FNEW abort, and an allocation on every frame
--- that asks for a method the stand-in skipped).
local function noop() end

---@param album beat.Album
---@return { at: number }
local function installPlayer(album)
	local Queue = require("beat.app.services.playback.queue")
	local state = { at = 30 }
	local player = App.services.playback.player
	player.queue = Queue.new(album.tracks, 1, {})
	player.loaded = true
	player.startAt = nil
	---@type beat.AudioBackend
	player.player = {
		position = function() return state.at end,
		duration = function() return 240 end,
		isPlaying = function() return true end,
		update = noop,
		close = noop,
		enqueue = noop,
		play = noop,
		pause = noop,
		stop = noop,
		seek = noop,
		playedFrames = function() return 0 end,
		setVolume = noop,
		setEqualizer = noop
	}
	local current = assert(player:current())
	App.services.playback.lastListenedTrackId = current.id
	return state
end

if mode then
	local pageName = os.getenv("BEAT_BENCH_PAGE") or "home"
	local routes = {
		home = { kind = "home" },
		library = { kind = "library" },
		["library-list"] = { kind = "library" },
		album = { kind = "album", id = assert(library.albums[1]).id },
		artist = { kind = "artist", id = assert(library.artists[1]).id },
		playlists = { kind = "playlists" },
		search = { kind = "search" },
		settings = { kind = "settings" }
	}
	local route = assert(routes[pageName], "unknown BEAT_BENCH_PAGE " .. pageName) --[[@as beat.Route]]
	local frames = tonumber(os.getenv("BEAT_BENCH_FRAMES") or "") or 240
	local stepCovers = os.getenv("BEAT_BENCH_COVERS") == "1"
	local scrollStep = tonumber(os.getenv("BEAT_BENCH_STEP") or "") or 40

	App.services.settings.values.view = pageName == "library-list" and "list" or "grid"
	App.navigator.page = App.navigator:pageFor(route)
	draw()
	if pageName == "search" then App:act({ type = "search", value = "the night" }) end
	settleCovers()
	App.services.scroll.offsets[App.navigator:key()] = 0
	draw()

	local function percentiles(times)
		local count = #times
		local total = 0
		for at = 1, count do total = total + times[at] end
		local ordered = {}
		for at = 1, count do ordered[at] = times[at] end
		table.sort(ordered)
		return total / count, ordered[math.max(1, math.ceil(count * 0.95))], ordered[count], ordered[math.max(1, math.ceil(count * 0.99))]
	end

	-- BEAT_BENCH_SLOW=<ms> lists every frame slower than that with what was going on in it: the
	-- JIT's trace events, the styles interned, the heap it grew or the collector shrank, and the
	-- time spent shaping text, rasterizing and packing glyphs and making and uploading pictures,
	-- which are the first-time costs of a row that comes into view. BEAT_BENCH_GC=1 leaves the
	-- collector running, as the app does, instead of stopping it to count bytes.
	local slowMs = tonumber(os.getenv("BEAT_BENCH_SLOW") or "")
	local gcRuns = os.getenv("BEAT_BENCH_GC") == "1"
	-- Counted rather than read with `#`: the JIT reports when it gets round to it, which can be in
	-- the middle of the list being cleared.
	local traceEvents, traceNoted = 0, 0
	local traceNotes = {}
	local spentMs = {} --[[@as table<string, number>]]
	local spentCalls = {} --[[@as table<string, number>]]
	if slowMs ~= nil then
		-- An abort names where it happened; `lde run --jit` says why.
		require("jit").attach(function(what, trace, func, pc)
			traceEvents = traceEvents + 1
			if what == "abort" then
				traceNoted = traceNoted + 1
				traceNotes[traceNoted] = "abort " .. tostring(require("jit.util").funcinfo(func, pc).loc)
			elseif what == "stop" then
				traceNoted = traceNoted + 1
				traceNotes[traceNoted] = "trace " .. tostring(trace)
			end
		end, "trace")

		--- Times every outermost call of `owner[name]` into `spentMs[label]`.
		---@param owner table
		---@param name string
		---@param label string
		local function timed(owner, name, label)
			local original = assert(owner[name]) --[[@as fun(a: unknown, b: unknown, c: unknown, d: unknown, e: unknown, f: unknown): unknown, unknown, unknown, unknown]]
			local depth = 0
			spentMs[label], spentCalls[label] = 0, 0
			owner[name] = function(a, b, c, d, e, f)
				depth = depth + 1
				local began = now()
				local r1, r2, r3, r4 = original(a, b, c, d, e, f)
				depth = depth - 1
				if depth == 0 then
					spentMs[label] = (spentMs[label] or 0) + (now() - began) * 1000
					spentCalls[label] = (spentCalls[label] or 0) + 1
				end
				return r1, r2, r3, r4
			end
		end
		local Font = require("wonderland.font.font")
		local Atlas = require("wonderland.font.atlas")
		local TextureManager = require("wonderland.util.texture_manager")
		timed(Font, "getRun", "text")
		timed(Atlas, "glyph", "raster")
		timed(Atlas, "byGlyph", "raster")
		timed(TextureManager, "upload", "upload")
		timed(TextureManager, "growSlots", "slots")
		timed(TextureManager, "flush", "flush")
		timed(wonderlandStyle, "intern", "intern")
		timed(App.services.covers, "sweep", "covers")
	end

	--- The allocations of `frame` over `count` frames, with the collector stopped so every byte
	--- stays counted: the difference in `collectgarbage("count")` is what the frames made.
	---@param label string
	---@param count number
	---@param label string
	---@param count number
	---@param before (fun(at: number))?
	---@param frame fun(at: number)
	local function run(label, count, before, frame)
		viewKiB = 0
		local times = {}
		for at = 1, count do times[at] = 0 end
		collectgarbage()
		if not gcRuns then collectgarbage("stop") end
		views, draws = 0, 0
		local startKiB = collectgarbage("count")
		for at = 1, count do
			if before ~= nil then before(at) end
			local styles, heap = wonderlandStyle.count(), collectgarbage("count")
			for label in pairs(spentMs) do spentMs[label], spentCalls[label] = 0, 0 end
			traceEvents, traceNoted = 0, 0
			local began = now()
			frame(at)
			times[at] = (now() - began) * 1000
			if slowMs ~= nil and times[at] > slowMs then
				local after = collectgarbage("count")
				print(string.format(
					"  slow frame %4d %6.2f ms  styles +%d  heap %+8.1f KiB%s  jit %d %s",
					at, times[at], wonderlandStyle.count() - styles, after - heap,
					after < heap and " (gc)" or "", traceEvents, table.concat(traceNotes, "; ", 1, traceNoted):sub(1, 120)
				))
				local parts = {}
				for label, ms in pairs(spentMs) do
					if ms > 0.05 then parts[#parts + 1] = string.format("%s %.2f ms/%d", label, ms, spentCalls[label]) end
				end
				if #parts > 0 then print("      " .. table.concat(parts, "  ")) end
			end
		end
		local allocated = collectgarbage("count") - startKiB
		local built, drawn = views, draws
		collectgarbage("restart")
		collectgarbage()
		local mean, p95, worst, p99 = percentiles(times)
		print(string.format(
			"%-28s %5d frames  %7.2f KiB/frame  mean %6.2f ms  p95 %6.2f ms  p99 %6.2f ms  worst %6.2f ms",
			label,
			count,
			allocated / count,
			mean,
			p95,
			p99,
			worst
		))
		if splitView then print(string.format("%-28s view only %7.2f KiB/frame", "", viewKiB / count)) end
		-- How big the tree a frame builds is, and how many distinct styles have been interned: a
		-- frame that interns a new style each time is a frame building a style from a value.
		print(string.format(
			"%-28s %d elements, %d styles interned, %d views built, %d frames drawn",
			"",
			wonderlandElement.count(),
			wonderlandStyle.count(),
			built,
			drawn
		))
	end

	---@type wonderland.RenderWindow
	local window = screen.window

	-- Warm the frame before measuring it: the first runs of a font, a style and a cover are made
	-- once and kept, and a steady-state measurement must not charge them to every frame. The cover
	-- decodes finish on their workers while these frames are drawn.
	--
	-- What the page came in with is waited for as well: a slide or a fade that is still going is a
	-- view built every frame, which is not what a page at rest costs.
	local motion = App.services.motion
	local function warm(count)
		for _ = 1, count do
			App:tick(now(), window)
			draw()
		end
		settleCovers()

		local deadline = now() + 5
		while (motion.pageSlide ~= nil or motion.clock:isActive()) and now() < deadline do
			App:tick(now(), window)
			draw()
		end
	end

	warm(120)

	if mode == "scroll" then
		local key = App.navigator:key()
		run("scroll " .. pageName, frames, function(at)
			App.services.scroll.offsets[key] = at * scrollStep
			if stepCovers and at % 8 == 0 then App.services.covers:step(now()) end
		end, draw)
	elseif mode == "redraw" then
		run("redraw " .. pageName, frames, nil, draw)
	elseif mode == "playing" or mode == "now-playing" then
		local state = installPlayer(assert(library.albums[1]))
		local spectrum = App.services.playback.spectrum
		App.navigator.page = App.navigator:pageFor(route)
		if mode == "now-playing" then
			App:open("now_playing")
			App.services.motion.clock:set("overlay.now_playing", 1)
		end
		warm(120)
		run(mode .. " " .. pageName, frames, function(at)
			state.at = 30 + at / 60
			for band = 1, #spectrum.levels do spectrum.levels[band] = 0.5 + 0.4 * math.sin(at / 7 + band) end
		end, function()
			App:tick(now(), window)
			if window.shouldRedraw then
				window.shouldRedraw = false
				ui:frame(window)
			end
		end)
	elseif mode == "idle" then
		run("idle " .. pageName, frames, nil, function()
			App:tick(now(), window)
			if window.shouldRedraw then
				window.shouldRedraw = false
				ui:frame(window)
			end
		end)
	else
		error("unknown BEAT_BENCH_MODE " .. mode)
	end

	local rest = heapKiB()
	print(string.format("heap at rest %8.0f KiB (%.1f MiB)", rest, rest / 1024))

	screen:close()
	App.services.playback.player:close()
	fs.rmdir(config)
	return
end

local pages = {
	{ kind = "home" },
	{ kind = "library" },
	{ kind = "album", id = assert(library.albums[1]).id },
	{ kind = "artist", id = assert(library.artists[1]).id },
	{ kind = "playlists" },
	{ kind = "settings" }
}

for _, route in ipairs(pages) do
	App.navigator.page = App.navigator:pageFor(route)
	viewTime = 0
	local cold = now()
	draw()
	results[#results + 1] = { label = "first frame " .. route.kind, frames = 1, perFrame = (now() - cold) * 1000, viewPerFrame = viewTime * 1000, heap = heapKiB() }
	settleCovers()
	scenario("redraw " .. route.kind, 60, nil, draw)
end

App.navigator.page = App.navigator:pageFor({ kind = "library" })
settleCovers()
local key = App.navigator:key()
scenario("scroll library grid", 240, function(frame)
	App.services.scroll.offsets[key] = frame * 40
	if frame % 8 == 0 then App.services.covers:step(now()) end
end, draw)

App.services.settings.values.view = "list"
App.services.scroll.offsets[key] = 0
scenario("scroll library list", 240, function(frame)
	App.services.scroll.offsets[key] = frame * 40
end, draw)
App.services.settings.values.view = "grid"
App.services.scroll.offsets[key] = 0

-- The pointer swept over the grid, a move per frame: every move is a view, a solve and a draw.
---@type wonderland.RenderWindow
local window = screen.window
scenario("hover library grid", 240, function(frame)
	screen:event({ name = "mouseMove", window = window, x = 300 + (frame * 37) % 1000, y = 200 + (frame * 13) % 600 })
end, draw)
screen:event({ name = "mouseLeave", window = window })

-- The pointer down the desktop rail: the sidebar's hover hit test runs on every move, and a
-- playlist row it lands on shows the name in a tooltip over the page.
scenario("hover sidebar", 240, function(frame)
	screen:event({ name = "mouseMove", window = window, x = 40 + (frame * 11) % 140, y = 120 + (frame * 17) % 640 })
end, draw)
screen:event({ name = "mouseLeave", window = window })

-- Opening one album after another, as clicks on the grid do: each is a page the app has not shown.
scenario("navigate albums", 60, function(frame)
	local album = library.albums[(frame * 7) % #library.albums + 1]
	App:act({ type = "navigate", page = { kind = "album", id = album.id } })
end, draw)
scenario("navigate artists", 60, function(frame)
	local artist = library.artists[(frame * 7) % #library.artists + 1]
	App:act({ type = "navigate", page = { kind = "artist", id = artist.id } })
end, draw)

App.navigator.page = App.navigator:pageFor({ kind = "search" })
local typed = "the night"
scenario("search typing", #typed, function(frame)
	App:act({ type = "search", value = typed:sub(1, frame) })
end, draw)
scenario("redraw search results", 60, nil, draw)
App:act({ type = "search", value = "" })

App.navigator.page = App.navigator:pageFor({ kind = "home" })
App.services.motion.clock.reduce = false
local slideStart = now()
scenario("page slide", 64, function(frame)
	App.services.motion:slide(1, slideStart - frame / 64 * 0.28)
end, draw)

-- A track playing on the home page, as the window loop runs it: the ticker steps the services, and
-- whatever they changed is drawn. The audio is a stand-in whose playhead moves a frame at a time,
-- and the spectrum is given new levels every frame as the decoder would.
do
	local state = installPlayer(assert(library.albums[1]))
	App.navigator.page = App.navigator:pageFor({ kind = "home" })
	settleCovers()
	local spectrum = App.services.playback.spectrum
	---@type wonderland.RenderWindow
	local window = screen.window
	local builds = 0
	scenario("playing, 240 ticks", 240, function(frame)
		state.at = 30 + frame / 60
		for band = 1, #spectrum.levels do spectrum.levels[band] = 0.5 + 0.4 * math.sin(frame / 7 + band) end
		local before = viewTime
		App:tick(now(), window)
		if window.shouldRedraw then
			window.shouldRedraw = false
			ui:frame(window)
		end
		if viewTime ~= before then builds = builds + 1 end
	end, function() end)
	assert(results[#results]).label = string.format("playing (%d builds)", builds)

	-- The pointer along the player bar: its controls, the seek slider and the volume a phone's bar
	-- does not have, all while a track plays.
	scenario("hover player bar", 240, function(frame)
		screen:event({ name = "mouseMove", window = window, x = 200 + (frame * 29) % 1000, y = window.height - 30 })
	end, draw)
	screen:event({ name = "mouseLeave", window = window })

	App:open("now_playing")
	App.services.motion.clock:set("overlay.now_playing", 1)
	settleCovers()
	scenario("now playing overlay", 60, nil, draw)
	App:close("now_playing")
end

local totalMs = (now() - startedAt) * 1000

print(string.format("heap at start     %8.0f KiB", baseline))
print(string.format("heap after init   %8.0f KiB", heapAfterInit))
print(string.format("heap after load   %8.0f KiB", heapAfterLoad))
print(string.format("library           %d tracks, %d albums", #library.tracks, #library.albums))
print()
print(string.format("%-28s %6s %10s %10s %10s", "scenario", "frames", "ms/frame", "view ms", "heap KiB"))
for _, r in ipairs(results) do
	print(string.format("%-28s %6d %10.2f %10.2f %10.0f", r.label, r.frames, r.perFrame, r.viewPerFrame, r.heap))
end
print(string.format("total %.0f ms", totalMs))

screen:close()
App.services.playback.player:close()
fs.rmdir(config)
