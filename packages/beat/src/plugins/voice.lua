-- Voice control: say what to play, or anything else beat can do. Everything is recognised on this device. The microphone is
-- only open while someone talks to it, or waits for "Hey beat" once that is turned on.
local beat = require("beat")
local Assistant = require("beat.app.services.voice")
local voices = require("beat.app.services.voice.voices")

return beat.plugin({ name = "voice", version = "1.0.0", author = "beat", description = "Say what you want to hear", requires = { core = "^1.0.0", library = "^1.0.0", playback = "^1.0.0", collections = "^1.0.0" }, setup = function(handle)
	handle.service("voice:assistant", Assistant)
	handle.overlay("voice:listen", "beat.app.overlays.voice_listen")
	-- The card is read when it is first seen.
	handle.settings({
		title = "Voice",
		icon = "microphone",
		isBare = true,
		keywords = "hey beat talk speech microphone assistant",
		defaults = { wake = false, lower = true, speak = true, voice = voices.find(nil).name },
		view = function(app, ctx) return (require("beat.app.services.voice.settings")(app, ctx)) end,
		height = function(app, ctx) return select(2, require("beat.app.services.voice.settings")(app, ctx)) end
	})
	handle.searchButton({ icon = "microphone", message = { type = "voice:listen", custom = true } })
	-- The letter is for keys that have letters. With the others it is the start of a search.
	handle.key("ctrl+t", { type = "voice:listen", custom = true })
	handle.key("v", { type = "voice:listen", custom = true })
	handle.on("trackStarted", function()
		if Assistant.instance ~= nil then Assistant.instance:trackStarted() end
	end)
end })
