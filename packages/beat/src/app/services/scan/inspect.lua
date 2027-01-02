-- One shard of a scan, on a thread of its own: reads the files the coordinator handed it, pushes
-- the tracks it finds back through a channel, and fills the local cover cache. Four of these run
-- at once so a high-latency mount keeps more than one file read in flight.
--
-- The shard and what the library already knows about its files arrive as the thread's own copies;
-- nothing here reads the app's tables. Closing the channel is what a cancelled scan looks like
-- from inside: every push then answers false, and the shard stops at the next file.
--
-- In a browser the threads share the page's own, so a shard never waits for a file there: it asks for
-- several at once and inspects each when its data has arrived.
require("beat.interp") -- an inspector thread's state honours BEAT_INTERP too
local fs = require("fs")
local json = require("json")
local path = require("path")
local names = require("beat.music.names")
local artwork = require("beat.music.artwork")
local artworkCache = require("beat.music.artwork_cache")
local audio = require("treble.audio")
local time = require("wonderland.time")
local threading = require("threading")
local platform = require("beat.platform")
local rows = require("beat.app.services.library.rows")

local Inspect = {}

local COVER_SIZE = artwork.CACHE_SIZE
local PROGRESS_EVERY = 32
local PROGRESS_SECONDS = 0.25
-- What a shard has under way at once in a browser. A network drive reads sixteen files at a time as fast
-- as sixty-four, but then each takes seven times as long and nothing appears for many seconds.
local BROWSER_FILES = 4
-- A phone is the other way around: it takes long to open a file, and no longer for many at once.
local PHONE_FILES = 16
-- Fewer files than this are read before a thread of their own has started.
local LEAST_FOR_READERS = 24
-- An Opus file has to be read from end to end for its fingerprint. A browser may be reading it off a
-- network drive, so its tracks go by their paths there.
local SKIM = platform.web and { skim = true } or nil

-- Error text is shown in a toast and on the settings screen: bytes that would draw as garbage are
-- replaced rather than passed through.
---@param value unknown
local function clean(value)
	local text = tostring(value):gsub("[%z\1-\31\127]", "?")
	-- Only UTF-8 can be encoded: most names beyond ASCII are.
	return pcall(json.encode, text) and text or (text:gsub("[\128-\255]", "?"))
end

-- The library cache is JSON, which only carries UTF-8. treble decodes ID3 text to UTF-8, but a
-- WAV's RIFF INFO chunk and a Vorbis comment are handed over as the bytes the file stores, and a
-- tagger can write those in any code page. Such a value is dropped, and the track falls back to
-- its file name for it, rather than making the whole library fail to save.
---@param info treble.audio.Inspect
local function dropUnsendableTags(info)
	local tags = info.tags
	if type(tags) ~= "table" then return end
	for key, value in pairs(tags) do
		if type(value) == "string" and not pcall(json.encode, value) then tags[key] = nil end
	end
end

---@class beat.InspectorState
---@field events threading.Channel
---@field control threading.Channel
---@field index number
---@field root string
---@field known table<string, table>
---@field cached table<string, string|false>
---@field triedFolder table<string, boolean>
---@field usedCovers table<string, boolean>
---@field inspected number
---@field tracks number
---@field skipped number
---@field errors { path: string, message: string }[]
---@field current string?
---@field making table<string, beat.InspectedFile> # The file each album's cover is being made from
---@field browser beat.BrowserFiles? # Only in a browser
---@field readers beat.ScanReaders? # Only there, too: who reads for this one

---@class beat.BrowserFiles
---@field later fun(file: string, on: boolean): boolean
---@field loading fun(file: string): boolean
---@field read fun(file: string, cover: string?, early: number, read: function, ...: unknown): boolean, boolean, unknown
---@field files fun(): beat.PickedFiles

---@class beat.InspectedFile
---@field entry beat.ScanEntry
---@field early number # Reads of it that came before its data
---@field info treble.audio.Inspect?
---@field isAsked boolean? # A reader has it
---@field answer beat.ScanAnswer? # What that reader found

---@param state beat.InspectorState
---@param path string
---@param message string
local function recordError(state, path, message)
	state.skipped += 1
	if #state.errors < 100 then
		state.errors[#state.errors + 1] = { path = clean(path), message = clean(message) }
	end
end

--- Calls `read`, which reads the file or the picture beside it, without waiting for either in a
--- browser. What it answers is worth nothing when it was too early.
---@param state beat.InspectorState
---@param file beat.InspectedFile
---@param read function
---@return boolean early
---@return boolean ok
---@return unknown result
local function readFrom(state, file, read, ...)
	local browser = state.browser
	if browser == nil then return false, pcall(read, ...) end
	local early, ok, result = browser.read(file.entry.path, file.entry.cover, file.early, read, ...)
	if early then file.early += 1 end
	return early, ok, result
end

--- The same from one of the readers.
---@param readers beat.ScanReaders
---@param file beat.InspectedFile
---@param kind "inspect"|"cover"
---@param ... unknown # What the cover is made of, how large, and the folder of the library
---@return boolean early # Whether its answer is still on its way
---@return boolean ok
---@return unknown result
---@return string? bytes
local function askFor(readers, file, kind, ...)
	local answer = file.answer
	if answer == nil then
		if not file.isAsked then readers:ask(file, kind, ...) end
		return true, false, nil
	end
	file.isAsked, file.answer = nil, nil
	return false, answer.ok, answer.result, answer.bytes
end

--- Makes the cover of an album, or finds the one that was made before.
---@param state beat.InspectorState
---@param file beat.InspectedFile
---@param source { path: string, hasPicture: boolean, coverPath: string?, modified: number?, coverModified: number? }
---@return boolean early
---@return boolean ok
---@return unknown result
local function makeCover(state, file, source)
	local readers = state.readers
	if readers == nil then return readFrom(state, file, artwork.cacheCover, source, COVER_SIZE, state.root) end
	local made = not file.isAsked and artworkCache.fileFor(state.root, source, COVER_SIZE) or nil
	if made ~= nil and fs.isfile(made) then return false, true, made end
	local early, ok, result, bytes = askFor(readers, file, "cover", source, COVER_SIZE, state.root)
	if early or type(result) ~= "string" then return early, ok, result end
	fs.mkdirAll(path.dirname(result))
	return false, ok, bytes ~= nil and fs.write(result, bytes) and result or nil
end

---@param state beat.InspectorState
---@param file beat.InspectedFile
---@return boolean? keepGoing # False when the channel closed, which is a cancelled scan; nil to come back to the file
local function inspectOne(state, file)
	local entry = file.entry
	local stat = fs.stat(entry.path)
	local fileEntry = {
		path = entry.path,
		dir = entry.dir,
		name = entry.name,
		ext = entry.ext,
		modifyTime = stat?.modifyTime
	}

	local record = state.known[entry.path]
	if record ~= nil then
		local cover = record[rows.COVER_CACHE]
		-- A cover the cache no longer holds is made again, so a rescan restores a cleaned cache.
		if record[rows.MODIFIED] == fileEntry.modifyTime
			and (cover == nil or (type(cover) == "string" and fs.isfile(cover))) then
			if type(cover) == "string" then state.usedCovers[cover] = true end
			state.tracks += 1
			return state.events:push({ type = "reused", record = record })
		end
	end

	local info = file.info
	if info == nil then
		local early, ok, result
		if state.readers ~= nil then early, ok, result = askFor(state.readers, file, "inspect")
		else early, ok, result = readFrom(state, file, audio.inspect, entry.path, SKIM) end
		if early then return nil end
		if not ok or result == nil then
			recordError(state, entry.path, ok ? "not an audio file this library reads" : tostring(result))
			return true
		end
		info = result --[[@as treble.audio.Inspect]]
		file.info = info
	end

	local key = names.albumKey(info.tags, entry.dir, entry.path)
	local coverCache = state.cached[key]
	if coverCache == nil then
		local source
		if info.hasPicture then
			source = { path = entry.path, hasPicture = true, coverPath = entry.cover, modified = fileEntry.modifyTime }
		elseif not names.isSingleKey(key) and entry.cover ~= nil and not state.triedFolder[key] then
			-- A single is its own album, so the picture beside it belongs to no album of its own.
			local coverStat = fs.stat(entry.cover)
			source = {
				path = entry.path,
				hasPicture = false,
				coverPath = entry.cover,
				modified = fileEntry.modifyTime,
				coverModified = coverStat?.modifyTime
			}
		end

		if source ~= nil then
			-- One cover an album: its other files come back when this one has it.
			local maker = state.making[key]
			if maker ~= nil and maker ~= file then return nil end
			state.making[key] = file
			local early, ok, result = makeCover(state, file, source)
			if early then
				-- Made of half a picture.
				if ok and type(result) == "string" then fs.delete(result) end
				return nil
			end
			state.making[key] = nil
			if not ok then error(result, 0) end
			if not info.hasPicture then state.triedFolder[key] = true end
			coverCache = result --[[@as string?]]
		end

		if coverCache ~= nil then state.cached[key] = coverCache end
	end
	if type(coverCache) == "string" then state.usedCovers[coverCache] = true end

	dropUnsendableTags(info)
	state.tracks += 1
	return state.events:push({
		type = "track",
		info = info,
		entry = fileEntry,
		cover = entry.cover,
		coverCache = coverCache
	})
end

---@param state beat.InspectorState
---@param entries beat.ScanEntry[]
---@return boolean finished # False when a push closed the channel: the scan was cancelled
local function walk(state, entries)
	local lastProgress = time.now()
	local browser = state.browser
	local most = browser == nil and 1 or browser.files().isSlow() and PHONE_FILES or BROWSER_FILES
	if state.readers ~= nil then most = math.max(most, state.readers:room()) end
	---@type beat.InspectedFile[]
	local files = {}
	local at, count = 0, 0

	while at < #entries or count > 0 do
		if state.readers ~= nil and not state.readers:collect() then
			state.readers:stop()
			state.readers = nil
		end
		while count < most and at < #entries do
			at += 1
			count += 1
			files[count] = { entry = entries[at], early = 0 }
		end

		local left = 0
		for index = 1, count do
			-- A cancelled scan closes the channel the job reads and sends this shard one message.
			-- The check is between files, so a read already under way is finished rather than torn.
			if state.control:pop() ~= nil then return false end

			local file = assert(files[index])
			local entry = file.entry
			local outcome
			if browser == nil or not (browser.loading(entry.path) or entry.cover ~= nil and browser.loading(entry.cover)) then
				state.current = entry.path
				outcome = inspectOne(state, file)
				if outcome == false then return false end
			end

			if outcome == nil then
				left += 1
				files[left] = file
			else
				state.inspected += 1
				local now = time.now()
				if state.inspected % PROGRESS_EVERY == 0 or now - lastProgress >= PROGRESS_SECONDS then
					local sent = state.events:push({
						type = "progress",
						worker = state.index,
						inspected = state.inspected,
						tracks = state.tracks,
						skipped = state.skipped,
						current = clean(state.current)
					})
					if not sent then return false end
					lastProgress = now
				end
			end
		end

		for index = left + 1, count do files[index] = nil end
		-- Nothing has arrived: the page has the time until something does.
		if left == count then threading.sleep(8) end
		count = left
	end

	return true
end

--- Inspects a shard and pushes every track through the channel the coordinator reads.
---
--- This is the whole of a scan inspector thread; `beat.app.services.scan.job` starts it and never
--- touches its tables again. `known` is keyed by path and holds the records the library says it
--- already read.
---@param entries beat.ScanEntry[]
---@param known table<string, table>
---@param root string
---@param events threading.Channel
---@param control threading.Channel
---@param index number
---@param inspectors number # How many of these there are
function Inspect.run(entries, known, root, events, control, index, inspectors)
	---@type beat.InspectorState
	local state = {
		events = events,
		control = control,
		index = index,
		root = root,
		known = known,
		cached = {},
		triedFolder = {},
		usedCovers = {},
		inspected = 0,
		tracks = 0,
		skipped = 0,
		errors = {},
		current = nil,
		making = {},
		browser = platform.web and require("beat.app.services.system.browser") or nil
	}

	-- Handing a file over makes the page ask for its size, which is what takes so long on a phone.
	local unknown = 0
	for _, entry in ipairs(entries) do
		if known[entry.path] == nil then unknown += 1 end
	end
	if state.browser ~= nil and unknown >= LEAST_FOR_READERS and not state.browser.files().isSlow() then
		state.readers = require("beat.app.services.scan.readers").start(inspectors, SKIM)
	end

	local ok, finished = pcall(walk, state, entries)
	if state.readers ~= nil then state.readers:stop() end

	if not ok then
		events:push({ type = "error", worker = index, message = clean(tostring(finished)) })
	elseif finished then
		local covers = {}
		for cover in pairs(state.usedCovers) do covers[#covers + 1] = cover end
		events:push({
			type = "done",
			worker = index,
			inspected = state.inspected,
			tracks = state.tracks,
			skipped = state.skipped,
			errors = state.errors,
			covers = covers
		})
	end

	-- The job holds both channels until this thread has been joined, so what is given back here is
	-- this state's own reference.
	events:close()
	control:close()
end

return Inspect
