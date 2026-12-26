-- A stand-in for `fetch` which a test answers itself. Nothing goes out.
local fs = require("fs")

---@class TestFetch
---@field requests fetch.Request[] # All that were ever sent, in order
---@field batches { isClosed: boolean }[]
---@field pumpError string? # What the next pump fails with
---@field batch fun(): fetch.Batch
---@field answer fun(request: fetch.Request, response: { status: number?, body: string?, headers: table<string, string>? }) # A download writes the body to its path
---@field fail fun(request: fetch.Request, err: string)

local fakeFetch = {}

---@return TestFetch
function fakeFetch.new()
	local fake = { requests = {}, batches = {} } --[[@as TestFetch]]

	function fake.batch()
		local batch = { isClosed = false }
		fake.batches[#fake.batches + 1] = batch

		---@param url string
		---@param options fetch.Options
		---@return fetch.Request
		function batch:add(url, options)
			local request = { url = url, options = options, isDone = false, received = 0 }
			function request:cancel()
				if not self.isDone then fake.fail(self --[[@as fetch.Request]], "cancelled") end
			end
			fake.requests[#fake.requests + 1] = request --[[@as fetch.Request]]
			return request --[[@as fetch.Request]]
		end

		function batch:pump()
			if fake.pumpError ~= nil then error(fake.pumpError) end
			return 0
		end

		function batch:close() self.isClosed = true end

		return batch --[[@as fetch.Batch]]
	end

	function fake.answer(request, response)
		local status = response.status or 200
		local ok = status >= 200 and status < 300
		if ok and request.options.path ~= nil then fs.write(request.options.path, response.body or "") end
		request.isDone = true
		request.response = { status = status, ok = ok, body = response.body or "", headers = response.headers or {}, url = request.url }
	end

	function fake.fail(request, err)
		request.isDone = true
		request.error = err
	end

	return fake --[[@as TestFetch]]
end

return fakeFetch
