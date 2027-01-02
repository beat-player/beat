-- Songs that go over into each other, and the silence around them: real files through the reader and treble into a device
-- that keeps what it is given.
require("tests.support.sandbox")
local test = require("lde-test")
local ffi = require("ffi")
local fs = require("fs")
local treble = require("treble")
local threading = require("threading")
local AudioThread = require("beat.app.services.playback.audio_thread")
local Prefetch = require("beat.app.services.playback.prefetch")

local RATE = 8000
local folder = os.tmpname() .. "-beat-blend"
fs.mkdirAll(folder)
test.afterAll(function() fs.rmdir(folder) end)

--- A file of so many seconds of silence, of a level, and of silence again.
---@return beat.AudioTrack
local function song(name, before, sounding, after, level, rate)
	rate = rate or RATE
	local frames = math.floor((before + sounding + after) * rate)
	local data = ffi.new("int16_t[?]", frames)
	for at = math.floor(before * rate), math.floor((before + sounding) * rate) - 1 do data[at] = level end
	local function u32(value) return string.char(value % 256, math.floor(value / 256) % 256, math.floor(value / 65536) % 256, math.floor(value / 16777216) % 256) end
	local path = folder .. "/" .. name .. ".wav"
	fs.write(path, "RIFF" .. u32(36 + frames * 2) .. "WAVEfmt " .. u32(16) .. "\1\0\1\0" .. u32(rate) .. u32(rate * 2) .. "\2\0\16\0data" .. u32(frames * 2) .. ffi.string(data, frames * 2))
	return { path = path, sampleRate = rate, channels = 1, frameCount = frames }
end

---@class BlendRun
---@field heard number[]
---@field events table[]
---@field state beat.AudioThread.State
---@field player treble.Player
---@field step fun(times: number)
---@field finish fun()

---@param tracks beat.AudioTrack[]
---@param how beat.Blend
---@param startAt number?
---@return BlendRun
local function play(tracks, how, startAt)
	local heard, events = {}, {}
	local function open(rate)
		return {
			sampleRate = rate, channels = 1,
			write = function(_, data, frames) for at = 0, frames - 1 do heard[#heard + 1] = data[at] end return frames end,
			avail = function() return 1024 end, delay = function() return 0 end, setPaused = function() end, drain = function() end, flush = function() end, close = function() end
		}
	end
	local state = { index = 0, repeatOne = false, commandId = 0, background = false, wantsPlay = false, buffering = false, starting = false }
	local function send(event) events[#events + 1] = event end
	local player = AudioThread.open(state, send, nil)
	player.streamFactory = open
	AudioThread.apply(state, player, { kind = "blend", blend = how }, send)
	AudioThread.apply(state, player, { kind = "load", tracks = tracks, index = 1, startAt = startAt or 0, autoplay = true }, send)
	local run = { heard = heard, events = events, state = state, player = player }
	function run.step(times)
		for _ = 1, times do
			if AudioThread.gate(state, player) then
				AudioThread.blend(state, player)
				player:update()
				AudioThread.settle(player)
			end
			threading.sleep(1)
		end
	end
	function run.finish()
		for _ = 1, 400 do
			run.step(10)
			if not state.wantsPlay then break end
		end
		player:close()
		Prefetch.closeAll(state.sources)
		test.truthy(Prefetch.waitStopped(3000), "every reader stopped")
	end
	return run
end

---@param run BlendRun
---@param kind string
local function count(run, kind)
	local found = 0
	for _, event in ipairs(run.events) do
		if event.kind == kind then found = found + 1 end
		test.truthy(event.kind ~= "error", tostring(event.message))
	end
	return found
end

local function near(value, wanted, within, text) test.truthy(math.abs(value - wanted) <= within, ("%s: %s is not about %s"):format(text, tostring(value), tostring(wanted))) end

test.it("two songs are heard together for as long as it says, and nothing is lost of either", function()
	local run = play({ song("a", 0, 4, 0, 10000), song("b", 0, 4, 0, 5000) }, { seconds = 1, keepsAlbums = false, skipsSilence = false })
	run.finish()
	test.equal(#run.heard, 7 * RATE)
	test.equal(run.heard[2 * RATE], 10000)
	test.equal(run.heard[math.floor(2.99 * RATE)], 10000)
	near(run.heard[math.floor(3.5 * RATE)], (10000 + 5000) * math.sqrt(0.5), 30, "the middle, where both are as loud")
	near(run.heard[math.floor(3.01 * RATE)], 10000, 300, "its beginning")
	near(run.heard[math.floor(3.99 * RATE)], 5000, 300, "its end")
	test.equal(run.heard[math.floor(4.01 * RATE)], 5000)
	for at = 3 * RATE, 4 * RATE do test.truthy(math.abs(run.heard[at + 1] - run.heard[at]) < 20, "without a step in it") end
	test.equal(count(run, "ended"), 2)
end)

test.it("a song is over where the next can be heard, and that one's place is right", function()
	local run = play({ song("a", 0, 4, 0, 10000), song("b", 0, 4, 0, 5000) }, { seconds = 1, keepsAlbums = false, skipsSilence = false })
	while run.state.index < 2 and #run.heard < 6 * RATE do run.step(1) end
	near(#run.heard, 3 * RATE, RATE * 0.3, "when it is another")
	near(run.player:position(), #run.heard / RATE - 3, 0.01, "where it is")
	run.finish()
end)

test.it("leaves albums as they were recorded, unless they are to go over too", function()
	local one, two = song("a", 0, 3, 0, 10000), song("b", 0, 3, 0, 5000)
	one.album, one.number, one.disc, two.album, two.number, two.disc = 7, 4, 1, 7, 5, 1
	local run = play({ one, two }, { seconds = 1, keepsAlbums = true, skipsSilence = false })
	run.finish()
	test.equal(#run.heard, 6 * RATE)
	test.equal(run.heard[3 * RATE], 10000)
	test.equal(run.heard[3 * RATE + 1], 5000)
	two.number = 9
	run = play({ one, two }, { seconds = 1, keepsAlbums = true, skipsSilence = false })
	run.finish()
	test.equal(#run.heard, 5 * RATE, "the one after it is another")
end)

test.it("skips what is silent before and after a song, and says where it is all the same", function()
	local run = play({ song("a", 1.5, 3, 4, 10000), song("b", 2, 3, 5, 5000) }, { seconds = 0, keepsAlbums = false, skipsSilence = true })
	while #run.heard < 1000 do run.step(1) end
	near(run.player:position(), 1.45 + #run.heard / RATE, 0.01, "its place is the one in the file")
	run.finish()
	local silent = 0
	for _, value in ipairs(run.heard) do if value == 0 then silent = silent + 1 end end
	near(#run.heard - silent, 6 * RATE, 2, "all of what sounds is there")
	near(silent, 0.6 * RATE, 20, "with a little around it")
end)

test.it("does both at once", function()
	local run = play({ song("a", 0, 4, 3, 10000), song("b", 2, 4, 0, 10000) }, { seconds = 1, keepsAlbums = false, skipsSilence = true })
	run.finish()
	near(#run.heard, (4 + 0.25 + 4 + 0.05 - 1) * RATE, 20, "how long it takes")
	local silent = 0
	for at = RATE, 7 * RATE do if run.heard[at] == 0 then silent = silent + 1 end end
	test.equal(silent, 0, "there is no hole between them")
end)

test.it("songs the device plays differently go out and come in instead", function()
	local run = play({ song("a", 0, 3, 0, 10000), song("b", 0, 3, 0, 10000, 16000) }, { seconds = 1, keepsAlbums = false, skipsSilence = false })
	run.finish()
	test.equal(#run.heard, 3 * RATE + 3 * 16000)
	test.less(run.heard[3 * RATE], 50)
	test.less(run.heard[3 * RATE + 1], 50)
	test.equal(run.heard[3 * RATE + 16000], 10000)
end)

test.it("a song after it that is another by then is the one it goes over into", function()
	local run = play({ song("a", 0, 4, 0, 10000), song("b", 0, 4, 0, 5000) }, { seconds = 1, keepsAlbums = false, skipsSilence = false })
	while #run.heard < RATE do run.step(1) end
	local function send(event) run.events[#run.events + 1] = event end
	AudioThread.apply(run.state, run.player, { kind = "upcoming", index = 1, serial = 5, tracks = { song("c", 0, 4, 0, 2000), song("d", 0, 2, 0, 1000) } }, send)
	test.equal(count(run, "arranged"), 1)
	AudioThread.apply(run.state, run.player, { kind = "upcoming", index = 2, serial = 6, tracks = {} }, send)
	test.equal(count(run, "arranged"), 1, "not where another plays than it is for")
	run.finish()
	test.equal(#run.heard, (4 + 4 + 2 - 2) * RATE)
	test.equal(run.heard[5 * RATE], 2000)
	test.equal(run.heard[#run.heard], 1000)
	test.equal(count(run, "ended"), 3)
end)

test.it("going somewhere else while they go over takes the other one away", function()
	local run = play({ song("a", 0, 4, 0, 10000), song("b", 0, 4, 0, 5000) }, { seconds = 2, keepsAlbums = false, skipsSilence = false })
	local function send(event) run.events[#run.events + 1] = event end
	while run.state.index < 2 and #run.heard < 6 * RATE do run.step(1) end
	test.truthy(assert(run.state.sources[2]).join ~= nil)
	AudioThread.apply(run.state, run.player, { kind = "seek", seconds = 3 }, send)
	test.equal(run.state.sources[2].join, nil)
	local from = #run.heard
	run.finish()
	test.equal(#run.heard - from, RATE)
	test.equal(run.heard[#run.heard], 5000)
end)

test.it("a seek to just before the end still plays most of what is left", function()
	local run = play({ song("a", 0, 6, 0, 10000), song("b", 0, 6, 0, 5000) }, { seconds = 4, keepsAlbums = false, skipsSilence = false }, 5)
	run.finish()
	test.equal(#run.heard, (0.5 + 6) * RATE, "half of the last second is its own")
end)
