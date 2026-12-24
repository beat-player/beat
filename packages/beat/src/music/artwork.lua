-- Artwork: the decoded picture, a square copy small enough for a texture, and the colour it is
-- mostly made of. A cover arrives at whatever size the tagger put in the file; a screen needs a
-- few hundred pixels of it. This is the one place that knows both.
local ffi = require("ffi")
local image = require("image")
local fs = require("fs")
local artworkCache = require("beat.music.artwork_cache")

-- The image module's class does not declare the functions it exports, so a read of one is an
-- optional function; these are the ones this file uses, checked once where the module is loaded.
---@type fun(data: string, options: image.DecodeOptions?): image.Image?, string?
local decodeImage = assert(image.decode)
---@type fun(path: string, options: image.DecodeOptions?): image.Image?, string?
local loadImage = assert(image.load)
---@type fun(width: number, height: number, channels: number?, pixels: ffi.cdata*?): image.Image
local newImage = assert(image.new)
---@type fun(data: string, path: string?): image.Info?, string?
local probeImage = assert(image.probe)

local artwork = {}

--- The side every cached cover is written at. A screen asks for a little less and is handed this
--- square as it is, and a cover made again after the cache was cleaned is made at this side too:
--- the file is then exactly the one every screen was expecting, whatever size asked for it.
artwork.CACHE_SIZE = 512

local u8 = ffi.typeof("uint8_t*")

---@param picture treble.Tags.Picture
---@return image.Image?
---@return string?
function artwork.decode(picture)
	return decodeImage(picture.data, { channels = 4 })
end

---@param bytes string
---@return image.Image?
---@return string?
function artwork.decodePNG(bytes)
	return decodeImage(bytes, { channels = 4 })
end

---@param path string
---@return image.Image?
---@return string?
function artwork.load(path)
	return loadImage(path, { channels = 4 })
end

--- A square, centred copy no larger than `maxSide`. The source keeps its aspect ratio by being
--- cropped, which is what a cover grid wants: letterboxed art reads as a mistake.
---@param source image.Image
---@param maxSide number
---@return image.Image
function artwork.fit(source, maxSide)
	local side = math.min(source.width, source.height)
	local target = math.min(maxSide, side)
	local left = math.floor((source.width - side) / 2)
	local top = math.floor((source.height - side) / 2)
	local channels = source.channels
	local from = ffi.cast(u8, source.pixels)
	local result = newImage(target, target, 4)
	local into = ffi.cast(u8, result.pixels)

	if target == side and channels == 4 then
		if source.width == side then
			-- The scan worker's cached covers are square, so the crop is the whole picture and
			-- every row is the picture one after another: one copy rather than one per row.
			ffi.copy(into, from + top * source.width * 4, side * side * 4)
		else
			-- A cropped side is still a window of a wider source: copying it as one run would take
			-- the row after the crop from wherever the previous row left off. Each row is copied
			-- from its own start instead.
			for row = 0, side - 1 do
				ffi.copy(into + row * side * 4, from + ((top + row) * source.width + left) * 4, side * 4)
			end
		end
		return result
	end

	-- Every cover the window decodes has four channels, so the sample loop below walks the
	-- source with a four channel stride rather than multiplying every sample by a stride that
	-- is the same for the whole picture. The generic loop stays for a caller handing over a
	-- narrower picture.
	local width = source.width
	local width4 = width * 4
	local four = channels == 4

	for y = 0, target - 1 do
		local y0 = top + math.floor(y * side / target)
		local y1 = top + math.floor((y + 1) * side / target)
		if y1 <= y0 then y1 = y0 + 1 end

		for x = 0, target - 1 do
			local x0 = left + math.floor(x * side / target)
			local x1 = left + math.floor((x + 1) * side / target)
			if x1 <= x0 then x1 = x0 + 1 end

			local r, g, b, a = 0, 0, 0, 0
			local count = 0
			-- A 3000-pixel cover down to a 160-pixel card would average hundreds of source
			-- pixels per destination pixel in Lua. Sixteen samples per cell is plenty once
			-- the texture is sampled linearly, and it keeps a cover from stalling a frame.
			local stepX = math.max(1, math.floor((x1 - x0) / 4))
			local stepY = math.max(1, math.floor((y1 - y0) / 4))

			if four then
				local advance = stepX * 4
				local sy = y0
				while sy < y1 do
					local row = sy * width4 + x0 * 4
					local stop = sy * width4 + x1 * 4
					while row < stop do
						r += from[row]
						g += from[row + 1]
						b += from[row + 2]
						a += from[row + 3]
						count += 1
						row += advance
					end
					sy += stepY
				end
			elseif channels == 1 then
				for sy = y0, y1 - 1, stepY do
					local row = sy * width
					for sx = x0, x1 - 1, stepX do
						local grey = from[row + sx]
						r += grey
						g += grey
						b += grey
						a += 255
						count += 1
					end
				end
			elseif channels == 2 then
				for sy = y0, y1 - 1, stepY do
					local row = sy * width
					for sx = x0, x1 - 1, stepX do
						local at = (row + sx) * 2
						local grey = from[at]
						r += grey
						g += grey
						b += grey
						a += from[at + 1]
						count += 1
					end
				end
			else
				-- Three channels: colour without alpha.
				for sy = y0, y1 - 1, stepY do
					local row = sy * width
					for sx = x0, x1 - 1, stepX do
						local at = (row + sx) * 3
						r += from[at]
						g += from[at + 1]
						b += from[at + 2]
						a += 255
						count += 1
					end
				end
			end

			local at = (y * target + x) * 4
			into[at] = math.floor(r / count + 0.5)
			into[at + 1] = math.floor(g / count + 0.5)
			into[at + 2] = math.floor(b / count + 0.5)
			into[at + 3] = math.floor(a / count + 0.5)
		end
	end

	return result
end

--- The colour an album page tints itself with, as channels from zero to one. Sampling a small
--- square rather than every pixel is enough: artwork's palette is not a histogram problem.
---@param source image.Image
---@return number r
---@return number g
---@return number b
function artwork.dominant(source)
	local pixels = ffi.cast(u8, source.pixels)
	local width = source.width
	local channels = source.channels
	local step = math.max(1, math.floor(math.min(width, source.height) / 12))
	local r, g, b, count = 0, 0, 0, 0

	if channels <= 2 then
		for y = 0, source.height - 1, step do
			for x = 0, width - 1, step do
				local grey = pixels[(y * width + x) * channels]
				r += grey
				g += grey
				b += grey
				count += 1
			end
		end
	else
		for y = 0, source.height - 1, step do
			for x = 0, width - 1, step do
				local at = (y * width + x) * channels
				r += pixels[at]
				g += pixels[at + 1]
				b += pixels[at + 2]
				count += 1
			end
		end
	end

	if count == 0 then return 0.2, 0.2, 0.2 end
	return (r / count) / 255, (g / count) / 255, (b / count) / 255
end

-- How a cover's colours are told apart: by which of these many hues they are nearest.
local HUES = 24

--- The colour a cover is remembered by, as an accent: the hue there is most of, counting a pixel by
--- how vivid it is, so a red coat on a grey street is red. It is one of a few dozen, all of them
--- bright enough to be read by, because a style is kept for every colour the app is ever drawn in. A
--- picture with no colour to speak of is white.
---@param source image.Image
---@return string # `#rrggbb`
function artwork.vivid(source)
	local pixels = ffi.cast(u8, source.pixels)
	local width, height, channels = source.width, source.height, source.channels
	if channels < 3 then return "#ffffff" end
	local step = math.max(1, math.floor(math.min(width, height) / 40))
	local weights, saturations = {}, {}
	for at = 0, HUES - 1 do weights[at], saturations[at] = 0, 0 end
	local count = 0

	for y = 0, height - 1, step do
		for x = 0, width - 1, step do
			local at = (y * width + x) * channels
			local r, g, b = pixels[at] / 255, pixels[at + 1] / 255, pixels[at + 2] / 255
			local most, least = math.max(r, g, b), math.min(r, g, b)
			local spread = most - least
			count += 1
			if spread > 0.12 then
				local hue
				if most == r then
					hue = ((g - b) / spread) % 6
				elseif most == g then
					hue = (b - r) / spread + 2
				else
					hue = (r - g) / spread + 4
				end
				local bin = math.floor(hue / 6 * HUES + 0.5) % HUES
				local weight = spread * spread
				weights[bin] += weight
				saturations[bin] += weight * (spread / most)
			end
		end
	end

	local best, bestWeight = nil, 0
	for at = 0, HUES - 1 do
		-- A colour is rarely all on one side of a line between two hues.
		local weight = (weights[at] or 0) + ((weights[(at + 1) % HUES] or 0) + (weights[(at - 1) % HUES] or 0)) * 0.5
		if weight > bestWeight then best, bestWeight = at, weight end
	end
	if best == nil or bestWeight / math.max(1, count) < 0.003 then return "#ffffff" end

	local own = weights[best] or 0
	local saturation = own > 0 and (saturations[best] or 0) / own > 0.6 and 0.6 or 0.42
	local function channel(offset)
		local away = math.abs((best / HUES + offset) * 6 % 6 - 3)
		local full = math.max(0, math.min(1, away - 1))
		return math.floor((1 - saturation * (1 - full)) * 250 + 0.5)
	end
	return string.format("#%02x%02x%02x", channel(0), channel(2 / 3), channel(1 / 3))
end

--- What a cover is made from: a track, or the plain values a worker is handed a copy of.
---@class beat.ArtworkSource
---@field path string
---@field hasPicture boolean
---@field coverPath string?

--- Reads the art a file or its folder holds, decodes it, and returns a fitted image with its
--- dominant colour. The source is closed before this returns; the caller owns the result.
---@param track beat.ArtworkSource
---@param maxSide number
---@return image.Image? fitted
---@return { r: number, g: number, b: number, accent: string? }? colour
---@return string? err
function artwork.forTrack(track, maxSide)
	local decoded, err

	if track.hasPicture then
		-- The tag reader is only needed by a track that carries a picture; a cover beside the
		-- file is an image the app already has a reader for.
		local audio = require("treble.audio")
		local tags = audio.tags(track.path)
		if tags?.picture ~= nil then
			decoded, err = decodeImage(tags.picture.data, { channels = 4 })
		end
	end

	-- A picture inside the track is preferred, but a picture beside it is still better than a
	-- placeholder when the tag reader or the embedded image cannot handle it.
	if decoded == nil and track.coverPath ~= nil then
		decoded, err = loadImage(track.coverPath, { channels = 4 })
	end

	if decoded == nil then
		return nil, nil, err or "no artwork"
	end

	---@cast decoded image.Image
	local fitted = artwork.fit(decoded, maxSide)
	local r, g, b = artwork.dominant(fitted)
	decoded:close()

	return fitted, { r = r, g = g, b = b, accent = artwork.vivid(fitted) }
end

--- Downscale one track's art and write it to the local cache. The scan worker calls this while
--- reading the remote library; the window then loads only the returned file. The cache names the
--- file, so a changed picture is a different cache entry.
---@param track { path: string, hasPicture: boolean, coverPath: string?, modified: number?, coverModified: number? }
---@param maxSide number
---@param root string
---@return string? file
---@return string? err
function artwork.cacheCover(track, maxSide, root)
	local file = artworkCache.fileFor(root, track, maxSide)
	if file == nil then return nil, "no artwork" end
	if fs.isfile(file) then return file, nil end

	local fitted, _, err = artwork.forTrack(track, maxSide)
	if fitted == nil then return nil, err end

	return artworkCache.write(file, fitted)
end

--- The picture an album's cached cover was made from, as plain values a worker can be handed a
--- copy of: the track whose file holds the picture, or the picture the scan found beside the
--- tracks. Nothing here reads the music folder; it only says where a cover would come from.
---@param album beat.CoverAlbum
---@return beat.ArtworkSource?
function artwork.source(album)
	local track = album.coverTrack
	if track ~= nil and track.hasPicture and track.path ~= nil then
		return { path = track.path, hasPicture = true, coverPath = track.coverPath }
	end

	local coverPath = album.coverPath
	if coverPath == nil then return nil end

	local first = album.tracks ~= nil and album.tracks[1] or nil
	return { path = first ~= nil and first.path or coverPath, hasPicture = false, coverPath = coverPath }
end

--- A cached cover decoded with four channels. A cache file that is unreadable can raise from the
--- decoder rather than answer nil, and it is just as missing as one that is gone.
---@param file string
---@return image.Image?
---@return string? err
local function loadCached(file)
	local ok, decoded, err = pcall(loadImage, file, { channels = 4 })
	if not ok then return nil, tostring(decoded) end
	return decoded, err
end

--- The cached cover for an album, fitted for this screen. The window never reads the music folder
--- here: the scan worker has already produced the local file. A file that is missing or unreadable
--- answers nil -- unless the caller hands over the album's `source` (`artwork.source`), which a
--- cover worker does off the frame's thread: the scan worker's file can be gone (a cleaned cache
--- directory, an older launch's file pruned) while the picture is still in the music folder, so the
--- cover is made again from it, exactly where the album expects it, and then loaded. A second
--- cover asking for another size finds the file the first one made.
---
--- The scan worker writes one square for every screen, at 512 pixels. A grid card can ask for a
--- little less than that -- a phone's 477-pixel card is 7% smaller -- and turning 512 into 477 is
--- a resample of the whole picture for a difference the sampler makes when it draws it. A cached
--- square up to a tenth larger is handed over as it is; one much larger, such as a poster-sized
--- picture asked for a list row's thumb, is still fitted, so the cache never keeps a texture that
--- is orders of magnitude bigger than the box.
local SHRINK_TOLERANCE = 1.1

---@param album { coverCache: string? }
---@param maxSide number
---@param source beat.ArtworkSource? # What to make a missing cache file again from
---@return image.Image? fitted # Four channels
---@return { r: number, g: number, b: number, accent: string? }? colour
---@return string? err
function artwork.forAlbum(album, maxSide, source)
	local cache = album.coverCache
	if cache == nil then return nil, nil, "cover has not been cached yet" end

	local decoded, err = loadCached(cache)
	if decoded == nil and source ~= nil then
		local remade, _, remakeErr = artwork.forTrack(source, artwork.CACHE_SIZE)
		if remade == nil then return nil, nil, remakeErr end
		local written, writeErr = artworkCache.write(cache, remade)
		if written == nil then return nil, nil, writeErr end
		decoded, err = loadCached(cache)
	end
	if decoded == nil then return nil, nil, err end

	-- A decoder that gives back fewer channels than asked for would otherwise travel on as it is:
	-- every cover upload reads four bytes a pixel, so a narrow decode is converted here.
	if decoded.channels ~= 4 then
		local converted = decoded:convert(4)
		decoded:close()
		decoded = converted
	end

	-- The scan worker writes the cover square, so when the screen asks for it at or above the
	-- cached side the decode is already the picture: fitting it would only copy it into a buffer
	-- of its own. Handing the decode back is the same pixels for one allocation less, and the
	-- caller owns the result either way.
	if decoded.width == decoded.height and decoded.width <= maxSide * SHRINK_TOLERANCE then
		local r, g, b = artwork.dominant(decoded)
		return decoded, { r = r, g = g, b = b, accent = artwork.vivid(decoded) }
	end

	local fitted = artwork.fit(decoded, maxSide)
	local r, g, b = artwork.dominant(fitted)
	decoded:close()

	return fitted, { r = r, g = g, b = b, accent = artwork.vivid(fitted) }
end

--- What a file says about a picture it holds, before decoding it.
---@param path string
---@return image.Info?
---@return string?
function artwork.probeFile(path)
	local bytes = fs.read(path)
	if bytes == nil then return nil, "cannot read " .. path end
	return probeImage(bytes, path)
end

--- Whether a file starts with a JPEG or PNG signature, the two pictures treble embeds as a cover.
---@param path string
---@return boolean
function artwork.isCoverImage(path)
	local file = io.open(path, "rb")
	if file == nil then return false end
	local head = file:read(8) or ""
	file:close()
	return string.sub(head, 1, 3) == "\255\216\255" or head == "\137PNG\r\n\26\n"
end

return artwork
