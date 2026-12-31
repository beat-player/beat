-- What plays, on Discord. Off until it is turned on: it tells others what someone listens to. What it is made of is read
-- only then.
local beat = require("beat")

return beat.plugin({ name = "discord", version = "1.0.0", author = "beat", description = "Shows what you listen to on Discord", requires = { core = "^1.0.0", playback = "^1.0.0" }, setup = function(handle)
	handle.service("discord", require("beat.app.services.discord"))
	handle.settings(require("beat.app.components.discord_settings"))
end })
