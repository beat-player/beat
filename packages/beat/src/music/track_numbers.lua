-- The numbers of every track in a library, a row a track in one block of C memory.
--
-- A number in a Lua table is eight bytes in an array and twenty-four in a record, and a library of a
-- few thousand tracks holds ten a track. A row here is forty bytes for all of them. The block is
-- outside Lua's heap because it is grown while the library loads, and what a Lua heap grew to is
-- resident for as long as the process runs.
--
-- A field takes the numbers a tag comes to. One it has no room for -- a year of 40000, half a disc --
-- is refused by `set`, and it is the caller's to keep somewhere else.
local ffi = require("ffi")
local memory = require("beat.memory")

local rowType = ffi.typeof([[
	struct {
		double duration, modified;
		int32_t albumId, artistId, sampleRate;
		int16_t number, disc, year;
		int8_t channels, hasPicture;
	}
]])
local rowPointer = ffi.typeof("$ *", rowType)
local ROW_BYTES = ffi.sizeof(rowType)

--- One track's numbers. A field holds its entry in `EMPTY` where the track has no value for it.
---@class beat.TrackNumberRow: ffi.cdata*
---@field duration number
---@field modified number
---@field albumId number
---@field artistId number
---@field sampleRate number
---@field number number
---@field disc number
---@field year number
---@field channels number
---@field hasPicture number

-- What a field that was never given a value holds, which is the lowest number its type has: that is
-- also what says which fields there are. The two lengths of time are doubles and hold no number.
local NONE, NONE_32, NONE_16, NONE_8 = 0 / 0, -2147483648, -32768, -128
---@type table<string, number>
local EMPTY = {
	duration = NONE,
	modified = NONE,
	albumId = NONE_32,
	artistId = NONE_32,
	sampleRate = NONE_32,
	number = NONE_16,
	disc = NONE_16,
	year = NONE_16,
	channels = NONE_8,
	hasPicture = NONE_8
}

-- How many tracks the first block has room for.
local FIRST_ROOM = 256

---@class beat.TrackNumbers
---@field rows ffi.ptr<beat.TrackNumberRow> # By track id
---@field room number # How many ids it has rows for, nought among them
local TrackNumbers = {}
TrackNumbers.__index = TrackNumbers

---@param room number
---@return ffi.ptr<beat.TrackNumberRow>
local function block(room)
	local pointer = memory.alloc(room * ROW_BYTES)
	if pointer == nil then error("out of memory", 0) end
	return ffi.gc(ffi.cast(rowPointer, pointer), memory.free) --[[@as ffi.ptr<beat.TrackNumberRow>]]
end

---@return beat.TrackNumbers
function TrackNumbers.new()
	return setmetatable({ rows = block(FIRST_ROOM), room = FIRST_ROOM }, TrackNumbers)
end

--- Whether a field is one of a track's numbers.
---@param key string
---@return boolean
function TrackNumbers.holds(key)
	return EMPTY[key] ~= nil
end

--- Makes a row for a track, with nothing in it.
---@param id number
function TrackNumbers:open(id)
	if id >= self.room then
		local room = math.max(id + 1, self.room * 2)
		local rows = block(room)
		ffi.copy(rows, self.rows, self.room * ROW_BYTES)
		memory.free(ffi.gc(self.rows --[[@as ffi.cdata*]], nil))
		self.rows, self.room = rows, room
	end
	local row = self.rows[id]
	row.duration, row.modified = NONE, NONE
	row.albumId, row.artistId, row.sampleRate = NONE_32, NONE_32, NONE_32
	row.number, row.disc, row.year = NONE_16, NONE_16, NONE_16
	row.channels, row.hasPicture = NONE_8, NONE_8
end

---@param id number
---@param key string # One `holds` answers for
---@return number|boolean|nil
function TrackNumbers:get(id, key)
	local value = self.rows[id][key]
	-- Not equal to itself is a length of time that was never given.
	if value == EMPTY[key] or value ~= value then return nil end
	if key == "hasPicture" then return value == 1 end
	return value
end

--- Writes one number, or takes it away. A value the field cannot hold leaves the field with none.
---@param id number
---@param key string # One `holds` answers for
---@param value unknown
---@return boolean held # False when the value has to be kept somewhere else
function TrackNumbers:set(id, key, value)
	local row = self.rows[id]
	local empty = EMPTY[key] or NONE
	if key == "hasPicture" then
		if type(value) == "boolean" then
			row.hasPicture = value and 1 or 0
			return true
		end
	elseif type(value) == "number" then
		if empty ~= empty then
			row[key] = value
			return value == value
		end
		-- Every whole field's lowest number is what it holds for none, and its highest is one less
		-- than that is below nought.
		if value > empty and value < -empty and value % 1 == 0 then
			row[key] = value
			return true
		end
	end
	row[key] = empty
	return value == nil
end

return TrackNumbers
