-- The last scanned library, kept so a launch can draw the songs it already knows before (or
-- instead of) walking the folder again. Only the fields a Track is made from are written: a scan
-- can rebuild every index and album from them, and a picture is still read from the file itself
-- when a cover is first requested.
require("beat.interp") -- the cache-load thread's state honours BEAT_INTERP too
local fs = require("fs")
local json = require("json")
local buffer = require("string.buffer")
local rows = require("beat.app.services.library.rows")
local path = require("path")
local time = require("wonderland.time")
local paths = require("beat.paths")
local Library = require("beat.music.library")
local Log = require("beat.log")
local files = require("beat.files")

local LibraryCache = {}

-- Raised when what a scan reads changes, so a cache written by an older scan is read again rather
-- than trusted: 7 files a track with no album tag as a single of its own, where 6 named it after
-- its folder. 6 added each track's audio fingerprint, which the listener's tags are keyed by, and
-- a cache written before it has none, so every track must be read once to get one. 5 was treble's
-- exact length for an MP3 with no length header, where 4 had a guess.
local VERSION = 7

-- The version before it, which is still read when it will group every track the way 7 does; see
-- `sameGrouping`. A full re-inspect is a long walk of a remote folder, so a cache that already
-- says the right things is not thrown away over the number in its header.
local PREVIOUS = 6

--- Whether a 6 cache recorded a track the way 7 would group it. 6 named a file with no album tag
--- after its folder, and a file with no artist tag after its folder's parent, while 7 makes the
--- first a single named after its own title and calls the second an unknown artist; both wrote
--- the same album, key and artist for a file whose tags named them. A record whose album is its
--- folder's name, or whose artist is its folder's parent's name, may be either, and nothing in
--- the record says which, so it is left out of what the cache loads and read again instead.
---@param row table<number, unknown>
---@return boolean
local function sameGrouping(row)
	local dir = path.dirname(row[rows.PATH] --[[@as string]])
	return row[rows.ALBUM] ~= path.basename(dir) and row[rows.ARTIST] ~= path.basename(path.dirname(dir))
end

local function cacheFile()
	return paths.file("library.json")
end

--- Fills `record` with one track, reusing tables that are already there: a save packs every track
--- into the same scratch table so a large library does not build a second full copy of itself.
--- Every field is assigned each time, so a value a previous track wrote is gone when this one does
--- not have one.
---@param record json.Object
---@param track beat.Track
---@param key string? # The album the scan put it in, which its tags alone do not always say
local function packInto(record, track, key)
	record.path = track.path
	record.key = key
	record.title = track.title
	record.artist = track.artist
	record.album = track.album
	record.albumArtist = track.albumArtist
	record.number = track.number
	record.disc = track.disc
	record.year = track.year
	record.genre = track.genre
	record.duration = track.duration
	record.format = track.format
	record.sampleRate = track.sampleRate
	record.channels = track.channels
	record.hasPicture = track.hasPicture
	record.coverPath = track.coverPath
	record.coverCache = track.coverCache
	record.modified = track.modified
	record.fingerprint = track.fingerprint
	return record
end

--- One track as a cache record: only the fields a Track is made from, plus the album key the scan
--- filed it under. A scan also writes these for the library already loaded, so an inspector can
--- take a file it has not touched from one instead of reading it again.
---@param track beat.Track
---@param key string? # The album the scan put it in, which its tags alone do not always say
---@return table
function LibraryCache.pack(track, key)
	return packInto({}, track, key)
end

-- Records are batched into strings of this many bytes before a write: one write per track is a
-- syscall per track, while one string for the whole library is the copy a save is avoiding.
local CHUNK = 64 * 1024

---@class beat.LibraryCacheWriter
---@field library beat.Library
---@field file string
---@field tmp string
---@field batch string.buffer
---@field record json.Object
---@field index number # The next track to pack
---@field first boolean # Whether the next record is the first in the array
---@field committed boolean # Whether the last chunk and the rename have been handed to the file worker
---@field finished boolean
---@field failed string?
local Writer = {}
Writer.__index = Writer

--- Drops a save that will never be read: its temp file is removed, and the cache the last
--- completed save wrote stays exactly where it was. The file worker does the jobs in order, so a
--- save started after this one opens its temp file only once this one's is gone.
function Writer:abort()
	if self.finished or self.committed then return end
	self.finished = true
	self.failed = "cancelled"
	files.discard(self.tmp)
end

---@param self beat.LibraryCacheWriter
---@param message string
local function fail(self, message)
	self.finished = true
	self.failed = message
	files.discard(self.tmp)
	Log.write("error", "library cache could not be written to " .. self.file)
end

--- Packs tracks until the budget is spent, handing each 64 KiB of them to the file worker.
--- Answers "more" while there are tracks left or the worker has not yet said the temp file was
--- renamed over the cache, "done" once it has, and "failed" when an encode or a write did not
--- work. `budget` is in seconds: a save takes a few milliseconds a tick rather than the whole
--- library in one, and the disk is never written from this thread.
---@param budget number?
---@return "more"|"done"|"failed"
---@return string? err
function Writer:step(budget)
	if self.finished then
		if self.failed ~= nil then return "failed", self.failed end
		return "done"
	end
	if self.committed then
		files.poll()
		if self.finished then return self:step(0) end
		return "more"
	end

	local clock = time.now
	local deadline = clock() + (budget or math.huge)
	local library = self.library
	local tracks = library.tracks
	local count = #tracks
	local batch, record = self.batch, self.record
	local at = self.index

	while at <= count do
		local track = tracks[at]
		if track == nil then break end
		local album = library:album(track.albumId)
		packInto(record, track, album?.key)
		local ok, encoded = pcall(json.encode, record)
		if not ok then
			fail(self, tostring(encoded))
			return "failed", self.failed
		end
		---@cast encoded string
		if self.first then
			self.first = false
		else
			batch:put(",")
		end
		batch:put(encoded)
		if #batch >= CHUNK then files.append(self.tmp, batch:get()) end
		at += 1
		if clock() >= deadline then break end
	end

	self.index = at
	if at <= count then return "more" end

	-- The last partial batch and the closing bracket, then the rename that makes it the cache.
	batch:put("]}")
	files.append(self.tmp, batch:get())
	self.committed = true
	files.commit(self.tmp, self.file, function(result)
		self.finished = true
		if not result.ok then
			self.failed = result.err or "library cache write failed"
			Log.write("error", "library cache could not be written to " .. self.file)
		end
	end)
	return "more"
end

--- The cache a scan is about to replace, opened for writing a slice at a time: the file worker
--- makes the folder, creates the temp file and writes the header, and `step` fills it. A nil
--- answer is a save that could not even start, such as a root that cannot be encoded.
---@param library beat.Library
---@return beat.LibraryCacheWriter? writer
---@return string? err
function LibraryCache.openSave(library)
	local file = cacheFile()
	local tmp = file .. ".tmp"
	local rootOk, encodedRoot = pcall(json.encode, library.root)
	if not rootOk then
		Log.write("error", "library cache could not be written to " .. file)
		return nil, tostring(encodedRoot)
	end

	files.open(tmp, '{"version":' .. tostring(VERSION) .. ',"root":' .. encodedRoot .. ',"tracks":[')
	return setmetatable({
		library = library,
		file = file,
		tmp = tmp,
		batch = buffer.new(CHUNK),
		record = {},
		index = 1,
		first = true,
		committed = false,
		finished = false,
		failed = nil
	}, Writer)
end

--- Writes the cache a track at a time, into a temp file renamed over the old one once it is
--- complete, so a crash or a full disk leaves the previous cache readable. Nothing holds the whole
--- library twice: one scratch record is encoded at a time and a bounded batch is written out.
--- The blocking form of `openSave`/`step`, which waits for the file worker: for tests and tools,
--- never a frame.
---@param library beat.Library
---@return boolean
---@return string? err
function LibraryCache.save(library)
	local writer, openErr = LibraryCache.openSave(library)
	if writer == nil then return false, openErr end

	while true do
		local status, stepErr = writer:step(math.huge)
		if status == "done" then return true end
		if status == "failed" then return false, stepErr end
		files.drain()
	end
end

--- Where the cache file is. A thread cannot be handed the function `paths.directory` overrides,
--- so the caller that starts a read passes this string instead.
---@return string
function LibraryCache.file()
	return cacheFile()
end

--- The `json` module that can stream a file. A thread started under `lde run` begins with lde's
--- own tool bundle in `package.preload`, and the `json` there is not the app's: it has no `stream`.
--- The app's module is on `package.path` in a source run, so it is required again with the
--- preloaded one out of the way; a compiled program carries the app's modules in its preload and
--- this returns them as they are.
---@return unknown
local function streamingJson()
	local found = require("json")
	if found.stream ~= nil then return found end

	local preloaded = package.preload["json"]
	package.preload["json"] = nil
	package.loaded["json"] = nil
	local ok, appJson = pcall(require, "json")
	if ok and type(appJson) == "table" and appJson.stream ~= nil then return appJson end

	package.preload["json"] = preloaded
	package.loaded["json"] = found
	return found
end

--- A json module this file can read a cache with.
---@class beat.JsonModule
---@field Document { open: fun(path: string): json.Document }
---@field stream fun(path: string, key: string): json.Stream?

---@param value unknown
---@return value is beat.JsonModule
local function isJsonModule(value)
	return type(value) == "table" and type(value.stream) == "function" and type(value.Document) == "table"
end

-- What a lookup gives for a key that is not there: a default of nil would mean "raise".
local MISSING = {}

--- Whether a cache with this header can be read for `root`: written for it, by a scan that grouped
--- tracks the way this one does or nearly so.
---@param version unknown
---@param root unknown
---@param wanted string
---@return boolean
local function readable(version, root, wanted)
	return root == wanted and (version == VERSION or version == PREVIOUS)
end

--- Takes every record of a cache to `take`, in order, as a row that is emptied and filled again for
--- the next: `take` copies what it keeps. The file is streamed, so neither its text nor a tree of
--- it is ever in memory, only the record being read. `take` answers false to stop.
---
--- Raises when the file cannot be read or stops being JSON partway, with some records taken.
---@param module beat.JsonModule
---@param file string
---@param root string
---@param take fun(row: table<number, unknown>): boolean?
---@return "done"|"rejected"|"stopped" outcome # "rejected" for a cache written for another root or version
---@return string[]? outdated # Tracks an older cache may have grouped by folder, to read again
local function eachRow(module, file, root, take)
	local outdated = nil
	local version
	local row = rows.new()

	---@param item json.Value
	---@return "rejected"|"stopped"|nil
	local function each(item)
		if not item:is("object") then return "rejected" end
		rows.clear(row)
		item:pick(rows.SLOTS, row --[[@as table<string|integer, json.Data>]])
		local filed = row[rows.PATH]
		if type(filed) ~= "string" then return "rejected" end
		if version == PREVIOUS and not sameGrouping(row) then
			outdated = outdated or {}
			outdated[#outdated + 1] = filed
		elseif take(row) == false then
			return "stopped"
		end
		return nil
	end

	local stream = module.stream(file, "tracks")
	if stream ~= nil and stream.fields.version ~= nil and stream.fields.root ~= nil then
		version = stream.fields.version
		if not readable(version, stream.fields.root, root) then
			stream:close()
			return "rejected"
		end
		local item = stream:next()
		while item ~= nil do
			local ended = each(item)
			if ended ~= nil then
				stream:close()
				return ended
			end
			item = stream:next()
		end
		return "done", outdated
	end
	if stream ~= nil then stream:close() end

	-- Every cache beat writes has its header first. One that does not was put together by something
	-- else, and what it is for is only known once all of it is read.
	local document = module.Document.open(file)
	local ended = "rejected"
	local value = document:root()
	if value:is("object") then
		local header = value:pick({ version = 1, root = 2 }, {})
		local tracks = value:get("tracks", MISSING)
		version = header[1]
		---@cast tracks json.Value
		if readable(version, header[2], root) and tracks ~= MISSING and (tracks:is("array") or tracks:is("object")) then
			ended = "done"
			for _, item in tracks:children() do
				local stopped = each(assert(item))
				if stopped ~= nil then
					ended = stopped
					break
				end
			end
		end
	end
	document:free()
	return ended --[[@as "done"|"rejected"|"stopped"]], outdated
end

--- How many messages the loading thread may be ahead of the window. The window takes a few dozen a
--- tick, so this keeps it fed across the frame between two of them; without it the thread, which
--- reads far faster than the window builds a library, leaves nearly the whole cache waiting in
--- the channel, as large in memory there as it is on disk.
LibraryCache.AHEAD = 64

--- How many messages the window answers with one credit: half of `AHEAD`, so the thread is told to
--- go on while it still has as many again to send.
LibraryCache.CREDIT = LibraryCache.AHEAD / 2

--- Reads the cache on a thread and pushes its records through a channel, a batch at a time, for
--- the app to take into a library across frames. Each message is copied when it is pushed, so a
--- large library never makes one frame decode all of it.
---
--- This is the body of the loading thread; the caller that started it keeps the other end of the
--- channels. With `first`, the records that are of it are sent before all others and an `ahead` after
--- them: a launch opens on the album it was left on without waiting for the rest. `missing`, `error` and `rejected` say why no more records follow, and `done` is always
--- the last message of a cache that was read.
---@param file string
---@param root string
---@param events threading.Channel
---@param batch number # Records one message carries
---@param credits threading.Channel? # Where the window says it has taken `CREDIT` more messages; without it nothing waits
---@param first { slot: number, value: string }? # What a record has in one of its slots to be sent first
function LibraryCache.pour(file, root, events, batch, credits, first)
	---@param kind string
	---@param message string?
	local function stop(kind, message)
		events:push({ kind = kind, message = message })
		events:close()
	end

	if not fs.isfile(file) then return stop("missing") end

	local module = streamingJson()
	if not isJsonModule(module) then return stop("error", "the json module cannot stream a file") end

	-- The rows of one message, filled again for the next: a push copies them.
	local held = {}
	for at = 1, batch do held[at] = rows.new() end
	local records, count = {}, 0
	local message = { kind = "records", records = records }
	local sent = 0

	---@type table<unknown, boolean>
	local ahead = {}
	if first ~= nil then
		local slot, value = first.slot, first.value
		local read, answer = pcall(eachRow, module, file, root, function(row)
			if row[slot] ~= value then return true end
			ahead[row[rows.PATH]] = true
			return events:push({ kind = "records", records = { row } })
		end)
		-- What is wrong with the file is said by the read below, which meets the same.
		if read and answer == "done" and next(ahead) ~= nil then events:push({ kind = "ahead" }) end
	end

	local ok, outcome, outdated = pcall(eachRow, module, file, root, function(row)
		if ahead[row[rows.PATH]] then return true end
		count += 1
		local record = held[count] --[[@as table<number, unknown>]]
		rows.copy(row, record)
		records[count] = record
		if count < batch then return true end
		if not events:push(message) then return false end
		count = 0
		sent += 1
		if credits ~= nil and sent >= LibraryCache.AHEAD and sent % LibraryCache.CREDIT == 0 then
			-- Nothing to take is a window that has closed its side: the load was cancelled.
			return credits:take() ~= nil
		end
		return true
	end)
	if not ok then
		Log.write("error", "library cache could not be read: " .. tostring(outcome))
		return stop("error", tostring(outcome))
	end
	if outcome == "rejected" then return stop("rejected") end
	if outcome == "stopped" then return events:close() end

	if count > 0 then
		for at = count + 1, batch do records[at] = nil end
		if not events:push(message) then return events:close() end
	end
	events:push({ kind = "done", outdated = outdated })
	events:close()
end

--- Reads the cache back into a library, a record at a time: only the library outlives the read.
---@param root string
---@return beat.Library?
---@return string[]? outdated # Tracks an older cache may have grouped by folder, to read again
function LibraryCache.load(root)
	local file = cacheFile()
	if not fs.isfile(file) then return nil end

	---@type unknown
	local module = json
	if not isJsonModule(module) then return nil end
	local library = Library.new(root)
	local record = {}
	local ok, outcome, outdated = pcall(eachRow, module, file, root, function(row)
		library:addCached(rows.unpack(row, record))
	end)
	if not ok then
		Log.write("error", "library cache could not be read: " .. tostring(outcome))
		return nil
	end
	if outcome ~= "done" then return nil end
	library:finish()
	return library, outdated
end

return LibraryCache
