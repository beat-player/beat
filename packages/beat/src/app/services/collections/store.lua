-- Tags and playlists are user data, so they live beside settings rather than in the scan cache:
-- they survive a rescan and are keyed by a track key -- the audio's fingerprint where the scan
-- has one -- so a move or a rename does not detach them.
local json = require("json")
local files = require("beat.files")
local paths = require("beat.paths")
local Taxonomy = require("beat.app.services.collections.taxonomy")
local Log = require("beat.log")

local TagStore = {}

local VERSION = 2

---@param dir string?
local function storeFile(dir)
	return paths.file("tags.json", dir)
end

--- A version-1 file is read rather than dropped: it keyed tracks by path, and `Taxonomy:adopt`
--- moves each entry onto the key of the track at that path as soon as a library holds one.
---@param version unknown
local function readable(version)
	return type(version) == "number" and (version == 1 or version == VERSION)
end

---@param dir string?
---@return beat.Taxonomy
function TagStore.load(dir)
	-- Through the file worker's queue: a save that has not reached the disk yet is what is read.
	local file = storeFile(dir)
	local bytes = files.read(file)
	if bytes == nil then return Taxonomy.new() end

	local ok, decoded = pcall(|| -> json.decode(bytes):unpack())

	if not ok then
		Log.write("error", "tags could not be read: " .. tostring(decoded))
		return Taxonomy.new()
	end

	if type(decoded) ~= "table" or not readable(decoded.version) then
		return Taxonomy.new()
	end

	-- A version-1 file is the only record of which path each tag belonged to before adoption, so
	-- a copy is kept beside it before the first version-2 save replaces it. The copy is queued
	-- ahead of any save, and one already there is never touched, so this cannot lose the original.
	if decoded.version == 1 then files.copy(file, paths.file("tags.v1.json", dir), nil, true) end

	local unpacked, taxonomy = pcall(Taxonomy.unpack, decoded)
	if not unpacked then return Taxonomy.new() end
	return taxonomy
end

--- Encodes the taxonomy here, where it is small, and has the file worker write it: a toggle
--- draws its check before the disk answers, and a write the worker has not started yet takes the
--- newer document instead, so a run of toggles is one write. The answer says whether the document
--- could be encoded; a write that fails is logged.
---@param taxonomy beat.Taxonomy
---@param dir string?
---@return boolean
---@return string? err
function TagStore.save(taxonomy, dir)
	local ok, encoded = pcall(json.encode, taxonomy:pack())
	if not ok then
		Log.write("error", "tags could not be encoded: " .. tostring(encoded))
		return false, tostring(encoded)
	end
	files.write(storeFile(dir), encoded)
	return true
end

return TagStore
