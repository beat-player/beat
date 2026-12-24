-- A tag that has been put on a track is also what its automatic playlist is built from, so deleting
-- it asks first and says how many tracks are involved. The playlists page drops its own edit and
-- hover state when collections announce the tag is gone.
local confirmDialog = require("beat.app.overlays.confirm_dialog")
local format = require("beat.app.components.helpers.format")

---@class beat.TagDeleteState: beat.OverlayState
---@field id number

---@type beat.CancelDeleteTagMessage
local CANCEL = { type = "cancelDeleteTag" }
---@type beat.ConfirmDeleteTagMessage
local CONFIRM = { type = "confirmDeleteTag" }

return confirmDialog.overlay({
	width = 400,
	confirm = CONFIRM,
	cancel = CANCEL,
	new = function(app, params)
		local tag = params.id ~= nil and app.services.collections.taxonomy.tagById[params.id] or nil
		if tag == nil then return nil end
		---@type beat.TagDeleteState
		return { id = tag.id }
	end,
	---@param state beat.TagDeleteState
	describe = function(app, state, body)
		local tag = app.services.collections.taxonomy.tagById[state.id]
		if tag == nil then return nil end
		local tracks = format.count(tag.count, "track")
		body:copy("It is used on " .. tracks .. ". Its automatic playlist will be deleted too.")
		return "Delete “" .. tag.name .. "”?"
	end,
	---@param state beat.TagDeleteState
	run = function(app, state)
		app.services.collections:deleteTag(state.id)
	end
})
