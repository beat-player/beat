-- A new tag's name, typed once and created on Enter or on the button. Opened from the tag picker,
-- it also carries the track or album the picker was for, so the tag it makes lands on that item
-- straight away rather than leaving the listener to press it again.
local nameDialog = require("beat.app.overlays.name_dialog")

---@class beat.TagDialogState: beat.NameDialogState
---@field kind "album"|"track"? # The item the tag is made for, when a picker opened the dialog
---@field id number?

---@type beat.CreateTagMessage
local CREATE = { type = "createTag" }

return nameDialog.overlay({
	title = "New tag",
	field = "newTag",
	placeholder = "Tag name",
	typed = "tagDraft",
	width = 380,
	confirmLabel = "Create",
	needsName = true,
	new = function(app, params)
		-- One dialog is the one in front: creating a tag from the picker replaces it.
		app:close("tag_picker")
		app:close("playlist_dialog")
		app:close("playlist_picker")
		local id = params.id
		if type(id) ~= "number" then id = nil end
		---@type "album"|"track"?
		local kind = nil
		if id ~= nil then kind = params.kind == "album" and "album" or "track" end
		---@type beat.TagDialogState
		return { draft = "", kind = kind, id = id }
	end,
	submit = || -> CREATE,
	content = function(_, _, body)
		body:copy("Each tag is also a smart playlist.")
	end,
	update = function(app, overlay, message)
		if message.type ~= "createTag" then return false end
		local state = overlay.state --[[@as beat.TagDialogState]]
		local tag, applied = app.services.collections:createTag(state.draft, state.kind, state.id)
		if tag == nil then
			app.services.toasts:show("Choose a tag name that is not already used", "error")
		else
			app:close(overlay)
			app.services.toasts:show((applied and "Tagged · " or "Tag created · ") .. tag.name)
		end
		app:refresh()
		return true
	end
})
