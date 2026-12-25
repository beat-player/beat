-- The player's own edges: a manual start ramps the device volume, while the queue and repeat
-- rules stay in the player. The audio device is a stand-in; treble has tests for its own side.
require("tests.support.sandbox")
local test = require("lde-test")
local treble = require("treble")
local Player = require("beat.app.services.playback.player")
local Queue = require("beat.app.services.playback.queue")

---@param at number
---@param file string?
---@param duration number?
local function track(at, file, duration)
	---@type beat.Track
	local fixture = {
		id = at,
		path = file or "/tmp/track.wav",
		title = "Track " .. at,
		artist = "Artist",
		album = "Album",
		albumId = 1,
		artistId = 1,
		albumArtist = "Artist",
		disc = 1,
		number = at,
		year = 2020,
		genre = "Genre",
		duration = duration or 120,
		format = "wav",
		sampleRate = 44100,
		channels = 2,
		hasPicture = false,
		coverPath = nil,
		coverCache = nil,
		modified = 0,
		hash = "hash" .. at
	}
	return fixture
end

-- The backend a test drives: full methods so the interface is satisfied, and the ones a case
-- cares about replaced.
---@param overrides beat.AudioBackend
---@return beat.AudioBackend
local function fake(overrides)
	return overrides
end

local function standIn(player)
	local volumes = {}
	player.player = fake(
		{
			close = function() end,
			enqueue = function() end,
			play = function() end,
			pause = function() end,
			stop = function() end,
			update = function() end,
			position = function() return 0 end,
			duration = function() return 0 end,
			playedFrames = function() return 0 end,
			seek = function() end,
			isPlaying = function() return true end,
			setVolume = function(_, value) volumes[#volumes + 1] = value end
		}
	)
	return volumes
end

local oneTrack = track(1)

test.it("fades a manual start in over 120 ms", function()
	local player = Player.new()
	local volumes = standIn(player)
	player:playTracks({ oneTrack }, 1)

	test.equal(#volumes, 1)
	test.equal(volumes[1], 0, "the first frame is silent")
	test.equal(player.fadeGain, 0)
	test.truthy(player.fadeActive)

	player:update(100)
	test.equal(player.fadeGain, 0)

	player:update(100.06)
	test.truthy(player.fadeGain > 0.8 and player.fadeGain < 1, "the ramp is part-way")

	player:update(100.12)
	test.equal(player.fadeGain, 1)
	test.falsy(player.fadeActive)
	test.equal(volumes[#volumes], 1)
end)

test.it("does not fade when the queue repeats the same track", function()
	local player = Player.new()
	local volumes = standIn(player)
	player:playTracks({ oneTrack }, 1, { repeatMode = "one" })
	player:update(100)
	player:update(100.12)
	test.equal(player.fadeGain, 1)

	player.pending = "ended"
	player:update(100.2)
	test.equal(player.fadeGain, 1, "an automatic repeat starts at the target volume")
	test.equal(volumes[#volumes], 1)
end)

test.it("starts at the target volume while the app is hidden, whose ticks are too far apart to fade", function()
	local oneTrack = track(1, "/one.flac", 100)
	local player = Player.new()
	local volumes = standIn(player)
	player:setBackground(true)
	player:playTracks({ oneTrack }, 1)
	test.equal(volumes[#volumes], 1, "it is heard at once")

	-- One that was fading in as the app was hidden is not left part of the way.
	player:setBackground(false)
	player:playTracks({ oneTrack }, 1)
	test.equal(volumes[#volumes], 0)
	player:update(100)
	player:setBackground(true)
	test.equal(volumes[#volumes], 1)
end)

test.it("changes repeat and shuffle without touching the current audio", function()
	local tracks = { track(1, "/one.flac", 100), track(2, "/two.flac", 100), track(3, "/three.flac", 100) }
	local touched = 0
	local player = Player.new()
	player.player = fake({ isPlaying = function() return true end, position = function() return 42 end, duration = function() return 100 end, close = function() touched = touched + 1 end, enqueue = function() touched = touched + 1 end, play = function() touched = touched + 1 end, pause = function() touched = touched + 1 end, seek = function() touched = touched + 1 end, stop = function() touched = touched + 1 end, update = function() end, setVolume = function() end, playedFrames = function() return 0 end })
	player:playTracks(tracks, 1)
	touched = 0

	player:cycleRepeat()
	player:setShuffle(true)

	local queue = assert(player.queue)
	test.equal(touched, 0, "the button changes settings, not the running queue")
	test.equal(queue.repeatMode, "all")
	test.truthy(queue.shuffle)
	test.truthy(player.orderDirty, "the staged queue is known to be out of date")
end)

test.it("hands a shuffle change over at the track boundary", function()
	local tracks = { track(1, "/one.flac", 100), track(2, "/two.flac", 100), track(3, "/three.flac", 100) }
	local closes = 0
	local player = Player.new()
	player.player = fake({ isPlaying = function() return true end, position = function() return 100 end, duration = function() return 100 end, close = function() closes = closes + 1 end, enqueue = function() end, play = function() end, pause = function() end, seek = function() end, stop = function() end, update = function() end, setVolume = function() end, playedFrames = function() return 0 end })
	player:playTracks(tracks, 1)
	closes = 0

	player:setShuffle(true)
	player.pending = "ended"
	player:update(100)

	local queue = assert(player.queue)
	test.truthy(closes > 0, "the boundary reload applies the new order")
	test.falsy(player.orderDirty, "the staged queue now matches the setting")
	test.equal(queue.position, 2)
	test.truthy(assert(queue:current()).id ~= 1, "the next track comes from the shuffled rest")
end)

test.it("leaves a repeat-all change to the existing queue", function()
	local tracks = { track(1, "/one.flac", 100), track(2, "/two.flac", 100) }
	local closes = 0
	local player = Player.new()
	player.player = fake({ isPlaying = function() return true end, position = function() return 100 end, duration = function() return 100 end, close = function() closes = closes + 1 end, enqueue = function() end, play = function() end, pause = function() end, seek = function() end, stop = function() end, update = function() end, setVolume = function() end, playedFrames = function() return 0 end })
	player:playTracks(tracks, 1)
	closes = 0

	player:cycleRepeat()
	player.pending = "ended"
	player:update(100)

	local queue = assert(player.queue)
	test.equal(closes, 0, "repeat-all only changes what happens at the queue's end")
	test.equal(queue.position, 2)
	test.equal(queue.repeatMode, "all")
	test.equal(player.loadedRepeatMode, "off", "the staged queue did not need reloading")
end)

test.it("applies repeat-one at the boundary instead of on the button", function()
	local tracks = { track(1, "/one.flac", 100), track(2, "/two.flac", 100) }
	local closes = 0
	local player = Player.new()
	player.player = fake({ isPlaying = function() return true end, position = function() return 100 end, duration = function() return 100 end, close = function() closes = closes + 1 end, enqueue = function() end, play = function() end, pause = function() end, seek = function() end, stop = function() end, update = function() end, setVolume = function() end, playedFrames = function() return 0 end })
	player:playTracks(tracks, 1)
	closes = 0

	player:cycleRepeat() -- off to all
	player:cycleRepeat() -- all to one
	test.equal(closes, 0, "the button only changes the mode")
	player.pending = "ended"
	player:update(100)

	local queue = assert(player.queue)
	test.truthy(closes > 0, "repeat-one reloads when the track ends")
	test.equal(player.loadedRepeatMode, "one")
	test.equal(assert(queue:current()).id, 1)
end)

test.it("queues the next album without touching the current audio", function()
	local tracks = { track(1, "/one.flac", 100), track(2, "/two.flac", 100), track(3, "/three.flac", 100) }
	local touched = 0
	local player = Player.new()
	player.queue = Queue.new(tracks, 1, {})
	player.player = fake({ close = function() touched = touched + 1 end, enqueue = function() touched = touched + 1 end, play = function() touched = touched + 1 end, pause = function() touched = touched + 1 end, seek = function() touched = touched + 1 end, setVolume = function() touched = touched + 1 end, isPlaying = function() return true end, position = function() return 40 end,
		stop = function() end,
		duration = function() return 0 end,
		playedFrames = function() return 0 end,
		update = function() end
	})

	player:playNext({ tracks[3] })

	local queue = assert(player.queue)
	test.equal(touched, 0, "the current output is not reloaded or seeked")
	test.equal(queue.order[2], 4, "but the next track is queued after the current one")
	test.equal(player.pendingNextAt, 2, "and applied when the current track ends")
end)

-- A device that knows whether it is playing and what it was handed, for the tests that start and
-- stop it: the stand-in above is always playing.
local function device(player)
	local calls = { closes = 0, enqueued = {}, seeks = {} }
	local playing = false
	player.player = fake({ close = function()
		calls.closes = calls.closes + 1
		calls.enqueued = {}
	end, enqueue = function(_, path) calls.enqueued[#calls.enqueued + 1] = path end, play = function() playing = true end, pause = function() playing = false end, stop = function() playing = false end, seek = function(_, seconds) calls.seeks[#calls.seeks + 1] = seconds end, update = function() end, position = function() return 0 end, isPlaying = function() return playing end, setVolume = function() end, playedFrames = function() return 0 end,
		duration = function() return 0 end
	})
	return calls
end

local album = { track(1, "/tmp/one.wav"), track(2, "/tmp/two.wav"), track(3, "/tmp/three.wav") }

test.it("stops with the queue kept, and plays the same track again from the top", function()
	local player = Player.new()
	local calls = device(player)
	player:playTracks(album, 2)
	test.truthy(player:isPlaying())

	player:stop()
	test.falsy(player:isPlaying())
	test.equal(assert(assert(player.queue):current()).id, 2, "the track stays current")

	local closes = calls.closes
	player:play()
	test.truthy(player:isPlaying())
	test.equal(calls.closes, closes + 1, "the queue is staged again rather than resumed")
	test.equal(calls.enqueued[1], "/tmp/two.wav", "from the track that was stopped")
	test.equal(#calls.enqueued, 2, "with the rest of the queue behind it")
end)

test.it("goes on from a pause without staging the queue again", function()
	local player = Player.new()
	local calls = device(player)
	player:playTracks(album, 1)
	local closes = calls.closes

	player:pause()
	test.falsy(player:isPlaying())
	player:play()
	test.truthy(player:isPlaying())
	test.equal(calls.closes, closes, "a resume is not a restart")

	player:play()
	test.truthy(player:isPlaying(), "play while playing changes nothing")
	test.equal(calls.closes, closes)
end)

test.it("keeps each band's shape and the preamp when it copies the equalizer", function()
	local player = Player.new()
	---@type treble.Equalizer.Bands
	local bands = {}
	bands.preamp = -2
	bands[1] = { type = "peak", frequency = 100, gain = 3, q = 1 }
	bands[2] = { type = "lowpass", frequency = 16000, gain = 0, q = 0.7 }

	player:setEqualizer(bands)
	local kept = assert(player.equalizerBands)
	test.truthy(kept ~= bands, "the player keeps its own copy")
	test.equal(kept.preamp, -2, "the preamp survives a reload with the bands")
	test.equal(assert(kept[1]).type, "peak")
	test.equal(assert(kept[2]).type, "lowpass", "a shelf or a pass keeps its shape")
	test.equal(assert(kept[2]).frequency, 16000)
end)

test.it("counts a track still loading as playback the user wants, and pauses it", function()
	local player = Player.new()
	local loading = true
	local playing = true
	local pauses, plays = 0, 0
	player.player = fake({
		close = function() end,
		enqueue = function() end,
		play = function()
			plays = plays + 1
			playing = true
		end,
		pause = function()
			pauses = pauses + 1
			playing = false
			loading = false
		end,
		stop = function()
			playing = false
			loading = false
		end,
		seek = function() end,
		update = function() end,
		position = function() return 0 end,
		duration = function() return 100 end,
		isPlaying = function() return playing end,
		isLoading = function() return loading end,
		isAudible = function() return playing and not loading end,
		setVolume = function() end,
		playedFrames = function() return 0 end
	})
	player:playTracks({ oneTrack }, 1)

	test.truthy(player:isPlaying(), "the loading track is what the user asked to play")
	test.falsy(player:isAudible(), "though nothing is heard yet")

	-- Pausing now must reach the device through the load, not start the track a second time.
	player:toggle()
	test.equal(pauses, 1, "the loading track is paused")
	test.falsy(player:isPlaying(), "and the control turns back to play")
	test.falsy(player:isLoading(), "the load is over")

	player:toggle()
	test.equal(plays, 2, "playing again starts the track")
end)

test.it("opens no audio device for controls with nothing queued", function()
	local player = Player.new()
	player:pause()
	player:stop()
	player:play()
	test.equal(player.player, nil)
	test.falsy(player:isPlaying())
end)

test.it("comes back paused where it was, and plays on from there", function()
	local player = Player.new()
	player:restore(Queue.new(album, 2), 75)
	test.equal(player.player, nil, "putting a queue back opens no device")
	test.falsy(player:isPlaying())
	test.equal(assert(player:current()).id, 2)
	test.equal(player:position(), 75, "the bar shows where it was")

	player:seek(90)
	test.equal(player:position(), 90, "a seek before playing moves where it will start")

	local calls = device(player)
	player:play()
	test.truthy(player:isPlaying())
	test.equal(calls.enqueued[1], "/tmp/two.wav", "the queue is staged from the restored track")
	test.equal(calls.seeks[1], 90, "and plays from the place it was left at")
end)

test.it("plays a track left at its end from the top again", function()
	local player = Player.new()
	-- A session saved as the last track finished: its place is the end of the track.
	player:restore(Queue.new(album, 3), 120)
	local calls = device(player)
	player:play()
	test.truthy(player:isPlaying())
	test.equal(calls.enqueued[1], "/tmp/three.wav")
	test.equal(#calls.seeks, 0, "nothing seeks to the end, where there is nothing left to hear")
end)

test.it("starts a paused track again when it was paused at its end", function()
	local player = Player.new()
	local calls = device(player)
	player:playTracks(album, 1)
	player:pause()
	-- The device reports the end of the track, as it does once the last frame has been heard.
	local devicePlayer = assert(player.player)
	devicePlayer.position = function() return 120 end
	local closes = calls.closes
	player:play()
	test.truthy(player:isPlaying())
	test.truthy(calls.closes > closes, "the queue is staged again rather than resumed at the end")
end)

test.it("asks for a frame only when the playhead moves a pixel", function()
	local player = Player.new()
	local position = 0
	player.player = fake({
		isPlaying = function() return true end,
		position = function() return position end,
		duration = function() return 100 end,
		close = function() end,
		enqueue = function() end,
		play = function() end,
		pause = function() end,
		seek = function() end,
		stop = function() end,
		update = function() end,
		setVolume = function() end,
		playedFrames = function() return 0 end
	})
	player:playTracks({ track(1, "/tmp/one.wav", 100) }, 1)
	player.playheadWidth = 100
	player.lastPlayheadPixel = 0
	player.lastPosition = 0

	position = 0.5
	test.falsy(player:update(10), "a move inside the pixel the bar drew is the same frame")

	position = 1.5
	test.truthy(player:update(10), "the next pixel is worth a frame")

	player.playheadWidth = nil
	position = 1.6
	test.truthy(player:update(10), "with no width a move is drawn as it always was")
end)

test.it("switches a grouped shuffle without touching the current audio", function()
	local tracks = { track(1, "/one.flac", 100), track(2, "/two.flac", 100), track(3, "/three.flac", 100) }
	local touched = 0
	local player = Player.new()
	player.player = fake({ isPlaying = function() return true end, position = function() return 12 end, duration = function() return 100 end, close = function() touched = touched + 1 end, enqueue = function() touched = touched + 1 end, play = function() touched = touched + 1 end, pause = function() touched = touched + 1 end, seek = function() touched = touched + 1 end, stop = function() touched = touched + 1 end, update = function() end, setVolume = function() end, playedFrames = function() return 0 end })
	player:playTracks(tracks, 1)
	touched = 0

	player:setShuffleMode("albums")
	local queue = assert(player.queue)
	test.equal(queue.shuffleMode, "albums")
	test.equal(touched, 0, "the order changes at the boundary, not the running queue")
	test.truthy(player.orderDirty)
	test.equal(assert(queue:current()).id, 1)

	player.orderDirty = false
	player:setShuffleMode("albums")
	test.falsy(player.orderDirty, "asking for the mode already on changes nothing")
end)

test.it("removes an upcoming track and leaves the current one playing", function()
	local tracks = { track(1, "/one.flac", 100), track(2, "/two.flac", 100), track(3, "/three.flac", 100) }
	local player = Player.new()
	standIn(player)
	player:playTracks(tracks, 1)

	player:removeQueued(1)
	local queue = assert(player.queue)
	test.equal(assert(queue:current()).id, 1)
	test.equal(#queue.order, 2)
	test.equal(assert(queue:upcoming(1)[1]).id, 3, "the second upcoming track follows the current one")
	test.truthy(player.orderDirty, "the shorter order reaches treble at the boundary")
	test.truthy(player.fadeActive, "the current track was not reloaded")
end)

test.it("removes the current track and moves on to the next one", function()
	local tracks = { track(1, "/one.flac", 100), track(2, "/two.flac", 100), track(3, "/three.flac", 100) }
	local player = Player.new()
	standIn(player)
	player:playTracks(tracks, 1)

	player:removeQueued(0)
	local queue = assert(player.queue)
	test.equal(assert(queue:current()).id, 2, "playback went on to the next track")
	test.equal(#queue.order, 2)
	test.falsy(player.orderDirty, "the reload already handed the order over")
end)

test.it("moves an upcoming track and keeps the current track playing", function()
	local tracks = { track(1, "/one.flac", 100), track(2, "/two.flac", 100), track(3, "/three.flac", 100) }
	local player = Player.new()
	standIn(player)
	player:playTracks(tracks, 1)

	player:moveQueued(2, 1)
	local queue = assert(player.queue)
	test.equal(assert(queue:current()).id, 1)
	test.equal(assert(queue:upcoming(2)[1]).id, 3)
	test.equal(assert(queue:upcoming(2)[2]).id, 2)
	test.truthy(player.orderDirty)
	test.truthy(player.fadeActive, "moving rows does not cut the current track")
end)

test.it("skips a whole album or artist, and stops when no other group follows", function()
	local one = track(1, "/a1.flac", 100)
	local two = track(2, "/a2.flac", 100)
	local three = track(3, "/b1.flac", 100)
	local four = track(4, "/c1.flac", 100)
	three.albumId = 2
	four.albumId = 3
	four.artistId = 2

	local player = Player.new()
	local calls = device(player)
	player:playTracks({ one, two, three, four }, 1)

	-- The artist never changes across the first three tracks, so only an album skip moves there.
	player:skipGroup("album")
	local queue = assert(player.queue)
	test.equal(assert(queue:current()).id, 3, "the next album's first track")
	test.truthy(player:isPlaying(), "and it goes on playing")
	test.truthy(#calls.enqueued > 0, "the new order was handed to the device")

	-- From the second album, the artist changes with the fourth track.
	player:skipGroup("artist")
	test.equal(assert(queue:current()).id, 4, "the next artist's first track")

	-- Nothing after the fourth track belongs to another album, so this is the queue's end.
	player:skipGroup("album")
	test.falsy(player:isPlaying(), "playback stopped at the last group")
	test.falsy(player.loaded, "with nothing staged")
	test.equal(assert(queue:current()).id, 4, "and the last track still current")
end)
