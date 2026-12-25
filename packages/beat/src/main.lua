-- Before anything else runs; the app's first tick, which follows its first frame, turns it on.
require("beat.interp").hold()
require("beat.memory").returnLargeBlocks()

local platform = require("beat.platform")

local function main()
	-- Check if another Beat is already running, if so, hand over to that.
	local paths = require("beat.paths")
	local instance = require("beat.instance")
	local handedOver, claim, claimError = instance.start(paths.directory())
	if handedOver then return end
	if claimError ~= nil then
		require("beat.log").write("warn", "running without the single-instance claim: " .. claimError)
	end

	local App = require("beat.app")
	App.instance = claim
	App.lastCrash = require("beat.crash").take()
	-- The hardware volume keys are the player's while it is in front, and a player's keys are the
	-- media stream's.
	platform.useMediaVolumeKeys()
	platform.followUserRotation()
	App:run()

	App.serviceCollection:callEach("flush")
	App.serviceCollection:callEach("release")

	if platform.android then os.exit(0, false) end
end

local ok, err = xpcall(main, function(err)
	local loaded, crash = pcall(require, "beat.crash")
	return loaded and crash.traced(err) or debug.traceback(tostring(err), 2)
end)

if not ok then
	pcall(function()
		require("beat.log").write("fatal", tostring(err))
	end)
	pcall(function() require("beat.crash").save(tostring(err)) end)

	error(err, 0)
end
