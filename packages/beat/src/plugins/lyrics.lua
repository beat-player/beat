-- The lyrics of what plays: a widget for skins, a view of their own to sing along to, and where they are looked for.
local beat = require("beat")
local widgets = require("beat.app.services.appearance.widgets")
local lyricsView = require("beat.app.components.lyrics")

local OPEN = { type = "open", overlay = "lyrics" } --[[@as beat.AnyMessage]]

return beat.plugin({ name = "lyrics", version = "1.0.0", author = "beat", description = "Finds the lyrics of what plays and shows them as they are sung", requires = { core = "^1.0.0", playback = "^1.0.0" }, setup = function(handle)
	handle.service("lyrics", require("beat.app.services.lyrics"))
	handle.overlay("lyrics", "beat.app.overlays.lyrics")
	handle.settings(require("beat.app.components.lyrics_settings"))
	handle.key("ctrl+l", OPEN)
	handle.on("lyrics:press", function(message, app)
		local goes = lyricsView.pressed(app, tostring((message --[[@as beat.CustomMessage]]).key))
		if goes ~= nil then app:act(goes) end
	end)
	handle.widget("lyrics", {
		label = "Lyrics", icon = "microphone", height = 260, width = 320,
		fields = { size = { 8, 120 }, width = assert(widgets.checks.width), height = { 14, 1200 }, align = assert(widgets.checks.side), color = assert(widgets.checks.color), font = assert(widgets.checks.font), weight = assert(widgets.checks.weight) },
		options = {
			{ key = "size", label = "Letters", least = 10, most = 80, default = 24 },
			{ key = "height", label = "Height", least = 20, most = 800, default = 260 },
			{ key = "align", label = "Side", choices = { { "Left", nil }, { "Middle", "center" }, { "Right", "end" } } },
			{ key = "color", label = "Color", choices = { { "Text", nil }, { "Accent", "accent" }, { "Soft", "muted" } } }
		},
		draw = |app, _, place, key| -> lyricsView.view(app, place.widget --[[@as beat.components.LyricsLook]], place.width, place.height, key)
	})
end })
