-- A cache record as a row: its values in a fixed order, in an array. A record keyed by name is a
-- hash of thirty-two slots for nineteen fields; the row is an array of nineteen, several times
-- smaller. Records cross between threads in this form -- a launch's cache read, the records a
-- rescan hands its inspectors -- and are only given names again one at a time, in a table reused
-- for each, where a library takes their values. Kept apart from the cache module so an inspector
-- thread can read a row without loading the library.
local tableNew = require("table.new")

local rows = {}

local FIELDS = {
	"path",
	"key",
	"title",
	"artist",
	"album",
	"albumArtist",
	"number",
	"disc",
	"year",
	"genre",
	"duration",
	"format",
	"sampleRate",
	"channels",
	"hasPicture",
	"coverPath",
	"coverCache",
	"modified",
	"fingerprint"
}
local COUNT = #FIELDS

-- Where the fields something other than a library reads sit in a row.
rows.PATH = 1
rows.KEY = 2
rows.ARTIST = 4
rows.ALBUM = 5
rows.ALBUM_ARTIST = 6
rows.COVER_CACHE = 17
rows.MODIFIED = 18

--- The slot each named field has in a row, for a reader that fills one straight from a document.
---@type table<string, number>
rows.SLOTS = {}
for at = 1, COUNT do rows.SLOTS[FIELDS[at] --[[@as string]]] = at end

--- A row with nothing in it, sized for every field.
---@return table<number, unknown>
function rows.new()
	return tableNew(COUNT, 0)
end

--- Copies every field of one row into another.
---@param from table<number, unknown>
---@param into table<number, unknown>
function rows.copy(from, into)
	for at = 1, COUNT do into[at] = from[at] end
end

--- Empties a row so that it can be filled again.
---@param row table<number, unknown>
function rows.clear(row)
	for at = 1, COUNT do row[at] = nil end
end

--- A row of the named fields of `record`. Sized up front so a missing value stays a hole in the
--- array rather than moving the fields after it into a hash.
---@param record table<string, unknown>
---@return table<number, unknown>
function rows.of(record)
	local row = tableNew(COUNT, 0)
	for at = 1, COUNT do row[at] = record[FIELDS[at] --[[@as string]]] end
	return row
end

--- One track as a row, the same values `LibraryCache.pack` names.
---@param track beat.Track
---@param key string? # The album the scan put it in, which its tags alone do not always say
---@return table<number, unknown>
function rows.pack(track, key)
	local row = tableNew(COUNT, 0)
	row[1] = track.path
	row[2] = key
	row[3] = track.title
	row[4] = track.artist
	row[5] = track.album
	row[6] = track.albumArtist
	row[7] = track.number
	row[8] = track.disc
	row[9] = track.year
	row[10] = track.genre
	row[11] = track.duration
	row[12] = track.format
	row[13] = track.sampleRate
	row[14] = track.channels
	row[15] = track.hasPicture
	row[16] = track.coverPath
	row[17] = track.coverCache
	row[18] = track.modified
	row[19] = track.fingerprint
	return row
end

--- Fills `record` with the named fields of a row, every field each time so nothing of the
--- previous row is left.
---@param row table<number, unknown>
---@param record table<string, unknown>
---@return table<string, unknown>
function rows.unpack(row, record)
	for at = 1, COUNT do record[FIELDS[at] --[[@as string]]] = row[at] end
	return record
end

-- Run once a record when a library is taken in: see the end of `beat.music.library`.
jit.off(rows.unpack)

return rows
