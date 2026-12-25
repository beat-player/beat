-- Everything that makes a sound and every panel that controls it: the player, the queue and the
-- spectrum, the equalizer below them, and the expanded now-playing screen with its own menus.
local beat = require("beat")
local playback = require("beat.app.services.playback")
local equalizer = require("beat.app.services.equalizer")
local media = require("beat.app.services.system.media")
local tray = require("beat.app.services.system.tray")

-- Overlays are named by module, not read here: one is read when it is first opened.
local nowPlaying = "beat.app.overlays.now_playing"
local more = "beat.app.overlays.more"
local volume = "beat.app.overlays.volume"
local queue = "beat.app.overlays.queue"
local equalizerPanel = "beat.app.overlays.equalizer"
local equalizerRename = "beat.app.overlays.equalizer_rename"

return beat.plugin({ name = "playback", version = "1.0.0", author = "beat", description = "Playback, the queue and the equalizer", requires = { core = "^1.0.0", library = "^1.0.0", collections = "^1.0.0" }, setup = function(handle)
	handle.service("playback", playback)
	handle.service("equalizer", equalizer)
	-- The lock screen's player and the shade's controls, on a phone.
	handle.service("media", media)
	-- The notification-area icon a minimized window goes to, whose menu is the player's controls.
	handle.service("tray", tray)

	handle.overlay("now_playing", nowPlaying)
	handle.overlay("more", more)
	handle.overlay("volume", volume)
	handle.overlay("queue", queue)
	handle.overlay("equalizer", equalizerPanel)
	handle.overlay("equalizer_rename", equalizerRename)
end })
