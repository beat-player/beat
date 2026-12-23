-- Deleting a playlist takes away only the list: its tracks stay in the library and the tag
-- definitions it was built from stay as they were. The panel asks first because the list cannot
-- be brought back from here.
local dialog = require("beat.app.components.dialog")
local format = require("beat.app.components.helpers.format")


---@type beat.CancelDeletePlaylistMessage
local CANCEL = { type = "cancelDeletePlaylist" }
---@type beat.ConfirmDeletePlaylistMessage
local CONFIRM = { type = "confirmDeletePlaylist" }

---@class beat.PlaylistDeleteState: beat.OverlayState
---@field id number

---@class beat.PlaylistDeleteOverlay: beat.OverlaySurface
local playlistDelete = { leaves = true }

---@param app beat.App
---@param params beat.OverlayParams
---@return beat.PlaylistDeleteState?
function playlistDelete.new(app, params)
	local id = params.id
	if type(id) ~= "number" then return nil end
	local playlist = app.services.collections.taxonomy:playlist(id)
	if playlist == nil or playlist.builtin or playlist.autoTagId ~= nil then return nil end
	return { id = playlist.id }
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.PlaylistDeleteState>
---@param message beat.AnyMessage
function playlistDelete.update(app, overlay, message)
	local state = overlay.state
	if message.type == "confirmDeletePlaylist" then
		app:close(overlay)
		app.services.collections:deletePlaylist(state.id)
		app:refresh()
		return true
	elseif message.type == "cancelDeletePlaylist" then
		app:close(overlay)
		app:refresh()
		return true
	end
	return false
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.PlaylistDeleteState>
---@param window wonderland.RenderWindow
---@return wonderland.Element?
function playlistDelete.view(app, overlay, window)
	local state = overlay.state
	local playlist = app.services.collections.taxonomy:playlist(state.id)
	if playlist == nil then return nil end

	local ctx = app:ui(window)
	local tracks = app.services.collections:playlistTracks(playlist)
	local body = dialog.new(app, window, 400)
	body:copy("It holds " .. format.count(#tracks, "track") .. ". Its tracks stay in your library. This cannot be undone.")
	return body:view({
		title = "Delete “" .. playlist.name .. "”?",
		dismiss = CANCEL,
		actions = {
			dialog.button(app, ctx, "Cancel", CANCEL),
			dialog.button(app, ctx, "Delete", CONFIRM, "danger")
		}
	})
end

return playlistDelete
