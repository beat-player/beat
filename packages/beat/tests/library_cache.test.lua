-- The cache is what the app draws from on a launch after a scan, so what it keeps has to come back
-- as the library the scan built: same albums, same artists. A file whose tags do not say which
-- album it belongs to -- a track credited "Kanye West, Jay-Z" in a folder of one album -- is the
-- case that only the scan's own answer can be right about.
require("tests.support.sandbox")
local test = require("lde-test")
local paths = require("beat.paths")
local Library = require("beat.music.library")
local LibraryCache = require("beat.app.services.library.cache")
local LibraryService = require("beat.app.services.library.init")
local rows = require("beat.app.services.library.rows")
local fs = require("fs")
local json = require("json")
local files = require("beat.files")

local configDirectory = os.tmpname() .. "-beat-cache-config"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local realDirectory = paths.directory
paths.directory = function() return configDirectory end

test.afterAll(function()
	paths.directory = realDirectory
	fs.rmdir(configDirectory)
end)

local ROOT = "/music"

---@class CacheTest.Info: treble.audio.Inspect
---@field format string
---@field duration number
---@field sampleRate number
---@field channels number
---@field hasPicture boolean
---@field tags treble.Tags

---@class CacheTest.Entry
---@field path string
---@field dir string
---@field name string
---@field ext string
---@field modifyTime number

---@param name string
---@param artist string
---@return CacheTest.Info info
---@return CacheTest.Entry entry
---@class CacheTestInspect: treble.audio.Inspect
---@field tags treble.Tags

---@return CacheTestInspect
---@return { path: string, dir: string, name: string, ext: string, modifyTime: number }
local function file(name, artist)
	return {
		format = "FLAC",
		duration = 200,
		sampleRate = 44100,
		channels = 2,
		hasPicture = false,
		tags = { title = name, artist = artist, album = "Late Registration" }
	}, {
		path = ROOT .. "/Late Registration/" .. name .. ".flac",
		dir = ROOT .. "/Late Registration",
		name = name .. ".flac",
		ext = "flac",
		modifyTime = 0
	}
end

--- Every track as the cache writes it, so what a save and a load kept can be compared field by field.
---@param library beat.Library
---@return table[]
local function packed(library)
	local records = {}
	for i, track in ipairs(library.tracks) do
		local album = library:album(track.albumId)
		records[i] = LibraryCache.pack(track, album?.key)
	end
	return records
end

test.it("loads a scan's albums back as the scan made them", function()
	local library = Library.new(ROOT)
	library:add(file("01 - Heard Em Say", "Kanye West, Adam Levine"))
	library:add(file("02 - Gold Digger", "Kanye West, Jamie Foxx"))
	library:add(file("03 - Touch The Sky", "Kanye West, Lupe Fiasco"))
	library:add(file("04 - Drive Slow", "Kanye West, Paul Wall, GLC"))
	library:finish()

	test.equal(#library.albums, 1, "one album, because the folder is one: no track names an album artist")
	local scanned = assert(library.albums[1])
	local scannedArtists = #library.artists

	test.equal(LibraryCache.save(library), true)

	local loaded = assert(LibraryCache.load(ROOT), "the cache it just wrote")

	test.equal(#loaded.albums, 1, "and one album again after a launch")
	test.equal(assert(loaded.albums[1]).title, scanned.title)
	test.equal(assert(loaded.albums[1]).artist, scanned.artist, "with the artist the scan gave it, not the featured one")
	test.equal(#assert(loaded.albums[1]).tracks, 4)
	test.equal(#loaded.tracks, 4)

	-- The artists a scan makes are what it is faithful to, whatever they are: a credit in the artist
	-- field is a profile of its own in the library, and the cache brings back the same ones.
	test.equal(#loaded.artists, scannedArtists, "as many artists as the scan made")
end)

test.it("keeps an album an album-artist tag names, across folders", function()
	local library = Library.new(ROOT)
	for _, disc in ipairs({ "CD1", "CD2" }) do
		local info = { format = "FLAC", duration = 100, sampleRate = 44100, channels = 2, hasPicture = false, tags = { title = disc .. " one", artist = "Kanye West", album = "Late Registration", albumArtist = "Kanye West" } }
		library:add(info, { path = ROOT .. "/" .. disc .. "/one.flac", dir = ROOT .. "/" .. disc, name = "one.flac", ext = "flac", modifyTime = 0 })
	end
	library:finish()

	test.equal(#library.albums, 1, "one album, named by its album artist and title")
	test.equal(LibraryCache.save(library), true)

	local loaded = assert(LibraryCache.load(ROOT))
	test.equal(#loaded.albums, 1, "and one album after a launch, though its files are in two folders")
	test.equal(#assert(loaded.albums[1]).tracks, 2)
end)

test.it("ignores a cache written for another version of the cache", function()
	local path = paths.file("library.json")
	assert(fs.write(path, '{"version":3,"root":"' .. ROOT .. '","tracks":[]}'))
	test.equal(LibraryCache.load(ROOT), nil, "an older cache is dropped rather than guessed at")
	fs.delete(path)
end)

--- Rewrites a saved cache's header to an earlier layout, keeping its records as they were.
---@param version number
local function rewriteVersion(version)
	local file = paths.file("library.json")
	local rawDocument = json.decode(assert(fs.read(file))):unpack()
	local document = (rawDocument --[[@as { version: number }]])
	document.version = version
	assert(fs.write(file, json.encode(document)))
end

test.it("reads a version 6 cache that grouped every track the way 7 does", function()
	local library = Library.new(ROOT)
	local info, entry = file("01 - Heard Em Say", "Kanye West")
	-- 6 named a file with no album tag after its folder. This file's folder is not its album, so
	-- both versions group it the same, and reading its file again would only cost a round trip.
	entry.path = ROOT .. "/Kanye/01 - Heard Em Say.flac"
	entry.dir = ROOT .. "/Kanye"
	library:add(info, entry)
	library:finish()
	test.equal(LibraryCache.save(library), true)
	rewriteVersion(6)

	local loaded, outdated = LibraryCache.load(ROOT)
	assert(loaded, "a 6 cache that says what 7 would is still usable")
	test.equal(#loaded.tracks, 1)
	test.equal(#loaded.albums, 1)
	test.equal(assert(loaded.albums[1]).title, "Late Registration")
	test.equal(outdated, nil, "and it has nothing left to read")
	fs.delete(paths.file("library.json"))
end)

test.it("leaves a version 6 track that may have been named after its folder", function()
	local library = Library.new(ROOT)
	-- The helper files tracks beside their album's name, which is the case 6 may have made up for a
	-- file with no album tag; nothing in the record says whether the tag was there.
	library:add(file("01 - Heard Em Say", "Kanye West"))
	library:finish()
	test.equal(LibraryCache.save(library), true)
	rewriteVersion(6)

	local loaded, outdated = LibraryCache.load(ROOT)
	assert(loaded, "the records it can vouch for are still usable")
	test.equal(#loaded.tracks, 0, "the track it cannot vouch for is not in the library")
	assert(outdated, "and its file is handed back to be read")
	test.equal(outdated[1], ROOT .. "/Late Registration/01 - Heard Em Say.flac")
	fs.delete(paths.file("library.json"))
end)

test.it("leaves a version 6 track whose artist may have been named after its folder", function()
	local library = Library.new(ROOT)
	-- 6 named a file with no artist tag after the folder above its album's, which is what this
	-- record's artist says; 7 calls that an unknown artist, so the record cannot be trusted.
	library:add(file("01 - Heard Em Say", "music"))
	library:finish()
	test.equal(LibraryCache.save(library), true)
	rewriteVersion(6)

	local loaded, outdated = LibraryCache.load(ROOT)
	assert(loaded, "the records it can vouch for are still usable")
	test.equal(#loaded.tracks, 0, "the track it cannot vouch for is not in the library")
	assert(outdated, "and its file is handed back to be read")
	test.equal(outdated[1], ROOT .. "/Late Registration/01 - Heard Em Say.flac")
	fs.delete(paths.file("library.json"))
end)

test.it("keeps each track's fingerprint, so tags stay attached across a launch", function()
	local library = Library.new(ROOT)
	local info, entry = file("01 - Heard Em Say", "Kanye West")
	info.fingerprint = "0123456789abcdef"
	library:add(info, entry)
	library:finish()
	test.equal(LibraryCache.save(library), true)

	local loaded = assert(LibraryCache.load(ROOT))
	test.equal(assert(loaded.tracks[1]).fingerprint, "0123456789abcdef")
end)

test.it("writes every field of a track and reads it back", function()
	local library = Library.new(ROOT)
	for i, name in ipairs({ "01 - Heard Em Say", "02 - Gold Digger", "03 - Touch The Sky" }) do
		local info, entry = file(name, "Kanye West")
		info.tags.track = i
		info.tags.disc = 1
		info.tags.date = "2005-08-30"
		info.tags.genre = "Hip-Hop"
		info.tags.albumArtist = "Kanye West"
		info.fingerprint = string.rep(tostring(i), 16)
		library:add(info, entry, ROOT .. "/Late Registration/cover.jpg", "/cache/cover-" .. i .. ".jpg")
	end
	library:finish()

	test.equal(LibraryCache.save(library), true)
	local loaded = assert(LibraryCache.load(ROOT))
	test.equal(#loaded.tracks, 3, "every track is read back")
	test.deepEqual(packed(loaded), packed(library), "with every field the cache writes")
	test.falsy(fs.isfile(paths.file("library.json") .. ".tmp"), "and no temp file is left behind")
	fs.delete(paths.file("library.json"))
end)

test.it("writes a library larger than one batch and reads every track back", function()
	local library = Library.new(ROOT)
	-- Small records, but enough of them to cross many 64 KiB batches, including a track split across
	-- two writes and the last one landing exactly at a flush.
	for i = 1, 2000 do
		local title = "Track " .. i
		local info = {
			format = "FLAC",
			duration = 200,
			sampleRate = 44100,
			channels = 2,
			hasPicture = false,
			tags = { title = title, artist = "Kanye West", album = "Late Registration", track = i }
		}
		library:add(info, {
			path = ROOT .. "/Late Registration/" .. title .. ".flac",
			dir = ROOT .. "/Late Registration",
			name = title .. ".flac",
			ext = "flac",
			modifyTime = i
		})
	end
	library:finish()

	test.equal(LibraryCache.save(library), true)
	local loaded = assert(LibraryCache.load(ROOT))
	test.equal(#loaded.tracks, 2000, "every track is read back")
	test.deepEqual(packed(loaded), packed(library), "across every batch boundary")
	fs.delete(paths.file("library.json"))
end)

test.it("writes a library a slice at a time and an aborted save leaves the old cache", function()
	local library = Library.new(ROOT)
	for i = 1, 3 do
		local info, entry = file("0" .. i .. " - Slice", "Kanye West")
		library:add(info, entry)
	end
	library:finish()

	test.equal(LibraryCache.save(library), true)
	local cache = paths.file("library.json")
	local before = assert(fs.read(cache))

	local writer = assert(LibraryCache.openSave(library))
	-- A zero budget still packs and writes one record before it asks the clock: a save spread over
	-- frames moves forward even when the frame has nothing left to give.
	test.equal(writer:step(0), "more")
	files.drain()
	test.truthy(fs.isfile(cache .. ".tmp"), "the partial cache is a temp file, not the cache")

	writer:abort()
	files.drain()
	test.falsy(fs.isfile(cache .. ".tmp"), "an aborted save takes its temp file with it")
	test.equal(fs.read(cache), before, "and leaves the previous cache exactly as it was")

	local whole = assert(LibraryCache.openSave(library))
	local status
	repeat
		status = whole:step(0)
	until status ~= "more"
	test.equal(status, "done")

	local loaded = assert(LibraryCache.load(ROOT))
	test.equal(#loaded.tracks, 3)
	test.deepEqual(packed(loaded), packed(library), "a sliced save writes what the blocking one did")
	fs.delete(cache)
end)

test.it("hands a scan records for the tracks a cache could vouch for", function()
	---@type table
	local deps = {
		settings = { values = { root = ROOT } },
		options = { scan = false },
		emit = function() end
	}
	---@cast deps { settings: beat.SettingsService, options: { scan: boolean? }, emit: fun(message: table) }
	local service = LibraryService.new(deps)
	local library = Library.new(ROOT)
	local info, entry = file("01 - Heard Em Say", "Kanye West")
	library:add(info, entry)
	library:finish()
	service.current = library

	service.outdated = nil
	local records = assert(service:records())
	test.equal(#records, 1, "a current library hands every track to the scan")
	local record = rows.unpack(assert(records[1]), {})
	test.equal(record.path, entry.path)
	test.equal(record.title, "01 - Heard Em Say")

	service.outdated = { entry.path }
	test.equal(#assert(service:records()), 0, "a track an older cache could not vouch for is read again")
end)

test.it("hands a rescan its records in a few hundred bytes a track", function()
	---@type table
	local deps = {
		settings = { values = { root = ROOT } },
		options = { scan = false },
		emit = function() end
	}
	---@cast deps { settings: beat.SettingsService, options: { scan: boolean? }, emit: fun(message: table) }
	local service = LibraryService.new(deps)
	local library = Library.new(ROOT)
	local count = 500
	for i = 1, count do
		local info, entry = file(string.format("%03d - Song", i), "Kanye West")
		info.tags.genre = "Hip-Hop"
		info.fingerprint = string.format("%016d", i)
		library:add(info, entry, nil, "/cache/cover.jpg")
	end
	library:finish()
	service.current = library

	collectgarbage()
	collectgarbage()
	local before = collectgarbage("count")
	local records = assert(service:records())
	collectgarbage()
	collectgarbage()
	local perRecord = (collectgarbage("count") - before) * 1024 / count
	test.equal(#records, count)
	-- The scan holds every one of these while it runs. A row is an array of the track's values,
	-- about 230 bytes; a record keyed by name was a hash of 32 slots and over 900.
	test.truthy(perRecord < 400, string.format("%.0f bytes a record", perRecord))
end)

test.it("pours a cache through a channel as rows the window reads back whole and cheaply", function()
	local threading = require("threading")
	local library = Library.new(ROOT)
	local count = 400
	for i = 1, count do
		local info, entry = file(string.format("%03d - Song", i), "Kanye West")
		info.tags.track = i
		info.tags.date = "2005"
		-- Every other track leaves fields out, which a row carries as holes in the middle.
		if i % 2 == 0 then
			info.tags.genre = "Hip-Hop"
			info.fingerprint = string.format("%016d", i)
		end
		library:add(info, entry, nil, i % 3 == 0 and "/cache/cover.jpg" or nil)
	end
	library:finish()
	test.equal(LibraryCache.save(library), true)

	local events = threading.channel()
	-- A thread of its own, as a launch reads it: the messages outlive the state that pushed them.
	local cacheFile = LibraryCache.file()
	threading.spawn(function()
		require("beat.app.services.library.cache").pour(cacheFile, "/music", events, 16)
	end):join()
	collectgarbage()
	collectgarbage("stop")
	local before = collectgarbage("count")
	---@type { records: table<number, unknown>[]? }[]
	local messages = {}
	while true do
		local message = events:pop()
		if message == nil then break end
		messages[#messages + 1] = message --[[@as { records: table<number, unknown>[]? }]]
	end
	local perRecord = (collectgarbage("count") - before) * 1024 / count
	collectgarbage("restart")

	local loaded = Library.new(ROOT)
	local record = {}
	for _, message in ipairs(messages) do
		for _, row in ipairs(message.records or {}) do loaded:addCached(rows.unpack(row, record)) end
	end
	loaded:finish()
	test.deepEqual(packed(loaded), packed(library), "every field, present or not, comes back")
	-- A row's values and an array to hold them, about 250 bytes here; a record keyed by name was a
	-- hash and took about 670.
	test.truthy(perRecord < 400, string.format("%.0f bytes a record", perRecord))
	fs.delete(paths.file("library.json"))
end)

--- Saves a cache of `count` tracks, and answers the library it was made from.
---@param count number
---@return beat.Library
local function saveTracks(count)
	local library = Library.new(ROOT)
	for i = 1, count do library:add(file(string.format("%04d - Song", i), "Kanye West")) end
	library:finish()
	test.equal(LibraryCache.save(library), true)
	return library
end

---@param options { scan: boolean? }?
---@return beat.LibraryService
local function loadingService(options)
	---@type table
	local deps = { settings = { values = { root = ROOT } }, options = options or {}, emit = function() end }
	---@cast deps { settings: beat.SettingsService, options: { scan: boolean? }, emit: fun(message: table) }
	return LibraryService.new(deps)
end

test.it("keeps the loading thread from filling the channel with the whole cache", function()
	local threading = require("threading")
	local count = 600
	saveTracks(count)
	local cacheFile = LibraryCache.file()
	local events, credits = threading.channel(), threading.channel()
	local reader = threading.spawn(function()
		require("beat.app.services.library.cache").pour(cacheFile, "/music", events, 2, credits)
	end)

	for _ = 1, 1000 do
		if events:count() >= LibraryCache.AHEAD then break end
		threading.sleep(5)
	end
	-- Time enough for a thread that was not going to wait to have read the rest.
	threading.sleep(100)
	test.equal(events:count(), LibraryCache.AHEAD, "the thread waits for the window")

	local taken, messages = 0, 0
	while events:wait(5000) do
		local message = events:pop() --[[@as { kind: string, records: unknown[]? }]]
		if message.kind == "done" then break end
		taken += #assert(message.records)
		messages += 1
		if messages % LibraryCache.CREDIT == 0 then credits:push(true) end
	end
	reader:join()
	test.equal(taken, count, "and goes on to the end once it is told to")
	fs.delete(cacheFile)
end)

test.it("finishes a load asked for while its thread is still waiting for the window", function()
	local count = (LibraryCache.AHEAD + LibraryCache.CREDIT) * 16 + 5
	saveTracks(count)
	local service = loadingService()
	service:startLoad()
	test.equal(#assert(service:load()).tracks, count)
	test.falsy(service:isLoading())
	fs.delete(LibraryCache.file())
end)

test.it("lets a loading thread go when the load is cancelled while it waits", function()
	local threading = require("threading")
	saveTracks((LibraryCache.AHEAD + LibraryCache.CREDIT) * 16)
	local service = loadingService()
	service:startLoad()
	local handle = assert(service.loadHandle)
	local events = assert(service.loadEvents)
	for _ = 1, 1000 do
		if events:count() >= LibraryCache.AHEAD then break end
		threading.sleep(5)
	end
	-- Closed without `cancelLoad` letting go of the thread, so that its end can be seen here.
	service.loadHandle = nil
	service:cancelLoad()
	for _ = 1, 1000 do
		if handle:done() then break end
		threading.sleep(5)
	end
	test.truthy(handle:done(), "the thread ended")
	fs.delete(LibraryCache.file())
end)

test.it("takes a cache cut short for no cache, not for the part of it that is there", function()
	saveTracks(200)
	local cache = LibraryCache.file()
	local whole = assert(fs.read(cache))
	assert(fs.write(cache, whole:sub(1, math.floor(#whole / 2))))
	test.equal(LibraryCache.load(ROOT), nil)

	local service = loadingService()
	service:startLoad()
	test.equal(service:load(), nil)
	fs.delete(cache)
end)

test.it("collects what a load left behind before the app goes quiet", function()
	saveTracks(300)
	local now = require("wonderland.time").now
	-- The collector may be anywhere in a round when the load ends, and what is made in the middle of one outlives it.
	for already = 0, 1 do
		local service = loadingService()
		---@type table<string, unknown>
		local dropped = setmetatable({}, { __mode = "v" })
		service.finished:connect(function()
			if already == 1 then
				-- How long a round takes, and then almost to the end of one: all that is alive is marked by then.
				collectgarbage()
				local steps = 1
				while not collectgarbage("step") do steps = steps + 1 end
				for _ = 1, math.floor(steps * 0.9) do collectgarbage("step") end
			end
			dropped.garbage = { "made while the library was built" }
		end)

		-- Stopped, so that nothing but the service itself can be what collects it.
		collectgarbage("stop")
		local busy
		for _ = 1, 5000 do
			local _, asked = service:step(now())
			busy = asked
			if not busy then break end
			require("threading").sleep(1)
		end
		collectgarbage("restart")
		test.falsy(busy, "the load ends")
		test.equal(#assert(service.current).tracks, 300)
		test.equal(dropped.garbage, nil)
	end
	fs.delete(LibraryCache.file())
end)
