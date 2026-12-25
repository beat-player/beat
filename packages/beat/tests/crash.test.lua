-- What is left for the next start when beat goes down, and how that start brings it up.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local paths = require("beat.paths")
local crash = require("beat.crash")
local App = require("beat.app")

local function fail() error("the frame exploded") end

---@return string
local function caught()
	local _, err = xpcall(fail, crash.traced)
	return tostring(err)
end

test.it("keeps where an error was raised, once, however often it is passed on", function()
	local first = caught()
	test.truthy(first:find("stack traceback:", 1, true) ~= nil)
	test.truthy(first:find("crash.test.lua", 1, true) ~= nil)
	local _, again = xpcall(function() error(first, 0) end, crash.traced)
	test.equal(again, first)
end)

test.it("says once at the next start that beat crashed, and shows it when asked", function()
	test.equal(crash.take(), nil, "nothing is said after a run that ended well")
	crash.save(caught())
	App.lastCrash = crash.take()
	test.equal(crash.take(), nil, "it is told once")
	test.equal(fs.exists(paths.file("crash.txt")), false)

	App.generation = 0
	App:init({ scan = false })
	local toast = assert(App.services.toasts.list[1])
	test.equal(toast.text, "beat crashed last time")
	App:act(assert(toast.opens))
	local overlay = assert(App:overlay("crash"))
	test.truthy(overlay.state.report:find("^beat .- on ") ~= nil)
	test.truthy(overlay.state.log:find("the frame exploded", 1, true) ~= nil)
	test.equal(overlay.state.log:find("^beat ", 1), nil)
	test.equal(#App.services.toasts.list, 0)

	App:init({ scan = false })
	test.equal(#App.services.toasts.list, 0, "a restart in the same run does not say it again")
	App.lastCrash = nil
	App.services.playback.player:close()
end)
