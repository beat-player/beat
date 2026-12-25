-- What beat went down with, kept for the next start: by the time there is an error to show there is no
-- window left to show it in.
local fs = require("fs")
local paths = require("beat.paths")
local platform = require("beat.platform")
local version = require("beat.version")

local crash = {}

local TRACE = "\nstack traceback:"

---@return string
local function file() return paths.file("crash.txt") end

--- The build and the system an error happened on, which is what its report starts with.
---@return string
function crash.build()
	local system = platform.android and "Android" or platform.ios and "iOS" or platform.web and "the web," or jit.os
	return "beat " .. version .. " on " .. system .. " " .. jit.arch
end

--- The handler the app is run under: an error with where it was raised, unless it says so already.
---@param err unknown
---@return string
function crash.traced(err)
	local said = tostring(err)
	if said:find(TRACE, 1, true) ~= nil then return said end
	return debug.traceback(said, 2)
end

---@param trace string
function crash.save(trace)
	fs.mkdirAll(paths.directory())
	fs.write(file(), crash.build() .. "\n" .. os.date("%Y-%m-%d %H:%M") .. "\n\n" .. trace)
end

--- The report the last run left, once.
---@return string?
function crash.take()
	local report = fs.read(file())
	if report == nil then return nil end
	fs.delete(file())
	return report ~= "" and report or nil
end

return crash
