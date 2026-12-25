-- MusicBrainz matching: an album and a track menu entry open the match dialog, the service searches
-- and ranks through the app's HTTP service, and the dialog writes the chosen tags through the
-- metadata plugin's writeMetadata message.
local beat = require("beat")
local platform = require("beat.platform")
local service = require("beat.app.services.musicbrainz")
local overlay = require("beat.app.overlays.musicbrainz_match")
local settings = require("beat.app.services.musicbrainz.settings")
local toastActions = require("beat.app.services.musicbrainz.toast_actions")

return beat.plugin({
	name = "musicbrainz",
	version = "1.0.0",
	author = "beat",
	description = "Matches album and track tags against MusicBrainz",
	requires = { core = "^1.0.0", library = "^1.0.0", metadata = "^1.0.0" },
	setup = function(handle)
		handle.service("musicbrainz:service", service)
		handle.overlay("musicbrainz:match", overlay)
		if platform.changesMusic() then handle.settings(settings.definition) end

		handle.action({
			menu = "album",
			title = "Match on MusicBrainz",
			icon = "search",
			order = 70,
			when = platform.changesMusic,
			message = function(ctx)
				local album = assert(ctx.album)
				return { type = "open", overlay = "musicbrainz:match", kind = "album", id = album.id }
			end
		})
		handle.action({
			menu = "track",
			title = "Match on MusicBrainz",
			icon = "search",
			order = 70,
			when = platform.changesMusic,
			message = function(ctx)
				local track = assert(ctx.track)
				return { type = "open", overlay = "musicbrainz:match", kind = "track", id = track.id }
			end
		})
		handle.intercept("dismissToast", function(message, app, proceed)
			proceed(message)
			if type(message.at) == "number" then
				local action = toastActions.take(message.at)
				if type(action) == "table" then app:act(action) end
			end
		end)
	end
})
