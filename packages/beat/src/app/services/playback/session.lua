-- Where listening stopped: the queue as it stood and how far into its track it had got, so a launch
-- carries on from there. It sits beside the tags rather than in the library cache, because a rescan
-- does not end a session; the queue names its tracks by path for the same reason.
local json = require("json")
local paths = require("beat.paths")
local Log = require("beat.log")
local files = require("beat.files")

---@class beat.Session
---@field queue table<string, unknown>? # A packed `beat.Queue`; nothing when nothing was queued
---@field seconds number # How far into the current track
---@field cover string? # The cached cover of the current track, which a launch takes its color from before it has a library

--- The session file's decoded table: every field is checked before use.
---@class beat.SessionData
---@field version unknown
---@field queue unknown
---@field seconds unknown

---@param value unknown
---@return value is beat.SessionData
local function isSessionData(value)
	return type(value) == "table"
end

---@param value unknown
---@return value is table<string, unknown>
local function isPackedQueue(value)
	return type(value) == "table"
end

local Session = {}

local VERSION = 1

---@param dir string?
local function sessionFile(dir)
	return paths.file("session.json", dir)
end

---@param dir string?
---@return beat.Session?
function Session.load(dir)
	local bytes = files.read(sessionFile(dir))
	if bytes == nil then return nil end

	local ok, decoded = pcall(|| -> json.decode(bytes):unpack())
	if not ok then
		Log.write("error", "the session could not be read: " .. tostring(decoded))
		return nil
	end

	if not isSessionData(decoded) or decoded.version ~= VERSION then return nil end
	local queue = decoded.queue
	local seconds = decoded.seconds
	return {
		queue = isPackedQueue(queue) and queue or nil,
		seconds = type(seconds) == "number" ? math.max(0, seconds) : 0
	}
end

--- The cached cover of the track the last session stopped at, without reading its queue.
---@param dir string?
---@return string?
function Session.cover(dir)
	local bytes = files.read(sessionFile(dir))
	if bytes == nil then return nil end
	local ok, cover = pcall(function() return json.decode(bytes):pick({ cover = 1 }, {})[1] end)
	return ok and type(cover) == "string" and cover or nil
end

-- A failure is logged rather than shown: a read-only config directory must not interrupt playback.
---@param session beat.Session
---@param dir string?
---@param queueJson string? # The queue already encoded, so a write that only moves the play head need not encode it again
---@return boolean
function Session.save(session, dir, queueJson)
	local folder = dir or paths.directory()
	local ok, encoded
	if queueJson ~= nil then
		-- The queue's part was encoded by `encodeQueue` and is still valid; only the number beside
		-- it moved. The keys and their order are the same as an encode of the whole table would
		-- write, so a session file written this way is read by the same loader.
		local cover = session.cover ~= nil and ',"cover":' .. json.encode(session.cover) or ""
		encoded = '{"version":' .. tostring(VERSION) .. ',"queue":' .. queueJson .. ',"seconds":' .. tostring(session.seconds) .. cover .. '}'
	else
		ok, encoded = pcall(json.encode, { version = VERSION, queue = session.queue, seconds = session.seconds, cover = session.cover })
		if not ok then
			Log.write("error", "the session could not be encoded: " .. tostring(encoded))
			return false
		end
	end
	-- Written by the file worker, which also makes the folder: a play-head save comes every few
	-- seconds while a track plays, and a home on a network mount must not hold those frames.
	files.write(sessionFile(folder), encoded)
	return true
end

--- Encodes one queue for `save` to put in a session file. The playback service keeps the result
--- while the queue stays the same, so saving only the play head does not encode every track path
--- again.
---@param packed table<string, unknown>
---@return string?
function Session.encodeQueue(packed)
	local ok, encoded = pcall(json.encode, packed)
	if not ok then
		Log.write("error", "the session queue could not be encoded: " .. tostring(encoded))
		return nil
	end
	return encoded --[[@as string]]
end

return Session
