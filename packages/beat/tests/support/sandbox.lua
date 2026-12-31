-- Every test file requires this first. It points the account's directories (config, data, cache,
-- the profile itself) at a fresh temporary root for the length of that file, so nothing a test
-- does -- settings and library saves, the log, plugin folders, cover art, the freedesktop trash --
-- can reach the developer's real ones. The process environment is changed rather than
-- `paths.directory`, because worker threads and child processes (the scan worker, the updater's
-- relaunch) read it too and never see a Lua-level override.
--
-- lde runs each test file in its own Lua state but in one process, one file after another. The
-- environment is restored and the root removed once the file's suite has run; files that keep
-- their own `paths.directory` override still work, they just land inside the sandbox.
local test = require("lde-test")
local env = require("env")
local fs = require("fs")
local path = require("path")
local paths = require("beat.paths")
local artworkCache = require("beat.music.artwork_cache")
local trash = require("beat.trash")
local picker = require("beat.app.services.system.picker")

local VARIABLES = {
	"HOME", "USERPROFILE", "APPDATA", "LOCALAPPDATA",
	"XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME",
}
local ACTIVE = "BEAT_TEST_SANDBOX"
local SAVED = "BEAT_TEST_ORIGINAL_"

-- The developer's values are parked in the environment, not in this state, so a file that dies
-- while loading (its suite never runs, so nothing restores them) cannot make the next file take
-- the dead sandbox for the real profile.
local stale = env.var(ACTIVE)
if stale ~= nil then
	fs.rmdir(stale)
else
	for _, name in ipairs(VARIABLES) do
		local value = env.var(name)
		env.set(SAVED .. name, value ~= nil and ("set:" .. value) or "unset")
	end
end

local root = os.tmpname() .. "-beat-sandbox"
os.remove(root)
local home = path.join(root, "home")
fs.mkdirAll(home)
env.set(ACTIVE, root)

local values = {
	HOME = home,
	USERPROFILE = home,
	APPDATA = path.join(home, "AppData", "Roaming"),
	LOCALAPPDATA = path.join(home, "AppData", "Local"),
	XDG_CONFIG_HOME = path.join(root, "config"),
	XDG_DATA_HOME = path.join(root, "data"),
	XDG_CACHE_HOME = path.join(root, "cache"),
	XDG_STATE_HOME = path.join(root, "state"),
}
for _, name in ipairs(VARIABLES) do
	env.set(name, values[name])
end

-- Captured before the file can swap `paths.directory` for its own scratch folder: the check
-- below is about where beat resolves the account's directories, not where one file redirects it.
local resolveConfig = paths.directory

-- A dialog would be a real one, on the screen of whoever runs the tests, and wait for them. A file that is about dialogs
-- brings its own.
for name in pairs(picker --[[@as table<string, unknown>]]) do
	if name:sub(1, 5) == "start" then (picker --[[@as table<string, unknown>]])[name] = function() error("a test opened a file dialog", 2) end end
end

---@param location string
local function inside(location)
	return location:sub(1, #root + 1) == root .. path.separator
end

---@return string?
local function escape()
	local resolved = {
		config = resolveConfig(),
		cache = artworkCache.directory("sandbox"),
		trash = trash.root(),
	}
	for name, location in pairs(resolved) do
		if not inside(location) then
			return string.format("the %s directory resolved to %s, outside the test sandbox %s", name, location, root)
		end
	end
end

local function restore()
	for _, name in ipairs(VARIABLES) do
		local saved = env.var(SAVED .. name)
		env.set(name, saved ~= nil and saved:match("^set:(.*)$") or nil)
		env.set(SAVED .. name, nil)
	end
	env.set(ACTIVE, nil)
	fs.rmdir(root)
end

---@type fun(reporter?: lde.TestReporter): lde.test.Result[]
local run = test.run
test.run = function(reporter)
	local before = escape()
	-- `run` guards each test and hook itself; were it to throw anyway, the next file's
	-- sandbox finds the parked values and the stale root and cleans up.
	local results = run(reporter)
	local after = escape()
	restore()
	local problem = before or after
	if problem ~= nil then
		results[#results + 1] = { name = "keeps beat's directories inside the test sandbox", ok = false, error = problem }
	end
	return results
end

return { root = root }
