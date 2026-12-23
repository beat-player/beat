-- A new tag's name, typed once and created on Enter or on the button. Opened from the tag picker,
-- it also carries the track or album the picker was for, so the tag it makes lands on that item
-- straight away rather than leaving the listener to press it again.
local dialog = require("beat.app.components.dialog")


---@class beat.TagDialogState: beat.OverlayState
---@field draft string
---@field kind "album"|"track"? # The item the tag is made for, when a picker opened the dialog
---@field id number?

---@class beat.TagDialogOverlay: beat.OverlaySurface
local tagDialog = { leaves = true }

---@param params beat.OverlayParams
---@param app beat.App
---@return beat.TagDialogState
function tagDialog.new(app, params)
	-- One dialog is the one in front: creating a tag from the picker replaces it, as it did when
	-- the picker was a flag the old chain turned off.
	app:close("tag_picker")
	app:close("playlist_dialog")
	app:close("playlist_picker")
	-- The caret goes in as soon as the dialog opens, so typing is the next thing that happens.
	app:focusField("newTag")
	local id = params.id
	if type(id) ~= "number" then id = nil end
	---@type "album"|"track"?
	local kind = nil
	if id ~= nil then kind = params.kind == "album" and "album" or "track" end
	---@type beat.TagDialogState
	return { draft = "", kind = kind, id = id }
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.TagDialogState>
function tagDialog.close(app, overlay)
	app:focusField(nil)
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.TagDialogState>
---@param message beat.AnyMessage
function tagDialog.update(app, overlay, message)
	local state = overlay.state
	if message.type == "tagDraft" then
		state.draft = message.value or ""
		app:refresh()
		return true
	elseif message.type == "createTag" then
		local tag, applied = app.services.collections:createTag(state.draft, state.kind, state.id)
		if tag == nil then
			app.services.toasts:show("Choose a tag name that is not already used", "error")
		else
			app:close(overlay)
			if applied then
				app.services.toasts:show("Tagged · " .. tag.name)
			else
				app.services.toasts:show("Tag created · " .. tag.name)
			end
		end
		app:refresh()
		return true
	end
	return false
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.TagDialogState>
---@param window wonderland.RenderWindow
function tagDialog.view(app, overlay, window)
	local state = overlay.state
	local ctx = app:ui(window)
	local named = state.draft:match("%S") ~= nil
	local body = dialog.new(app, window, 380)
	body:field({
		name = "newTag",
		value = state.draft,
		placeholder = "Tag name",
		oninput = |value| -> { type = "tagDraft", value = value },
		onsubmit = || -> { type = "createTag" }
	})
	body:copy("Each tag is also a smart playlist.")
	return body:view({
		title = "New tag",
		actions = {
			dialog.button(app, ctx, "Cancel", { type = "dismiss" }),
			-- Create is quiet until there is a name to create the tag with.
			dialog.button(app, ctx, "Create", named and { type = "createTag" } or { type = "keep" }, named and "primary" or "secondary")
		}
	})
end

return tagDialog
