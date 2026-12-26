-- The app's outbound network: requests and downloads which run in the background, pumped once a frame, so
-- a page can search a site or a plugin can download an album without the window waiting for it. Both share
-- the same four slots, and what comes back is handed to the caller on the ticker's thread, the one every
-- other service and the page run on.
--
-- `fetch` does the transfers: with libcurl, or with the browser on the web. A download only appears at its
-- path once it is whole, so a failed or cancelled one leaves nothing where the library may look for music.
local fetch = require("fetch")
local fs = require("fs")
local path = require("path")
local Log = require("beat.log")

local MAX_ACTIVE = 4
local REQUEST_TIMEOUT = 30
-- A browser-like agent: Bandcamp and other sites answer a request that looks like a script with
-- a challenge or a refusal, and the album art and stream URLs are meant for a browser.
local USER_AGENT = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " .. "(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

---@class beat.HttpResponse
---@field status number # The HTTP status, or 0 when there was no answer
---@field body string?
---@field error string?
---@field headers table<string, string>? # Keyed in lower case

---@class beat.HttpHandle
---@field cancel fun(self: beat.HttpHandle)

---@class beat.HttpRequest
---@field method string?
---@field url string
---@field headers table<string, string>?
---@field body string?
---@field onDone fun(response: beat.HttpResponse)

---@class beat.HttpDownload
---@field url string
---@field path string
---@field onProgress fun(received: number, total: number?)?
---@field onDone fun(ok: boolean, err: string?)?

--- One request or download, from the queue to its callback.
---@class beat.HttpTransfer
---@field url string
---@field options fetch.Options
---@field onDone fun(done: { response: fetch.Response?, error: string? }) # Runs once, unless it is cancelled
---@field request fetch.Request? # While it has a slot

---@class beat.HttpService: beat.Service
---@field fetch { batch: fun(): fetch.Batch } # A test has its own
---@field batch fetch.Batch? # While there is work
---@field queue beat.HttpTransfer[] # Waiting for a free slot
---@field active beat.HttpTransfer[]
local Http = {}
Http.__index = Http

---@param deps { fetch: { batch: fun(): fetch.Batch }? }?
---@return beat.HttpService
function Http.new(deps)
	-- `rawget`: a service's deps table answers a key it was not given with an error, and the
	-- stand-in is only there when a test hands it over.
	local seam = deps ~= nil and rawget(deps, "fetch") or nil
	return setmetatable({ fetch = seam or fetch, batch = nil, queue = {}, active = {} }, Http)
end

---@param callback function?
---@param ... unknown
local function call(callback, ...)
	if callback == nil then return end
	local ok, err = pcall(callback, ...)
	if not ok then Log.write("error", "an http callback failed: " .. tostring(err)) end
end

---@param list beat.HttpTransfer[]
---@param transfer beat.HttpTransfer
local function remove(list, transfer)
	for at, candidate in ipairs(list) do
		if candidate == transfer then
			table.remove(list, at)
			return
		end
	end
end

---@param transfer beat.HttpTransfer
---@return beat.HttpHandle
function Http:enqueue(transfer)
	self.queue[#self.queue + 1] = transfer
	return {
		cancel = function()
			remove(self.queue, transfer)
			remove(self.active, transfer)
			if transfer.request ~= nil then transfer.request:cancel() end
		end
	}
end

--- A request whose answer is the whole body. `onDone` runs once, on the ticker.
---@param request beat.HttpRequest
---@return beat.HttpHandle
function Http:request(request)
	if type(request) ~= "table" then error("http:request needs a table", 0) end
	if type(request.url) ~= "string" then error("http:request needs a url", 0) end
	if type(request.onDone) ~= "function" then error("http:request needs onDone(response)", 0) end

	local method = request.method or "GET"
	if type(method) ~= "string" then error("a request's method must be a string", 0) end

	local headers = { ["User-Agent"] = USER_AGENT }
	for name, value in pairs(request.headers or {}) do
		headers[name:lower() == "user-agent" and "User-Agent" or name] = value
	end

	---@param done { response: fetch.Response?, error: string? }
	local function onDone(done)
		local response = done.response
		if response ~= nil then
			call(request.onDone, { status = response.status, body = response.body, headers = response.headers })
		else
			call(request.onDone, { status = 0, error = done.error })
		end
	end

	return self:enqueue({
		url = request.url,
		options = { method = method:upper(), headers = headers, body = request.body, timeout = REQUEST_TIMEOUT },
		onDone = onDone
	})
end

--- A download to `path`. `onProgress` is given no total until the size is known.
---@param download beat.HttpDownload
---@return beat.HttpHandle
function Http:download(download)
	if type(download) ~= "table" then error("http:download needs a table", 0) end
	if type(download.url) ~= "string" then error("http:download needs a url", 0) end
	if type(download.path) ~= "string" then error("http:download needs a path", 0) end
	if type(download.onDone) ~= "function" then error("http:download needs onDone(ok, err)", 0) end

	fs.mkdirAll(path.dirname(download.path))

	local onProgress = download.onProgress
	---@type (fun(received: number, total: number?))?
	local progress = nil
	if onProgress ~= nil then
		---@param received number
		---@param total number?
		progress = function(received, total) call(onProgress, received, total) end
	end
	---@param done { response: fetch.Response?, error: string? }
	local function onDone(done)
		local response = done.response
		if response == nil then
			call(download.onDone, false, done.error)
		elseif not response.ok then
			call(download.onDone, false, "HTTP " .. response.status)
		else
			call(download.onDone, true)
		end
	end

	return self:enqueue({
		url = download.url,
		options = {
			path = download.path,
			headers = { ["User-Agent"] = USER_AGENT },
			onProgress = progress
		},
		onDone = onDone
	})
end

--- Hands every active transfer the same failure: the network itself is not there.
---@param err string
function Http:fail(err)
	local transfers = self.active
	self.active = {}
	self:closeBatch()
	for _, transfer in ipairs(transfers) do
		transfer.onDone({ error = err })
	end
end

function Http:closeBatch()
	if self.batch ~= nil then
		self.batch:close()
		self.batch = nil
	end
end

--- Starts waiting transfers, lets all of them go on, and hands finished ones to their callbacks.
---@param _now number
---@return boolean changed
---@return boolean|number busy
function Http:step(_now)
	if #self.queue == 0 and #self.active == 0 then
		if self.batch == nil then return false, false end
		self:closeBatch()
		return true, false
	end

	local changed = false
	local ok, err = pcall(function()
		local batch = self.batch or self.fetch.batch()
		self.batch = batch
		while #self.active < MAX_ACTIVE and #self.queue > 0 do
			local transfer = table.remove(self.queue, 1) --[[@as beat.HttpTransfer]]
			self.active[#self.active + 1] = transfer
			transfer.request = batch:add(transfer.url, transfer.options)
			changed = true
		end
		batch:pump()
	end)
	if not ok then
		self:fail(tostring(err))
		return true, #self.queue > 0 and 0.1 or false
	end

	-- Taken out before any callback runs: one may start or cancel others.
	local done = {}
	for _, transfer in ipairs(self.active) do
		if assert(transfer.request).isDone then done[#done + 1] = transfer end
	end
	for _, transfer in ipairs(done) do remove(self.active, transfer) end
	for _, transfer in ipairs(done) do transfer.onDone(assert(transfer.request)) end

	return changed or #done > 0, 0.1
end

function Http:close()
	self.queue = {}
	self.active = {}
	self:closeBatch()
end

return Http
