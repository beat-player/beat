-- Every write, delete, copy and rename the app asks for from the UI thread goes through here, to
-- one worker thread that does them in the order they were asked. A music folder can be a network
-- mount and so can a home directory: a delete or a settings write that waits on one must not hold
-- the frame that asked for it. One worker rather than one per call keeps two writes of the same
-- file from racing, and a write asked for again before the worker took the first is merged into
-- it, so a run of toggles writes the file once.
--
-- The UI side keeps the jobs the worker has not been handed yet and sends them all at once
-- whenever it has none outstanding; `poll` reads the answers and runs their callbacks on the UI
-- thread. A read of a file with a write still queued answers what that write will leave, so a
-- caller never has to wait for the disk to agree with it.
local fs = require("fs")
local path = require("path")
local threading = require("threading")
local Log = require("beat.log")

local files = {}

---@class beat.FileJob
---@field id number? # Given when the job is queued
---@field op "write"|"delete"|"copy"|"move"|"mkdir"|"read"|"list"|"trash"|"open"|"append"|"commit"|"discard"
---@field path string?
---@field to string? # Where a copy, a move or a committed stream ends up
---@field data string? # What a write, an open or an append puts in the file
---@field mode number? # Permissions a write leaves on its file
---@field keep boolean? # A copy leaves a destination that is already there as it is
---@field paths string[]? # The files a trash job takes
---@field root string? # The trash a trash job moves them into

---@class beat.FileResult
---@field id number
---@field ok boolean
---@field err string?
---@field data string? # A read's bytes
---@field entries { name: string, type: string }[]? # A listing's entries
---@field outcomes { outcome: string?, err: string?, exists: boolean? }[]? # A trash job's answer per file

---@alias beat.FileCallback fun(result: beat.FileResult)

---@param file string
local function ensureParent(file)
	local folder = path.dirname(file)
	if folder == "" or folder == "." or fs.isdir(folder) then return true end
	fs.mkdirAll(folder)
	return fs.isdir(folder)
end

-- Streams the worker has open, by the path they write: the library cache is written as it is
-- encoded, a chunk a tick, so the worker holds its file between jobs.
---@type table<string, { out: file*?, err: string? }>
local streams = {}

--- One job, on whichever thread runs it: the worker, or the UI thread when no worker could start.
---@param job beat.FileJob
---@return beat.FileResult
local function perform(job)
	local op, file = job.op, job.path
	local result = { id = assert(job.id), ok = false }
	if op == "write" then
		---@cast file string
		-- Written in place rather than renamed over: settings.json is often a link into a dotfiles
		-- folder, and a rename would replace the link. The one worker is what keeps writes whole.
		if not ensureParent(file) then
			result.err = "cannot create " .. path.dirname(file)
		elseif not fs.write(file, job.data or "") then
			result.err = "cannot write " .. file
		else
			if job.mode ~= nil then fs.chmod(file, job.mode) end
			result.ok = true
		end
	elseif op == "delete" then
		---@cast file string
		result.ok = fs.delete(file) or not fs.exists(file)
		if not result.ok then result.err = "cannot delete " .. file end
	elseif op == "copy" then
		---@cast file string
		local to = assert(job.to)
		if job.keep and fs.exists(to) then
			result.ok = true
		elseif not ensureParent(to) then
			result.err = "cannot create " .. path.dirname(to)
		else
			result.ok = fs.copyAtomic(file, to)
			if not result.ok then result.err = "cannot copy " .. file end
		end
	elseif op == "move" then
		---@cast file string
		local moved, err = fs.move(file, assert(job.to))
		result.ok = moved == true
		if not result.ok then result.err = tostring(err or ("cannot move " .. file)) end
	elseif op == "mkdir" then
		---@cast file string
		fs.mkdirAll(file)
		result.ok = fs.isdir(file)
		if not result.ok then result.err = "cannot create " .. file end
	elseif op == "read" then
		---@cast file string
		result.data = fs.read(file)
		result.ok = result.data ~= nil
		if not result.ok then result.err = "cannot read " .. file end
	elseif op == "list" then
		---@cast file string
		local iterator = fs.readdir(file)
		if iterator == nil then
			result.err = "cannot read " .. file
		else
			local entries = {}
			for entry in iterator do entries[#entries + 1] = { name = entry.name, type = entry.type } end
			result.entries = entries
			result.ok = true
		end
	elseif op == "trash" then
		local trash = require("beat.trash")
		local outcomes = {}
		local all = true
		for at, target in ipairs(job.paths or {}) do
			local outcome, err = trash.delete(target, job.root)
			-- A file the trash could not take may still be gone -- a mount that dropped it -- and
			-- whether it is still there is what decides if its track comes back.
			outcomes[at] = { outcome = outcome, err = err, exists = outcome == nil and fs.exists(target) or nil }
			if outcome == nil then all = false end
		end
		result.outcomes = outcomes
		result.ok = all
	elseif op == "open" then
		---@cast file string
		local stream = { out = nil, err = nil }
		streams[file] = stream
		if not ensureParent(file) then
			stream.err = "cannot create " .. path.dirname(file)
		else
			local out, err = io.open(file, "wb")
			if out == nil then
				stream.err = tostring(err)
			elseif not out:write(job.data or "") then
				out:close()
				stream.err = "cannot write " .. file
			else
				stream.out = out
			end
		end
		result.ok = stream.err == nil
		result.err = stream.err
	elseif op == "append" then
		---@cast file string
		local stream = streams[file]
		if stream == nil then
			result.err = "the stream " .. file .. " is not open"
		elseif stream.out ~= nil and not stream.out:write(job.data or "") then
			stream.out:close()
			stream.out = nil
			stream.err = "cannot write " .. file
		end
		if stream ~= nil then
			result.ok = stream.err == nil
			result.err = stream.err
		end
	elseif op == "commit" or op == "discard" then
		---@cast file string
		local stream = streams[file]
		streams[file] = nil
		local err = stream == nil and ("the stream " .. file .. " is not open") or stream.err
		local out = stream ~= nil and stream.out or nil
		if out ~= nil and not out:close() and err == nil then err = "cannot write " .. file end
		if op == "commit" and err == nil then
			local moved, moveErr = fs.move(file, assert(job.to))
			if not moved then err = tostring(moveErr or ("cannot move " .. file)) end
		end
		if op == "discard" or err ~= nil then fs.delete(file) end
		result.ok = op == "discard" or err == nil
		result.err = err
	end
	return result
end

---@param value unknown
---@return value is beat.FileJob
local function isJob(value)
	return type(value) == "table" and type(value.op) == "string"
end

---@param value unknown
---@return value is beat.FileResult
local function isResult(value)
	return type(value) == "table" and type(value.id) == "number"
end

--- The oldest message on a channel, as a value the predicates above check.
---@param channel threading.Channel
---@return unknown
local function popMessage(channel)
	return channel:pop()
end

--- The worker's loop: a job at a time until the UI side closes its channel.
---@param jobs threading.Channel
---@param results threading.Channel
function files.serve(jobs, results)
	while jobs:wait(math.huge) do
		local job = popMessage(jobs)
		if isJob(job) then
			local ok, result = pcall(perform, job)
			if not ok then result = { id = assert(job.id), ok = false, err = tostring(result) } end
			results:push(result)
		end
	end
	results:close()
end

---@class beat.FileWorker
---@field handle threading.Handle?
---@field jobs threading.Channel
---@field results threading.Channel

---@type beat.FileWorker?
local worker = nil
-- False once a worker could not be started: jobs then run on the UI thread, which is what the app
-- did before there was a worker, rather than never running at all.
local canSpawn = true

-- How long the worker is kept with nothing to do. Its thread has a Lua state of its own, more than a
-- megabyte with the modules in it, and most of a session asks for no file at all.
local WORKER_IDLE = 10

-- The streams opened and not yet committed or discarded, by path.
---@type table<string, true>
local open = {}

---@type beat.FileJob[]
local queue = {}
-- Jobs handed to the worker whose answers have not been read.
local sent = 0
local nextId = 0
local held = false
---@type table<number, beat.FileCallback[]>
local callbacks = {}
-- The newest bytes a queued write will leave in a file, or false for a queued delete, so a read
-- of it answers what the disk is about to say.
---@type table<string, { id: number, data: string|false }>
local pending = {}

---@return beat.FileWorker?
local function startWorker()
	if worker ~= nil then return worker end
	if not canSpawn then return nil end
	local jobs = threading.channel()
	local results = threading.channel()
	-- The channels go to the thread whole, not as addresses: the spawn holds a reference to each
	-- until the thread is joined or, once detached, has finished, so closing this side's end can
	-- never free one the thread has not reached yet.
	local ok, handle = pcall(threading.spawn, function()
		require("beat.files").serve(jobs, results)
	end)
	if not ok then
		jobs:close()
		results:close()
		canSpawn = false
		Log.write("error", "the file worker could not start: " .. tostring(handle))
		return nil
	end
	worker = { handle = handle --[[@as threading.Handle]], jobs = jobs, results = results }
	return worker
end

---@param result beat.FileResult
local function deliver(result)
	local id = result.id
	for file, entry in pairs(pending) do
		if entry.id == id then pending[file] = nil end
	end
	local list = callbacks[id]
	callbacks[id] = nil
	if list == nil then
		if not result.ok then Log.write("error", "file operation failed: " .. tostring(result.err)) end
		return
	end
	for _, callback in ipairs(list) do
		local ok, err = pcall(callback, result)
		if not ok then Log.write("error", "a file callback failed: " .. tostring(err)) end
	end
end

--- Hands every queued job to the worker, when it has none outstanding: what is still queued while
--- it works is what a later write of the same file can merge into.
local function pump()
	if held or sent > 0 or #queue == 0 then return end
	local jobs = queue
	queue = {}
	local running = startWorker()
	if running == nil then
		for _, job in ipairs(jobs) do deliver(perform(job)) end
		return
	end
	for _, job in ipairs(jobs) do
		if running.jobs:push(job) then
			sent += 1
		else
			deliver({ id = assert(job.id), ok = false, err = "the file worker is closed" })
		end
	end
end

---@param job beat.FileJob
---@param onDone beat.FileCallback?
---@param leaves (string|false)? # What the job leaves in its file, for `read` to answer meanwhile
---@return number id
local function submit(job, onDone, leaves)
	nextId += 1
	local id = nextId
	job.id = id
	if onDone ~= nil then callbacks[id] = { onDone } end
	if leaves ~= nil then pending[assert(job.path)] = { id = id, data = leaves } end
	queue[#queue + 1] = job
	pump()
	return id
end

--- Writes a whole file, making its folder first. A write of the same file still waiting for the
--- worker, with nothing else about that file queued after it, takes these bytes instead.
---@param file string
---@param data string
---@param onDone beat.FileCallback?
---@param mode number? # Permissions the file is left with, such as 384 for one only its owner reads
---@return number id
function files.write(file, data, onDone, mode)
	for at = #queue, 1, -1 do
		local job = queue[at]
		if job.path == file or job.to == file then
			if job.op ~= "write" then break end
			local id = assert(job.id)
			job.data = data
			job.mode = mode
			if onDone ~= nil then
				local list = callbacks[id]
				if list == nil then
					callbacks[id] = { onDone }
				else
					list[#list + 1] = onDone
				end
			end
			pending[file] = { id = id, data = data }
			return id
		end
	end
	return submit({ op = "write", path = file, data = data, mode = mode }, onDone, data)
end

---@param file string
---@param onDone beat.FileCallback?
---@return number id
function files.delete(file, onDone)
	return submit({ op = "delete", path = file }, onDone, false)
end

--- Copies a file over a temporary beside `to` and renames it into place.
---@param from string
---@param to string
---@param onDone beat.FileCallback?
---@param keep boolean? # Leave `to` alone when it is already there
---@return number id
function files.copy(from, to, onDone, keep)
	return submit({ op = "copy", path = from, to = to, keep = keep }, onDone)
end

---@param from string
---@param to string
---@param onDone beat.FileCallback?
---@return number id
function files.move(from, to, onDone)
	return submit({ op = "move", path = from, to = to }, onDone)
end

---@param folder string
---@param onDone beat.FileCallback?
---@return number id
function files.mkdir(folder, onDone)
	return submit({ op = "mkdir", path = folder }, onDone)
end

--- Reads a file the person chose, which can be anywhere: its bytes come back in `result.data`.
---@param file string
---@param onDone beat.FileCallback
---@return number id
function files.readAsync(file, onDone)
	return submit({ op = "read", path = file }, onDone)
end

--- Lists a folder: its entries come back in `result.entries`.
---@param folder string
---@param onDone beat.FileCallback
---@return number id
function files.list(folder, onDone)
	return submit({ op = "list", path = folder }, onDone)
end

--- Deletes files the way `beat.trash` does, into `root`'s trash where it can reach it. Each
--- file's outcome comes back in `result.outcomes`, in the order given.
---@param paths string[]
---@param root string
---@param onDone beat.FileCallback
---@return number id
function files.trash(paths, root, onDone)
	return submit({ op = "trash", paths = paths, root = root }, onDone)
end

--- Starts a file written in pieces: `append` adds to it, `commit` renames it over `to`, and
--- `discard` drops it. A failed piece is reported by the commit, which then leaves `to` alone.
---@param file string
---@param header string
function files.open(file, header)
	open[file] = true
	submit({ op = "open", path = file, data = header })
end

---@param file string
---@param data string
function files.append(file, data)
	submit({ op = "append", path = file, data = data })
end

---@param file string
---@param to string
---@param onDone beat.FileCallback
function files.commit(file, to, onDone)
	open[file] = nil
	submit({ op = "commit", path = file, to = to }, onDone)
end

---@param file string
function files.discard(file)
	open[file] = nil
	submit({ op = "discard", path = file })
end

--- A file's bytes as the queued writes will leave them: a config file read right after a save
--- sees the save, without waiting for the disk.
---@param file string
---@return string?
function files.read(file)
	local entry = pending[file]
	if entry ~= nil then return entry.data or nil end
	return fs.read(file)
end

--- Whether a file exists once the queued writes and deletes are done.
---@param file string
---@return boolean
function files.exists(file)
	local entry = pending[file]
	if entry ~= nil then return entry.data ~= false end
	return fs.exists(file)
end

--- Reads the worker's answers and runs their callbacks, then hands it what has queued since.
---@return boolean delivered
function files.poll()
	if sent == 0 then
		pump()
		return false
	end
	local running = worker
	if running == nil then return false end
	local results = running.results
	local delivered = false
	while sent > 0 and results:count() > 0 do
		local result = popMessage(results)
		sent -= 1
		if isResult(result) then
			deliver(result)
			delivered = true
		end
	end
	pump()
	return delivered
end

--- Whether every job asked for has been answered.
---@return boolean
function files.idle()
	return sent == 0 and #queue == 0
end

--- Whether there is a worker, busy or not.
---@return boolean
function files.working()
	return worker ~= nil
end

-- The newest job when `rest` last looked, and when it was first seen to be the newest.
local restJob, restSince = 0, 0

--- Lets the worker go once nothing has been asked of it for `WORKER_IDLE` seconds; the next job
--- starts another. Called on each tick that has no job outstanding. A worker with a stream open is
--- kept however slowly its pieces come, because the stream is its own.
---@param now number
function files.rest(now)
	if worker == nil or not files.idle() then return end
	if restJob ~= nextId then
		restJob, restSince = nextId, now
	elseif now - restSince >= WORKER_IDLE and next(open) == nil then
		files.release(0)
	end
end

--- Waits, for at most `milliseconds`, until every job is done and its callback has run, including
--- jobs those callbacks ask for. What a closing app and a test call; never a frame. A held queue
--- is let go first. Answers whether everything finished.
---@param milliseconds number?
---@return boolean
function files.drain(milliseconds)
	held = false
	-- Required here rather than at the top: the worker loads this module too, and has no clock to ask.
	local clock = require("wonderland.time").now
	local deadline = clock() + (milliseconds or math.huge) / 1000
	while true do
		files.poll()
		if files.idle() then return true end
		local running = worker
		if running == nil then return files.idle() end
		local remaining = (deadline - clock()) * 1000
		if remaining <= 0 then return false end
		running.results:wait(math.min(remaining, 50))
	end
end

--- Keeps queued jobs from reaching the worker until `drain` or `hold(false)`: a test's stand-in
--- for a filesystem that has not got round to them yet.
---@param on boolean
function files.hold(on)
	held = on
	if not on then pump() end
end

--- The app is leaving: what is queued gets `milliseconds` to reach the disk, and the worker is
--- let go whether or not it finished. A job stuck on a mount that stopped answering is left to the
--- process ending, as a tag write is. The next job asked for starts a new worker.
---@param milliseconds number
---@return boolean finished
function files.release(milliseconds)
	local finished = files.drain(milliseconds)
	local running = worker
	if running == nil then return finished end
	worker = nil
	sent = 0
	running.jobs:close()
	if running.handle ~= nil then running.handle:detach() end
	return finished
end

return files
