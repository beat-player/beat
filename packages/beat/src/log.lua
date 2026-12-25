-- Errors a person needs after the window has closed: one line in the app's config directory, where
-- settings.json and tags.json already live. A log is best-effort -- a machine with a read-only config
-- directory must still draw, so nothing here is allowed to raise.
local fs = require("fs")
local paths = require("beat.paths")

local log = {}

local LIMIT = 1024 * 1024

-- Android has no terminal and the app's config directory is private, so lines also go to logcat
-- under the app's own tag. The binding is made on the first write that needs it: a desktop build
-- has neither liblog nor the symbol, and loading ffi for a desktop that never logs there is waste.
---@type (fun(priority: number, text: string): nil)?
local writeLogcat = nil
---@type boolean?
local logcatTried = false
local LOGCAT_PRIORITY = { verbose = 2, debug = 3, info = 4, warn = 5, error = 6, fatal = 7 }

---@return (fun(priority: number, text: string): nil)?
local function logcat()
	if logcatTried then return writeLogcat end
	logcatTried = true
	local ok, ffi = pcall(require, "ffi")
	if not ok then return nil end
	pcall(ffi.cdef, [[
		int __android_log_print(int prio, const char *tag, const char *fmt, ...);
	]])
	local loaded, library = pcall(ffi.load, "log")
	if not loaded then library = ffi.C end
	local found, printer = pcall(function() return library.__android_log_print end)
	if not found or printer == nil then return nil end
	---@param priority number
	---@param text string
	writeLogcat = function(priority, text)
		printer(priority, "beat", "%s", text)
	end
	return writeLogcat
end

local function file()
	return paths.file("beat.log")
end

local function rotate()
	local current = file()
	local stat = fs.stat(current)

	if stat == nil or (stat.size or 0) <= LIMIT then return end

	local previous = current .. ".1"

	pcall(fs.delete, previous)
	pcall(fs.move, current, previous)
end

---@param level string
---@param message unknown
---@return boolean
function log.write(level, message)
	local text = tostring(message)
	if rawget(_G, "LDE_ANDROID_APP") ~= nil then
		pcall(function()
			local printer = logcat()
			if printer ~= nil then printer(LOGCAT_PRIORITY[level] or LOGCAT_PRIORITY.info, text) end
		end)
	end

	-- The console is where a browser shows them; the file is out of reach there.
	if jit.arch == "wasm32" then print("[" .. level .. "] " .. text) end

	return pcall(function()
		local directory = paths.directory()

		if not fs.isdir(directory) then
			fs.mkdirAll(directory)
		end

		rotate()

		local line = string.format("%s [%s] %s\n", os.date("%Y-%m-%d %H:%M:%S"), level, text)

		local handle = assert(io.open(file(), "a"))
		handle:write(line)
		handle:close()
	end)
end

return log
