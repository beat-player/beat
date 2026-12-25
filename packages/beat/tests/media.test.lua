-- The phone's player controls, away from a phone: the command the MediaBridge queue carries is
-- turned into playback actions here, so the X the notification and the shade show ends the sound
-- and takes the app out without a device to press it on. The JNI itself is only exercised there.
require("tests.support.sandbox")
local test = require("lde-test")
local platform = require("beat.platform")
local App = require("beat.app")
local Media = require("beat.app.services.system.media")

local realAndroid = platform.android
local realAndroidApi = package.loaded["androidapi"]

test.afterEach(function()
	platform.android = realAndroid
	package.loaded["androidapi"] = realAndroidApi
	package.loaded["beat.app.services.system.media"] = nil
end)

--- What the fake bridge was asked, and in what order the Lua side acted.
---@class TestBridge
---@field shutdowns number
---@field commands number[]
---@field at number
---@field polls number
---@field reports table[]
local function fakeBridge()
	local bridge = { shutdowns = 0, commands = { 10, -1 }, at = 1, polls = 0, reports = {} } -- CLOSE, then nothing
	return bridge
end

---@param bridge TestBridge
---@param order string[]
local function fakeApi(bridge, order)
	local function call(object, _className, name, _descriptor, _returnType, key, value)
		if name == "newInstance" then return bridge end
		if name == "getAsInt" then
			bridge.polls += 1
			local command = bridge.commands[bridge.at]
			bridge.at += 1
			return command or -1
		end
		if name == "run" then
			-- The bridge's Runnable: the notification, service and session go now.
			bridge.shutdowns += 1
			order[#order + 1] = "release"
		elseif name == "putString" or name == "putLong" or name == "putBoolean" then
			object[key] = value
		elseif name == "accept" then
			-- The Bundle is what the bridge was told about playback and focus.
			local bundle = key
			bridge.reports[#bridge.reports + 1] = {
				active = bundle.active,
				wantsPlay = bundle.wantsPlay,
				audible = bundle.audible,
				pausedByFocus = bundle.pausedByFocus
			}
		end
		return nil
	end

	return {
		activity = function() return { clazz = {} } end,
		jni = {
			call = call,
			frame = function(body)
				local ok, value = pcall(body)
				if not ok then return nil, value end
				return value
			end,
			new = function() return {} end,
			string = function(value) return value end,
			global = function(value) return value end
		}
	}
end

--- A media service with a bridge whose commands the test can queue and whose reports it can
--- inspect, and a player whose play intent and audible sound move independently.
---@return beat.MediaService media
---@return TestBridge bridge
---@return { wants: boolean, audible: boolean, pauseCount: number, playCount: number } state
local function focusFixture()
	local bridge = fakeBridge()
	bridge.commands = { -1 }
	package.loaded["androidapi"] = fakeApi(bridge, {})
	platform.android = true
	local state = { wants = true, audible = true, pauseCount = 0, playCount = 0 }
	local track = { id = 1, title = "Track", artist = "Artist", album = "Album", albumId = 1 }
	local player = {}
	function player:isPlaying() return state.wants end
	function player:isAudible() return state.audible end
	function player:position() return 0 end
	function player:duration() return 0 end
	function player:current() return track end
	---@type table
	local playback = { player = player }
	function playback:pause()
		state.pauseCount += 1
		state.wants = false
		state.audible = false
	end
	function playback:play()
		state.playCount += 1
		state.wants = true
		state.audible = true
	end
	---@type table
	local library = {}
	---@type table
	local settings = { values = { pauseForOtherAudio = true } }
	local media = Media.new({
		playback = playback,
		library = library,
		settings = settings,
		emit = function() end
	})
	return media, bridge, state
end

---@param bridge TestBridge
---@param commands number[]
local function queueCommands(bridge, commands)
	local list = {}
	for at = 1, #commands do list[at] = commands[at] end
	list[#list + 1] = -1
	bridge.commands = list
	bridge.at = 1
end

test.it("the player's X pauses, drops the media session and asks the app to leave", function()
	local bridge = fakeBridge()
	local order = {}
	package.loaded["androidapi"] = fakeApi(bridge, order)
	platform.android = true

	local paused = false
	local pauseCount = 0
	local track = { id = 1, title = "Track", artist = "Artist", album = "Album", albumId = 1 }
	local player = {}
	function player:isPlaying() return not paused end
	function player:isAudible() return not paused end
	function player:position() return 0 end
	function player:duration() return 0 end
	function player:current() return paused and nil or track end

	---@type table
	local playback = { player = player }
	---@type table
	local library = {}
	---@type table
	local settings = { values = { pauseForOtherAudio = true } }
	function playback:pause()
		-- Pausing writes where listening got to, so the next launch carries on there.
		pauseCount += 1
		paused = true
		order[#order + 1] = "pause"
	end

	local messages = {}
	local media = Media.new({
		playback = playback,
		library = library,
		settings = settings,
		emit = function(message)
			messages[#messages + 1] = message
			order[#order + 1] = message.type
		end
	})

	media:step(0)

	test.equal(pauseCount, 1, "the sound stopped")
	test.equal(bridge.shutdowns, 1, "the notification, the foreground service and the session went")
	test.equal(#messages, 1, "one message left the service")
	test.equal(messages[1].type, "leave", "the app is asked to quit")
	test.equal(table.concat(order, " "), "pause release leave", "in that order: nothing plays after the X")
end)

test.it("a leave message writes what services hold and stops the loop", function()
	local flushed, exits = 0, 0
	---@type beat.App
	local app = setmetatable({
		serviceCollection = {
			callEach = function(_, lifecycle)
				if lifecycle == "flush" then flushed += 1 end
			end
		},
		loopHandler = {
			exit = function() exits += 1 end,
			close = function() end,
			requestRedraw = function() end,
			setMode = function() end,
			setTimeout = function() end
		}
	}, { __index = App })

	app:route({ type = "leave" })

	test.equal(flushed, 1, "the session is saved")
	test.equal(exits, 1, "and the app leaves")
end)

test.it("polls a paused player four times a second and a playing one ten", function()
	local bridge = fakeBridge()
	bridge.commands = {}
	package.loaded["androidapi"] = fakeApi(bridge, {})
	platform.android = true

	local playing = false
	local track = { id = 1, title = "Track", artist = "Artist", album = "Album", albumId = 1 }
	local player = {}
	function player:isPlaying() return playing end
	function player:isAudible() return playing end
	function player:position() return 0 end
	function player:duration() return 0 end
	function player:current() return track end

	---@type table
	local playback = { player = player }
	---@type table
	local library = {}
	---@type table
	local settings = { values = { pauseForOtherAudio = true } }
	local media = Media.new({
		playback = playback,
		library = library,
		settings = settings,
		emit = function() end
	})

	local _, pausedBusy = media:step(0)
	test.equal(pausedBusy, 0.25, "a paused player has nothing moving to report ten times a second")
	test.equal(bridge.polls, 1, "the queue was read on the first tick")

	media:step(0.1)
	test.equal(bridge.polls, 1, "a tenth of a second is not yet a paused poll")

	media:step(0.25)
	test.equal(bridge.polls, 2, "a quarter second is")

	playing = true
	local _, playingBusy = media:step(0.3)
	test.equal(playingBusy, 0.1, "a playing player keeps the tenth-second poll")

	media:step(0.34)
	test.equal(bridge.polls, 2, "and is not read early")

	media:step(0.4)
	test.equal(bridge.polls, 3)
end)

test.it("polls a hidden player at the battery profile's pace", function()
	local media, bridge = focusFixture()
	local player = media.playback.player
	local settings = media.settings
	player.background = true
	settings.values.batteryProfile = "performance"

	---@type { [1]: beat.BatteryProfile, [2]: number }[]
	local cases = {
		{ "performance", 0.1 },
		{ "balanced", 0.25 },
		{ "saver", 0.5 }
	}
	for _, case in ipairs(cases) do
		settings.values.batteryProfile = case[1]
		media.lastCommandAt = -1
		bridge.commands = {}
		bridge.at = 1
		local polls = bridge.polls
		local _, busy, _, hidden = media:step(0)
		test.equal(busy, case[2], case[1] .. " asks for its hidden poll interval")
		test.equal(hidden, case[2], case[1] .. " gives the ticker its hidden wake")
		local after = bridge.polls
		media:step(case[2] - 0.01)
		test.equal(bridge.polls, after, case[1] .. " does not poll early")
		media:step(case[2])
		test.equal(bridge.polls, after + 1, case[1] .. " polls at the interval")
		test.equal(polls + 1, after, "the first tick polled once")
	end

	player.background = false
	settings.values.batteryProfile = "saver"
	local _, busy, _, hidden = media:step(0)
	test.equal(busy, 0.1, "a visible playing player keeps the tenth-second poll")
	test.equal(hidden, 0.1)
end)

test.it("reports wanting playback while buffering so focus is kept", function()
	local media, bridge, state = focusFixture()
	state.audible = false

	media:step(0)

	local first = assert(bridge.reports[#bridge.reports])
	test.equal(first.wantsPlay, true, "buffering still wants playback")
	test.equal(first.audible, false, "but nothing is heard yet")

	state.audible = true
	media:step(0.1)
	local second = assert(bridge.reports[#bridge.reports])
	test.equal(second.wantsPlay, true)
	test.equal(second.audible, true, "and becomes audible without dropping intent")
end)

test.it("a transient focus loss pauses and the gain resumes", function()
	local media, bridge, state = focusFixture()
	media:step(0)

	queueCommands(bridge, { 6 }) -- FOCUS_PAUSE
	media:step(0.1)
	test.equal(state.pauseCount, 1, "the transient loss paused playback")
	test.equal(state.wants, false)
	test.equal(media.pausedByFocus, true, "the pause is remembered for the gain")
	local paused = assert(bridge.reports[#bridge.reports])
	test.equal(paused.wantsPlay, false)
	test.equal(paused.pausedByFocus, true)

	queueCommands(bridge, { 7 }) -- FOCUS_RESUME
	media:step(0.4)
	test.equal(state.playCount, 1, "the gain resumed playback")
	test.equal(state.wants, true)
	test.equal(media.pausedByFocus, false)
	local resumed = assert(bridge.reports[#bridge.reports])
	test.equal(resumed.wantsPlay, true)
	test.equal(resumed.pausedByFocus, false)
end)

test.it("a duplicate transient pause keeps pausedByFocus", function()
	local media, bridge, state = focusFixture()
	media:step(0)

	queueCommands(bridge, { 6 })
	media:step(0.1)
	test.equal(media.pausedByFocus, true)

	queueCommands(bridge, { 6 })
	media:step(0.4)
	test.equal(state.pauseCount, 1, "an already paused track is not paused again")
	test.equal(media.pausedByFocus, true, "and the flag the gain resumes from is not cleared")

	queueCommands(bridge, { 7 })
	media:step(0.7)
	test.equal(state.playCount, 1, "the gain still resumes it")
	test.equal(media.pausedByFocus, false)
end)

test.it("a pause and resume in one poll do not cycle playback", function()
	local media, bridge, state = focusFixture()

	queueCommands(bridge, { 6, 7 })
	media:step(0)

	test.equal(state.pauseCount, 0, "the track was not paused")
	test.equal(state.playCount, 0, "nor started again")
	test.equal(state.wants, true, "playback kept going")
	test.equal(media.pausedByFocus, false)
end)

test.it("a permanent focus loss stops wanting playback", function()
	local media, bridge, state = focusFixture()
	media:step(0)

	queueCommands(bridge, { 8 }) -- FOCUS_LOSS
	media:step(0.1)
	test.equal(state.pauseCount, 1)
	test.equal(state.wants, false)
	test.equal(media.pausedByFocus, false)
	local lost = assert(bridge.reports[#bridge.reports])
	test.equal(lost.wantsPlay, false)
	test.equal(lost.pausedByFocus, false)

	queueCommands(bridge, { 7 }) -- a stray gain must not restart it
	media:step(0.4)
	test.equal(state.playCount, 0)
end)

test.it("shows what is playing on a window that has a place for it, and says only what changed", function()
	local media, _, state = focusFixture()
	platform.android = false
	---@type table[]
	local shown = {}
	local cleared = 0
	---@type table
	local window = {}
	function window:setNowPlaying(playing)
		if playing == nil then cleared += 1 else shown[#shown + 1] = playing end
	end
	media.window = function() return window end

	media:step(1)
	test.equal(#shown, 1)
	test.equal(assert(shown[1]).title, "Track")
	test.equal(assert(shown[1]).artist, "Artist")
	test.equal(assert(shown[1]).isPlaying, true)

	-- The position the fixture answers stays at 0; within the drift the system is left to it.
	media:step(1.5)
	test.equal(#shown, 1, "nothing changed")

	state.wants, state.audible = false, false
	media:step(1.6)
	test.equal(#shown, 2)
	test.equal(assert(shown[2]).isPlaying, false)

	-- Resumed, and a moment from being heard: what the controls show has to follow that at once, and
	-- a hidden window's ticks are a second apart unless one is asked for.
	state.wants = true
	local _, interval, _, hidden = media:step(1.7)
	test.truthy(assert(interval) <= 0.1 and assert(hidden) <= 0.1, "it looks again soon")
	state.audible = true
	_, interval, _, hidden = media:step(1.75)
	test.equal(assert(shown[#shown]).isPlaying, true)
	test.equal(hidden, nil, "and is left alone after that")

	media.playback.player.current = function() return nil end
	media:step(2)
	media:step(3)
	test.equal(cleared, 1, "the player is taken away once")
end)
