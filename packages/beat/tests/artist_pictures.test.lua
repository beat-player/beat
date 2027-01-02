-- A picture of one's own for an artist: kept in beat's folder, shown wherever they are, there after a rescan and a restart, in a
-- backup, and gone when their first cover is chosen again.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local path = require("path")
local threading = require("threading")
local image = require("image")
local wonderland = require("wonderland")
local paths = require("beat.paths")
local artworkCache = require("beat.music.artwork_cache")
local Library = require("beat.music.library")
local App = require("beat.app")

local folder = os.tmpname() .. "-beat-artists"
os.remove(folder)
fs.mkdirAll(folder)
local realDirectory = paths.directory
paths.directory = || -> folder
test.afterAll(function()
	paths.directory = realDirectory
	fs.rmdir(folder)
end)
test.afterEach(function()
	if App.services ~= nil then App.services.playback.player:close() end
	fs.rmdir(folder .. "/artists")
end)

---@param name string
---@param r number
local function picture(name, r, g, b, width)
	local file = folder .. "/" .. name
	local made = image.new(width or 40, 30, 4)
	made:fill(r, g, b, 255)
	assert(fs.write(file, assert(made:encode("png"))))
	made:close()
	return file
end

local function library()
	local made = Library.new("/beat-fixtures")
	for at = 1, 3 do
		local cache = image.new(32, 32, 4)
		cache:fill(at * 60, 20, 20, 255)
		local cover = assert(artworkCache.write(folder .. "/cover" .. at .. ".jpg", cache))
		local dir = "/beat-fixtures/" .. at
		made:add({ format = "FLAC", sampleRate = 44100, channels = 2, duration = 60, hasPicture = true, tags = { title = "Song", artist = "Somebody", album = "Album " .. at, albumArtist = "Somebody", track = 1 } },
			{ path = dir .. "/1.flac", dir = dir, name = "1.flac", ext = "flac" }, nil, cover)
	end
	made:finish()
	return made
end

local function start()
	App:init({ scan = false })
	App.services.settings.values.root = "/beat-fixtures"
	App.services.library.current = library()
	App.services.scan.job = nil
	return App.services.artistPictures, assert(App.services.library.current.artists[1])
end

local function settle()
	local deadline = wonderland.time.now() + 10
	while #App.services.artistPictures.jobs > 0 and wonderland.time.now() < deadline do
		App.services.artistPictures:step()
		threading.sleep(2)
	end
	test.equal(#App.services.artistPictures.jobs, 0)
end

local function colourOf(file)
	local made = assert(image.load(file, { channels = 4 }))
	local pixels = require("ffi").cast("uint8_t*", made.pixels)
	local r, g, b, width, height = pixels[0], pixels[1], pixels[2], made.width, made.height
	made:close()
	return r, g, b, width, height
end

test.it("an image of one's own is the artist's picture, also after a rescan and a restart, until the first cover is chosen", function()
	local pictures, artist = start()
	test.equal(pictures:of(artist), artist.albums[1])
	local source = picture("me.png", 10, 220, 30, 80)
	App:act({ type = "open", overlay = "artist_picture", id = artist.id })
	App:act({ type = "coverPicked", path = source })
	App:act({ type = "artistPictureSave", custom = true })
	test.equal(App:overlay("artist_picture"), nil)
	settle()
	local own = assert(pictures:own(artist))
	test.equal(pictures:of(artist), own)
	local _, g, _, width, height = colourOf(assert(own.coverCache))
	test.truthy(g > 180)
	test.equal(width, height, "it is cut to a square")
	-- The file that was chosen is not needed any more.
	fs.delete(source)
	App.services.library.current = library()
	test.truthy(pictures:own(assert(App.services.library.current.artists[1])), "a rescan keeps it")
	App.services.playback.player:close()
	pictures, artist = start()
	test.truthy(pictures:own(artist), "and a restart")

	App:act({ type = "open", overlay = "artist_picture", id = artist.id })
	App:act({ type = "artistPictureChoice", custom = true, at = 1 })
	App:act({ type = "artistPictureSave", custom = true })
	settle()
	test.equal(pictures:of(artist), artist.albums[1])
	test.falsy(fs.exists(own.coverCache))
end)

test.it("another cover of theirs can be chosen, a second choice is another picture, and nothing is written without one", function()
	local pictures, artist = start()
	local function choose(at)
		App:act({ type = "open", overlay = "artist_picture", id = artist.id })
		if at ~= nil then App:act({ type = "artistPictureChoice", custom = true, at = at }) end
		App:act({ type = "artistPictureSave", custom = true })
	end
	choose(nil)
	choose(1)
	test.equal(#pictures.jobs, 0)
	choose(3)
	settle()
	local first = assert(pictures:own(artist))
	test.truthy(math.abs(colourOf(first.coverCache) - 180) < 12)
	choose(2)
	settle()
	local second = assert(pictures:own(artist))
	test.truthy(math.abs(colourOf(second.coverCache) - 120) < 12)
	test.truthy(second.id ~= first.id, "so that what was drawn of the first is not drawn again")
	-- A last one before it is done is the one that stays, and going back in the same moment too.
	choose(3)
	App:act({ type = "artistPicture", id = artist.id })
	settle()
	test.equal(pictures:own(artist), nil)
end)

test.it("what is no picture is refused, and a broken one leaves what there was", function()
	local pictures, artist = start()
	local file = folder .. "/words.png"
	assert(fs.write(file, "only words"))
	App:act({ type = "open", overlay = "artist_picture", id = artist.id })
	App:act({ type = "coverPicked", path = file })
	local overlay = assert(App:overlay("artist_picture"))
	test.truthy(overlay.state.error)
	test.equal(overlay.state.path, nil)
	App:act({ type = "dismiss" })
	assert(fs.write(file, "\137PNG\r\n\26\nbroken"))
	App:act({ type = "artistPicture", id = artist.id, path = file })
	settle()
	test.equal(pictures:own(artist), nil)
	test.truthy(#App.services.toasts.list > 0)
end)

test.it("an image dropped on the page of an artist is offered, and replaces the one that is being looked at", function()
	local _, artist = start()
	App.navigator.page = App.navigator:pageFor({ kind = "artist", id = artist.id })
	local one, two = picture("one.png", 1, 2, 3), picture("two.png", 3, 2, 1)
	App:event({ name = "fileDrop", paths = { one } })
	local overlay = assert(App:overlay("artist_picture"))
	test.equal(overlay.state.path, one)
	App:event({ name = "fileDrop", paths = { two } })
	test.equal(App:overlay("artist_picture"), overlay)
	test.equal(overlay.state.path, two)
end)

test.it("the pictures are in a backup, which an older beat is told not to read", function()
	local archive = require("beat.app.services.backup.archive")
	local from = folder .. "/from"
	fs.mkdirAll(from .. "/artists")
	fs.write(from .. "/settings.json", "{}")
	local options = { beat = "1", platform = "test", created = "now", plugins = false }
	local target = folder .. "/a.zip"
	assert(archive.export(from, target, options))
	test.equal(assert(archive.check(assert(archive.read(target, from)))).manifest.version, 1)
	fs.write(from .. "/artists/00ff.jpg", "picture")
	fs.write(from .. "/artists/notes.txt", "no")
	assert(archive.export(from, target, options))
	local contents = assert(archive.check(assert(archive.read(target, from))))
	test.equal(contents.manifest.version, 2)
	test.equal(contents.files["artists/00ff.jpg"], "picture")
	test.equal(contents.files["artists/notes.txt"], nil)
	test.falsy(archive.allowed("artists/../settings.jpg"))
	fs.rmdir(from)
end)
