-- The page a launch opens again: the app writes the page it is on to the settings file, and a
-- launch reads it once the library cache it names is there. A test runs a launch twice by calling
-- `App:init` twice against one config directory, which is how the real thing starts.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local files = require("beat.files")
local json = require("json")
local threading = require("threading")
local paths = require("beat.paths")
local Library = require("beat.music.library")
local Queue = require("beat.app.services.playback.queue")
local App = require("beat.app")

local configDirectory = os.tmpname() .. "-beat-restore"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local realDirectory = paths.directory
paths.directory = function() return configDirectory end

test.afterAll(function()
	files.drain()
	paths.directory = realDirectory
	fs.rmdir(configDirectory)
end)

--- A fresh config directory, so a case never starts from what the one before it wrote.
local function freshConfig()
	files.drain()
	fs.rmdir(configDirectory)
	fs.mkdirAll(configDirectory)
end

--- Two albums by two artists, in the order the scan found them. A library cache replays this
--- order, so `order` reverses it the way a rescan in another order would.
---@param root string
---@param order number[]?
local function fixture(root, order)
	local library = Library.new(root)
	for _, albumAt in ipairs(order or { 1, 2 }) do
		local artist = "Artist " .. albumAt
		local dir = root .. "/" .. artist .. "/Album " .. albumAt
		for trackAt = 1, 2 do
			library:add(
				{
					format = "WAV",
					sampleRate = 44100,
					channels = 2,
					duration = 180,
					hasPicture = false,
					tags = {
						title = "Album " .. albumAt .. " Track " .. trackAt,
						artist = artist,
						album = "Album " .. albumAt,
						albumArtist = artist,
						track = trackAt
					}
				},
				{ path = dir .. "/" .. trackAt .. ".wav", dir = dir, name = trackAt .. ".wav", ext = "wav" },
				nil
			)
		end
	end
	library:finish()
	return library
end

--- A launch that has already read its library: `scan = false` keeps `init` from looking for a
--- cache, and the test hands it the one the next launch will read.
---@param library beat.Library
local function useLibrary(library)
	App.services.settings.values.root = library.root
	App.services.settings:save()
	App.services.library.current = library
	App.services.library:save()
	App.services.library:flush()
	files.drain()
end

test.it("opens the album the last launch was on, even after a rescan reorders it", function()
	freshConfig()
	App:init({ scan = false })
	local library = fixture("/restore-fixtures")
	useLibrary(library)
	local wanted = assert(library.albums[2])

	App.navigator:go({ kind = "album", id = wanted.id })
	test.equal(App.navigator.page.kind, "album")
	test.equal(App.navigator.page.id, wanted.id)

	-- The next launch scans the same folders in the other order: the same album is a different id.
	local rescanned = fixture("/restore-fixtures", { 2, 1 })
	App.services.library.current = rescanned
	App.services.library:save()
	App.services.library:flush()
	files.drain()
	App:init()
	App.services.library:load()

	local restored = App.services.library.current
	test.truthy(restored ~= nil, "the library cache is read")
	test.equal(App.navigator.page.kind, "album", "the launch opens the album page once the library is in")
	local album = restored:album(assert(App.navigator.page.id))
	test.truthy(album ~= nil, "the page names an album the new library has")
	test.equal(album.key, wanted.key, "the saved key found the album, not the id from the old scan")
	test.equal(album.title, wanted.title)

	test.equal(#App.navigator.history, 1, "home sits under the restored page")
	test.equal(assert(App.navigator.history[1]).kind, "home")
	App.navigator:back()
	test.equal(App.navigator.page.kind, "home", "back leaves the restored page for home")
	App.services.playback.player:close()
end)

test.it("falls back to home when the saved album is gone", function()
	freshConfig()
	App:init({ scan = false })
	local library = fixture("/gone-fixtures")
	useLibrary(library)

	App.navigator:go({ kind = "album", id = assert(library.albums[2]).id })
	App.services.library.current = fixture("/gone-fixtures", { 1 })
	App.services.library:save()
	App.services.library:flush()
	files.drain()
	App:init()
	App.services.library:load()

	local restored = App.services.library.current
	test.truthy(restored ~= nil)
	test.equal(App.navigator.page.kind, "home", "a page for an album the scan dropped is not opened")
	test.equal(#App.navigator.history, 0, "home is the first page, so there is nothing under it")
	App.services.playback.player:close()
end)

test.it("draws before the cached library is read, then restores the page and the queue", function()
	freshConfig()
	App:init({ scan = false })
	local library = fixture("/deferred-fixtures")
	useLibrary(library)
	local wanted = assert(library.albums[1])
	App.navigator:go({ kind = "album", id = wanted.id })

	local queue = Queue.new(library.tracks, 2, { source = "album" })
	local bytes = json.encode({ version = 1, queue = queue:pack(), seconds = 12 })
	test.truthy(fs.write(paths.file("session.json"), bytes), "the old session file is written")

	App:init()
	local service = App.services.library
	test.equal(service:isLoading(), true, "the cache is not parsed in App:init")
	test.equal(App.navigator.page.kind, "opening", "no other page is shown until the saved album can be resolved")
	test.equal(App.services.scan.job, nil, "no scan runs while the cache is being read")
	test.equal(App.services.playback.player.queue, nil, "the session waits for the library")

	local home = require("beat.app.pages.home")
	test.truthy(home.view(App, App.navigator.page, { width = 1200, height = 800 }) ~= nil, "home draws its empty state")

	-- The first ticks read the cache on a worker, a batch of records at a time.
	local ticks = 0
	while service:isLoading() and ticks < 1000 do
		local _, busy = service:step(0)
		if busy then threading.sleep(1) end
		ticks += 1
	end
	test.equal(service:isLoading(), false, "the cache is in after a few ticks")
	test.truthy(select(2, service:step(0)), "and the sort that closes it is not left to the idle tick")
	test.truthy(service.current ~= nil, "the launch has its library")
	test.equal(App.navigator.page.kind, "album", "the saved page is opened once the library is in")
	test.equal(App.navigator.page.id, wanted.id)
	test.equal(App.services.scan.job, nil, "the loaded cache is not scanned again")

	local restored = assert(App.services.playback.player.queue)
	test.equal(#restored.tracks, #library.tracks, "the session is restored after the library")
	test.equal(assert(restored:current()).path, assert(library.tracks[2]).path)
	test.equal(App.services.playback.player:position(), 12, "it starts where the old session stopped")
	App.services.playback.player:close()
end)

test.it("opens the album or artist it was left on before the rest of the library is read", function()
	for _, kind in ipairs({ "album", "artist" }) do
		freshConfig()
		App:init({ scan = false })
		-- The one it was left on is the last in the cache.
		local order = {}
		for at = 1, 400 do order[at] = at end
		local library = fixture("/ahead-fixtures", order)
		useLibrary(library)
		local wanted = assert(library:album(assert(library.tracks[#library.tracks]).albumId))
		App.navigator:go({ kind = kind, id = kind == "album" and wanted.id or wanted.artistId })

		App:init()
		local service = App.services.library
		for _ = 1, 2000 do
			if App.navigator.page.kind ~= "opening" then break end
			local _, busy = service:step(0)
			if busy then threading.sleep(1) end
		end
		test.equal(App.navigator.page.kind, kind)
		test.truthy(service:isLoading(), "the rest is still to come")
		local early = assert(service.current)
		local id = assert(App.navigator.page.id)
		local tracks = kind == "album" and assert(early:album(id)).tracks or assert(early:artist(id)).tracks
		test.equal(#tracks, 2, "all of its songs are there")
		test.equal(assert(tracks[1]).title, wanted.title .. " Track 1", "in their order")
		test.equal(App.services.playback.player.queue, nil)

		service:load()
		test.equal(App.navigator.page.kind, kind, "it stays")
		test.equal(#early.tracks, #library.tracks, "and nothing is there twice")
		test.equal(#early.albums, 400)
		App.services.playback.player:close()
	end
end)

test.it("is drawn in the color of the cover that was playing from the first frame", function()
	freshConfig()
	local image, ffi = require("image"), require("ffi")
	local picture = image.new(32, 32, 4)
	local pixels = ffi.cast("uint8_t*", picture.pixels)
	for at = 0, 32 * 32 - 1 do pixels[at * 4], pixels[at * 4 + 1], pixels[at * 4 + 2], pixels[at * 4 + 3] = 30, 60, 220, 255 end
	local cover = configDirectory .. "/cover.png"
	test.truthy(fs.write(cover, assert(picture:encode("png"))))
	picture:close()

	App:init({ scan = false })
	App:act({ type = "accent", name = "album" })
	App.services.settings:save()
	local library = fixture("/colour-fixtures")
	useLibrary(library)
	assert(library.albums[1]).coverCache = cover
	App.services.playback.player.queue = Queue.new(assert(library.albums[1]).tracks, 1)
	App.services.playback:flush()
	files.drain()

	App:init()
	test.truthy(App.services.library:isLoading(), "there is no library yet to say what is playing")
	test.equal(App.services.appearance.albumColour, require("beat.music.artwork").accentOf(cover))
	App.services.playback.player:close()

	-- The cache may have been cleaned since.
	fs.delete(cover)
	App:init()
	test.equal(App.services.appearance.albumColour, nil)
	App.services.playback.player:close()
end)

test.it("leaves a person on the page they opened while the library was read, with home behind it", function()
	freshConfig()
	App:init({ scan = false })
	local library = fixture("/early-fixtures")
	useLibrary(library)
	App.navigator:go({ kind = "album", id = assert(library.albums[1]).id })

	App:init()
	test.equal(App.navigator.page.kind, "opening")
	App.navigator:go({ kind = "settings" })
	App.services.library:load()
	test.equal(App.navigator.page.kind, "settings")
	App.navigator:back()
	test.equal(App.navigator.page.kind, "home", "there is no way back to a page with nothing on it")
	App.services.playback.player:close()
end)

test.it("keeps the library, its tags and its queue when the app is built again", function()
	freshConfig()
	App:init({ scan = false })
	local library = fixture("/restart-fixtures")
	useLibrary(library)
	local taxonomy = App.services.collections.taxonomy
	local queue = Queue.new(library.tracks, 1, { source = "album" })
	App.services.playback.player.queue = queue
	App.services.playback.player.startAt = 42

	App:restart()

	test.equal(App.services.library.current, library, "the rebuilt app keeps the library it had")
	test.equal(App.services.collections.taxonomy, taxonomy, "its tags are not read back from disk")
	test.equal(App.services.playback.player.queue, queue, "and the queue it was playing from")
	test.equal(App.services.playback.player:position(), 42, "where it was in that queue")
	App.services.playback.player:close()
end)

test.it("loads the queue from an old session that has no page in it", function()
	freshConfig()
	App:init({ scan = false })
	local library = fixture("/session-fixtures")
	useLibrary(library)

	local queue = Queue.new(library.tracks, 2, { source = "album" })
	local bytes = json.encode({ version = 1, queue = queue:pack(), seconds = 37 })
	test.truthy(fs.write(paths.file("session.json"), bytes), "the old session file is written")

	App:init()
	App.services.library:load()
	local restored = App.services.playback.player.queue
	test.truthy(restored ~= nil, "the launch restores the session")
	test.equal(#restored.tracks, #library.tracks)
	test.equal(assert(restored:current()).path, assert(library.tracks[2]).path)
	test.equal(App.services.playback.player:position(), 37, "it starts where the old session stopped")
	App.services.playback.player:close()
end)
