-- Where a track or a whole album goes: a row per playlist, with how many tracks it holds. With no
-- playlist to offer, the panel grows the first one around the item instead: the listener came here
-- to file something away, so the empty panel is the place to do it.
local wonderland = require("wonderland")
local collectionPicker = require("beat.app.overlays.collection_picker")
local format = require("beat.app.components.helpers.format")

local text = wonderland.text

---@type beat.NewPlaylistWithItemMessage
local CREATE = { type = "newPlaylistWithItem" }

-- One press message per playlist, for the life of the playlist.
---@type table<beat.Playlist, table>
local addMessages = setmetatable({}, { __mode = "k" })

---@param playlist beat.Playlist
---@return table
local function addMessage(playlist)
	local message = addMessages[playlist]
	if message == nil then
		message = { type = "addToPlaylist", playlistId = playlist.id }
		addMessages[playlist] = message
	end
	return message
end

return collectionPicker.overlay({
	noun = "playlist",
	icon = "playlists",
	iconColour = "text",
	titles = { album = "Add album to playlist", track = "Add track to playlist" },
	emptyCopy = {
		album = "Create one and this album goes straight in.",
		track = "Create one and this track goes straight in."
	},
	create = || -> CREATE,
	entries = |app| -> app.services.collections.taxonomy.playlists,
	---@param playlists beat.Playlist[]
	rows = function(app, ctx, _, playlists, styles, rows)
		local collections = app.services.collections
		for at = 1, #playlists do
			local playlist = playlists[at]
			rows[#rows + 1] = collectionPicker.row(ctx, styles, addMessage(playlist), "space-between", {
				text(playlist.name):style(styles.playlistName),
				text(format.count(#collections:playlistTracks(playlist), "track")):style(styles.count)
			})
		end
	end,
	update = function(app, overlay, message)
		local state = overlay.state --[[@as beat.CollectionPickerState]]
		local collections = app.services.collections
		if message.type == "addToPlaylist" then
			local playlist = collections.taxonomy:playlist(message.playlistId)
			local item = collections:item(state.kind, state.id)
			if playlist ~= nil and item ~= nil then
				collections:setPlaylistItem(playlist, item, true)
				app.services.toasts:show("Added to " .. playlist.name)
			end
			app:close(overlay)
			return true
		elseif message.type == "newPlaylistWithItem" then
			local item = collections:item(state.kind, state.id)
			local playlist = item ~= nil and collections:createPlaylistWith(item) or nil
			if playlist == nil then
				app.services.toasts:show("Could not create a playlist", "error")
				app:refresh()
			else
				app.services.toasts:show("Added to " .. playlist.name)
				app:close(overlay)
			end
			return true
		end
		return false
	end
})
