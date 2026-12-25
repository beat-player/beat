-- MusicBrainz matching: an album and a track menu entry open the match dialog, the service searches
-- and ranks through the app's HTTP service, and the dialog writes the chosen tags through the
-- metadata plugin's writeMetadata message.
local beat = require("beat")
local platform = require("beat.platform")
local service = require("beat.app.services.musicbrainz")
local settings = require("beat.app.services.musicbrainz.settings")
local toastActions = require("beat.app.services.musicbrainz.toast_actions")
local openActions = require("beat.plugins.open_actions")

-- The dialog is named by module, not read here: it is read when it is first opened.
local matchDialog = "beat.app.overlays.musicbrainz_match"

return beat.plugin({ name = "musicbrainz", version = "1.0.0", author = "beat", description = "Matches album and track tags against MusicBrainz", requires = { core = "^1.0.0", tasks = "^1.0.0", library = "^1.0.0", metadata = "^1.0.0" }, setup = function(handle)
	handle.service("musicbrainz:service", service)
	handle.overlay("musicbrainz:match", matchDialog)
	if platform.changesMusic() then handle.settings(settings.definition) end
	openActions(handle, "musicbrainz:match", "search", 70, "Match on MusicBrainz", nil, platform.changesMusic)
	handle.intercept("dismissToast", function(message, app, proceed)
		proceed(message)
		if type(message.at) == "number" then
			local action = toastActions.take(message.at)
			if type(action) == "table" then app:act(action) end
		end
	end)
end })
