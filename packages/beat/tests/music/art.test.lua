require("tests.support.sandbox")
local test = require("lde-test")
local ffi = require("ffi")
local fs = require("fs")
local path = require("path")
local image = require("image")
local Library = require("beat.music.library")
local artwork = require("beat.music.artwork")

local function solid(width, height, r, g, b)
	local picture = image.new(width, height, 4)
	picture:fill(r, g, b, 255)
	return picture
end

test.it("fits a cover to a square by cropping its long side", function()
	local source = solid(200, 100, 255, 0, 0)
	local fitted = artwork.fit(source, 64)

	test.equal(fitted.width, 64)
	test.equal(fitted.height, 64)

	local r, g, b = artwork.dominant(fitted)
	test.truthy(r > 0.95, "the redness survives the downscale")
	test.truthy(g < 0.05)
	test.truthy(b < 0.05)

	fitted:close()
	source:close()
end)

test.it("copies a cropped square one row at a time", function()
	local source = image.new(4, 2, 4)
	local pixels = ffi.cast("uint8_t*", source.pixels)
	for y = 0, 1 do
		for x = 0, 3 do
			local at = (y * 4 + x) * 4
			pixels[at], pixels[at + 1], pixels[at + 2], pixels[at + 3] = x + 1, y + 1, 0, 255
		end
	end

	local fitted = artwork.fit(source, 2)
	local out = ffi.cast("uint8_t*", fitted.pixels)

	-- The crop starts at x=1, so the second output row starts at the source's x=1 again. A
	-- contiguous copy would have carried on from the previous row and put x=0 there.
	test.equal(out[8], 2)
	test.equal(out[12], 3)

	fitted:close()
	source:close()
end)

test.it("crops a source one pixel wider than it is tall without shifting rows", function()
	for _, shape in ipairs({ { 3, 2 }, { 501, 500 } }) do
		local width, height = shape[1], shape[2]
		local source = image.new(width, height, 4)
		local pixels = ffi.cast("uint8_t*", source.pixels)
		for y = 0, height - 1 do
			for x = 0, width - 1 do
				local at = (y * width + x) * 4
				pixels[at] = x % 256
				pixels[at + 1] = math.floor(x / 256)
				pixels[at + 2] = y % 256
				pixels[at + 3] = math.floor(y / 256)
			end
		end

		local fitted = artwork.fit(source, 512)
		test.equal(fitted.width, height)
		test.equal(fitted.height, height)

		local out = ffi.cast("uint8_t*", fitted.pixels)
		local mismatches = 0
		for y = 0, height - 1 do
			for x = 0, height - 1 do
				local at = (y * height + x) * 4
				if out[at] ~= x % 256 or out[at + 1] ~= math.floor(x / 256)
					or out[at + 2] ~= y % 256 or out[at + 3] ~= math.floor(y / 256) then
					mismatches += 1
				end
			end
		end
		test.equal(mismatches, 0, "every cropped pixel is the source's own")

		fitted:close()
		source:close()
	end
end)

test.it("fits pictures with one or two channels by their samples", function()
	local grey = image.new(3, 2, 1)
	local greyPixels = ffi.cast("uint8_t*", grey.pixels)
	for y = 0, 1 do
		for x = 0, 2 do
			greyPixels[y * 3 + x] = 40 + y * 40 + x * 10
		end
	end

	local fittedGrey = artwork.fit(grey, 2)
	local greyOut = ffi.cast("uint8_t*", fittedGrey.pixels)
	---@type number[]
	local expectedGrey = { 40, 50, 80, 90 }
	for index = 0, 3 do
		local at = index * 4
		local value = assert(expectedGrey[index + 1])
		test.equal(greyOut[at], value)
		test.equal(greyOut[at + 1], value)
		test.equal(greyOut[at + 2], value)
		test.equal(greyOut[at + 3], 255)
	end
	fittedGrey:close()
	grey:close()

	local greyAlpha = image.new(3, 2, 2)
	local greyAlphaPixels = ffi.cast("uint8_t*", greyAlpha.pixels)
	for y = 0, 1 do
		for x = 0, 2 do
			local at = (y * 3 + x) * 2
			greyAlphaPixels[at] = 60 + y * 30 + x * 10
			greyAlphaPixels[at + 1] = 200 - (x * 10 + y * 20)
		end
	end

	local fittedGreyAlpha = artwork.fit(greyAlpha, 2)
	local greyAlphaOut = ffi.cast("uint8_t*", fittedGreyAlpha.pixels)
	---@type number[][]
	local expectedGreyAlpha = { { 60, 200 }, { 70, 190 }, { 90, 180 }, { 100, 170 } }
	for index = 0, 3 do
		local at = index * 4
		local expected = assert(expectedGreyAlpha[index + 1])
		local value = assert(expected[1])
		local alpha = assert(expected[2])
		test.equal(greyAlphaOut[at], value)
		test.equal(greyAlphaOut[at + 1], value)
		test.equal(greyAlphaOut[at + 2], value)
		test.equal(greyAlphaOut[at + 3], alpha)
	end
	fittedGreyAlpha:close()
	greyAlpha:close()
end)

test.it("never upscales a small cover", function()
	local source = solid(32, 48, 0, 200, 0)
	local fitted = artwork.fit(source, 512)

	test.equal(fitted.width, 32, "the short side is the square")
	test.equal(fitted.height, 32)

	fitted:close()
	source:close()
end)

test.it("returns a dominant colour from the pixels, not the average of black borders", function()
	local source = solid(80, 80, 20, 40, 200)
	local r, g, b = artwork.dominant(source)

	test.truthy(r < 0.15)
	test.truthy(g > 0.1 and g < 0.25)
	test.truthy(b > 0.7)

	source:close()
end)

test.it("remembers a cover by its vivid colour rather than its most common one", function()
	local source = solid(80, 80, 120, 118, 122)
	local pixels = ffi.cast("uint8_t*", source.pixels)
	for y = 30, 49 do
		for x = 0, 79 do
			local at = (y * 80 + x) * source.channels
			pixels[at], pixels[at + 1], pixels[at + 2] = 220, 30, 20
		end
	end
	local r, g, b = artwork.vivid(source):match("^#(%x%x)(%x%x)(%x%x)$")
	test.greater(tonumber(r, 16) or 0, 200)
	test.less(tonumber(g, 16) or 0, 170)
	test.less(tonumber(b, 16) or 0, 170)
	source:close()

	local grey = solid(80, 80, 90, 92, 91)
	test.equal(artwork.vivid(grey), "#ffffff", "and one with no colour is white")
	grey:close()
end)

test.it("averages pictures with one or two channels by their grey samples", function()
	local expected = 130 / 255

	local grey = image.new(4, 4, 1)
	local greyPixels = ffi.cast("uint8_t*", grey.pixels)
	for y = 0, 3 do
		for x = 0, 3 do
			greyPixels[y * 4 + x] = (x + y) % 2 == 0 and 80 or 180
		end
	end
	local r, g, b = artwork.dominant(grey)
	test.truthy(math.abs(r - expected) < 1e-9)
	test.truthy(math.abs(g - expected) < 1e-9)
	test.truthy(math.abs(b - expected) < 1e-9)
	grey:close()

	local greyAlpha = image.new(4, 4, 2)
	local greyAlphaPixels = ffi.cast("uint8_t*", greyAlpha.pixels)
	for y = 0, 3 do
		for x = 0, 3 do
			local at = (y * 4 + x) * 2
			greyAlphaPixels[at] = (x + y) % 2 == 0 and 80 or 180
			greyAlphaPixels[at + 1] = x % 2 == 0 and 10 or 240
		end
	end
	r, g, b = artwork.dominant(greyAlpha)
	test.truthy(math.abs(r - expected) < 1e-9)
	test.truthy(math.abs(g - expected) < 1e-9)
	test.truthy(math.abs(b - expected) < 1e-9)
	greyAlpha:close()
end)

test.it("converts a non-four-channel decode in forAlbum", function()
	local picture = image.new(4, 4, 1)
	local pixels = ffi.cast("uint8_t*", picture.pixels)
	for index = 0, 15 do
		pixels[index] = 20 + index * 5
	end

	local savedImage = package.loaded["image"]
	local savedArtwork = package.loaded["beat.music.artwork"]
	package.loaded["image"] = setmetatable({
		load = function() return picture, nil end,
	}, { __index = image })
	package.loaded["beat.music.artwork"] = nil

	local fresh = require("beat.music.artwork")
	package.loaded["image"] = savedImage
	package.loaded["beat.music.artwork"] = savedArtwork

	local album = { coverCache = "/unused" } --[[@as beat.Album]]
	local fitted = fresh.forAlbum(album, 16)
	test.truthy(fitted ~= nil)
	if fitted ~= nil then
		test.equal(fitted.channels, 4)
		local out = ffi.cast("uint8_t*", fitted.pixels)
		test.equal(out[0], 20)
		test.equal(out[1], 20)
		test.equal(out[2], 20)
		test.equal(out[3], 255)
		local last = 16 * 4 - 4
		test.equal(out[last], 95)
		test.equal(out[last + 1], 95)
		test.equal(out[last + 2], 95)
		test.equal(out[last + 3], 255)
		fitted:close()
	end
	picture:close()
end)

test.it("uses the picture inside a track for its album cover", function()
	local audio = require("treble.audio")
	local path = require("path")
	local here = (debug.getinfo(1, "S").source:sub(2):match("^(.*)[/\\]") or ".")
	local file = path.join(here, "..", "fixtures", "tagged.flac")
	local info = assert(audio.inspect(file))
	test.truthy(info.hasPicture)

	local library = Library.new("/tmp")
	library:add(info, { path = file, dir = here, name = "tagged.flac", ext = "flac" })
	library:finish()
	local album = assert(library.albums[1])
	local coverTrack = assert(assert(album).coverTrack)
	test.equal(coverTrack.path, file)

	local cache = assert(artwork.cacheCover({ path = file, hasPicture = true, modified = 1 }, 128, "/beat-art-test"))
	album.coverCache = cache

	local fitted, colour = artwork.forAlbum(album, 128)
	test.truthy(fitted ~= nil)
	test.truthy(colour ~= nil)
	if fitted ~= nil then
		test.truthy(fitted.width > 0)
		test.equal(fitted.width, fitted.height)
		fitted:close()
	end
end)

test.it("makes a cached cover again when its file was deleted", function()
	local dir = os.tmpname() .. "-beat-art-rewrite"
	fs.mkdirAll(dir)
	local cover = path.join(dir, "cover.png")
	local picture = solid(80, 40, 10, 120, 200)
	test.truthy(fs.write(cover, assert(picture:encode("png"))))
	picture:close()

	local file = path.join(dir, "cache", "cover.jpg")
	---@type table
	local album = {
		id = 1,
		key = "Album\0Artist",
		title = "Album",
		artist = "Artist",
		tracks = { { path = path.join(dir, "1.flac"), modified = 7 } },
		coverPath = cover,
		coverCache = file,
		modified = 7
	}

	local gone, _, err = artwork.forAlbum(album, 32)
	test.equal(gone, nil, "a cleaned cache has nothing to load: " .. tostring(err))

	local source = assert(artwork.source(album))
	local remade, _, remakeErr = artwork.forAlbum(album, 32, source)
	test.truthy(remade ~= nil, "the cover is made again from its source: " .. tostring(remakeErr))
	if remade ~= nil then remade:close() end
	test.truthy(fs.isfile(file), "the cover is written where the album names it")

	local fitted = artwork.forAlbum(album, 32)
	test.truthy(fitted ~= nil, "the remade cache loads again")
	if fitted ~= nil then
		test.equal(fitted.width, fitted.height)
		fitted:close()
	end

	fs.rmdir(dir)
end)

test.it("names the track with the picture, or the picture beside the tracks, as an album's source", function()
	local track = { path = "/music/a.flac", hasPicture = true, modified = 5 }
	---@type table
	local withTrack = { coverTrack = track, coverPath = nil, tracks = { track } }
	local embedded = artwork.source(withTrack)
	test.truthy(embedded ~= nil)
	test.equal(embedded.path, "/music/a.flac")
	test.equal(embedded.hasPicture, true)

	---@type table
	local withFolder = {
		coverPath = "/music/cover.jpg",
		modified = 9,
		tracks = { { path = "/music/b.flac", modified = 9 } }
	}
	local folder = artwork.source(withFolder)
	test.truthy(folder ~= nil)
	test.equal(folder.coverPath, "/music/cover.jpg")
	test.equal(folder.hasPicture, false)
	test.equal(folder.path, "/music/b.flac")

	---@type table
	local empty = { tracks = {} }
	test.equal(artwork.source(empty), nil, "an album with no picture has no source")
end)

test.it("does not read the music folder when an album has no cached cover", function()
	local album = { id = 1, key = "Album\0Artist", title = "Album", artist = "Artist", artistId = 1, tracks = {}, duration = 0, trackCount = 0, coverPath = "/definitely/not/a/real/cover.png", coverCache = nil, modified = 0, hash = "hash" }

	local fitted, colour, err = artwork.forAlbum(album, 128)
	test.equal(fitted, nil)
	test.equal(colour, nil)
	test.equal(err, "cover has not been cached yet")
end)

test.it("reports when an album gains its first cached cover", function()
	local library = Library.new("/tmp/cache-test")
	local info = { format = "WAV", sampleRate = 44100, channels = 2, duration = 10, hasPicture = false, tags = { title = "One", artist = "Artist", album = "Album", albumArtist = "Artist" } }

	local first, gained = library:add(info, { path = "/tmp/cache-test/1.wav", dir = "/tmp/cache-test", name = "1.wav", ext = "wav" })
	test.falsy(gained)
	test.equal(first.albumId, 1)

	local second, gainedAgain = library:add(info, { path = "/tmp/cache-test/2.wav", dir = "/tmp/cache-test", name = "2.wav", ext = "wav" }, nil, "/tmp/cover.jpg")
	test.truthy(gainedAgain)
	test.equal(second.albumId, first.albumId)
	test.equal(assert(library.albums[1]).coverCache, "/tmp/cover.jpg")
end)

test.it("reads the picture in the music for one that is looked at by itself", function()
	local coverPixels = require("beat.music.cover_pixels")
	local dir = os.tmpname() .. "-beat-art-original"
	fs.mkdirAll(dir)
	local function picture(side)
		local made = solid(side, side, 10, 120, 200)
		local bytes = assert(made:encode("png"))
		made:close()
		return bytes
	end
	local cached, original = dir .. "/cached.png", dir .. "/cover.png"
	assert(fs.write(cached, picture(32)))
	assert(fs.write(original, picture(90)))
	local source = { path = original, hasPicture = false, coverPath = original }

	local function side(from, isOriginal)
		local width, _, address = coverPixels.decode(cached, 64, from, isOriginal)
		coverPixels.free(address)
		return width
	end
	test.equal(side(source, false), 32, "a page has the cached one")
	test.equal(side(source, true), 64, "which this is not, up to the size a texture may have")
	-- The music may be on a drive that is not there now.
	fs.delete(original)
	test.equal(side(source, true), 32)
	fs.rmdir(dir)
end)
