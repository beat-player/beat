-- Deleting a playlist takes away only the list: its tracks stay in the library and the tag
-- definitions it was built from stay as they were. It asks first because the list cannot be
-- brought back from here.
local confirmDialog = require("beat.app.overlays.confirm_dialog")
local format = require("beat.app.components.helpers.format")

---@class beat.PlaylistDeleteState: beat.OverlayState
---@field id number

---@type beat.CancelDeletePlaylistMessage
local CANCEL = { type = "cancelDeletePlaylist" }
---@type beat.ConfirmDeletePlaylistMessage
local CONFIRM = { type = "confirmDeletePlaylist" }

return confirmDialog.overlay({
	width = 400,
	confirm = CONFIRM,
	cancel = CANCEL,
	new = function(app, params)
		local id = params.id
		local playlist = type(id) == "number" and app.services.collections:deletablePlaylist(id) or nil
		if playlist == nil then return nil end
		---@type beat.PlaylistDeleteState
		return { id = playlist.id }
	end,
	---@param state beat.PlaylistDeleteState
	describe = function(app, state, body)
		local collections = app.services.collections
		local playlist = collections.taxonomy:playlist(state.id)
		if playlist == nil then return nil end
		local tracks = format.count(#collections:playlistTracks(playlist), "track")
		body:copy("It holds " .. tracks .. ". Its tracks stay in your library. This cannot be undone.")
		return "Delete “" .. playlist.name .. "”?"
	end,
	---@param state beat.PlaylistDeleteState
	run = function(app, state)
		app.services.collections:deletePlaylist(state.id)
	end
})
