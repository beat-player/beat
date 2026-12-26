-- The shared network service, against a stand-in for `fetch`: what it queues, how many transfers it runs at
-- once, and what its callers get to know. Nothing here touches the network.
require("tests.support.sandbox")
local test = require("lde-test")
local fakeFetch = require("tests.support.fake_fetch")
local Http = require("beat.app.services.http")

local function setup()
	local fake = fakeFetch.new()
	return Http.new({ fetch = fake }), fake
end

test.it("answers a request on the tick, not when it is made", function()
	local service, fake = setup()
	---@type beat.HttpResponse[]
	local responses = {}

	service:request({ url = "https://example.test/search?q=album", onDone = function(response) responses[#responses + 1] = response end })
	test.equal(#fake.batches, 0, "nothing starts before the ticker runs")

	local changed, busy = service:step(0)
	test.truthy(changed)
	test.truthy(busy)
	local request = assert(fake.requests[1])
	test.equal(request.url, "https://example.test/search?q=album")
	test.equal(request.options.method, "GET")
	test.truthy(assert(assert(request.options.headers)["User-Agent"]):find("Mozilla", 1, true) ~= nil, "a browser-like user agent is sent")

	fake.answer(request, { body = "results", headers = { ["retry-after"] = "17" } })
	test.equal(#responses, 0, "the callback waits for the ticker")
	service:step(0)

	test.equal(#responses, 1)
	test.equal(assert(responses[1]).status, 200)
	test.equal(assert(responses[1]).body, "results")
	test.equal(assert(assert(responses[1]).headers)["retry-after"], "17")
	test.equal(assert(responses[1]).error, nil)

	service:step(0)
	test.truthy(assert(fake.batches[1]).isClosed, "the connections are closed when the work is done")
	local _, isBusy = service:step(0)
	test.equal(isBusy, false)
end)

test.it("sends the user agent a request brings instead of its own", function()
	local service, fake = setup()
	service:request({ url = "https://example.test/", headers = { ["user-agent"] = "mine" }, onDone = function() end })
	service:step(0)
	test.deepEqual(assert(fake.requests[1]).options.headers, { ["User-Agent"] = "mine" })
	service:close()
end)

test.it("hands a failed request its error and no status", function()
	local service, fake = setup()
	---@type beat.HttpResponse?
	local response
	service:request({ url = "https://example.test/", onDone = function(value) response = value end })
	service:step(0)
	fake.fail(assert(fake.requests[1]), "connection refused")
	service:step(0)

	test.equal(assert(response).status, 0)
	test.equal(assert(response).error, "connection refused")
	service:close()
end)

test.it("tells a download how much there is and that it is done", function()
	local service, fake = setup()
	local target = os.tmpname()
	---@type number?, number?, boolean?
	local received, total, isOk
	service:download({ url = "https://example.test/track.mp3", path = target, onProgress = function(some, all) received, total = some, all end, onDone = function(ok) isOk = ok end })
	service:step(0)

	local request = assert(fake.requests[1])
	test.equal(request.options.path, target)
	assert(request.options.onProgress)(40, 100)
	test.equal(received, 40)
	test.equal(total, 100)

	fake.answer(request, { body = "downloaded bytes" })
	service:step(0)
	test.equal(isOk, true)
	service:close()
	os.remove(target)
end)

test.it("fails a download when the server answers with an HTTP error", function()
	local service, fake = setup()
	---@type boolean?, string?
	local isOk, err
	service:download({ url = "https://example.test/expired-stream.mp3", path = os.tmpname(), onDone = function(ok, why) isOk, err = ok, why end })
	service:step(0)
	fake.answer(assert(fake.requests[1]), { status = 404 })
	service:step(0)
	test.equal(isOk, false)
	test.equal(err, "HTTP 404")
	service:close()
end)

test.it("cancels what waits and what runs, without a callback", function()
	local service, fake = setup()
	local calls = 0
	---@type beat.HttpHandle[]
	local handles = {}
	for at = 1, 5 do
		handles[at] = service:request({ url = "https://example.test/" .. at, onDone = function() calls = calls + 1 end })
	end
	service:step(0)
	test.equal(#fake.requests, 4)

	assert(handles[1]):cancel()
	assert(handles[5]):cancel()
	test.equal(assert(fake.requests[1]).error, "cancelled")
	service:step(0)
	test.equal(#fake.requests, 4, "the one that waited never goes out")
	test.equal(calls, 0)

	for at = 2, 4 do fake.answer(assert(fake.requests[at]), {}) end
	service:step(0)
	test.equal(calls, 3)
	service:close()
end)

test.it("runs at most four transfers and takes the next when a slot frees", function()
	local service, fake = setup()
	local responses = 0
	for at = 1, 6 do
		service:request({ url = "https://example.test/" .. at, onDone = function() responses = responses + 1 end })
	end
	service:step(0)
	test.equal(#fake.requests, 4, "four transfers are in flight")

	fake.answer(assert(fake.requests[2]), {})
	service:step(0)
	test.equal(responses, 1)
	service:step(0)
	test.equal(#fake.requests, 5, "the next one has its slot")

	for at = 1, 6 do
		if at ~= 2 and fake.requests[at] ~= nil then fake.answer(fake.requests[at], {}) end
	end
	service:step(0)
	service:step(0)
	fake.answer(assert(fake.requests[6]), {})
	service:step(0)
	test.equal(responses, 6)
	service:close()
end)

test.it("reports a network that is not there, and tries again for the next request", function()
	local service, fake = setup()
	---@type beat.HttpResponse?
	local response
	service:request({ url = "https://example.test/", onDone = function(value) response = value end })
	fake.pumpError = "libcurl broke"
	service:step(0)
	test.truthy(assert(assert(response).error):find("libcurl broke", 1, true) ~= nil)
	test.truthy(assert(fake.batches[1]).isClosed)

	fake.pumpError = nil
	service:request({ url = "https://example.test/", onDone = function(value) response = value end })
	service:step(0)
	fake.answer(assert(fake.requests[2]), {})
	service:step(0)
	test.equal(assert(response).status, 200)
	service:close()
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
