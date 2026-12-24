-- The collections service owns the one moment a version-1 tags file can be moved onto audio keys:
-- it loads the file, it knows which library the app is showing, and it writes the file again. These
-- tests drive that wiring directly rather than through a whole app, so what they read is the file
-- on disk after an adoption.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local json = require("json")
local files = require("beat.files")
local paths = require("beat.paths")

---@class CollectionsTest.TagsDoc
---@field version number
---@field assignments { key: string, path: string }[]
---@field ratings { key: string, value: number }[]
---@field metrics { tracks: { key: string, count: number }[] }

---@param value unknown
---@return value is CollectionsTest.TagsDoc
local function isTagsDoc(value)
	if type(value) ~= "table" then return false end
	if type(value.version) ~= "number" then return false end
	if type(value.assignments) ~= "table" then return false end
	if type(value.ratings) ~= "table" then return false end
	return type(value.metrics) == "table"
end

---@param value unknown
---@return CollectionsTest.TagsDoc
local function asTagsDoc(value)
	if not isTagsDoc(value) then error("the tags file did not hold the written document") end
	return value
end

---@return CollectionsTest.TagsDoc
local function readTags()
	files.drain()
	return asTagsDoc(json.decode(assert(fs.read(paths.file("tags.json")))):unpack())
end
local Library = require("beat.music.library")
local Collections = require("beat.app.services.collections")
local Taxonomy = require("beat.app.services.collections.taxonomy")
local Signal = require("beat.app.signal")
local names = require("beat.music.names")
local time = require("wonderland.time")

local configDirectory = os.tmpname() .. "-beat-collections"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local realDirectory = paths.directory
paths.directory = function() return configDirectory end

test.afterAll(function()
	files.drain()
	paths.directory = realDirectory
	fs.rmdir(configDirectory)
end)

local function clean()
	-- A threaded write from the previous case may still be landing: wait for it before removing
	-- the files it writes, or it puts one back after this test has begun.
	files.drain()
	fs.delete(paths.file("tags.json"))
	fs.delete(paths.file("tags.v1.json"))
end

--- A library service enough for the collections service: the current library, and the three
--- signals it connects adoption to.
---@param current beat.Library?
local function libraryService(current)
	return { current = current, replaced = Signal.new(), changed = Signal.new(), finished = Signal.new() }
end

local toasts = { show = function() end }
---@cast toasts beat.ToastsService

---@param entries { path: string, fingerprint: string, title: string? }[]
local function library(entries)
	local lib = Library.new("/music")
	for _, item in ipairs(entries) do
		lib:add(
			{
				format = "FLAC",
				sampleRate = 44100,
				channels = 2,
				duration = 180,
				hasPicture = false,
				fingerprint = item.fingerprint,
				tags = { title = item.title or "Song", artist = "artist", album = "album", albumArtist = "artist" }
			},
			{ path = item.path, dir = "/music", name = "song.flac", ext = "flac" },
			nil
		)
	end
	lib:finish()
	return lib
end

--- A tags.json as version 1 wrote it: every track by path, in one tag.
---@param tracks { path: string, rating: number, count: number, last: number }[]
local function writeV1(tracks)
	local assignments = {}
	local ratings = {}
	local metrics = { tracks = {}, albums = {}, tags = {}, playlists = {} }
	for _, track in ipairs(tracks) do
		assignments[#assignments + 1] = { path = track.path, tags = { 1 } }
		ratings[#ratings + 1] = { path = track.path, value = track.rating }
		metrics.tracks[#metrics.tracks + 1] = { key = track.path, count = track.count, last = track.last }
	end

	local data = {
		version = 1,
		tags = { { id = 1, name = "Keep", hidden = false } },
		assignments = assignments,
		playlists = {},
		metrics = metrics,
		ratings = ratings,
		albumRatings = {}
	}
	assert(fs.write(paths.file("tags.json"), json.encode(data)))
end

test.it("adopts a version-1 file against the library the app loaded", function()
	clean()
	local path = "/music/a.flac"
	writeV1({ { path = path, rating = 4, count = 2, last = 50 } })

	local current = library({ { path = path, fingerprint = "0123456789abcdef" } })
	local libraries = libraryService(current)
	---@cast libraries beat.LibraryService
	local service = Collections.new({ library = libraries, toasts = toasts })
	local key = names.trackKey(assert(current.tracks[1]))

	test.equal(service.taxonomy:rating(key), 4, "the rating is on the audio now")
	test.truthy(service.taxonomy:isTagged(key, 1), "and so is the tag")
	test.equal(assert(service.taxonomy:trackMetric(assert(current.tracks[1]))).count, 2)
	test.equal(next(service.taxonomy.legacy.ratings), nil, "nothing is left waiting")

	-- The adoption is written on a thread; wait for the disk before reading what it says.
	files.drain()
	local written = readTags()
	test.equal(written.version, 2, "the adoption was written")
	test.equal(assert(written.assignments[1]).key, key)
	test.truthy(fs.exists(paths.file("tags.v1.json")), "the version-1 file is kept beside it")
end)

test.it("adopts entries a later library brings a path for", function()
	clean()
	local first, second = "/music/a.flac", "/music/b.flac"
	writeV1({
		{ path = first, rating = 4, count = 2, last = 50 },
		{ path = second, rating = 3, count = 1, last = 20 }
	})

	local firstLibrary = library({ { path = first, fingerprint = "aaaabbbbccccdddd" } })
	local libraries = libraryService(firstLibrary)
	---@cast libraries beat.LibraryService
	local service = Collections.new({ library = libraries, toasts = toasts })
	test.equal(service.taxonomy.legacy.ratings[second], 3, "the path no library holds waits")

	local secondLibrary = library({
		{ path = first, fingerprint = "aaaabbbbccccdddd" },
		{ path = second, fingerprint = "1111222233334444" }
	})
	libraries.finished:fire(secondLibrary)

	test.equal(service.taxonomy:rating(names.trackKey(assert(secondLibrary.tracks[2]))), 3, "the new library claims it")
	test.equal(next(service.taxonomy.legacy.ratings), nil)
end)

test.it("waits to write play counts and ratings, and writes them on the ticker or a flush", function()
	clean()
	local current = library({ { path = "/music/a.flac", fingerprint = "abcdef0123456789" } })
	local libraries = libraryService(current)
	---@cast libraries beat.LibraryService
	local service = Collections.new({ library = libraries, toasts = toasts })
	local track = assert(current.tracks[1])

	service:recordListen(track, nil, 100)
	test.equal(fs.exists(paths.file("tags.json")), false, "a track start does not rewrite the file")

	local changed, busy = service:step(time.now())
	test.falsy(changed)
	test.truthy(busy, "the ticker is asked back for the deferred write")
	test.equal(fs.exists(paths.file("tags.json")), false, "still nothing before the delay")

	local due = assert(service.dirtyAt)
	service:step(due)
	files.drain()
	local written = readTags()
	test.equal(assert(written.metrics.tracks[1]).count, 1, "the play count reaches disk once it settles")

	local on = assert(Collections.on)
	assert(on.rateTrack)(service, { type = "rateTrack", id = track.id, stars = 5 })
	local immediate = readTags()
	test.equal(#(immediate.ratings or {}), 0, "a rating waits too")

	service:flush()
	local flushed = readTags()
	test.equal(assert(flushed.ratings[1]).value, 5, "a flush writes it at once")
end)

test.it("deletes a playlist, its hidden tag, and writes the change", function()
	clean()
	local current = library({
		{ path = "/music/a.flac", fingerprint = "aaaabbbbccccdddd" },
		{ path = "/music/b.flac", fingerprint = "1111222233334444" }
	})
	local libraries = libraryService(current)
	---@cast libraries beat.LibraryService
	local service = Collections.new({ library = libraries, toasts = toasts })
	local taxonomy = service.taxonomy
	local playlist = assert(taxonomy:addPlaylist("Temporary", false))
	taxonomy:setPlaylistAlbum(playlist, assert(current.albums[1]))
	service:save()
	files.drain()
	test.truthy(Taxonomy.load():playlist(playlist.id), "the playlist is on disk before deletion")

	local deletedId
	service.playlistDeleted:connect(function(id) deletedId = id end)
	service:deletePlaylist(playlist.id)
	files.drain()

	test.equal(taxonomy:playlist(playlist.id), nil, "the playlist is gone from the taxonomy")
	test.equal(taxonomy.tagById[assert(playlist.hiddenTagId)], nil, "and so is its hidden tag")
	test.equal(deletedId, playlist.id, "the queue is told which playlist was removed")
	local loaded = Taxonomy.load()
	test.equal(loaded:playlist(playlist.id), nil, "the deletion is on disk")
	test.equal(loaded.tagById[assert(playlist.hiddenTagId)], nil, "the hidden tag is not written either")
end)

test.it("reads an item's tags and a playlist's keys once per revision", function()
	clean()
	local current = library({
		{ path = "/music/a.flac", fingerprint = "aaaabbbbccccdddd" },
		{ path = "/music/b.flac", fingerprint = "1111222233334444" }
	})
	local libraries = libraryService(current)
	---@cast libraries beat.LibraryService
	local service = Collections.new({ library = libraries, toasts = toasts })
	local taxonomy = service.taxonomy
	local album = assert(current.albums[1])
	local first, second = assert(current.tracks[1]), assert(current.tracks[2])
	local tag = assert(taxonomy:addTag("Live"))

	taxonomy:setTag(names.trackKey(first), tag.id, true)
	local tags = service:itemTagSet("track", first.id)
	test.truthy(tags[tag.id])
	test.equal(service:itemTagSet("track", first.id), tags, "the set is kept until the taxonomy changes")
	test.falsy(service:itemTagSet("album", album.id)[tag.id], "an album carries a tag only when every track does")

	taxonomy:setTag(names.trackKey(second), tag.id, true)
	test.truthy(service:itemTagSet("album", album.id)[tag.id], "a new revision rebuilds the set")
	test.truthy(service:itemHasTag("album", album.id, tag.id))

	local playlist = assert(taxonomy:addPlaylist("Mix", false))
	test.equal(next(service:playlistKeySet(playlist)), nil, "a new playlist holds nothing")
	taxonomy:setPlaylistTrack(playlist, names.trackKey(first), true)
	local keys = service:playlistKeySet(playlist)
	test.truthy(keys[names.trackKey(first)])
	test.equal(service:playlistKeySet(playlist), keys, "the keys are kept for the revision")
	taxonomy:setPlaylistTrack(playlist, names.trackKey(first), false)
	test.equal(service:playlistKeySet(playlist)[names.trackKey(first)], nil, "and rebuilt when it changes")
end)
