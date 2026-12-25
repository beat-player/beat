-- What the phone shows of beat outside the app: the lock screen's player, the media controls in the
-- notification shade, and what a headset's buttons and a watch control. All of it is one Android
-- media session and its notification. The player's X comes back as a command like the rest: it
-- stops the sound, takes the notification and the session away, and leaves the app.
--
-- A media session answers its controls through a Java callback class, and a NativeActivity APK has
-- no Java of its own, so the class (android/beat/MediaBridge.java) is a dex that is written to the
-- app's private storage and loaded at run time (see system/dex.lua). Lua drives it through the two
-- framework interfaces it implements: a Consumer that takes what is playing as a Bundle, and an
-- IntSupplier that hands back the controls pressed since the last tick. Audio focus and a media
-- stream at zero arrive through that same queue, because only Java can hear them.
--
-- On iOS and Linux the window shows it: winit has `setNowPlaying` there, and the controls come back as the
-- `mediaKey` and `mediaSeek` events the app already answers. Elsewhere this service does nothing.
local platform = require("beat.platform")
local dex = require("beat.app.services.system.dex")
local AndroidApi = require("beat.app.services.system.android_api")
local battery = require("beat.app.battery")

-- What `MediaBridge.getAsInt` answers with; a seek is -2 - the position in milliseconds.
local NONE = -1
local PLAY = 1
local PAUSE = 2
local NEXT = 3
local PREVIOUS = 4
local STOP = 5
-- What the bridge asks for when another app takes audio focus, or the media stream falls silent.
local FOCUS_PAUSE = 6
local FOCUS_RESUME = 7
local FOCUS_LOSS = 8
local VOLUME_ZERO = 9
-- The player's X, and a swipe on a paused notification: stop, drop the session, leave the app.
local CLOSE = 10

-- How far the playhead may be from where the session's last report puts it before it is told
-- again: the system moves its own copy on at the playback speed, so only a seek or a stall drifts.
local DRIFT = 1.5

-- How long the Java command queue is left alone while a track is loaded. Playing is polled often
-- enough for a button or a focus change to feel like a press; a paused player has nothing moving
-- on screen, so four times a second is plenty.
local COMMAND_INTERVAL = 0.1
local PAUSED_COMMAND_INTERVAL = 0.25

-- The bridge the process loaded, kept across the app being set up again: a second MediaBridge
-- would be a second session, and a second player on the lock screen.
---@type ffi.cdata*?
local shared = nil

---@class beat.MediaService: beat.Service
---@field on table<string, fun(self: beat.ServiceInstance, message: beat.Message): unknown>?
---@field playback beat.PlaybackService
---@field library beat.LibraryService
---@field settings beat.SettingsService
---@field bridge ffi.cdata*? # The MediaBridge, as a global reference
---@field emit fun(message: beat.Message) # Sends a message the way a click does; the app answers it after this step
---@field window (fun(): (wonderland.RenderWindow & beat.WindowCalls)?)?
---@field failed boolean # Loading the bridge failed once; it is not tried every tick
---@field sentTrackId number? # The track the last report named; nil when none was sent
---@field sentDuration number # The whole seconds the last report's duration was compared by
---@field sentPosition number
---@field sentAt number
---@field sentWantsPlay boolean
---@field sentAudible boolean
---@field sentPausedByFocus boolean
---@field sentShuffle boolean?
---@field sentRepeat beat.RepeatMode?
---@field sentPause boolean? # Whether the last report said other audio may pause playback
---@field lastCommandAt number # When the Java control queue was last polled
---@field pausedByFocus boolean # This service paused playback for a transient loss, so the gain resumes it
local Media = {}
Media.__index = Media
Media.needs = { "playback", "library", "settings", "emit", "window" }

---@param deps { playback: beat.PlaybackService, library: beat.LibraryService, settings: beat.SettingsService, emit: fun(message: beat.Message), window: (fun(): (wonderland.RenderWindow & beat.WindowCalls)?)? }
---@return beat.MediaService
function Media.new(deps)
	return setmetatable({
		playback = deps.playback,
		library = deps.library,
		settings = deps.settings,
		emit = deps.emit,
		window = deps.window,
		bridge = nil,
		failed = false,
		sentTrackId = nil,
		sentDuration = 0,
		sentPosition = 0,
		sentAt = 0,
		sentWantsPlay = false,
		sentAudible = false,
		sentPausedByFocus = false,
		sentPause = nil,
		lastCommandAt = -1,
		pausedByFocus = false
	}, Media)
end

--- Loads MediaBridge and starts it on the activity.
---@return ffi.cdata* bridge
local function loadBridge()
	local android = AndroidApi.load()
	if android == nil then error("androidapi is not installed", 0) end
	local jni = android.jni
	local activity = assert(android.activity())
	local bridge, err = jni.frame(function()
		local class = dex.class(jni, activity, "beat.MediaBridge")
		local instance = jni.call(class, "java/lang/Class", "newInstance", "()Ljava/lang/Object;", "object")
		jni.call(instance, "java/util/function/Consumer", "accept", "(Ljava/lang/Object;)V", "void", activity.clazz)
		return jni.global(instance)
	end)
	if bridge == nil then error(err or "MediaBridge did not load", 0) end
	return bridge --[[@as ffi.cdata*]]
end

---@param self beat.MediaService
---@param state { active: boolean, title: string?, artist: string?, album: string?, art: string?, duration: number?, position: number?, wantsPlay: boolean?, audible: boolean?, pausedByFocus: boolean? }
local function report(self, state)
	local android = AndroidApi.load()
	if android == nil then
		require("beat.log").write("warn", "media session update failed: androidapi is not installed")
		return
	end
	local jni = android.jni
	local bridge = assert(self.bridge)
	local _, err = jni.frame(function()
		local bundle = jni.new("android/os/Bundle", "()V")
		local function putString(key, value)
			jni.call(bundle, "android/os/BaseBundle", "putString", "(Ljava/lang/String;Ljava/lang/String;)V", "void", jni.string(key), jni.string(value))
		end
		local function putLong(key, value)
			jni.call(bundle, "android/os/BaseBundle", "putLong", "(Ljava/lang/String;J)V", "void", jni.string(key), math.floor(value))
		end
		local function putBoolean(key, value)
			jni.call(bundle, "android/os/BaseBundle", "putBoolean", "(Ljava/lang/String;Z)V", "void", jni.string(key), value)
		end

		putBoolean("pauseForOtherAudio", self.settings.values.pauseForOtherAudio ~= false)
		putBoolean("active", state.active)
		if state.active then
			putString("title", state.title or "")
			putString("artist", state.artist or "")
			putString("album", state.album or "")
			if state.art ~= nil then putString("art", state.art) end
			putLong("duration", (state.duration or 0) * 1000)
			putLong("position", (state.position or 0) * 1000)
			putBoolean("wantsPlay", state.wantsPlay == true)
			putBoolean("audible", state.audible == true)
			putBoolean("pausedByFocus", state.pausedByFocus == true)
		end
		jni.call(bridge, "java/util/function/Consumer", "accept", "(Ljava/lang/Object;)V", "void", bundle)
	end, 24)
	if err ~= nil then require("beat.log").write("warn", "media session update failed: " .. tostring(err)) end
end

--- Pauses for a transient focus loss if playback was wanted, keeping the flag that lets the gain
--- resume it. A duplicate loss while already paused keeps that flag instead of clearing it.
---@param self beat.MediaService
local function pauseForFocus(self)
	if self.settings.values.pauseForOtherAudio == false or self.pausedByFocus then return end
	local playing = self.playback.player:isPlaying()
	self.pausedByFocus = playing
	if playing then self.playback:pause() end
end

--- Carries out what the lock screen, the shade or a headset asked for since the last tick.
---@param self beat.MediaService
local function takeCommands(self)
	local android = AndroidApi.load()
	if android == nil then return end
	local jni = android.jni
	local bridge = assert(self.bridge)
	local playback = self.playback
	local pauseForOtherAudio = self.settings.values.pauseForOtherAudio ~= false
	-- A pause and the gain that cancels it can be waiting in the same poll: hold the pause until
	-- the next command says whether it is followed by a resume, so the track is not stopped and
	-- started again for no audible reason.
	local pendingFocusPause = false
	for _ = 1, 16 do
		local command = jni.call(bridge, "java/util/function/IntSupplier", "getAsInt", "()I", "int") --[[@as number]]
		if command == NONE then break end

		if pendingFocusPause and command == FOCUS_RESUME then
			-- The loss and its gain arrived together: neither happened.
			pendingFocusPause = false
		else
			if pendingFocusPause then
				pauseForFocus(self)
				pendingFocusPause = false
			end
			local playing = playback.player:isPlaying()
			if command == PLAY then
				if not playing then playback:toggle() end
			elseif command == PAUSE or command == STOP then
				-- Paused from a control, not by a focus loss: a later gain must not undo it.
				self.pausedByFocus = false
				if playing then playback:toggle() end
			elseif command == NEXT then
				playback.player:next()
			elseif command == PREVIOUS then
				playback.player:previous()
			elseif command == FOCUS_PAUSE then
				-- Another app took focus for a while: pause, and let its gain start this again.
				if pauseForOtherAudio and not self.pausedByFocus then pendingFocusPause = true end
			elseif command == FOCUS_RESUME then
				if pauseForOtherAudio and self.pausedByFocus then
					self.pausedByFocus = false
					if not playback.player:isPlaying() then playback:play() end
				end
			elseif command == FOCUS_LOSS then
				-- Another app took focus for good: pause, and only the listener starts it again.
				if pauseForOtherAudio then
					self.pausedByFocus = false
					if playing then playback:pause() end
				end
			elseif command == VOLUME_ZERO then
				-- The media volume fell to nothing: pause, and turning it back up does not resume.
				if pauseForOtherAudio and playing then playback:pause() end
			elseif command == CLOSE then
				-- The X on the player, or a paused notification swiped away: stop the sound, take the
				-- notification and the session down now, and leave. The loop ending is what ends the
				-- activity; `leave` is the app's own way out, the one the confirm dialog uses.
				self.pausedByFocus = false
				if playing then playback:pause() end
				self:release()
				self.emit({ type = "leave" })
				return
			elseif command <= -2 then
				playback.player:seek((-2 - command) / 1000)
			end
		end
	end
	if pendingFocusPause then pauseForFocus(self) end
end

--- Whether what the system shows is no longer what is playing, and what it is then: the parts that are
--- the same on every phone. The system moves its own copy of the position on, so only a seek or a stall
--- counts as a change of it.
---@param self beat.MediaService
---@param now number
---@param track beat.Track
---@param pauseForOtherAudio boolean
---@return { active: boolean, title: string?, artist: string?, album: string?, art: string?, duration: number, position: number, wantsPlay: boolean, audible: boolean, pausedByFocus: boolean, shuffle: boolean, repeatMode: beat.RepeatMode }?
local function due(self, now, track, pauseForOtherAudio)
	-- Play intent and audible sound are separate: a loading, buffering or seeking track still
	-- wants focus and the foreground service, while the session shows what is heard right now.
	local player = self.playback.player
	local wantsPlay = player:isPlaying()
	local audible = player:isAudible()
	local position = player:position()
	local duration = player:duration()
	local seconds = math.floor(duration)
	local queue = player.queue
	local shuffle, repeatMode = queue ~= nil and queue.shuffle or false, queue ~= nil and queue.repeatMode or "off"
	local expected = self.sentPosition + (self.sentAudible and (now - self.sentAt) or 0)
	if track.id == self.sentTrackId
		and wantsPlay == self.sentWantsPlay
		and audible == self.sentAudible
		and self.pausedByFocus == self.sentPausedByFocus
		and seconds == self.sentDuration
		and math.abs(position - expected) <= DRIFT
		and pauseForOtherAudio == self.sentPause
		and shuffle == self.sentShuffle
		and repeatMode == self.sentRepeat
	then
		return nil
	end

	local library = self.library.current
	local album = library ~= nil and library:album(track.albumId) or nil
	self.sentTrackId, self.sentDuration, self.sentPosition, self.sentAt = track.id, seconds, position, now
	self.sentWantsPlay, self.sentAudible, self.sentPausedByFocus, self.sentPause =
		wantsPlay, audible, self.pausedByFocus, pauseForOtherAudio
	self.sentShuffle, self.sentRepeat = shuffle, repeatMode
	return {
		active = true,
		title = track.title,
		artist = track.artist,
		album = track.album,
		art = album ~= nil and album.coverCache or nil,
		duration = duration,
		position = position,
		wantsPlay = wantsPlay,
		audible = audible,
		pausedByFocus = self.pausedByFocus,
		shuffle = shuffle,
		repeatMode = repeatMode
	}
end

-- How often a playing track is looked at for a change the system has to be told: a new track and a pause
-- wake the app anyway, so this is for the end of one track running into the next.
local WINDOW_INTERVAL = 1
-- How often while a track was asked for and is not heard yet, or the other way round, hidden or not:
-- the controls that asked are what a person is looking at.
local SETTLE_INTERVAL = 0.05

-- What winit calls the ways of repeating.
local LOOPS = { off = "none", all = "all", one = "track" }

--- Tells the window what is playing, where it is the window that shows it.
---@param self beat.MediaService
---@param now number
---@param window wonderland.RenderWindow & beat.WindowCalls
---@return number|false interval
---@return number? hiddenInterval
local function showOnWindow(self, now, window)
	local show = assert(window.setNowPlaying)
	local track = self.playback.player:current()
	if track == nil then
		if self.sentTrackId ~= nil then
			self.sentTrackId = nil
			show(window, nil)
		end
		return false
	end

	local state = due(self, now, track, false)
	if state ~= nil then
		show(window, {
			title = state.title,
			artist = state.artist,
			album = state.album,
			art = state.art,
			duration = state.duration,
			position = state.position,
			isPlaying = state.audible,
			shuffle = state.shuffle,
			loop = LOOPS[state.repeatMode]
		})
	end
	if self.sentWantsPlay ~= self.sentAudible then return SETTLE_INTERVAL, SETTLE_INTERVAL end
	return self.sentWantsPlay and WINDOW_INTERVAL or false, nil
end

---@param now number
---@return boolean changed
---@return number|false interval
---@return false repaint
---@return number? hiddenInterval # How soon the hidden-window ticker should wake for controls
function Media:step(now)
	if not platform.android then
		local window = self.window ~= nil and self.window() or nil
		if window == nil or window.setNowPlaying == nil then return false, false, false, nil end
		local interval, hiddenInterval = showOnWindow(self, now, window)
		return false, interval, false, hiddenInterval
	end
	if self.failed then return false, false, false, nil end

	if self.bridge == nil then
		if shared == nil then
			local ok, bridge = pcall(loadBridge)
			if not ok then
				self.failed = true
				require("beat.log").write("warn", "no media session: " .. tostring(bridge))
				return false, false, false, nil
			end
			shared = bridge
		end
		self.bridge = shared
	end

	-- The controls are a Java queue polled through JNI, and only a session with something in it can
	-- use them: with no track the app is not the phone's player. Four times a second is enough for
	-- a button or a focus change to be felt as a press while paused; ten while it plays.
	local player = self.playback.player
	local track = player:current()
	local hidden = player.background == true
	local policy = battery.policy(self.settings.values.batteryProfile)
	local hiddenInterval = hidden and policy.hiddenMediaCommand or COMMAND_INTERVAL
	local commandInterval = player:isPlaying() and hiddenInterval or PAUSED_COMMAND_INTERVAL
	if track ~= nil and now - self.lastCommandAt >= commandInterval then
		self.lastCommandAt = now
		takeCommands(self)
		track = player:current()
	end

	local pauseForOtherAudio = self.settings.values.pauseForOtherAudio ~= false
	if track == nil then
		if self.sentTrackId ~= nil then
			self.sentTrackId = nil
			report(self, { active = false })
		end
		return false, false, false, nil
	end

	local state = due(self, now, track, pauseForOtherAudio)
	if state ~= nil then report(self, state) end
	local wantsPlay = self.sentWantsPlay
	local interval = wantsPlay and hiddenInterval or PAUSED_COMMAND_INTERVAL
	-- While playback is wanted the hidden window still wakes often enough to deliver a focus
	-- change or transport command promptly, at the battery profile's pace rather than leaving
	-- it behind the one-second tick.
	return false, interval, false, wantsPlay and hiddenInterval or nil
end

--- The app is going: the lock screen should not keep a player for a process that has gone.
function Media:flush()
	local window = self.window ~= nil and self.window() or nil
	if window ~= nil and window.setNowPlaying ~= nil and self.sentTrackId ~= nil then
		self.sentTrackId = nil
		window:setNowPlaying(nil)
	end
	if self.bridge == nil then return end
	self.sentTrackId = nil
	report(self, { active = false })
end

--- Takes the notification, the foreground service and the media session down before the app leaves.
--- A report is posted to Android's main thread and runs after the tick that made it; the tick that
--- handles the X is the one the loop ends in, so it would never run and the notification would be
--- left behind. The bridge is therefore asked to do it and waits until it is done.
function Media:release()
	if self.bridge == nil then return end
	self.sentTrackId = nil
	local android = AndroidApi.load()
	if android == nil then return end
	local jni = android.jni
	local _, err = jni.frame(function()
		jni.call(self.bridge, "java/lang/Runnable", "run", "()V", "void")
	end)
	if err ~= nil then require("beat.log").write("warn", "media session release failed: " .. tostring(err)) end
end

--- The setting is the bridge's to act on: every report carries it, and a change is reported on
--- the next tick even when nothing about playback moved.
--- Whether a service instance is this service: the fields its handlers read.
---@param value unknown
---@return value is beat.MediaService
local function isMediaService(value)
	if type(value) ~= "table" then return false end
	return type(value.playback) == "table" and type(value.settings) == "table"
end

Media.on = {
	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	pauseForOtherAudio = function(self, message)
		if not isMediaService(self) then return end
		if message.type ~= "pauseForOtherAudio" then return end
		self.settings.values.pauseForOtherAudio = message.value == true
		-- Opting out cancels a resume a transient loss was holding for; the listener decides.
		if not self.settings.values.pauseForOtherAudio then self.pausedByFocus = false end
		self.settings:changed()
	end
}

return Media
