-- What a collection on disk says about itself: how a name is folded for comparison, what a file's
-- tags and name make of a track, and the key an album is grouped by. Nothing here writes for the
-- screen -- a track time or a counted noun belongs to the components. A scan worker loads this
-- file without the app, so it must stay free of anything that draws.
local path = require("path")
local searchFold = require("beat.music.search_fold")

local names = {}

-- What a file that names no artist is filed under; nothing about its folder says otherwise.
local UNKNOWN_ARTIST = "Unknown Artist"

--- A name folded for comparison: the same fold search uses, so a name sorts, dedupes and searches
--- alike.
names.fold = searchFold.text

---@param name string
---@return string
function names.stripExtension(name)
	return (name:gsub("%.[^%.]+$", ""))
end

--- A file named `01 - Song.flac` is a song called `Song` when nothing wrote a title tag.
---@param name string
---@return string
local function stripTrackPrefix(name)
	local stripped = name:gsub("^%s*%d+[%s%-_%.]+", "")

	if stripped == "" then return name end

	return stripped
end

---@param value string?
---@return number?
local function yearOf(value)
	if value == nil then return nil end
	return tonumber(value:match("%d%d%d%d"))
end

---@param value string?
local function hasText(value)
	return value ~= nil and value ~= ""
end

--- The key a track is filed under while it has no fingerprint: its path, prefixed so it can never
--- be mistaken for a fingerprint.
---@param path string
---@return string
function names.pathKey(path)
	return "path:" .. path
end

-- The key a track without a fingerprint is filed under, made once per track and kept until the
-- library is replaced: it is its path with a prefix, which every screen that rates or filters a
-- row asks for, and building it per row would be a string per row per frame. A track with a
-- fingerprint needs nothing here -- its fingerprint is already the key, and one copy of it is one
-- string the library holds either way. The table holds the tracks weakly so a library replaced by
-- a scan is not kept alive.
---@type table<beat.Track, string>
local pathKeys = setmetatable({}, { __mode = "k" })

--- The key a track's own data is filed under. A fingerprint of the audio survives renaming, moving
--- and retagging, so the listener's tags, rating and plays follow the file; a scan that cannot
--- compute one keeps the path, which is all earlier versions had.
---@param track beat.Track
---@return string
function names.trackKey(track)
	local fingerprint = track.fingerprint
	if fingerprint ~= nil and fingerprint ~= "" then return fingerprint end
	local key = pathKeys[track]
	if key ~= nil then return key end
	key = names.pathKey(track.path)
	pathKeys[track] = key
	return key
end

--- The key a set of tags makes for one album. The scanner's worker and the library both need it,
--- and a cache keyed by one must be the same album the other groups. A file that names no album
--- is a single: its own album of one, keyed by its path, because its tags say nothing that two
--- files with the same title could share. A file that names an album keeps the album artist it
--- groups by, or its folder when it names none.
---@param tags { album: string?, albumArtist: string? }?
---@param dir string
---@param file string # The track's full path, which names a single's album
---@return string
function names.albumKey(tags, dir, file)
	tags = tags or {}
	---@type string?
	local album = type(tags.album) == "string" and tags.album or nil
	---@type string?
	local albumArtist = type(tags.albumArtist) == "string" and tags.albumArtist or nil

	if album == nil then return "single\0" .. file end

	local albumTitle = album
	if albumArtist ~= nil and hasText(albumArtist) then return albumArtist .. "\0" .. albumTitle end

	return albumTitle .. "\0" .. dir
end

--- Whether an album key names a single: a file with no album tag, whose album is the file itself.
---@param key string
---@return boolean
function names.isSingleKey(key)
	return key:sub(1, 7) == "single\0"
end

--- What a scan's read of one file makes of its track. A file that names no artist is unknown, and
--- one that names no album is a single whose own title names its album. A scan that already
--- decided which album a file belongs to hands that key over as `entry.key`: what a file was
--- grouped into is not always something its own tags say twice.
---@param tags treble.Tags
---@param entry { path: string, dir: string, name: string, key: string? }
---@return string title
---@return string artist
---@return string album
---@return string albumArtist
---@return number? number
---@return number? year
---@return string key
---@return boolean single # Whether the file names no album
function names.describe(tags, entry)
	local title = hasText(tags.title) and tags.title or stripTrackPrefix(names.stripExtension(entry.name))
	local artist = hasText(tags.artist) and tags.artist or UNKNOWN_ARTIST
	local single = not hasText(tags.album)
	local album = single and title or tags.album
	local albumArtist = hasText(tags.albumArtist) and tags.albumArtist or artist
	local number = tags.track or tonumber(entry.name:match("^%s*(%d+)"))
	local key = entry.key or names.albumKey(tags, entry.dir, entry.path)
	return title, artist, album --[[@as string]], albumArtist, number, yearOf(tags.date), key, single
end

--- Fills in what a cache record does not say, the way `describe` would have: a missing title is
--- the file's name, a missing artist is unknown, and a missing album makes the track a single named
--- after its own title. What the record does say is kept.
---@param file string
---@param title string?
---@param artist string # Empty when the record names none
---@param album string
---@param albumArtist string
---@param key string?
---@return string title
---@return string artist
---@return string album
---@return string albumArtist
---@return string key
function names.complete(file, title, artist, album, albumArtist, key)
	local hadAlbum = album ~= ""
	if title == nil or title == "" then title = stripTrackPrefix(names.stripExtension(path.basename(file))) end
	if artist == "" then artist = UNKNOWN_ARTIST end
	if album == "" then album = title end
	if albumArtist == "" then albumArtist = artist end
	if key == nil then
		local tags = hadAlbum and { album = album, albumArtist = albumArtist } or { albumArtist = albumArtist }
		key = names.albumKey(tags, path.dirname(file), file)
	end
	return title, artist, album, albumArtist, key
end

return names
