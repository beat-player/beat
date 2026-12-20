require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local path = require("path")
local Scanner = require("beat.music.scan")
local Library = require("beat.music.library")

local HERE = (debug.getinfo(1, "S").source:sub(2):match("^(.*)[/\\]") or ".")
local FIXTURES = path.join(HERE, "..", "fixtures")
local TONE = FIXTURES .. "/tone.wav"
local TAGGED = FIXTURES .. "/tagged.flac"
local COVER = FIXTURES .. "/cover.png"

local function tempDir()
	-- Normalized, as the scanner normalizes the root it is given: macOS's TMPDIR ends in a
	-- separator, and a path built from a doubled one is not the path the scan reports.
	local dir = path.normalize(os.tmpname() .. "-beat-scan")
	if type(dir) ~= "string" then error("the scanner's path is not a string") end
	fs.mkdirAll(dir)
	assert(fs.isdir(dir))
	return dir
end

---@param from string
---@param to string
local function copy(from, to)
	assert(fs.copy(from, to))
end

local function scanAll(root)
	local scanner = Scanner.new(root)
	local rounds = 0

	while not scanner:isDone() do
		scanner:step(0.05, os.clock)
		rounds = rounds + 1
		test.less(rounds, 10000, "the scan finished")
	end

	return scanner
end

local function removeTree(root)
	local iterator = fs.readdir(root)
	if iterator ~= nil then
		for entry in iterator do
			local child = path.join(root, entry.name)
			if entry.type == "dir" then
				removeTree(child)
			else
				fs.delete(child)
			end
		end
	end
	fs.rmdir(root)
end

---@param library beat.Library
---@param title string
local function albumNamed(library, title)
	for _, album in ipairs(library.albums) do
		if album.title == title then return album end
	end
	error("no album named " .. title)
end

test.it("enumerates a tree without inspecting the files", function()
	local root = tempDir()
	local first = path.join(root, "Artist", "Album")
	local second = path.join(root, "Other")
	fs.mkdirAll(first)
	fs.mkdirAll(second)
	copy(TONE, path.join(first, "01 tone.wav"))
	copy(TAGGED, path.join(first, "02 tagged.flac"))
	copy(TONE, path.join(second, "03 tone.wav"))
	copy(COVER, path.join(first, "cover.png"))

	local scanner = Scanner.new(root)
	local rounds = 0
	while scanner.phase == "enumerate" do
		scanner:enumerateStep(0.05, os.clock)
		rounds = rounds + 1
		test.less(rounds, 10000, "the walk finished")
	end

	---@type { path: string, cover: string? }[]
	local entries = scanner:entries()
	test.equal(#entries, 3, "every audio file is in the manifest")
	test.equal(scanner.trackCount, 0, "nothing was inspected")

	local covered = false
	for _, entry in ipairs(entries) do
		if entry.path == path.join(first, "01 tone.wav") then
			test.equal(entry.cover, path.join(first, "cover.png"))
			covered = true
		end
	end
	test.truthy(covered, "the folder cover is carried in the manifest")

	removeTree(root)
end)

test.it("scans folders, groups albums, reads the cover beside them", function()
	local root = tempDir()
	local albumDir = path.join(root, "Mira Vale", "Night Drive")
	fs.mkdirAll(albumDir)
	assert(fs.isdir(albumDir))
	copy(TONE, path.join(albumDir, "01 Night Drive.wav"))
	copy(TONE, path.join(albumDir, "02 Afterglow.wav"))
	copy(COVER, path.join(albumDir, "cover.png"))

	local otherDir = path.join(root, "Various", "Compilation")
	fs.mkdirAll(otherDir)
	assert(fs.isdir(otherDir))
	copy(TONE, path.join(otherDir, "03 Guest.wav"))
	copy(TAGGED, path.join(otherDir, "04 Tagged.flac"))

	local hidden = path.join(root, ".hidden")
	fs.mkdirAll(hidden)
	assert(fs.isdir(hidden))
	copy(TONE, path.join(hidden, "secret.wav"))
	fs.write(path.join(root, "notes.txt"), "not music")

	local scanner = scanAll(root)
	local library = assert(scanner.library)

	test.equal(#library.tracks, 4, "four playable files")
	test.equal(#library.albums, 4, "each file with no album tag is its own album")
	test.equal(scanner:progress().phase, "done")
	test.truthy(library.ready)

	local night = assert(albumNamed(library, "Night Drive"))
	test.truthy(night, "a file with no album tag is a single named after its title")
	test.equal(#night.tracks, 1)
	test.truthy(night.single)
	test.equal(night.tracks[1].title, "Night Drive", "the track number is stripped from the name")
	test.falsy(night.coverPath, "a single does not take the picture beside it")
	test.equal(night.artist, "Unknown Artist", "no folder names its artist")

	local afterglow = assert(albumNamed(library, "Afterglow"))
	test.truthy(afterglow, "the other file in the folder is a single of its own")
	test.equal(#afterglow.tracks, 1)

	local guest = assert(albumNamed(library, "Guest"))
	test.truthy(guest)
	test.equal(#guest.tracks, 1)

	local tagged = assert(albumNamed(library, "Flac Album"))
	test.truthy(tagged)
	test.equal(tagged.tracks[1].title, "Flac Title")
	test.truthy(tagged.tracks[1].hasPicture)

	test.equal(#library:recentlyAdded(2), 2, "the newest albums are the scan's own order")
	test.falsy(assert(library.tracks[1]).path:find("/.hidden/", 1, true), "hidden folders are skipped")

	removeTree(root)
end)

test.it("scans without building the worker a second library", function()
	local root = tempDir()
	copy(TONE, path.join(root, "one.wav"))

	local seen = 0
	local scanner = Scanner.new(root, { library = false })
	scanner.onTrack = function() seen = seen + 1 end

	while not scanner:isDone() do
		scanner:step(0.05, os.clock)
	end

	test.falsy(scanner.library, "the worker does not keep every track twice")
	test.equal(seen, 1, "it still reports every inspected track")
	test.equal(scanner:progress().tracks, 1)

	removeTree(root)
end)

test.it("cancels without finishing the library", function()
	local root = tempDir()
	copy(TONE, path.join(root, "one.wav"))

	local scanner = Scanner.new(root)
	scanner:cancel()
	test.truthy(scanner:isDone())
	test.equal(scanner:progress().phase, "cancelled")
	test.falsy(scanner:step(0.1, os.clock))

	removeTree(root)
end)

test.it("reports a corrupt file and keeps scanning", function()
	local root = tempDir()
	fs.write(path.join(root, "broken.flac"), "not a flac")
	copy(TONE, path.join(root, "good.wav"))

	local scanner = scanAll(root)
	local library = assert(scanner.library)
	test.equal(#library.tracks, 1)
	test.equal(scanner.skipped, 1)
	test.equal(#scanner.errors, 1)
	test.includes(assert(scanner.errors[1]).path, "broken.flac")

	removeTree(root)
end)

---@param root string
---@param prefix string?
---@param into string[]?
local function listing(root, prefix, into)
	local base = prefix or ""
	local collected = into or {}
	local iterator = fs.readdir(root)
	if iterator == nil then return collected end
	for entry in iterator do
		local name = base .. entry.name
		if entry.type == "dir" then
			listing(path.join(root, entry.name), name .. "/", collected)
		else
			collected[#collected + 1] = name
		end
	end
	return collected
end

test.it("writes nothing into the library it scans", function()
	local root = tempDir()
	local dir = path.join(root, "Mira Vale", "Night Drive")
	fs.mkdirAll(dir)
	assert(fs.isdir(dir))
	copy(TONE, path.join(dir, "01 Night Drive.wav"))

	local before = listing(root)
	table.sort(before)
	scanAll(root)
	local after = listing(root)
	table.sort(after)

	test.equal(#after, #before)
	for at, name in ipairs(before) do test.equal(after[at], name) end

	removeTree(root)
end)

test.it("searches titles, albums and artists", function()
	local root = tempDir()
	local dir = path.join(root, "Mira Vale", "Night Drive")
	fs.mkdirAll(dir)
	assert(fs.isdir(dir))
	copy(TONE, path.join(dir, "01 Night Drive.wav"))

	local library = assert(scanAll(root).library)
	local albums, _, tracks = library:search("night")

	test.equal(#albums, 1)
	test.equal(#tracks, 1)
	test.equal(assert(albums[1]).title, "Night Drive")
	test.equal(assert(tracks[1]).title, "Night Drive")

	local _, foundArtists = library:search("unknown")
	test.equal(#foundArtists, 1, "the file that names no artist is filed under Unknown Artist")
	test.equal(assert(foundArtists[1]).name, "Unknown Artist")
	test.equal(assert(albums[1]).artistId, assert(foundArtists[1]).id)
	test.equal(assert(tracks[1]).artistId, foundArtists[1].id)

	local _, folderArtists = library:search("mira")
	test.equal(#folderArtists, 0, "a folder name is not an artist")

	local none = library:search("nothing here")
	test.equal(#none, 0)

	removeTree(root)
end)

test.it("files two files with no album tag as two singles", function()
	local library = Library.new("/singles")
	local function add(dir, title, artist)
		library:add(
			{
				format = "FLAC",
				sampleRate = 44100,
				channels = 2,
				duration = 120,
				hasPicture = false,
				tags = { title = title, artist = artist }
			},
			{ path = dir .. "/" .. title .. ".flac", dir = dir, name = title .. ".flac", ext = "flac" },
			dir .. "/folder.jpg"
		)
	end
	add("/singles/one", "Same Title", "Artist One")
	add("/singles/two", "Same Title", "Artist One")
	add("/singles/three", "Loose", nil)
	library:finish()

	test.equal(#library.albums, 3, "each single is its own album, even sharing a title")
	for _, album in ipairs(library.albums) do
		test.truthy(album.single, "the album is a single")
		test.equal(album.title, album.tracks[1].title, "named after its track")
		test.falsy(album.coverPath, "a single does not take the picture beside it")
	end

	local loose = assert(albumNamed(library, "Loose"))
	test.equal(loose.tracks[1].artist, "Unknown Artist")
	test.equal(loose.artist, "Unknown Artist")
end)
