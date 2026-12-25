-- What a page asks its browser for: a file or a folder of the person's, a download, a tab, and the
-- network. The functions are those of lunajit's web host, and only a build for the web has them.
local ffi = require("ffi")
local fs = require("fs")
local path = require("path")
-- Declares them. The host brings this module; it is no package.
local HOST = "web"
require(HOST)

---@class beat.WebResponse
---@field status number
---@field size number
---@field total number
---@field body ffi.cdata*?
---@field headers ffi.cdata*?

---@class beat.WebHost
---@field web_open fun(url: string)
---@field web_save fun(name: string, data: string, size: number)
---@field web_pick fun(folder: number, types: string?)
---@field web_picked fun(path: ffi.cdata*, size: number): number
---@field web_folder fun(path: string): number
---@field web_later fun(path: string, on: number): number
---@field web_loading fun(path: string): number
---@field web_fetch fun(method: string, url: string, headers: string, body: string?, size: number, timeout: number): number
---@field web_fetched fun(request: number, response: beat.WebResponse): number
---@field web_fetch_end fun(request: number)

local C = ffi.C --[[@as beat.WebHost]]
local browser = {}

local PATH_SIZE = 4096
local pathBuffer = ffi.new("char[?]", PATH_SIZE)

---@param url string
---@return boolean
function browser.open(url)
	C.web_open(url)
	return true
end

--- Hands a file to the person, as a download.
---@param name string
---@param data string
function browser.save(name, data)
	C.web_save(name, data, #data)
end

--- Asks for a file or a folder. A browser only does so soon after a click. What is picked can be
--- read under the path `picked` answers, and not written.
---@param kind "file"|"folder"
---@param filters winit.FileFilter[]?
function browser.pick(kind, filters)
	local types = {}
	for _, filter in ipairs(filters or {}) do
		for _, extension in ipairs(filter.extensions or {}) do types[#types + 1] = "." .. extension end
	end
	C.web_pick(kind == "folder" and 1 or 0, #types > 0 and table.concat(types, ",") or nil)
end

---@return string? path
---@return string? status # "cancelled", or nil while the dialog is open
function browser.picked()
	local length = C.web_picked(pathBuffer, PATH_SIZE)
	if length < 0 then return nil end
	if length == 0 or length >= PATH_SIZE then return nil, "cancelled" end
	return ffi.string(pathBuffer, length)
end

--- Whether a folder that was picked is there: in a later visit it is "missing", or "asking" while the
--- browser waits for a click to ask whether beat may read it again.
---@param folder string
---@return "here"|"missing"|"asking"
function browser.folder(folder)
	local state = C.web_folder(folder)
	return state == 1 and "here" or state == 2 and "asking" or "missing"
end

--- Reading a file that was picked holds the whole page still until its disk has answered, which a
--- network drive takes most of a second for. Between `later(file, true)` and `later(file, false)`
--- a read fails instead when its data is not there yet, and the browser fetches that data.
---@param file string
---@param on boolean
---@return boolean missed # Whether a read since the last call failed that way
function browser.later(file, on)
	return C.web_later(file, on and 1 or 0) ~= 0
end

--- Whether data a read of the file missed is still on its way.
---@param file string
---@return boolean
function browser.loading(file)
	return C.web_loading(file) ~= 0
end

---@class beat.BrowserTransfer
---@field method string?
---@field headers table<string, string>?
---@field body string?
---@field timeout number? # seconds
---@field path string? # Where a download goes
---@field progress (fun(total: number, received: number))?

--- A set of transfers with the shape of curl-sys's batch, which is what `beat.app.services.http` drives.
---@class beat.BrowserBatch: beat.HttpBatch
---@field order { id: number?, opts: beat.BrowserTransfer, headers: table<string, string>?, httpStatus: number, result: beat.HttpResult? }[]
local Batch = {}
Batch.__index = Batch

local response = ffi.new("WebResponse") --[[@as beat.WebResponse]]

--- The browser names itself, follows redirects and picks the TLS version, and asks every site whether
--- this page may read its answer.
---@param url string
---@param opts beat.BrowserTransfer
---@return number index
function Batch:add(url, opts)
	local lines = {}
	for name, value in pairs(opts.headers or {}) do
		-- Some browsers take it for a header of the page's own, which a site would have to allow.
		if name:lower() ~= "user-agent" then lines[#lines + 1] = name .. ": " .. value end
	end
	local body = opts.body
	-- A download may take as long as it takes.
	local timeout = opts.timeout ~= nil and opts.timeout * 1000 or 3600000
	local id = C.web_fetch(opts.method or "GET", url, table.concat(lines, "\n"), body, body ~= nil and #body or 0, timeout)
	self.order[#self.order + 1] = { id = id, opts = opts, httpStatus = 0 }
	return #self.order
end

---@return table<string, string>
local function readHeaders()
	local headers = {}
	for name, value in ffi.string(response.headers):gmatch("([^:\n]+): ([^\n]*)") do headers[name:lower()] = value end
	return headers
end

---@param opts beat.BrowserTransfer
---@return beat.HttpResult
local function readResult(opts)
	local status = tonumber(response.status) or 0
	if status == 0 then
		return { ok = false, err = response.headers ~= nil and ffi.string(response.headers) or "network error" }
	end
	local body = ffi.string(assert(response.body), response.size)
	if opts.path == nil then return { ok = true, status = status, body = body } end
	if status >= 400 then return { ok = false, err = "HTTP " .. status } end
	fs.mkdirAll(path.dirname(opts.path))
	if not fs.write(opts.path, body) then return { ok = false, err = "cannot write " .. opts.path } end
	return { ok = true, status = status }
end

function Batch:pump()
	for _, state in ipairs(self.order) do
		local id, opts = state.id, state.opts
		if id ~= nil then
			local done = C.web_fetched(id, response) ~= 0
			if opts.progress ~= nil then opts.progress(tonumber(response.total) or 0, tonumber(response.size) or 0) end
			if done then
				if response.status ~= 0 then state.headers = readHeaders() end
				state.result = readResult(opts)
				state.id = nil
				C.web_fetch_end(id)
			end
		end
	end
end

function Batch:close()
	for _, state in ipairs(self.order) do
		if state.id ~= nil then C.web_fetch_end(state.id) end
		state.id = nil
	end
end

---@return beat.BrowserBatch
function browser.batch()
	return setmetatable({ order = {} }, Batch)
end

return browser
