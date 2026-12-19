-- Errors a person needs after the window has closed: one line in the app's config directory, where
-- settings.json and tags.json already live. A log is best-effort -- a machine with a read-only config
-- directory must still draw, so nothing here is allowed to raise.
local fs = require("fs")
local paths = require("beat.paths")

local log = {}

local LIMIT = 1024 * 1024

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
	-- An Android app has no terminal and its config directory is private: logcat is where a
	-- developer reads what went wrong.
	if rawget(_G, "LDE_ANDROID_APP") ~= nil then
		pcall(function()
			local android = require("beat.app.services.system.android_api").load()
			local write = android ~= nil and android.log or nil
			if write ~= nil then write(level == "fatal" and "error" or level, "beat: " .. tostring(message)) end
		end)
	end

	return pcall(function()
		local directory = paths.directory()

		if not fs.isdir(directory) then
			fs.mkdirAll(directory)
		end

		rotate()

		local line = string.format("%s [%s] %s\n", os.date("%Y-%m-%d %H:%M:%S"), level, tostring(message))

		local handle = assert(io.open(file(), "a"))
		handle:write(line)
		handle:close()
	end)
end

return log
