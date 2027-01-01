-- Everything in beat by key: a ring to go around with, and keys for what is done often, as beat would have them or as
-- another player has. Without it there are still Space, the arrows for seeking, Esc and the ones with Ctrl.
local beat = require("beat")

return beat.plugin({ name = "keyboard", version = "1.0.0", author = "beat", description = "Use beat without a mouse, with the keys you are used to", requires = { core = "^1.0.0", playback = "^1.0.0" }, setup = function(handle)
	handle.service("keyboard", require("beat.app.services.keyboard"))
	handle.overlay("keys", "beat.app.overlays.keys")
	-- The section is read when it is first seen.
	handle.settings({
		title = "Keyboard",
		icon = "hand",
		keywords = "keys shortcuts vim spotify winamp musicbee youtube template accessibility",
		defaults = { template = "beat", changed = {} },
		view = function(app, ctx) return (require("beat.app.components.keyboard_settings").view(app, ctx)) end,
		height = function(app, ctx) return select(2, require("beat.app.components.keyboard_settings").view(app, ctx)) end
	})
end })
