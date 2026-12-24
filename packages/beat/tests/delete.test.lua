-- Deleting a track removes its file through the trash and takes every reference to it with it:
-- the library row, the library cache, the queue, playlists and tags, and the cached cover. The
-- confirmation dialog is the only place that acts; cancelling leaves everything as it was.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local fileWorker = require("beat.files")

--- Lets the file worker finish what a confirmed deletion queued, then the library's sliced save
--- the deletion asked for, so a test reads the disk the app has settled on.
local function settle()
	fileWorker.drain()
	local App = require("beat.app")
	if App.services ~= nil then App.services.library:flush() end
	fileWorker.drain()
end
local path = require("path")
local audio = require("treble.audio")
local paths = require("beat.paths")
local Library = require("beat.music.library")
local LibraryCache = require("beat.app.services.library.cache")
local Queue = require("beat.app.services.playback.queue")
local Taxonomy = require("beat.app.services.collections.taxonomy")
local names = require("beat.music.names")
local trash = require("beat.trash")
local App = require("beat.app")

-- Where a deleted file goes here: the freedesktop trash on Linux, which the tests point at a
-- scratch XDG_DATA_HOME and can look inside; the Recycle Bin on Windows; nowhere on macOS, which
-- deletes outright and says so first.
local container = trash.container()
local freedesktop = container == "trash"
local destinationWords = container == nil and "permanently deleted" or container == "Recycle Bin" and "moved to the Recycle Bin" or "moved to the trash"
-- A folder the account cannot change stands in for the files a phone refuses; Windows has no
-- chmod to make one.
local canLock = fs.chmod ~= nil

local here = assert(debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])"))

local configDirectory = os.tmpname() .. "-beat-delete-config"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local dataDirectory = os.tmpname() .. "-beat-delete-xdg-data"
os.remove(dataDirectory)
fs.mkdirAll(dataDirectory)

local realDirectory = paths.directory
paths.directory = || -> configDirectory
local realGetenv = os.getenv
local function useXdgDataHome()
	os.getenv = function(name)
		if name == "XDG_DATA_HOME" then return dataDirectory end
		return realGetenv(name)
	end
end

test.afterEach(function()
	fileWorker.drain()
	os.getenv = realGetenv
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
	fs.rmdir(dataDirectory)
	fs.mkdirAll(dataDirectory)
	fs.rmdir(configDirectory)
	fs.mkdirAll(configDirectory)
end)

test.afterAll(function()
	fileWorker.drain()
	os.getenv = realGetenv
	paths.directory = realDirectory
	fs.rmdir(dataDirectory)
	fs.rmdir(configDirectory)
end)

--- A music folder with copies of the tagged fixture in one album, and the library the app would
--- have loaded for it.
---@param count number
---@return string folder
---@return string[] files
---@return beat.Library library
local function taggedLibrary(count)
	local folder = os.tmpname() .. "-beat-delete-music"
	os.remove(folder)
	fs.mkdirAll(folder)
	local bytes = assert(fs.read(here .. "fixtures/tagged.opus"))
	local files = {}
	local library = Library.new(folder)
	for at = 1, count do
		local file = path.join(folder, "song-" .. at .. ".opus")
		assert(fs.write(file, bytes))
		files[at] = file
		local stat = assert(fs.stat(file))
		library:add(assert(audio.inspect(file)), {
			path = file,
			dir = folder,
			name = path.basename(file),
			ext = "opus",
			modifyTime = stat.modifyTime
		}, nil)
	end
	library:finish()
	return folder, files, library
end

--- A player backend that opens no device, so playback can be watched as state.
---@param state { playing: boolean? }
---@return beat.AudioBackend
local function fakeAudio(state)
	return {
		onTrackEnd = nil,
		onError = nil,
		setVolume = function() end,
		close = function() state.playing = false end,
		enqueue = function() end,
		play = function() state.playing = true end,
		pause = function() state.playing = false end,
		stop = function() state.playing = false end,
		seek = function() end,
		position = || -> 0,
		duration = || -> 180,
		setEqualizer = function() end,
		setDevice = function() end,
		setBackground = function() end,
		isPlaying = || -> state.playing == true,
		playedFrames = || -> 0,
		update = function() end
	}
end

---@param app beat.App
---@param library beat.Library
local function useLibrary(app, library)
	app.services.library.current = library
	app.services.scan.job = nil
	app.services.collections.taxonomy = Taxonomy.new()
	app.services.collections.save = function() end
end

test.it("asks before deleting a track, and cancelling leaves its file and library row", function()
	useXdgDataHome()
	App:init({ scan = false })
	local folder, files, library = taggedLibrary(2)
	useLibrary(App, library)
	local file = assert(files[1])
	local track = assert(library.tracks[1])

	App:act({ type = "deleteTrack", id = track.id })
	local overlay = assert(App:overlay("track_delete"), "the delete entry asks first")
	---@cast overlay beat.OverlayInstance<beat.TrackDeleteState>
	test.equal(overlay.state.kind, "track")
	test.equal(#overlay.state.trackIds, 1)
	test.truthy(assert(overlay.state.lines[1]):find(destinationWords, 1, true), "the dialog says where the file goes")

	App:act({ type = "cancelDeleteTracks" })
	test.equal(App:overlay("track_delete"), nil, "cancelling closes the dialog")
	test.truthy(fs.isfile(file), "the file is still there")
	test.truthy(library:track(track.id) ~= nil, "the library still has the track")
	test.equal(#library.tracks, 2)
	fs.rmdir(folder)
end)

test.it("deletes a track's file to the trash and drops it from the library, queue, playlists and cache", function()
	useXdgDataHome()
	App:init({ scan = false })
	local folder, files, library = taggedLibrary(2)
	useLibrary(App, library)
	local firstFile = assert(files[1])
	local secondFile = assert(files[2])

	local first = assert(library.tracks[1])
	local second = assert(library.tracks[2])
	local album = assert(library.albums[1])
	local key = names.trackKey(first)
	local playlist = assert(App.services.collections.taxonomy:addPlaylist("Mix", false))
	App.services.collections.taxonomy:setPlaylistTrack(playlist, key, true)
	App.services.playback.player.queue = Queue.new({ second, first }, 1)
	App.services.playback.player.loaded = true

	-- A cached cover of the album that only this track named.
	local coverCache = path.join(dataDirectory, "track-cover.jpg")
	assert(fs.write(coverCache, "cover"))
	assert(first).coverCache = coverCache
	album.coverCache = coverCache
	App.services.covers.entries[album.id] = { [16] = { seen = 0 } }
	App.services.covers.count = 1

	App:act({ type = "deleteTrack", id = first.id })
	App:act({ type = "confirmDeleteTracks" })
	settle()
	test.equal(App:overlay("track_delete"), nil, "confirming closes the dialog")
	test.falsy(fs.exists(firstFile), "the file left its folder")
	test.truthy(fs.isfile(secondFile), "the other track's file is untouched")

	if freedesktop then
		local trashFiles = path.join(dataDirectory, "Trash/files")
		local listed = fs.readdir(trashFiles)
		local trashedName = nil
		if listed ~= nil then
			for entry in listed do trashedName = entry.name end
		end
		test.equal(trashedName, "song-1.opus", "the file is in the trash")
		local info = fs.read(path.join(dataDirectory, "Trash/info/song-1.opus.trashinfo"))
		test.truthy(info ~= nil, "the trash has its .trashinfo")
		if info ~= nil then
			local encoded = firstFile:gsub("([^%w%-%._~/])", char -> string.format("%%%02X", string.byte(char)))
			test.truthy(info:find("Path=" .. encoded, 1, true), "the info names the original path")
			test.truthy(info:match("DeletionDate=%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d") ~= nil, "and the deletion time")
		end
	end

	test.equal(library:track(first.id), nil, "the library dropped the deleted track")
	test.truthy(library:track(second.id) ~= nil)
	test.equal(#library.tracks, 1)
	test.equal(#library.albums, 1)
	test.equal(assert(library.albums[1]).trackCount, 1)
	test.equal(assert(library.albums[1]).coverCache, nil, "the album no longer names its deleted cover")

	local queue = assert(App.services.playback.player.queue)
	test.equal(queue.tracks[queue.order[queue.position]], second, "the queue dropped the deleted track")
	test.equal(#queue.order, 1)

	test.falsy(App.services.collections.taxonomy:isTagged(key, assert(playlist.hiddenTagId)), "the track left the playlist")
	test.equal(#App.services.collections:playlistTracks(playlist), 0)
	test.equal(App.services.covers.entries[album.id], nil, "the covers service forgot the album")
	test.falsy(fs.exists(coverCache), "the cached cover was removed")

	local cached = LibraryCache.load(folder)
	test.truthy(cached ~= nil, "the library cache was written")
	if cached ~= nil then
		test.equal(#cached.tracks, 1, "the cache no longer has the deleted track")
		test.equal(assert(cached.tracks[1]).path, second.path)
	end
	fs.rmdir(folder)
end)

test.it("moves playback on when the playing track is deleted, and stops when nothing remains", function()
	useXdgDataHome()
	App:init({ scan = false })
	local folder, files, library = taggedLibrary(2)
	useLibrary(App, library)
	local secondFile = assert(files[2])
	local thirdFile = path.join(folder, "song-3.opus")
	local bytes = assert(fs.read(assert(files[1])))
	assert(fs.write(thirdFile, bytes))
	local stat = assert(fs.stat(thirdFile))
	local third = library:add(assert(audio.inspect(thirdFile)), {
		path = thirdFile,
		dir = folder,
		name = "song-3.opus",
		ext = "opus",
		modifyTime = stat.modifyTime
	}, nil)
	library:finish()

	local player = App.services.playback.player
	local audioState = { playing = true }
	player.player = fakeAudio(audioState)
	local tracks = { assert(library.tracks[1]), assert(library.tracks[2]), third }
	player:playTracks(tracks, 1, { source = "album" })
	local playing = assert(player:current())

	App:act({ type = "deleteTrack", id = playing.id })
	App:act({ type = "confirmDeleteTracks" })
	settle()
	local queue = assert(player.queue)
	local nextTrack = assert(tracks[2])
	test.truthy(audioState.playing, "playback went on to the next track")
	test.equal(assert(queue:current()).id, nextTrack.id)
	test.equal(#queue.order, 2)
	test.truthy(fs.exists(secondFile), "the next track's file is still there")

	-- Deleting the album removes both remaining tracks; there is nothing left to advance to.
	App:act({ type = "deleteAlbum", id = assert(library:album(nextTrack.albumId)).id })
	App:act({ type = "confirmDeleteTracks" })
	settle()
	test.falsy(audioState.playing, "playback stopped when the queue was emptied")
	test.equal(player:current(), nil)
	test.equal(#queue.order, 0)
	test.equal(#library.tracks, 0)
	fs.rmdir(folder)
end)

test.it("says when a file cannot reach the trash and will be permanently deleted", function()
	useXdgDataHome()
	App:init({ scan = false })
	local folder, files, library = taggedLibrary(1)
	useLibrary(App, library)
	local file = assert(files[1])
	local track = assert(library.tracks[1])
	local recoverable = trash.recoverable
	trash.recoverable = || -> false
	local ok, err = pcall(function()
		App:act({ type = "deleteTrack", id = track.id })
		local overlay = assert(App:overlay("track_delete"))
		---@cast overlay beat.OverlayInstance<beat.TrackDeleteState>
		test.truthy(assert(overlay.state.lines[1]):find("permanently deleted", 1, true), "the dialog says the deletion is permanent")
		test.equal(overlay.state.lines[3], "This cannot be undone.")
		App:act({ type = "cancelDeleteTracks" })
		test.truthy(fs.isfile(file), "cancelling still keeps the file")
	end)
	trash.recoverable = recoverable
	if not ok then error(err, 0) end
	fs.rmdir(folder)
end)

test.it("deletes every track of an album from its menu", function()
	useXdgDataHome()
	App:init({ scan = false })
	local folder, files, library = taggedLibrary(2)
	useLibrary(App, library)
	local firstFile = assert(files[1])
	local secondFile = assert(files[2])
	local album = assert(library.albums[1])
	App.navigator.page = App.navigator:pageFor({ kind = "album", id = album.id })

	App:act({ type = "deleteAlbum", id = album.id })
	local overlay = assert(App:overlay("track_delete"))
	---@cast overlay beat.OverlayInstance<beat.TrackDeleteState>
	test.equal(overlay.state.kind, "album")
	test.equal(#overlay.state.trackIds, 2)
	test.truthy(assert(overlay.state.lines[1]):find("2 files", 1, true), "the dialog names both files")
	App:act({ type = "confirmDeleteTracks" })
	settle()

	test.falsy(fs.exists(firstFile))
	test.falsy(fs.exists(secondFile))
	test.equal(#library.tracks, 0)
	test.equal(#library.albums, 0)
	test.equal(App.navigator.page.kind, "library", "an open album page leaves when the album is gone")
	if freedesktop then
		local count = 0
		local listed = fs.readdir(path.join(dataDirectory, "Trash/files"))
		if listed ~= nil then
			for _ in listed do count += 1 end
		end
		test.equal(count, 2, "both files are in the trash")
	end
	local cached = LibraryCache.load(folder)
	test.truthy(cached ~= nil and #cached.tracks == 0, "the empty library was saved")
	fs.rmdir(folder)
end)

--- The toasts showing now, by their text.
---@return string[]
local function toastTexts()
	local texts = {}
	for at, toast in ipairs(App.services.toasts.list) do texts[at] = toast.text end
	return texts
end

---@param texts string[]
---@param needle string
---@return string?
local function findText(texts, needle)
	for _, value in ipairs(texts) do
		if value:find(needle, 1, true) ~= nil then return value end
	end
	return nil
end

test.it("takes an album out of the app at once while the file worker is still deleting it", function()
	useXdgDataHome()
	App:init({ scan = false })
	local folder, files, library = taggedLibrary(2)
	useLibrary(App, library)
	local album = assert(library.albums[1])
	App.navigator.page = App.navigator:pageFor({ kind = "album", id = album.id })

	-- A filesystem that has not got round to anything: the worker is handed no job until it is let go.
	fileWorker.hold(true)
	local ok, err = pcall(function()
		App:act({ type = "deleteAlbum", id = album.id })
		App:act({ type = "confirmDeleteTracks" })

		test.equal(#library.tracks, 0, "the library dropped the album's tracks before the disk answered")
		test.equal(#library.albums, 0)
		test.equal(App.navigator.page.kind, "library", "the album page left at once")
		test.truthy(fs.isfile(assert(files[1])) and fs.isfile(assert(files[2])), "the files are still being deleted")
		test.equal(findText(toastTexts(), "Deleted"), nil, "nothing claims the files are gone yet")
		App:tick(1, { width = 1200, height = 720, shouldRedraw = false })
		test.truthy(fs.isfile(assert(files[1])), "a tick does not wait for the worker")
	end)
	fileWorker.hold(false)
	if not ok then error(err, 0) end

	settle()
	test.falsy(fs.exists(assert(files[1])))
	test.falsy(fs.exists(assert(files[2])))
	test.truthy(findText(toastTexts(), "Deleted 2 tracks") ~= nil, "the worker's answer is reported")
	local cached = LibraryCache.load(folder)
	test.truthy(cached ~= nil and #cached.tracks == 0, "the library was saved without the album")
	fs.rmdir(folder)
end)

test.skipIf(not canLock)("puts a track back and names its file when the file could not be deleted", function()
	useXdgDataHome()
	App:init({ scan = false })
	local folder, files, library = taggedLibrary(2)
	useLibrary(App, library)
	local stuckFile = assert(files[1])
	local stuck = assert(library.tracks[1])
	local stuckKey = names.trackKey(stuck)
	local playlist = assert(App.services.collections.taxonomy:addPlaylist("Mix", false))
	App.services.collections.taxonomy:setPlaylistTrack(playlist, stuckKey, true)

	-- A folder the account cannot change: the file can neither be renamed into the trash nor removed.
	local stuckFolder = path.join(folder, "locked")
	fs.mkdirAll(stuckFolder)
	local lockedFile = path.join(stuckFolder, "song-1.opus")
	assert(os.rename(stuckFile, lockedFile))
	stuck.path = lockedFile
	assert(fs.chmod(stuckFolder, 365))

	local ok, err = pcall(function()
		App:act({ type = "deleteAlbum", id = assert(library.albums[1]).id })
		App:act({ type = "confirmDeleteTracks" })
		test.equal(#library.tracks, 0, "both tracks left the library at once")
		settle()

		test.truthy(fs.isfile(lockedFile), "the locked file is still there")
		test.falsy(fs.exists(assert(files[2])), "the other file was deleted")
		test.equal(#library.tracks, 1, "the track whose file stayed came back")
		local back = assert(library.tracks[1])
		test.equal(back.path, lockedFile)
		test.equal(names.trackKey(back), stuckKey, "under the same key, so its tags still find it")
		test.truthy(App.services.collections.taxonomy:isTagged(stuckKey, assert(playlist.hiddenTagId)), "it stays in its playlist")
		local failure = findText(toastTexts(), "Could not delete")
		test.truthy(failure ~= nil and failure:find("song-1.opus", 1, true) ~= nil, "the error toast names the file")
		test.truthy(findText(toastTexts(), "Deleted · ") ~= nil, "and the file that went is reported as deleted")
		test.equal(App.services.storage.asking, nil, "a desktop never asks for permission")
		local cached = LibraryCache.load(folder)
		test.truthy(cached ~= nil and #cached.tracks == 1, "the library saved again with the track back")
	end)
	fs.chmod(stuckFolder, 493)
	if not ok then error(err, 0) end
	fs.rmdir(folder)
end)

--- What the phone's MediaStore bridge would be, answering what a test tells it to.
---@return beat.StorageBridge bridge
---@return string[] sent # The requests, as the Java side would receive them
---@return string[][] answers # Answers to hand back, a kind and its detail each
local function fakeStorage()
	local sent = {}
	local answers = {}
	local bridge = {
		send = function(_, command)
			sent[#sent + 1] = command
			return nil
		end,
		poll = function(_)
			local answer = table.remove(answers, 1)
			if answer == nil then return nil end
			return answer[1], answer[2]
		end
	}
	return bridge, sent, answers
end

--- A library of three tracks where the last two sit in a folder this account cannot change: the
--- files the phone refuses, here refused by the desktop's permissions.
---@return string folder, string ownedFile, string lockedFolder, string[] lockedFiles, beat.Library library
local function partlyLockedLibrary()
	local folder, files, library = taggedLibrary(3)
	local lockedFolder = path.join(folder, "locked")
	fs.mkdirAll(lockedFolder)
	local lockedFiles = {}
	for at = 2, 3 do
		local track = nil
		for _, candidate in ipairs(library.tracks) do
			if candidate.path == files[at] then track = candidate end
		end
		assert(track ~= nil)
		local moved = path.join(lockedFolder, path.basename(track.path))
		assert(os.rename(track.path, moved))
		track.path = moved
		lockedFiles[#lockedFiles + 1] = moved
	end
	assert(fs.chmod(lockedFolder, 365))
	return folder, assert(files[1]), lockedFolder, lockedFiles, library
end

---@param bridge beat.StorageBridge
local function useStorage(bridge)
	App.services.storage.bridge = bridge
end

test.skipIf(not canLock)("asks once for every file the phone refused, and counts them deleted once allowed", function()
	useXdgDataHome()
	App:init({ scan = false })
	local folder, ownedFile, lockedFolder, lockedFiles, library = partlyLockedLibrary()
	useLibrary(App, library)
	local bridge, sent, answers = fakeStorage()
	useStorage(bridge)

	local ok, err = pcall(function()
		App:act({ type = "deleteAlbum", id = assert(library.albums[1]).id })
		App:act({ type = "confirmDeleteTracks" })
		settle()
		test.falsy(fs.exists(ownedFile), "a file beat may delete went without asking")
		test.equal(#sent, 1, "one prompt for the whole deletion")
		test.equal(sent[1], "delete\n" .. table.concat(lockedFiles, "\n"), "naming only the refused files")
		test.equal(#library.tracks, 0, "nothing comes back while the prompt is open")

		-- Allowed: Android deletes the files itself before answering.
		fs.chmod(lockedFolder, 493)
		for _, file in ipairs(lockedFiles) do fs.delete(file) end
		answers[1] = { "approved", "" }
		App:tick(10, { width = 1200, height = 720, shouldRedraw = false })
		settle()

		test.equal(#library.tracks, 0, "the refused tracks stay out of the library")
		test.equal(findText(toastTexts(), "Could not delete"), nil, "no error is shown")
		test.truthy(findText(toastTexts(), "Deleted 3 tracks") ~= nil, "every file is reported as deleted")
		test.equal(#sent, 1, "and nothing was asked again")
		local cached = LibraryCache.load(folder)
		test.truthy(cached ~= nil and #cached.tracks == 0, "the saved library has none of them")
	end)
	fs.chmod(lockedFolder, 493)
	if not ok then error(err, 0) end
	fs.rmdir(folder)
end)

test.skipIf(not canLock)("puts back every refused track when the person denies the prompt", function()
	useXdgDataHome()
	App:init({ scan = false })
	local folder, ownedFile, lockedFolder, lockedFiles, library = partlyLockedLibrary()
	useLibrary(App, library)
	local bridge, sent, answers = fakeStorage()
	useStorage(bridge)

	local ok, err = pcall(function()
		App:act({ type = "deleteAlbum", id = assert(library.albums[1]).id })
		App:act({ type = "confirmDeleteTracks" })
		settle()
		test.equal(#sent, 1)
		answers[1] = { "denied", "" }
		App:tick(10, { width = 1200, height = 720, shouldRedraw = false })
		settle()

		test.falsy(fs.exists(ownedFile), "the file beat could delete is gone")
		for _, file in ipairs(lockedFiles) do test.truthy(fs.isfile(file), "a denied file stays") end
		test.equal(#library.tracks, 2, "both denied tracks are back")
		local backPaths = {}
		for _, track in ipairs(library.tracks) do backPaths[track.path] = true end
		for _, file in ipairs(lockedFiles) do test.truthy(backPaths[file], "under its own file") end
		test.truthy(findText(toastTexts(), "2 tracks not deleted · needs your permission") ~= nil, "the toast says permission is what is missing")
		test.equal(findText(toastTexts(), "Could not delete"), nil, "rather than an error")
		test.truthy(findText(toastTexts(), "Deleted · ") ~= nil, "the file that went is still reported")
		local cached = LibraryCache.load(folder)
		test.truthy(cached ~= nil and #cached.tracks == 2, "the saved library has the denied tracks again")
	end)
	fs.chmod(lockedFolder, 493)
	if not ok then error(err, 0) end
	fs.rmdir(folder)
end)
