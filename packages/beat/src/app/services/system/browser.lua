-- What only a web build has: files that were picked, downloads and tabs, from winit, and a way to read
-- those files without holding the page still until their disk has answered. A network drive takes most of a
-- second for that.
local ffi = require("ffi")
-- Declares its functions. The host brings this module; it is no package.
local HOST = "web"
require(HOST)

---@class beat.WebHost
---@field web_later fun(path: string, on: number): number
---@field web_loading fun(path: string): number

--- winit's part, which no other build has.
---@class beat.PickedFiles
---@field pick fun(opts: { directory: boolean?, filters: winit.FileFilter[]? }?)
---@field picked fun(): string[]? # Nothing while the dialog is open, and empty if it was cancelled
---@field folder fun(path: string): "here"|"missing"|"asking" # Of an earlier visit; "asking" waits for a click
---@field progress fun(): number?, number? # How many files of a folder were looked at, where that takes long
---@field isSlow fun(): boolean # Whether the files that were picked take long to open, and less so many at once
---@field later fun(path: string, on: boolean) # See `browser.later`
---@field save fun(name: string, data: string)
---@field open fun(url: string)

local C = ffi.C --[[@as beat.WebHost]]
local browser = {}

---@return beat.PickedFiles
function browser.files()
	local FILES = "winit-web.files"
	return require(FILES) --[[@as beat.PickedFiles]]
end

--- Between `later(file, true)` and `later(file, false)` a read fails when its data is not there yet, and
--- the browser fetches that data.
---@param file string
---@param on boolean
---@return boolean missed # Whether a read since the last call failed that way
function browser.later(file, on)
	browser.files().later(file, on)
	return C.web_later(file, on and 1 or 0) ~= 0
end

--- Whether data a read of the file missed is still on its way.
---@param file string
---@return boolean
function browser.loading(file)
	return C.web_loading(file) ~= 0
end

return browser
