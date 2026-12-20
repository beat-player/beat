-- Duplicate cleanup finds copies of the same title inside one album, keeps the best copy and
-- deletes the rest through the ordinary deletion flow. The menu entry exists only while the album
-- has duplicates, and the confirmation dialog lists the files that are about to go.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local files = require("beat.files")

--- Lets the file worker finish what a confirmed deletion queued, then the library's sliced save
--- the deletion asked for, so a test reads the disk the app has settled on.
local function settle()
	files.drain()
	local App = require("beat.app")
	if App.services ~= nil then App.services.library:flush() end
	files.drain()
end
local path = require("path")
local paths = require("beat.paths")
local Library = require("beat.music.library")
local LibraryCache = require("beat.app.services.library.cache")
local Taxonomy = require("beat.app.services.collections.taxonomy")
local duplicates = require("beat.music.duplicates")
local App = require("beat.app")

local configDirectory = os.tmpname() .. "-beat-duplicates-config"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local dataDirectory = os.tmpname() .. "-beat-duplicates-xdg-data"
os.remove(dataDirectory)
fs.mkdirAll(dataDirectory)

local realDirectory = paths.directory
paths.directory = function() return configDirectory end
local realGetenv = os.getenv
local function useXdgDataHome()
	os.getenv = function(name)
		if name == "XDG_DATA_HOME" then return dataDirectory end
		return realGetenv(name)
	end
end

test.afterEach(function()
	files.drain()
	os.getenv = realGetenv
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
	fs.rmdir(dataDirectory)
	fs.mkdirAll(dataDirectory)
	fs.rmdir(configDirectory)
	fs.mkdirAll(configDirectory)
end)

test.afterAll(function()
	files.drain()
	os.getenv = realGetenv
	paths.directory = realDirectory
	fs.rmdir(dataDirectory)
	fs.rmdir(configDirectory)
end)

---@class DuplicatesTest.TrackSpec
---@field tags treble.Tags
---@field format string?
---@field sampleRate number?
---@field channels number?
---@field duration number?
---@field hasPicture boolean?
---@field modifyTime number?
---@field bytes string?

---@param library beat.Library
---@param folder string
---@param name string
---@param spec DuplicatesTest.TrackSpec
---@return beat.Track
local function addTrack(library, folder, name, spec)
	local file = path.join(folder, name)
	assert(fs.write(file, spec.bytes or "audio"))
	local stat = assert(fs.stat(file))
	local track = library:add(
		{
			format = spec.format or "FLAC",
			sampleRate = spec.sampleRate or 44100,
			channels = spec.channels or 2,
			duration = spec.duration or 200,
			hasPicture = spec.hasPicture == true,
			tags = spec.tags
		},
		{
			path = file,
			dir = folder,
			name = name,
			ext = name:match("%.([^%.]+)$") or "flac",
			modifyTime = spec.modifyTime or stat.modifyTime
		},
		nil
	)
	return track
end

---@return string folder
local function newFolder()
	local folder = os.tmpname() .. "-beat-duplicates-music"
	os.remove(folder)
	fs.mkdirAll(folder)
	return folder
end

---@param library beat.Library
local function useLibrary(library)
	App:init({ scan = false })
	App.services.library.current = library
	App.services.scan.job = nil
	App.services.collections.taxonomy = Taxonomy.new()
	App.services.collections.save = function() end
end

---@param songs { title: string, format: string?, size: number, modified: number, complete: boolean }[]
---@return string folder
---@return beat.Library library
local function rankingLibrary(songs)
	local folder = newFolder()
	local library = Library.new(folder)
	for at, song in ipairs(songs) do
		local tags = {
			title = song.title,
			album = "Album",
			albumArtist = "Artist"
		}
		if song.complete then
			tags.artist = "Artist"
			tags.track = at
			tags.disc = 1
			tags.date = "2020"
			tags.genre = "Pop"
		end
		addTrack(
			library,
			folder,
			"song-" .. at .. ".flac",
			{
				tags = tags,
				format = song.format or "FLAC",
				duration = 100,
				modifyTime = song.modified,
				bytes = string.rep("x", song.size)
			}
		)
	end
	library:finish()
	return folder, library
end

test.it("prefers fuller tags, then lossless and bitrate, then the oldest file", function()
	local folder, library = rankingLibrary({
		{ title = "Song", format = "MP3", size = 100, modified = 500, complete = true },
		{ title = "song", format = "FLAC", size = 10000, modified = 100, complete = false }
	})
	local drop = duplicates.find(assert(library.albums[1]).tracks)
	test.equal(#drop, 1)
	test.equal(assert(drop[1]).format, "FLAC", "the less complete lossless copy is dropped")
	fs.rmdir(folder)

	folder, library = rankingLibrary({
		{ title = "Song", format = "FLAC", size = 100, modified = 500, complete = true },
		{ title = "Song", format = "MP3", size = 10000, modified = 100, complete = true }
	})
	drop = duplicates.find(assert(library.albums[1]).tracks)
	test.equal(#drop, 1)
	test.equal(assert(drop[1]).format, "MP3", "lossless wins over a higher-bitrate lossy copy")
	fs.rmdir(folder)

	folder, library = rankingLibrary({
		{ title = "Song", format = "MP3", size = 1000, modified = 500, complete = true },
		{ title = "Song", format = "MP3", size = 2000, modified = 100, complete = true }
	})
	drop = duplicates.find(assert(library.albums[1]).tracks)
	test.equal(#drop, 1)
	local lower = assert(fs.stat(assert(drop[1]).path))
	test.equal(lower.size, 1000, "the lower-bitrate copy is dropped")
	fs.rmdir(folder)

	folder, library = rankingLibrary({
		{ title = "Song", format = "FLAC", size = 1000, modified = 500, complete = true },
		{ title = "Song", format = "FLAC", size = 1000, modified = 100, complete = true }
	})
	drop = duplicates.find(assert(library.albums[1]).tracks)
	test.equal(#drop, 1)
	test.equal(assert(drop[1]).modified, 500, "the newer of two equal copies is dropped")
	fs.rmdir(folder)
end)

test.it("groups titles by case and whitespace, and deletes the worse copies of an album", function()
	useXdgDataHome()
	local folder = newFolder()
	local library = Library.new(folder)
	local albumTitle = "Hot Pink"
	local keeps = {}
	local drops = {}
	for at = 1, 12 do
		local good = addTrack(
			library,
			folder,
			string.format("good-%02d.flac", at),
			{
				tags = {
					title = string.format("Track %02d", at),
					artist = "Doja Cat",
					album = albumTitle,
					albumArtist = "Doja Cat",
					track = at,
					disc = 1,
					date = "2020",
					genre = "Pop"
				},
				format = "FLAC",
				duration = 200,
				modifyTime = 2000 + at,
				bytes = string.rep("g", 100)
			}
		)
		keeps[good.id] = true
		local bad = addTrack(
			library,
			folder,
			string.format("bad-%02d.flac", at),
			{
				tags = {
					title = string.format("  tRaCk   %02d  ", at),
					album = albumTitle,
					albumArtist = "Doja Cat"
				},
				format = "FLAC",
				duration = 200,
				modifyTime = 1000 + at,
				bytes = string.rep("b", 500)
			}
		)
		drops[bad.id] = true
	end
	library:finish()
	useLibrary(library)
	local album = assert(library.albums[1])
	test.equal(#album.tracks, 24)
	test.equal(album.title, albumTitle)

	local actions = App.registry:actions("album", { album = album })
	local entry = nil
	for _, action in ipairs(actions) do
		if action.title == "Delete duplicates" then entry = action end
	end
	test.truthy(entry ~= nil, "the album menu offers Delete duplicates")
	entry = assert(entry)
	test.equal(entry.tone, "danger")
	test.equal(entry.message.type, "deleteDuplicates")
	test.equal(entry.message.id, album.id)

	App:act(entry.message)
	local overlay = assert(App:overlay("track_delete"))
	---@cast overlay beat.OverlayInstance<beat.TrackDeleteState>
	test.equal(overlay.state.kind, "duplicates")
	test.equal(overlay.state.heading, "Delete 12 duplicate tracks from Hot Pink?")
	test.equal(#overlay.state.trackIds, 12)
	test.equal(#assert(overlay.state.fileNames), 12)
	for _, id in ipairs(overlay.state.trackIds) do
		test.truthy(drops[id] == true, "every dropped track is a worse copy")
		test.falsy(keeps[id] == true)
	end

	local element = require("wonderland.element")
	element.beginFrame()
	local view = require("beat.app.overlays.track_delete").view(App, overlay, { width = 1200, height = 720 })
	test.truthy(view ~= nil)
	test.truthy(overlay.state.scrollMax > 0, "a long file list scrolls")
	App:act({ type = "scroll", key = "track_delete:files", by = 1 })
	test.truthy(App:overlay("track_delete") ~= nil, "scrolling the list keeps the dialog open")

	App:act({ type = "confirmDeleteTracks" })
	settle()
	test.equal(App:overlay("track_delete"), nil)
	test.equal(#library.tracks, 12, "the kept copies remain")
	test.equal(#assert(library.albums[1]).tracks, 12)
	for _, track in ipairs(library.tracks) do
		test.truthy(keeps[track.id] == true, "the better-tagged copy was kept")
		test.falsy(drops[track.id] == true)
	end
	local trashFiles = path.join(dataDirectory, "Trash/files")
	local trashed = 0
	local listed = fs.readdir(trashFiles)
	if listed ~= nil then
		for _ in listed do trashed += 1 end
	end
	test.equal(trashed, 12, "the twelve worse copies went to the trash")
	local cached = LibraryCache.load(folder)
	test.truthy(cached ~= nil and #cached.tracks == 12, "the library cache keeps the twelve kept tracks")
	fs.rmdir(folder)
end)

test.it("has no Delete duplicates entry when an album has no duplicates", function()
	local folder = newFolder()
	local library = Library.new(folder)
	for at = 1, 3 do
		addTrack(
			library,
			folder,
			string.format("song-%d.flac", at),
			{
				tags = {
					title = "Track " .. at,
					artist = "Artist",
					album = "Unique",
					albumArtist = "Artist",
					track = at
				}
			}
		)
	end
	library:finish()
	useLibrary(library)
	local album = assert(library.albums[1])

	for _, action in ipairs(App.registry:actions("album", { album = album })) do
		test.truthy(action.title ~= "Delete duplicates", "a unique album has no duplicate action")
	end

	App:act({ type = "open", overlay = "menu", menu = "album", id = album.id, x = 20, y = 20 })
	local menu = assert(App:overlay("menu"))
	---@cast menu beat.OverlayInstance<beat.MenuState>
	local entries = assert(menu.state.entries)
	test.truthy(#entries > 0, "the album menu is drawn")
	for _, action in ipairs(entries) do
		test.truthy(action.title ~= "Delete duplicates")
	end
	App:act({ type = "deleteDuplicates", id = album.id })
	test.equal(App:overlay("track_delete"), nil, "asking on a unique album opens no dialog")
	fs.rmdir(folder)
end)
