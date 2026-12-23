-- The shared network service, against a stand-in for libcurl's multi handle: what it queues, how
-- many transfers it runs at once, and what a download leaves behind when it fails. One test runs
-- libcurl itself, on a local file, because what it checks is what C callbacks cost. Nothing here
-- touches the network.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local path = require("path")
local Http = require("beat.app.services.http")
local ffi = require("ffi")

---@class TestCurlConfig
---@field failStatus number?

---@class TestCurlOpts
---@field method string?
---@field headers table<string, string>?
---@field body string?
---@field timeout number?
---@field useragent string?
---@field path string?
---@field progress (fun(dlTotal: number, dlNow: number): nil)?

---@class TestCurlResult
---@field ok boolean
---@field status number?
---@field body string?
---@field err string?

---@class TestCurlState
---@field url string
---@field opts TestCurlOpts
---@field httpStatus number
---@field headers table<string, string>?
---@field result TestCurlResult?

---@class TestBatch
---@field order TestCurlState[]
---@field closed boolean
---@field writePart boolean
---@field pumpError string?
---@field config TestCurlConfig
local TestBatch = {}
TestBatch.__index = TestBatch

---@param self TestBatch
---@param url string
---@param opts TestCurlOpts
---@return number
function TestBatch:add(url, opts)
	---@type TestCurlState
	local state = { url = url, opts = opts, httpStatus = self.config.failStatus or 200 }
	self.order[#self.order + 1] = state
	if self.writePart and opts.path ~= nil then fs.write(opts.path, "downloaded bytes") end
	return #self.order
end

---@param self TestBatch
---@return number
function TestBatch:pump()
	if self.pumpError ~= nil then error(self.pumpError) end
	return 0
end

---@param self TestBatch
function TestBatch:close() self.closed = true end

---@class TestCurl
---@field config TestCurlConfig
---@field batch fun(): TestBatch

---@return TestCurl curl, TestBatch[] batches
local function fakeCurl()
	---@type TestBatch[]
	local batches = {}
	---@type TestCurlConfig
	local config = {}
	---@type TestCurl
	local curl = {
		config = config,
		batch = function()
			local batch = setmetatable({ order = {}, closed = false, writePart = true, config = config }, TestBatch)
			batches[#batches + 1] = batch
			return batch
		end
	}
	return curl, batches
end

local function tempDir()
	local dir = os.tmpname() .. "-beat-http"
	os.remove(dir)
	fs.mkdirAll(dir)
	return dir
end

local function removeTree(dir)
	local iterator = fs.readdir(dir)
	if iterator ~= nil then
		for entry in iterator do
			local full = path.join(dir, entry.name)
			if entry.type == "dir" then
				removeTree(full)
			else
				fs.delete(full)
			end
		end
	end
	fs.rmdir(dir)
end

test.it("answers a request on the tick, not when it is made", function()
	local curl, batches = fakeCurl()
	local service = Http.new({ curl = curl })
	---@type beat.HttpResponse[]
	local responses = {}

	service:request({ url = "https://example.test/search?q=album", onDone = function(response) responses[#responses + 1] = response end })
	test.equal(#batches, 0, "nothing starts before the ticker runs")
	test.equal(#responses, 0, "the callback waits for the ticker")

	local changed, busy = service:step(0)
	test.truthy(changed)
	test.truthy(busy)
	test.equal(#batches, 1)
	test.equal(assert(assert(batches[1]).order[1]).url, "https://example.test/search?q=album")
	test.equal(assert(assert(batches[1]).order[1]).opts.method, "GET")
	local useragent = assert(assert(batches[1]).order[1]).opts.useragent
	if useragent == nil then error("the request has no user agent") end
	test.truthy(useragent:find("Mozilla", 1, true) ~= nil, "a browser-like user agent is sent")

	assert(assert(batches[1]).order[1]).result = { ok = true, status = 200, body = "results" }
	service:step(0)

	test.equal(#responses, 1)
	test.equal(assert(responses[1]).status, 200)
	test.equal(assert(responses[1]).body, "results")
	test.equal(assert(responses[1]).error, nil)
	test.truthy(assert(batches[1]).closed, "the multi handle is released when the work is done")
	service:close()
end)

test.it("hands a request its response headers in lower-case names", function()
	local curl, batches = fakeCurl()
	local service = Http.new({ curl = curl })
	---@type beat.HttpResponse?
	local response

	service:request({ url = "https://example.test/retry", onDone = function(value) response = value end })
	service:step(0)
	local state = assert(assert(batches[1]).order[1])
	state.headers = { ["Retry-After"] = "17", ["Content-Type"] = "application/json" }
	state.result = { ok = true, status = 429, body = "slow down" }
	service:step(0)

	if response == nil then error("the request never called back") end
	test.equal(response.status, 429)
	test.equal(response.headers and response.headers["retry-after"], "17", "the header is found by its lower-case name")
	test.equal(response.headers and response.headers["content-type"], "application/json")
	service:close()
end)

test.it("hands a failed request its error and no status", function()
	local curl, batches = fakeCurl()
	local service = Http.new({ curl = curl })
	---@type beat.HttpResponse?
	local response

	service:request({ url = "https://example.test/", onDone = function(value) response = value end })
	service:step(0)
	assert(assert(batches[1]).order[1]).result = { ok = false, err = "connection refused" }
	service:step(0)

	if response == nil then error("the failed request never called back") end
	test.equal(response.status, 0)
	test.equal(response.error, "connection refused")
	service:close()
end)

test.it("tries a transfer once more as TLS 1.2 when TLS 1.3 cannot connect", function()
	local curl, batches = fakeCurl()
	local service = Http.new({ curl = curl })
	---@type beat.HttpResponse[]
	local responses = {}

	service:request({ url = "https://example.test/", onDone = function(value) responses[#responses + 1] = value end })
	service:step(0)
	assert(assert(batches[1]).order[1]).result = { ok = false, err = "SSL connect error" }
	service:step(0)
	test.equal(#responses, 0, "the handshake failure is not handed to the caller")

	service:step(0)
	local last = assert(batches[#batches])
	local retry = assert(last.order[#assert(last).order])
	test.equal(assert(retry).url, "https://example.test/", "the same request went out again")
	assert(retry).result = { ok = false, err = "SSL connect error" }
	service:step(0)
	test.equal(#responses, 1, "a second failure is the caller's")
	test.equal(assert(responses[1]).error, "SSL connect error")

	service:request({ url = "https://example.test/other", onDone = function(value) responses[#responses + 1] = value end })
	service:step(0)
	local other = batches[#batches]
	assert(assert(other).order[#assert(other).order]).result = { ok = false, err = "connection refused" }
	service:step(0)
	test.equal(#responses, 2, "a failure that is not a handshake is not retried")
	service:close()
end)

test.it("writes a download to a part file and moves it into place", function()
	local dir = tempDir()
	local target = path.join(dir, "01 - Track.mp3")
	local curl, batches = fakeCurl()
	local service = Http.new({ curl = curl })
	---@type number?
	local progressReceived
	---@type number?
	local progressTotal
	---@type boolean?
	local doneOk
	---@type string?
	local doneErr

	service:download({ url = "https://example.test/track.mp3", path = target, onProgress = function(received, total) progressReceived, progressTotal = received, total end, onDone = function(ok, err) doneOk, doneErr = ok, err end })
	service:step(0)

	local state = assert(batches[1]).order[1]
	test.equal(assert(state).opts.path, target .. ".part", "curl writes the part file")
	test.truthy(fs.isfile(target .. ".part"))
	test.falsy(fs.isfile(target), "the final name does not exist before the transfer finishes")

	local progress = state.opts.progress
	if progress == nil then error("the download has no progress callback") end
	progress(100, 40)
	test.equal(progressReceived, 40)
	test.equal(progressTotal, 100)

	assert(state).result = { ok = true }
	service:step(0)

	test.truthy(fs.isfile(target), "the finished file is where the caller asked for it")
	test.falsy(fs.isfile(target .. ".part"), "the part file is gone")
	test.equal(doneOk, true)
	test.equal(doneErr, nil)
	test.equal(fs.read(target), "downloaded bytes")

	removeTree(dir)
	service:close()
end)

test.it("leaves no part file when a download fails", function()
	local dir = tempDir()
	local target = path.join(dir, "01 - Track.mp3")
	local curl, batches = fakeCurl()
	local service = Http.new({ curl = curl })
	---@type boolean?
	local doneOk
	---@type string?
	local doneErr

	service:download({ url = "https://example.test/track.mp3", path = target, onDone = function(ok, err) doneOk, doneErr = ok, err end })
	service:step(0)
	test.truthy(fs.isfile(target .. ".part"))

	assert(assert(batches[1]).order[1]).result = { ok = false, err = "the stream ended early" }
	service:step(0)

	test.falsy(fs.isfile(target))
	test.falsy(fs.isfile(target .. ".part"), "a failed download leaves nothing behind")
	test.equal(doneOk, false)
	test.equal(doneErr, "the stream ended early")

	removeTree(dir)
	service:close()
end)

test.it("fails a download when the server answers with an HTTP error", function()
	local dir = tempDir()
	local target = path.join(dir, "01 - Track.mp3")
	local curl, batches = fakeCurl()
	curl.config.failStatus = 404
	local service = Http.new({ curl = curl })
	---@type boolean?
	local doneOk
	---@type string?
	local doneErr

	service:download({ url = "https://example.test/expired-stream.mp3", path = target, onDone = function(ok, err) doneOk, doneErr = ok, err end })
	service:step(0)
	test.truthy(fs.isfile(target .. ".part"), "the error body arrived in the part file")

	-- libcurl with FAILONERROR says the transfer failed; the captured status says why.
	assert(assert(batches[1]).order[1]).result = { ok = false, err = "HTTP response code said error" }
	service:step(0)

	test.falsy(fs.isfile(target))
	test.falsy(fs.isfile(target .. ".part"), "an HTTP error leaves no file behind")
	test.equal(doneOk, false)
	test.equal(doneErr, "HTTP 404")

	removeTree(dir)
	service:close()
end)

test.it("cancels an active download and removes its part file", function()
	local dir = tempDir()
	local target = path.join(dir, "01 - Track.mp3")
	local curl, batches = fakeCurl()
	local service = Http.new({ curl = curl })
	local finished = false

	local handle = service:download({ url = "https://example.test/track.mp3", path = target, onDone = function() finished = true end })
	service:step(0)
	test.truthy(fs.isfile(target .. ".part"))

	handle:cancel()
	test.falsy(fs.isfile(target .. ".part"), "cancelling drops the partial file")
	test.truthy(assert(batches[1]).closed, "the transfer is taken off libcurl")
	service:step(0)
	test.falsy(finished, "a cancelled transfer does not call back")

	removeTree(dir)
	service:close()
end)

test.it("runs at most four transfers and takes the next when a slot frees", function()
	local curl, batches = fakeCurl()
	local service = Http.new({ curl = curl })
	local responses = 0

	for at = 1, 6 do
		service:request({ url = "https://example.test/" .. at, onDone = function() responses = responses + 1 end })
	end

	service:step(0)
	test.equal(#assert(batches[1]).order, 4, "four transfers are in flight")
	test.equal(#service.queue, 2, "the rest wait their turn")

	for at = 1, 4 do assert(batches[1].order[at]).result = { ok = true, status = 200, body = "" } end
	service:step(0)
	test.equal(responses, 4)
	test.equal(#batches[1].order, 4, "no more than four transfers are on the handle")
	test.equal(#service.queue, 2, "the two waiting transfers are still waiting")

	service:step(0)
	test.equal(#batches[1].order, 6, "the two waiting transfers started after the first four")

	for at = 5, 6 do assert(batches[1].order[at]).result = { ok = true, status = 200, body = "" } end
	service:step(0)
	test.equal(responses, 6)
	service:close()
end)

test.it("reports a transport that raises and still cleans up a download", function()
	local dir = tempDir()
	local target = path.join(dir, "01 - Track.mp3")
	local curl, batches = fakeCurl()
	local service = Http.new({ curl = curl })
	---@type boolean?
	local doneOk
	---@type string?
	local doneErr

	service:download({ url = "https://example.test/track.mp3", path = target, onDone = function(ok, err) doneOk, doneErr = ok, err end })
	service:step(0)
	assert(batches[1]).pumpError = "libcurl broke"
	service:step(0)

	test.falsy(fs.isfile(target .. ".part"))
	test.equal(doneOk, false)
	if doneErr == nil then error("the failed download reported no error") end
	test.truthy(doneErr:find("libcurl broke", 1, true) ~= nil)
	test.truthy(assert(batches[1]).closed)

	removeTree(dir)
	service:close()
end)

test.it("gives back the C callback each download watches its status with", function()
	-- LuaJIT has room for only some hundreds of C callbacks and never takes one back on its own.
	-- A run of downloads that kept each one used them all up: an HTTP download then fails because
	-- its status cannot be watched, and nothing else in the process can make a callback.
	--
	-- The downloads go to port 0 on this machine, which nothing can listen on. They fail at once
	-- on every system -- no connection is ever attempted that a firewall could leave hanging --
	-- but each is still a libcurl transfer with its callbacks made and given back, which is what
	-- is counted. A `file://` source would have kept this off the network too,
	-- but curl-sys builds libcurl without the file protocol, so every such download failed as
	-- "Unsupported protocol" before this test could say anything about callbacks.
	local dir = tempDir()
	local url = "http://127.0.0.1:0/source.bin"

	local service = Http.new({})
	local count, done = 2000, 0
	---@type string[]
	local callbackFailures = {}
	for at = 1, count do
		service:download({
			url = url,
			path = path.join(dir, at .. ".bin"),
			onDone = function(ok, err)
				done = done + 1
				if not ok and err ~= nil and err:lower():find("callback", 1, true) then
					callbackFailures[#callbackFailures + 1] = err
				end
			end
		})
	end
	while done < count do service:step(0) end
	service:close()

	test.equal(#callbackFailures, 0, callbackFailures[1])
	local made, callback = pcall(ffi.cast, "int (*)(int)", function(value) return value end)
	test.truthy(made, "a callback can still be made after the downloads")
	if made then
		callback:free()
	end
	removeTree(dir)
end)

test.it("loads libcurl with the first request, not with the app", function()
	-- A state of its own: another test of this file may have loaded it here.
	local threading = require("threading")
	local loaded = threading.spawn(function()
		local http = require("beat.app.services.http").new({})
		require("beat.app.services.lastfm.client").new(require("beat.app.services.settings.model").load("/beat-fixtures/none"))
		http:step(0)
		return package.loaded["curl-sys"] ~= nil
	end):join()
	test.equal(loaded, false)
end)
