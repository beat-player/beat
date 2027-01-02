-- Reading files and making covers on threads of their own in a browser. Every other thread of the app takes turns on the
-- one a page has, so however many inspectors there are, they only get what a frame leaves them. These have a processor
-- each, and share nothing with the page: a file is handed to one, and what it finds comes back in a message.
local threading = require("threading")

-- How many one inspector has, and how much each has to do in advance: an answer only arrives between two frames.
local MOST_READERS = 2
local AHEAD = 32
-- And how many of those it reads at once. A network drive is no faster with more, and then each of them takes longer.
local AT_ONCE = 4

---@class beat.ScanReader
---@field handle threading.Handle
---@field jobs threading.Channel
---@field answers threading.Channel
---@field waiting number

---@class beat.ScanAnswer
---@field id number
---@field ok boolean
---@field result unknown
---@field bytes string? # Of a cover, which goes into a file here

---@class beat.ScanReaders
---@field list beat.ScanReader[]
---@field files table<number, beat.InspectedFile> # Those that wait for an answer, by its number
---@field last number
local Readers = {}
Readers.__index = Readers

---@class beat.ScanReaderJob
---@field id number
---@field kind "inspect"|"cover"|"close"
---@field path string
---@field cover string?
---@field source beat.ArtworkSource?
---@field size number?
---@field root string?
---@field early number # How often it was too early for it

--- What one of them runs, until it is told to stop. Waiting for a file takes longer than reading it, so it asks for
--- some at once and takes each when it is there.
---@param jobs threading.Channel
---@param answers threading.Channel
---@param options { skim: boolean? }?
function Readers.run(jobs, answers, options)
	local fs = require("fs")
	local audio = require("treble.audio")
	local artwork = require("beat.music.artwork")
	local browser = require("beat.app.services.system.browser")
	local open, count = {}, 0 ---@type beat.ScanReaderJob[], number
	while true do
		local job = (count == 0 and jobs:take() or count < AT_ONCE and jobs:pop() or nil) --[[@as beat.ScanReaderJob?]]
		if job == nil and count == 0 then return end
		while job ~= nil do
			if job.kind == "close" then return end
			count += 1
			open[count] = job
			job = (count < AT_ONCE and jobs:pop() or nil) --[[@as beat.ScanReaderJob?]]
		end

		local left = 0
		for at = 1, count do
			local one = assert(open[at])
			local isEarly, ok, result = true, false, nil ---@type boolean, boolean, unknown
			if not (browser.loading(one.path) or one.cover ~= nil and browser.loading(one.cover)) then
				if one.kind == "inspect" then
					isEarly, ok, result = browser.read(one.path, one.cover, one.early, audio.inspect, one.path, options)
				else
					isEarly, ok, result = browser.read(one.path, one.cover, one.early, artwork.cacheCover, one.source, one.size, one.root)
					-- Half a picture makes one, too.
					if isEarly and ok and type(result) == "string" then fs.delete(result) end
				end
				if isEarly then one.early += 1 end
			end
			if isEarly then
				left += 1
				open[left] = one
			else
				local bytes ---@type string?
				if one.kind == "cover" and ok and type(result) == "string" then
					-- The page has files of its own.
					bytes = fs.read(result)
					fs.delete(result)
				end
				if not answers:push({ id = one.id, ok = ok, result = result, bytes = bytes }) then return end
			end
		end
		for at = left + 1, count do open[at] = nil end
		if left == count then threading.sleep(1) end
		count = left
	end
end

--- As many as this machine has processors for, or none.
---@param inspectors number # How many want some
---@param options { skim: boolean? }?
---@return beat.ScanReaders?
function Readers.start(inspectors, options)
	local cores = (require("web").window.navigator.hardwareConcurrency or 1) --[[@as number]]
	local most = math.min(MOST_READERS, math.floor((cores - 1) / inspectors + 0.5))
	if most < 1 then return nil end
	local self = setmetatable({ list = {}, files = {}, last = 0 }, Readers)
	for _ = 1, most do
		local jobs, answers = threading.channel(), threading.channel()
		local ok, handle, isApart = pcall(threading.isolate, function(input, output, how)
			require("beat.app.services.scan.readers").run(input, output, how)
		end, jobs, answers, options)
		if not ok then break end
		self.list[#self.list + 1] = { handle = handle, jobs = jobs, answers = answers, waiting = 0 }
		if not isApart then
			-- It would take turns with the page as well.
			self:stop()
			return nil
		end
	end
	return self.list[1] ~= nil and self or nil
end

--- How many files an inspector has under way.
---@return number
function Readers:room() return #self.list * AHEAD end

--- Asks for something about a file, which has the answer once it is there.
---@param file beat.InspectedFile
---@param kind "inspect"|"cover"
---@param source beat.ArtworkSource? # What to make the cover of
---@param size number?
---@param root string?
function Readers:ask(file, kind, source, size, root)
	local to = assert(self.list[1])
	for _, reader in ipairs(self.list) do
		if reader.waiting < to.waiting then to = reader end
	end
	self.last += 1
	self.files[self.last] = file
	file.isAsked, file.answer = true, nil
	to.waiting += 1
	to.handle:giveFile(file.entry.path)
	if file.entry.cover ~= nil then to.handle:giveFile(file.entry.cover) end
	to.jobs:push({ id = self.last, kind = kind, path = file.entry.path, cover = file.entry.cover, source = source, size = size, root = root, early = 0 })
end

--- Gives the files what has arrived for them.
---@return boolean isRunning # False when one has ended by itself: no answer of it will come
function Readers:collect()
	for _, reader in ipairs(self.list) do
		local answer = reader.answers:pop() --[[@as beat.ScanAnswer?]]
		while answer ~= nil do
			reader.waiting -= 1
			local file = self.files[answer.id]
			self.files[answer.id] = nil
			if file ~= nil then file.answer = answer end
			answer = reader.answers:pop() --[[@as beat.ScanAnswer?]]
		end
		if reader.waiting > 0 and reader.handle:done() then return false end
	end
	return true
end

function Readers:stop()
	for _, reader in ipairs(self.list) do reader.jobs:push({ kind = "close" }) end
	for _, reader in ipairs(self.list) do
		while not reader.handle:done() do threading.sleep(8) end
		pcall(reader.handle.join, reader.handle)
		reader.jobs:close()
		reader.answers:close()
	end
	for _, file in pairs(self.files) do file.isAsked = nil end
	self.list, self.files = {}, {}
end

return Readers
