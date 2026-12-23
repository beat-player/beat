-- The library in memory: tracks, the albums they make, and the artists those albums make.
--
-- Nothing here is persisted. A scan fills this from the filesystem, a second scan replaces it,
-- and the process ending is what forgets it. The indexes exist so a screen can ask for an album
-- by id without walking the list, not so a later launch can skip the walk.
local byte = string.byte
local path = require("path")
local time = require("wonderland.time")
local names = require("beat.music.names")
local searchFold = require("beat.music.search_fold")
local searchMatch = require("beat.music.search_match")
local TrackNumbers = require("beat.music.track_numbers")
local tableNew = require("table.new")

-- Track and album records keep only the names a page reads for every row. The rest live on the
-- library -- a track's numbers in one block of rows (see `beat.music.track_numbers`), and its path,
-- its cover and its fingerprint in columns, one array per field indexed by the record's id -- and a
-- shared metatable answers the reads that would have found them (see `trackRecords`). A Lua table's
-- hash part is sized by how many fields it holds, rounded up to a power of two, so a track with
-- twenty fields costs eight times the memory of one with four, and most of those twenty are read
-- once a launch at most. Reads through the metatable are a function call, which a row that draws a
-- title never pays.

---@class beat.Track
---@field id number # In the record's own table, with the names below it
---@field title string
---@field artist string
---@field album string
---@field path string # On the library, with the fields below it; still read as fields
---@field albumId number
---@field number number?
---@field duration number
---@field artistId number
---@field albumArtist string
---@field disc number
---@field year number?
---@field genre string?
---@field format string
---@field sampleRate number
---@field channels number
---@field hasPicture boolean
---@field coverPath string? # A picture beside the tracks, when the file holds none
---@field coverCache string? # The local downscaled copy the scan worker made
---@field modified number # The file's last modification time, in seconds
---@field fingerprint string? # A fingerprint of the audio itself, when the scan can compute one
---@field searchText string? # Folded title, artist and album, made on the first search

---@class beat.Album
---@field id number # In the album's own table, with the fields below it
---@field key string
---@field title string
---@field artist string
---@field tracks beat.Track[]
---@field artistId number # In a column; still read as a field
---@field year number?
---@field coverPath string?
---@field coverCache string?
---@field coverTrack beat.Track?
---@field modified number # The newest file in the album, in seconds
---@field single boolean? # True when the album is one file with no album tag, titled after it
---@field trackCount number # Computed from `tracks` each read
---@field duration number # Computed from the tracks' lengths each read
---@field searchText string? # Folded title and artist, made on the first search

---@class beat.Artist
---@field id number
---@field name string
---@field albums beat.Album[]
---@field tracks beat.Track[]
---@field searchText string? # The folded name, made on the first search

--- One track as the cache writes it down: the fields a Track is made from, plus the album key the
--- scan filed it under. Only these are read when a launch replays a cache.
---@class beat.CachedTrack
---@field path string
---@field key string?
---@field title string?
---@field artist string?
---@field album string?
---@field albumArtist string?
---@field number number?
---@field disc number?
---@field year number?
---@field genre string?
---@field duration number?
---@field format string?
---@field sampleRate number?
---@field channels number?
---@field hasPicture boolean?
---@field coverPath string?
---@field coverCache string?
---@field modified number?
---@field fingerprint string?

--- Whether a value is a record read from the cache: a table whose fields `addCached` checks one
--- by one as it reads them.
---@param value unknown
---@return value is beat.CachedTrack
local function isCachedTrack(value)
	return type(value) == "table"
end

--- What one search answered, kept so the same query asked again -- a frame of the search page --
--- is the same lists rather than another pass over the library.
---@class beat.SearchSweep
---@field needle string # The folded query this answers
---@field version number # The library version it was computed for
---@field albums beat.Album[]
---@field artists beat.Artist[]
---@field tracks beat.Track[]
---@field albumCandidates beat.Album[] # The matches in library order; a narrower query rescores only these
---@field artistCandidates beat.Artist[]
---@field trackCandidates beat.Track[]

--- Where the index built ahead of a query stopped. The library version is part of it because a
--- changed library can shift items and append new ones: a mismatch starts the walk again, which
--- checks what is already folded cheaply and folds only what is new.
---@class beat.SearchFold
---@field version number
---@field albums number # The next album to check
---@field artists number # The next artist to check
---@field tracks number # The next track to check

--- A normalized path, typed where the path module's own table does not name its answer.
---@param p string
---@return string
local function normalize(p)
	return path.normalize(p)
end

---@class beat.Library
---@field recentAdded { limit: number?, version: number, count: number, list: beat.Album[] }?
---@field root string
---@field tracks beat.Track[]
---@field albums beat.Album[]
---@field artists beat.Artist[]
---@field recent beat.Album[] # The albums in the order the scan found them
---@field albumById table<number, beat.Album>
---@field artistById table<number, beat.Artist>
---@field trackById table<number, beat.Track>
---@field albumByKey table<string, beat.Album>
---@field artistByName table<string, beat.Artist>
---@field columns table<string, table<number, unknown>|nil> # What a track holds beside its names and numbers, by field then id; never replaced, only written
---@field numbers beat.TrackNumbers # And its numbers
---@field albumColumns table<string, table<number, unknown>|nil> # The same for an album
---@field trackMeta table # Serves `numbers` and `columns` to the tracks this library made
---@field albumMeta table # Serves `albumColumns` and the computed fields to the albums
---@field sweep beat.SearchSweep? # The last search, answered again for the same query
---@field searchWords beat.SearchWords? # The distinct words of the search text, for typos
---@field searchFold beat.SearchFold? # Where the index being built ahead of the query is
---@field nextTrackId number # The id the next track is given; ids are never reused
---@field nextAlbumId number
---@field nextArtistId number
---@field version number
---@field ready boolean
---@field finishing beat.LibraryFinish? # What is left of a closing sort that ran out of its slice
local Library = {}
Library.__index = Library

--- Writes one of a track's fields where the library keeps it: a number in the track's row, and
--- anything else -- a number its field has no room for among them -- in the column of its name.
---@param numbers beat.TrackNumbers
---@param columns table<string, table<number, unknown>|nil>
---@param id number
---@param key string
---@param value unknown
local function keep(numbers, columns, id, key, value)
	if TrackNumbers.holds(key) and numbers:set(id, key, value) then value = nil end
	local column = columns[key]
	if column == nil then
		if value == nil then return end
		column = {}
		columns[key] = column
	end
	column[id] = value
end

--- The metatable a track of a library is given: a read of a field it does not hold in its own table
--- finds the track's number or the column for that field, and a write of such a field goes there
--- rather than into the table (where it would grow the field count the table pays for). A field the
--- record does hold -- a title -- is read and written as before without coming here.
---@param numbers beat.TrackNumbers
---@param columns table<string, table<number, unknown>|nil>
---@return table
local function trackRecords(numbers, columns)
	---@param record beat.TrackRecord
	---@param key string
	---@return unknown
	local function read(record, key)
		if TrackNumbers.holds(key) then
			local value = numbers:get(record.id, key)
			if value ~= nil then return value end
		end
		local column = columns[key]
		if column ~= nil then return column[record.id] end
		return nil
	end

	---@param record beat.TrackRecord
	---@param key string
	---@param value unknown
	local function write(record, key, value)
		keep(numbers, columns, record.id, key, value)
	end

	return { __index = read, __newindex = write }
end

--- The metatable an album record is given, which also answers the fields computed from its tracks.
---@param columns table<string, table<number, unknown>|nil>
---@param computed table<string, fun(record: beat.AlbumRecord): unknown>
---@return table
local function columnarAlbums(columns, computed)
	---@param record beat.AlbumRecord
	---@param key string
	---@return unknown
	local function read(record, key)
		local column = columns[key]
		if column ~= nil then return column[record.id] end
		local compute = computed[key]
		if compute ~= nil then return compute(record) end
		return nil
	end

	---@param record beat.AlbumRecord
	---@param key string
	---@param value unknown
	local function write(record, key, value)
		local column = columns[key]
		if column == nil then
			if value == nil then return end
			column = {}
			columns[key] = column
		end
		column[record.id] = value
	end

	return { __index = read, __newindex = write }
end

--- The fields a track record holds in its own table; the rest come from the library.
---@class beat.TrackRecord
---@field id number
---@field title string
---@field artist string
---@field album string

--- Whether a record was given the library's track metatable, which is what makes its column reads work.
---@param record beat.TrackRecord
---@param meta table
---@return record is beat.Track
local function isTrackRecord(record, meta)
	return getmetatable(record) == meta
end

--- The fields an album record holds in its own table; the rest come from the library's columns.
---@class beat.AlbumRecord
---@field id number
---@field key string
---@field title string
---@field artist string
---@field tracks beat.Track[]

---@param record beat.AlbumRecord
---@param meta table
---@return record is beat.Album
local function isAlbumRecord(record, meta)
	return getmetatable(record) == meta
end

--- A record that sits in a library's own table: a track or an album, both carrying their id.
---@alias beat.LibraryRecord beat.TrackRecord|beat.AlbumRecord

-- What a track that has left its library still answers.
local KEPT_BY_TRACK = { "path", "albumId", "duration", "number" }

--- Forgets everything a record had in a column, so dropping it from the library also drops the
--- strings only it held.
---@param columns table<string, table<number, unknown>|nil>
---@param id number
local function dropColumns(columns, id)
	for _, column in pairs(columns) do column[id] = nil end
end

--- Forgets what the library holds for a track it is dropping. A queue or a page may still show the
--- track, so what they read of it -- its file, its length, its place on its album -- moves into the
--- record they hold.
---@param self beat.Library
---@param track beat.Track
local function dropTrack(self, track)
	local id = track.id
	self.trackById[id] = nil
	for _, key in ipairs(KEPT_BY_TRACK) do rawset(track, key, track[key]) end
	self.numbers:open(id)
	dropColumns(self.columns, id)
end

--- The computed fields an album record answers from its own tracks.
---@param album beat.AlbumRecord
---@return unknown
local function albumTrackCount(album)
	return #album.tracks
end

---@param album beat.AlbumRecord
---@return unknown
local function albumDuration(album)
	local tracks = album.tracks
	local total = 0
	for _, track in ipairs(tracks) do total += track.duration end
	return total
end

---@param root string
---@return beat.Library
function Library.new(root)
	local library = setmetatable({
		root = root,
		tracks = {},
		albums = {},
		artists = {},
		recent = {},
		albumById = {},
		artistById = {},
		trackById = {},
		albumByKey = {},
		artistByName = {},
		columns = {},
		numbers = TrackNumbers.new(),
		albumColumns = {},
		sweep = nil,
		version = 0,
		ready = false,
		-- Ids are handed out from counters rather than from the list length: removing the tracks of
		-- a folder leaves gaps, and a later add must not reuse an id something still refers to.
		nextTrackId = 1,
		nextAlbumId = 1,
		nextArtistId = 1
	}, Library)

	library.trackMeta = trackRecords(library.numbers, library.columns)
	library.albumMeta = columnarAlbums(library.albumColumns, {
		trackCount = albumTrackCount,
		duration = albumDuration
	})
	return library
end

---@param value string?
local function hasText(value)
	return value ~= nil and value ~= ""
end

--- A new album, filed in the indexes. It is a function of its own because the album of nearly every
--- track is there already: a launch replaying thousands of cached records walks `place` in one
--- loop, and the trace that carried every field of a first track's album is one the compiler ran
--- out of unroll for.
---@param self beat.Library
---@param track beat.Track
---@param key string
---@return beat.Album
local function newAlbum(self, track, key)
	local albumId = self.nextAlbumId
	self.nextAlbumId = albumId + 1
	local record = setmetatable({
		id = albumId,
		key = key,
		title = track.album,
		artist = track.albumArtist,
		tracks = {}
	}, self.albumMeta)
	if not isAlbumRecord(record, self.albumMeta) then error("the album metatable was not set", 0) end
	local album = record
	album.year = track.year
	album.coverPath = track.coverPath
	album.coverCache = track.coverCache
	album.coverTrack = track.hasPicture and track or nil
	album.modified = track.modified
	album.single = names.isSingleKey(key) or nil

	self.albums[#self.albums + 1] = album
	self.albumById[albumId] = album
	self.albumByKey[key] = album
	self.recent[#self.recent + 1] = album
	return album
end

--- A new artist, filed in the indexes. Kept out of `place` for the same reason `newAlbum` is.
---@param self beat.Library
---@param name string
---@return beat.Artist
local function newArtist(self, name)
	local artistId = self.nextArtistId
	self.nextArtistId = artistId + 1
	---@type beat.Artist
	local profile = { id = artistId, name = name, albums = {}, tracks = {} }

	self.artists[#self.artists + 1] = profile
	self.artistById[artistId] = profile
	self.artistByName[name] = profile
	return profile
end

--- Files one track under its album and artist, and puts it in the indexes. What a track is called
--- is already decided by the caller: `add` from a scan's tags, `addCached` from what a cache wrote
--- down. Both meet here, because an album and an artist are made the same way however the track
--- arrived.
---@param self beat.Library
---@param track beat.Track
---@param key string # The album the scan put it in
---@return beat.Track
---@return boolean gainedCover # Whether this was the album's first cached cover
local function place(self, track, key)
	local album = self.albumByKey[key]
	local gainedCover = false
	if album == nil then
		album = newAlbum(self, track, key)
		if album.coverCache ~= nil then gainedCover = true end
	else
		if album.coverPath == nil then album.coverPath = track.coverPath end
		if album.coverCache == nil then
			album.coverCache = track.coverCache
			if album.coverCache ~= nil then gainedCover = true end
		end
		if album.coverTrack == nil and track.hasPicture then album.coverTrack = track end
		if album.year == nil then album.year = track.year end
		if track.modified > album.modified then album.modified = track.modified end
	end

	album.tracks[#album.tracks + 1] = track
	track.albumId = album.id

	local artistKey = track.albumArtist
	local profile = self.artistByName[artistKey]
	if profile == nil then profile = newArtist(self, artistKey) end

	profile.tracks[#profile.tracks + 1] = track
	track.artistId = profile.id
	album.artistId = profile.id
	if not profile.albums[album.id] then
		profile.albums[album.id] = album
	end

	self.tracks[#self.tracks + 1] = track
	self.trackById[track.id] = track
	-- A search answered for the tracks as they were, and a new track can only lengthen that answer.
	self.sweep = nil
	self.version += 1

	return track, gainedCover
end

--- The album key a track is filed under. A scan that already decided which album a file belongs
--- to hands that key over: what a file was grouped into is not always something its own tags say
--- twice, and a cache replaying the tags alone would group it again into an album of its own.
--- Otherwise the tags and the file's path make the key, and a file with no album tag is a single.
---@param tags treble.Tags?
---@param dir string
---@param file string
---@param key string?
---@return string
local function albumKeyOf(tags, dir, file, key)
	if key ~= nil then return key end
	return names.albumKey(tags, dir, file)
end

--- Drops a closing sort a change made stale: the album and artist orders it was building are
--- copies made before the new track arrived, and filing it under them would drop it from the order
--- altogether. The next slice starts a sort over the lists as they are now, which is cheaper than
--- sorting the whole library inside the add.
---@param self beat.Library
local function abandonSort(self)
	if self.finishing ~= nil then
		self.finishing = nil
		self.ready = false
	end
end

--- Adds one inspected file. `entry` is what the scanner found; `cover` is the folder picture, if
--- one was beside the file, which a single does not use.
---@param self beat.Library
---@param info treble.audio.Inspect
---@param entry { path: string, dir: string, name: string, ext: string, modifyTime: number?, key: string? }
---@param cover string?
---@param coverCache string?
---@return beat.Track
---@return boolean gainedCover # Whether this was the album's first cached cover
function Library:add(info, entry, cover, coverCache)
	abandonSort(self)
	---@type treble.Tags
	local tags = info.tags or {}
	local base = names.stripExtension(entry.name)
	local title = hasText(tags.title) and tags.title or names.stripTrackPrefix(base)
	local single = not hasText(tags.album)

	-- A file that names no artist is unknown; nothing about the folder it sits in says otherwise.
	local artist = hasText(tags.artist) and tags.artist or "Unknown Artist"
	-- A file that names no album is a single, and its own title names its album.
	local albumTitle = hasText(tags.album) and tags.album or title
	local albumArtist = hasText(tags.albumArtist) and tags.albumArtist or artist

	local number = tags.track
	if number == nil then
		number = tonumber(entry.name:match("^%s*(%d+)"))
	end

	local id = self.nextTrackId
	self.nextTrackId = id + 1

	-- A folder picture belongs to a folder of one album; a single is its own album and may only
	-- show a picture from its own file.
	local coverPath = nil
	if not single then coverPath = cover end

	local record = setmetatable({ id = id, title = title, artist = artist, album = albumTitle }, self.trackMeta)
	if not isTrackRecord(record, self.trackMeta) then error("the track metatable was not set", 0) end
	self.numbers:open(id)
	local track = record
	track.path = entry.path
	track.duration = info.duration or 0
	track.number = number
	track.albumArtist = albumArtist
	track.disc = tags.disc or 1
	track.year = names.yearOf(tags.date)
	track.genre = tags.genre
	track.format = info.format or ""
	track.sampleRate = info.sampleRate
	track.channels = info.channels
	track.hasPicture = info.hasPicture
	track.coverPath = coverPath
	track.coverCache = coverCache
	track.modified = entry.modifyTime or 0
	track.fingerprint = info.fingerprint

	return place(self, track, albumKeyOf(tags, entry.dir, entry.path, entry.key))
end

--- Updates a track from a fresh read of its file when it stays in the same album. A tag edit that
--- leaves the album grouping alone keeps the track and album ids, so a page open on the album and a
--- queue holding the track keep pointing at something that is still in the library. A change that
--- moves the track to another album answers nil and the caller removes and adds it as before.
---@param self beat.Library
---@param id number
---@param info treble.audio.Inspect
---@param entry { path: string, dir: string, name: string, ext: string, modifyTime: number?, key: string? }
---@param cover string?
---@param coverCache string?
---@return beat.Track? track
function Library:updateTrack(id, info, entry, cover, coverCache)
	local track = self.trackById[id]
	if track == nil then return nil end
	local album = self.albumById[track.albumId]
	if album == nil then return nil end

	---@type treble.Tags
	local tags = info.tags or {}
	local base = names.stripExtension(entry.name)
	local title = hasText(tags.title) and tags.title or names.stripTrackPrefix(base)
	local single = not hasText(tags.album)
	local artist = hasText(tags.artist) and tags.artist or "Unknown Artist"
	local albumTitle = hasText(tags.album) and tags.album or title
	local albumArtist = hasText(tags.albumArtist) and tags.albumArtist or artist
	local number = tags.track
	if number == nil then
		number = tonumber(entry.name:match("^%s*(%d+)"))
	end

	local key = albumKeyOf(tags, entry.dir, entry.path, entry.key)
	if key ~= album.key or albumArtist ~= track.albumArtist then return nil end

	abandonSort(self)
	local coverPath = nil
	if not single then coverPath = cover end
	local oldCoverCache = track.coverCache

	track.path = entry.path
	track.title = title
	track.artist = artist
	track.album = albumTitle
	track.number = number
	track.duration = info.duration or 0
	track.albumArtist = albumArtist
	track.disc = tags.disc or 1
	track.year = names.yearOf(tags.date)
	track.genre = tags.genre
	track.format = info.format or ""
	track.sampleRate = info.sampleRate
	track.channels = info.channels
	track.hasPicture = info.hasPicture
	track.coverPath = coverPath
	track.coverCache = coverCache
	track.modified = entry.modifyTime or 0
	track.fingerprint = info.fingerprint

	if single then album.title = title end
	album.artist = albumArtist
	album.coverPath = coverPath
	if track.modified > album.modified then album.modified = track.modified end
	if info.hasPicture then
		if album.coverTrack == nil then album.coverTrack = track end
	else
		if album.coverTrack == track then album.coverTrack = nil end
		if album.coverCache == oldCoverCache then album.coverCache = nil end
	end
	if album.coverTrack == track and track.coverCache ~= nil then
		album.coverCache = track.coverCache
	end

	self.sweep = nil
	self.version += 1
	return track
end

---@param value unknown
---@return string?
local function textOf(value)
	if type(value) ~= "string" then return nil end
	return value
end

---@param value unknown
---@param fallback number?
---@return number?
local function numberOf(value, fallback)
	if type(value) ~= "number" then return fallback end
	return value
end

---@param value unknown
---@param fallback number
---@return number
local function numberOr(value, fallback)
	if type(value) ~= "number" then return fallback end
	return value
end

--- Fills in the values a cache record does not say, the way a scan would fill them in: a missing
--- artist is unknown, and a missing album makes the track a single named after its own title. What
--- the cache does say is kept; it is only what is missing that is made up.
---
--- A function of its own because most cache records say everything: this is the cold path of a
--- launch that replays thousands of records, and carrying its branches through the loop that adds
--- them is what the compiler ran out of unroll for.
---@param self beat.Library
---@param file string
---@param title string?
---@param artist string
---@param albumTitle string
---@param albumArtist string
---@param key string?
---@return string title
---@return string artist
---@return string albumTitle
---@return string albumArtist
---@return string key
local function completeCached(self, file, title, artist, albumTitle, albumArtist, key)
	local hadAlbum = albumTitle ~= ""
	local dir = path.dirname(file)
	if title == nil or title == "" then
		title = names.stripTrackPrefix(names.stripExtension(path.basename(file)))
	end
	if artist == "" then artist = "Unknown Artist" end
	if albumTitle == "" then albumTitle = title or "" end
	if albumArtist == "" then albumArtist = artist end
	if key == nil then
		if hadAlbum then
			key = names.albumKey({ album = albumTitle, albumArtist = albumArtist }, dir, file)
		else
			key = names.albumKey({ albumArtist = albumArtist }, dir, file)
		end
	end
	return title, artist, albumTitle, albumArtist, key --[[@as string]]
end

--- Adds one track a cache wrote down: the values `add` derives from a scan's tags and path are
--- already there, so nothing here re-derives a title from a file name. A launch reads thousands of
--- these before it draws anything, and the tables and the folded strings a derivation would make
--- for each were most of the garbage and a third of the time.
---@param record unknown # One `packed` record from the cache
---@return beat.Track
---@return boolean gainedCover # Whether this was the album's first cached cover
function Library:addCached(record)
	if not isCachedTrack(record) then error("a cached track must be a table", 0) end
	abandonSort(self)
	local file = record.path
	assert(type(file) == "string", "a cached track needs its path")
	local title = textOf(record.title)
	local artist = textOf(record.artist) or ""
	local albumTitle = textOf(record.album) or ""
	local albumArtist = textOf(record.albumArtist) or ""
	local key = textOf(record.key)

	if title == nil or title == "" or artist == "" or albumTitle == "" or albumArtist == "" or key == nil then
		title, artist, albumTitle, albumArtist, key = completeCached(self, file, title, artist, albumTitle,
			albumArtist, key)
	end

	local id = self.nextTrackId
	self.nextTrackId = id + 1

	---@cast key string
	-- A single's album is its file, not the folder it sits in, so a folder picture is not its cover.
	local coverPath = textOf(record.coverPath)
	if names.isSingleKey(key) then coverPath = nil end

	local trackRecord = setmetatable({ id = id, title = title, artist = artist, album = albumTitle },
		self.trackMeta)
	if not isTrackRecord(trackRecord, self.trackMeta) then error("the track metatable was not set", 0) end
	self.numbers:open(id)
	local track = trackRecord
	track.path = file
	track.duration = numberOr(record.duration, 0)
	track.number = numberOf(record.number)
	track.albumArtist = albumArtist
	track.disc = numberOr(record.disc, 1)
	track.year = numberOf(record.year)
	track.genre = textOf(record.genre)
	track.format = textOf(record.format) or ""
	track.sampleRate = numberOr(record.sampleRate, 0)
	track.channels = numberOr(record.channels, 0)
	track.hasPicture = record.hasPicture == true
	track.coverPath = coverPath
	track.coverCache = textOf(record.coverCache)
	track.modified = numberOr(record.modified, 0)
	track.fingerprint = textOf(record.fingerprint)

	---@cast key string
	return place(self, track, key)
end

--- Whether a track's file is inside a folder. Paths from the scan and from a plugin's dialog can
--- differ in separators or, on Windows, in case, so both sides are normalized first.
---@param base string # The folder, normalized and folded
---@param prefix string # `base` with its trailing separator
---@param fold boolean
---@param file string
---@return boolean
local function under(base, prefix, fold, file)
	local target = normalize(file)
	if fold then target = target:lower() end
	return target == base or target:sub(1, #prefix) == prefix
end

--- Drops every track under a folder, and the albums and artists that only those tracks made. A
--- folder added again is then replaced rather than duplicated. The ids are not reused; a queue or
--- a page that still holds an old track keeps a stable number.
---@param folder string
---@return boolean removed # False when the folder held no track, so nothing changed
function Library:removeUnder(folder)
	abandonSort(self)
	local fold = path.separator == "\\"
	local base = normalize(folder)
	if fold then base = base:lower() end
	local prefix = base:sub(-1) == path.separator and base or base .. path.separator

	local tracks = {}
	local removed = false
	for _, track in ipairs(self.tracks) do
		if under(base, prefix, fold, track.path) then
			dropTrack(self, track)
			removed = true
		else
			tracks[#tracks + 1] = track
		end
	end
	if not removed then return false end
	self.tracks = tracks

	local albums = {}
	local albumColumns = self.albumColumns
	for _, album in ipairs(self.albums) do
		local kept = {}
		for _, track in ipairs(album.tracks) do
			if not under(base, prefix, fold, track.path) then kept[#kept + 1] = track end
		end

		if #kept > 0 then
			album.tracks = kept
			-- Rebuilt by `finish` from what is left, rather than left pointing into the folder
			-- that is gone.
			album.coverTrack = nil
			album.coverPath = nil
			albums[#albums + 1] = album
		else
			self.albumById[album.id] = nil
			self.albumByKey[album.key] = nil
			dropColumns(albumColumns, album.id)
		end
	end
	self.albums = albums

	local recent = {}
	for _, album in ipairs(self.recent) do
		if self.albumById[album.id] ~= nil then recent[#recent + 1] = album end
	end
	self.recent = recent

	local artists = {}
	for _, artist in ipairs(self.artists) do
		local kept = {}
		for _, track in ipairs(artist.tracks) do
			if not under(base, prefix, fold, track.path) then kept[#kept + 1] = track end
		end

		if #kept > 0 then
			artist.tracks = kept
			local albumsOf = {}
			for at = 1, #self.albums do
				local album = self.albums[at]
				if album.artistId == artist.id then albumsOf[#albumsOf + 1] = album end
			end
			artist.albums = albumsOf
			artists[#artists + 1] = artist
		else
			self.artistById[artist.id] = nil
			self.artistByName[artist.name] = nil
		end
	end
	self.artists = artists

	self.version = self.version + 1
	return true
end

--- Removes specific tracks from the library, keeping the albums and artists that still have
--- tracks. A deleted track is gone from its album's track list, its artist's list and the indexes;
--- an album or artist left with nothing goes with it. The ids are not reused, so a queue or a page
--- that still holds an old track keeps a stable number.
---@param trackIds number[]
---@return boolean removed # False when none of the ids was in the library
function Library:removeTracks(trackIds)
	abandonSort(self)
	local doomed = {}
	for _, id in ipairs(trackIds) do doomed[id] = true end

	local tracks = {}
	local removed = false
	for _, track in ipairs(self.tracks) do
		if doomed[track.id] then
			dropTrack(self, track)
			removed = true
		else
			tracks[#tracks + 1] = track
		end
	end
	if not removed then return false end
	self.tracks = tracks

	local albums = {}
	local albumColumns = self.albumColumns
	for _, album in ipairs(self.albums) do
		local kept = {}
		for _, track in ipairs(album.tracks) do
			if not doomed[track.id] then kept[#kept + 1] = track end
		end

		if #kept > 0 then
			album.tracks = kept
			local coverTrack, coverPath, coverCache, modified = nil, nil, nil, 0
			for _, track in ipairs(kept) do
				if coverTrack == nil and track.hasPicture then coverTrack = track end
				if coverPath == nil then coverPath = track.coverPath end
				if coverCache == nil then coverCache = track.coverCache end
				if track.modified > modified then modified = track.modified end
			end
			if coverTrack ~= nil and coverTrack.coverCache ~= nil then coverCache = coverTrack.coverCache end
			album.coverTrack = coverTrack
			album.coverPath = coverPath
			album.coverCache = coverCache
			album.modified = modified
			albums[#albums + 1] = album
		else
			self.albumById[album.id] = nil
			self.albumByKey[album.key] = nil
			dropColumns(albumColumns, album.id)
		end
	end
	self.albums = albums

	local recent = {}
	for _, album in ipairs(self.recent) do
		if self.albumById[album.id] ~= nil then recent[#recent + 1] = album end
	end
	self.recent = recent

	local artists = {}
	for _, artist in ipairs(self.artists) do
		local kept = {}
		for _, track in ipairs(artist.tracks) do
			if not doomed[track.id] then kept[#kept + 1] = track end
		end

		if #kept > 0 then
			artist.tracks = kept
			local albumsOf = {}
			for at = 1, #self.albums do
				local album = self.albums[at]
				if album.artistId == artist.id then albumsOf[#albumsOf + 1] = album end
			end
			artist.albums = albumsOf
			artists[#artists + 1] = artist
		else
			self.artistById[artist.id] = nil
			self.artistByName[artist.name] = nil
		end
	end
	self.artists = artists

	self.sweep = nil
	self.version = self.version + 1
	return true
end

---@param a beat.Track
---@param b beat.Track
local function trackOrder(a, b)
	-- TODO: This doesn't really make sense to users as we don't normalize
	-- the track number to each disc (so if track 19 is on disc 2, it'll count as #19 instead of #1).
	-- if a.disc ~= b.disc then return a.disc < b.disc end
	local an, bn = a.number or math.huge, b.number or math.huge
	if an ~= bn then return an < bn end
	if a.title ~= b.title then return names.fold(a.title) < names.fold(b.title) end
	return a.path < b.path
end

-- The names the closing sort is reading, folded once instead of inside every comparison. They are
-- module state rather than upvalues of a comparator made per sort: a `finishStep` resumes on a
-- later tick, and the comparator it left mid-sort has to find the same maps.
---@type table<beat.Album, string>
local finishTitles = {}
---@type table<beat.Album, string>
local finishArtists = {}
---@type table<beat.Artist, string>
local finishArtistNames = {}
-- What the maps point at between sorts; never written.
local EMPTY_NAMES = {}

local function byFinishName(a, b)
	local at, bt = finishTitles[a], finishTitles[b]
	if at ~= bt then return at < bt end
	return finishArtists[a] < finishArtists[b]
end

local function byFinishArtist(a, b)
	return finishArtistNames[a] < finishArtistNames[b]
end

--- `list`'s entries 1 to `size` in a table whose array part is exactly that long. A column too
--- sparse for an array (a genre few files name) is left in its hash.
---@generic T
---@param list table<number, T>
---@param size number
---@return table<number, T>
local function exactly(list, size)
	local count = 0
	for _ in pairs(list) do count += 1 end
	if count * 3 < size then return list end
	local copy = tableNew(size, 0)
	for at = 1, size do copy[at] = list[at] end
	return copy
end

--- What a `finishStep` has left to do: the phase it stopped in, the index it stopped at, and what
--- the phases after it read.
---@class beat.LibraryFinish
---@field phase string
---@field at number
---@field titles table<beat.Album, string>
---@field artists table<beat.Album, string>
---@field orderedAlbums beat.Album[]
---@field orderedArtists beat.Artist[]
---@field artistNames table<beat.Artist, string>
---@field columnKeys string[]? # The track columns the compact phase copies, in the order it does

--- Closes the scan a share of a frame at a time: sorts what was found and fills in the values a
--- screen reads for an album -- the first track that carries a picture, the first that names a
--- folder picture. The album's length and track count are summed where they are read instead of
--- being kept up to date here. The budget is an absolute time (as `wonderland.time.now` reads);
--- `math.huge` finishes the whole thing, which is what `finish` does for a caller that needs the
--- library sorted now.
---
--- The per-album pass is the expensive one -- a library of a few thousand tracks is a few hundred
--- small sorts, each folding two titles per comparison -- so every album is its own step. The
--- folded names and per-artist lists are built the same way, and the two `table.sort` calls that
--- order albums and artists are a few hundred entries each: they run in the slice that reaches them.
---@param deadline number
---@return boolean done # False when the budget ran out and another call should continue
function Library:finishStep(deadline)
	local state = self.finishing
	if state == nil then
		state = {
			phase = "tracks",
			at = 1,
			titles = {},
			artists = {},
			orderedAlbums = {},
			orderedArtists = {},
			artistNames = {}
		}
		self.finishing = state --[[@as beat.LibraryFinish]]
	end
	---@cast state beat.LibraryFinish

	if state.phase == "tracks" then
		local albums = self.albums
		for at = state.at, #albums do
			local album = albums[at]
			table.sort(album.tracks, trackOrder)
			local coverTrack, coverPath = album.coverTrack, album.coverPath
			for _, track in ipairs(album.tracks) do
				if coverTrack == nil and track.hasPicture then coverTrack = track end
				if coverPath == nil then coverPath = track.coverPath end
			end
			album.coverTrack = coverTrack
			album.coverPath = coverPath
			if coverTrack ~= nil and coverTrack.coverCache ~= nil then
				album.coverCache = coverTrack.coverCache
			end
			if time.now() >= deadline then
				state.at = at + 1
				return false
			end
		end
		state.phase = "albumNames"
		state.at = 1
	end

	if state.phase == "albumNames" then
		local albums, titles, artists = self.albums, state.titles, state.artists
		for at = state.at, #albums do
			local album = albums[at]
			titles[album] = names.fold(album.title)
			artists[album] = names.fold(album.artist)
			if time.now() >= deadline then
				state.at = at + 1
				return false
			end
		end
		finishTitles, finishArtists = titles, artists
		local ordered = state.orderedAlbums
		for _, album in ipairs(albums) do ordered[#ordered + 1] = album end
		table.sort(ordered, byFinishName)
		self.albums = ordered
		state.phase = "artists"
		state.at = 1
	end

	if state.phase == "artists" then
		finishTitles, finishArtists = state.titles, state.artists
		local artists = self.artists
		local orderedArtists, artistNames = state.orderedArtists, state.artistNames
		for at = state.at, #artists do
			local artist = artists[at]
			local albums = {}
			for _, album in pairs(artist.albums) do albums[#albums + 1] = album end
			table.sort(albums, byFinishName)
			artist.albums = albums
			table.sort(artist.tracks, trackOrder)
			orderedArtists[#orderedArtists + 1] = artist
			artistNames[artist] = names.fold(artist.name)
			if time.now() >= deadline then
				state.at = at + 1
				return false
			end
		end
		state.phase = "artistOrder"
	end

	if state.phase == "artistOrder" then
		finishArtistNames = state.artistNames
		table.sort(state.orderedArtists, byFinishArtist)
		self.artists = state.orderedArtists
		state.phase = "compact"
		state.at = 1
		local keys = {}
		for key in pairs(self.columns) do keys[#keys + 1] = key end
		state.columnKeys = keys
		if time.now() >= deadline then return false end
	end

	-- A list grown one record at a time ends in an array part rounded up to the next power of two,
	-- nearly half of it empty: a library of 4,177 tracks pays for 8,192 slots in every column and
	-- index. The library is settled now, so each is copied once into a table of its exact size.
	local keys, columns, size = state.columnKeys, self.columns, self.nextTrackId - 1
	for at = state.at, #keys + 2 do
		if at <= #keys then
			local column = columns[keys[at]]
			if column ~= nil then columns[keys[at]] = exactly(column, size) end
		elseif at == #keys + 1 then
			self.tracks = exactly(self.tracks, #self.tracks)
		else
			self.trackById = exactly(self.trackById, size)
		end
		if time.now() >= deadline then
			state.at = at + 1
			return false
		end
	end

	self.ready = true
	self.sweep = nil
	self.version += 1
	self.finishing = nil
	-- The comparators' maps are keyed by this library's albums and artists, and an album holds its
	-- tracks: left in place they would keep a library that has since been replaced alive whole.
	finishTitles, finishArtists, finishArtistNames = EMPTY_NAMES, EMPTY_NAMES, EMPTY_NAMES
	return true
end

--- Closes the scan now, for a caller that needs the sorted library before it continues: a test, a
--- cache read on this thread, a service being closed.
function Library:finish()
	self:finishStep(math.huge)
end

---@param id number
---@return beat.Album?
function Library:album(id)
	return self.albumById[id]
end

--- An album by the key the scan files it under. A route written down by a previous launch names
--- an album this way: its id is only the order that launch's scan found it in.
---@param key string
---@return beat.Album?
function Library:findAlbum(key)
	return self.albumByKey[key]
end

---@param id number
---@return beat.Artist?
function Library:artist(id)
	return self.artistById[id]
end

--- An artist by the album artist's name, which is what the library indexes them by and what a
--- saved page keeps instead of the id a scan happened to give them.
---@param name string
---@return beat.Artist?
function Library:findArtist(name)
	return self.artistByName[name]
end

---@param id number
---@return beat.Track?
function Library:track(id)
	return self.trackById[id]
end

---@param limit number?
---@return beat.Album[]
function Library:recentlyAdded(limit)
	local kept = self.recentAdded
	if kept ~= nil and kept.limit == limit and kept.version == self.version and kept.count == #self.recent then
		return kept.list
	end
	local list = {}
	for index = #self.recent, 1, -1 do
		list[#list + 1] = self.recent[index]
		if limit ~= nil and #list >= limit then break end
	end
	self.recentAdded = { limit = limit, version = self.version, count = #self.recent, list = list }
	return list
end

---@class beat.SearchWords
---@field words string[] # Every distinct folded word the library's text holds
---@field letters number[] # Each word's letters a-z, as bits
---@field known table<string, boolean>

--- Adds the words of one folded text the list has not seen yet. A typo is looked for among
--- these rather than in every title, so each distinct word is compared once per query.
---@param vocabulary beat.SearchWords
---@param text string
local function learn(vocabulary, text)
	local known, words, letters = vocabulary.known, vocabulary.words, vocabulary.letters
	local start, length = 1, #text
	while start <= length do
		local stop = text:find(" ", start, true) or (length + 1)
		local word = text:sub(start, stop - 1)
		if not known[word] then
			known[word] = true
			local at = #words + 1
			words[at] = word
			letters[at] = searchMatch.lettersOf(word)
		end
		start = stop + 1
	end
end

--- The folded text of one album, put where the search reads it and taught to the word list. A
--- function of its own so the loop that walks the library stays flat: the fold's own scan is a
--- loop, and a trace that carries it inside the walk of every album is one the compiler leaves.
---@param vocabulary beat.SearchWords
---@param album beat.Album
local function learnAlbum(vocabulary, album)
	local text = searchFold.text(album.title .. " " .. album.artist)
	album.searchText = text
	learn(vocabulary, text)
end

---@param vocabulary beat.SearchWords
---@param artist beat.Artist
local function learnArtist(vocabulary, artist)
	local text = searchFold.text(artist.name)
	artist.searchText = text
	learn(vocabulary, text)
end

---@param vocabulary beat.SearchWords
---@param texts table<number, string>
---@param track beat.Track
local function learnTrack(vocabulary, texts, track)
	local text = searchFold.text(track.title .. " " .. track.artist .. " " .. track.album)
	texts[track.id] = text
	learn(vocabulary, text)
end

--- The folded text of everything a search looks in, made where it is missing. Only the first
--- search of a library writes them; every later one finds the fields already there. They are kept
--- on the album, artist and track because a title, an artist and an album do not change once the
--- item is in the library, so the text cannot go stale. `forgetSearch` drops them again when the
--- search screen is left.
---
--- The walk runs in slices: the search service calls this a couple of milliseconds a tick while
--- the search screen is open, so the first keystroke finds the index ready instead of waiting for
--- a full fold. A search that arrives before it finishes calls it with `math.huge` and completes
--- the rest on the spot.
---@param deadline number # Absolute time, as `wonderland.time.now` reads
---@return boolean done # False when the slice ran out and another call should continue
function Library:prepareSearch(deadline)
	local state = self.searchFold
	if state == nil or state.version ~= self.version then
		state = { version = self.version, albums = 1, artists = 1, tracks = 1 }
		self.searchFold = state
	end
	---@cast state beat.SearchFold

	local vocabulary = self.searchWords
	if vocabulary == nil then
		vocabulary = { words = {}, letters = {}, known = {} } --[[@as beat.SearchWords]]
		self.searchWords = vocabulary
	end
	---@cast vocabulary beat.SearchWords
	local sliced = deadline ~= math.huge

	local albums = self.albums
	for at = state.albums, #albums do
		local album = albums[at]
		if album.searchText == nil then
			learnAlbum(vocabulary, album)
			if sliced and time.now() >= deadline then
				state.albums = at + 1
				return false
			end
		end
	end
	state.albums = #albums + 1

	local artists = self.artists
	for at = state.artists, #artists do
		local artist = artists[at]
		if artist.searchText == nil then
			learnArtist(vocabulary, artist)
			if sliced and time.now() >= deadline then
				state.artists = at + 1
				return false
			end
		end
	end
	state.artists = #artists + 1

	-- A track's folded text is a string of a hundred bytes and more, which is too much to keep on
	-- thousands of track tables for a search nobody may type again: it lives in a column, so
	-- dropping it is giving the column back.
	local texts = self.columns.searchText
	if texts == nil then
		texts = {}
		self.columns.searchText = texts
	end
	local tracks = self.tracks
	for at = state.tracks, #tracks do
		local track = tracks[at]
		if texts[track.id] == nil then
			learnTrack(vocabulary, texts, track)
			if sliced and time.now() >= deadline then
				state.tracks = at + 1
				return false
			end
		end
	end
	state.tracks = #tracks + 1
	return true
end

--- Drops the folded text and the word list the last search made. The search screen calls this
--- when it is left: it is a few hundred kilobytes of strings kept for a search nobody is looking
--- at, and the next visit builds it again ahead of the first query.
function Library:forgetSearch()
	for _, album in ipairs(self.albums) do album.searchText = nil end
	for _, artist in ipairs(self.artists) do artist.searchText = nil end
	self.columns.searchText = nil
	self.searchWords = nil
	self.searchFold = nil
	self.sweep = nil
end

--- The index of the last space in a folded text, or 0 when it is one word.
---@param text string
---@return number
local function lastSpace(text)
	for at = #text, 1, -1 do
		if byte(text, at) == 32 then return at end
	end
	return 0
end

--- Whether a query `needle` can only match what `previous` matched, so the last sweep's results
--- are the only candidates worth scoring. Every word is required, so adding a word after the
--- previous words keeps every match. Extending the last word while both the old and the new word
--- are under four letters is also sound: matching is exact substring only there, and a longer
--- substring appears in fewer texts. A word reaching four letters brings typo matches in, and a
--- shortened or middle-edited word can bring new matches in, so those scan the whole library.
---@param previous string
---@param needle string
---@return boolean
local function narrows(previous, needle)
	local previousLength = #previous
	if #needle > previousLength
		and byte(needle, previousLength + 1) == 32
		and needle:sub(1, previousLength) == previous then
		return true
	end
	local previousAt, needleAt = lastSpace(previous), lastSpace(needle)
	if previousAt ~= needleAt then return false end
	local last = needle:sub(needleAt + 1)
	if #last >= 4 then return false end
	local previousLast = previous:sub(previousAt + 1)
	if #last <= #previousLast or last:sub(1, #previousLast) ~= previousLast then return false end
	return previous:sub(1, previousAt) == needle:sub(1, needleAt)
end

--- The items of `list` the prepared query finds: those that hold every word as written first,
--- then those that hold them with typos, each in the list's own order. `matched` is the same
--- items in the list's own order, so a query that narrows can score only them and still produce
--- the order a full scan would.
---@generic T: { searchText: string? } # An album, an artist or a track
---@param list T[]
---@return T[] matches
---@return T[] matched
local function found(list)
	---@type T[], T[]?, T[]
	local exact, near, matched = {}, nil, {}
	for at = 1, #list do
		local item = list[at]
		local score = searchMatch.score(item.searchText)
		if score == 2 then
			exact[#exact + 1] = item
			matched[#matched + 1] = item
		elseif score == 1 then
			near = near or {}
			near[#near + 1] = item
			matched[#matched + 1] = item
		end
	end
	if near ~= nil then
		for at = 1, #near do exact[#exact + 1] = near[at] end
	end
	return exact, matched
end

--- Albums, artists and tracks whose text holds every word of the query, with or without accents,
--- in any case and in any order; a word of four letters or more may also be off by a typo. What
--- holds the words as typed comes before what holds them with a typo.
---@param query string
---@return beat.Album[] albums, beat.Artist[] artists, beat.Track[] tracks
function Library:search(query)
	local needle = searchFold.text(query)
	if needle == "" then return {}, {}, {} end

	local known = self.sweep
	local previous = nil
	if known ~= nil and known.version == self.version then
		if known.needle == needle then return known.albums, known.artists, known.tracks end
		if narrows(known.needle, needle) then previous = known end
	end

	self:prepareSearch(math.huge)
	local vocabulary = assert(self.searchWords)
	searchMatch.prepare(needle, vocabulary.words, vocabulary.letters)
	local albums, albumCandidates
	local artists, artistCandidates
	local tracks, trackCandidates
	if previous ~= nil then
		albums, albumCandidates = found(previous.albumCandidates)
		artists, artistCandidates = found(previous.artistCandidates)
		tracks, trackCandidates = found(previous.trackCandidates)
	else
		albums, albumCandidates = found(self.albums)
		artists, artistCandidates = found(self.artists)
		tracks, trackCandidates = found(self.tracks)
	end
	local sweep = {
		needle = needle,
		version = self.version,
		albums = albums,
		albumCandidates = albumCandidates,
		artists = artists,
		artistCandidates = artistCandidates,
		tracks = tracks,
		trackCandidates = trackCandidates
	}
	self.sweep = sweep
	return sweep.albums, sweep.artists, sweep.tracks
end

-- Taking a library in runs once a launch, a few microseconds a track, and compiling it costs more than
-- it saves: a few thousand tracks go in a quarter faster interpreted, and without the traces that
-- nothing would run again. What reads and writes one field of a track is compiled as ever.
for _, once in ipairs({ newAlbum, newArtist, place, completeCached, Library.add, Library.addCached }) do
	jit.off(once)
end

return Library
