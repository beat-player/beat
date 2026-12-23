-- Renaming a saved equalizer preset. The preset is named in its field and deleted from the same
-- dialog, so a name that is no longer wanted is not a trip through the settings. This is only the
-- draft and the focus: whether a name is free, what renaming or deleting does to the presets and
-- what the player hears afterwards are the equalizer service's rules, reached by the one message
-- each button sends.
local dialog = require("beat.app.components.dialog")


---@class beat.EqualizerRenameState: beat.OverlayState
---@field name string # The preset as it is named now
---@field draft string

---@class beat.EqualizerRenameOverlay: beat.OverlaySurface
local equalizerRename = { leaves = true }

---@param params { name: string? }
---@param app beat.App
function equalizerRename.new(app, params)
	local preset = app.services.equalizer:find(params.name)
	if preset == nil or not preset.custom then return nil end
	---@type beat.EqualizerRenameState
	local state = { name = preset.name, draft = preset.name }
	app:focusField("equalizerPresetName", #preset.name)
	return state
end

---@param app beat.App
---@param _overlay beat.OverlayInstance<beat.EqualizerRenameState>
function equalizerRename.close(app, _overlay)
	app:focusField(nil)
end

--- The field's own messages and the cancel button stay here. Save and delete are sent on to the
--- equalizer service, which decides whether they are possible and closes the dialog when they are.
---@param app beat.App
---@param overlay beat.OverlayInstance<beat.EqualizerRenameState>
---@param message beat.AnyMessage
function equalizerRename.update(app, overlay, message)
	local state = overlay.state
	if message.type == "equalizerEditDraft" then
		state.draft = message.value or ""
		app:refresh()
	elseif message.type == "cancelEqualizerPresetRename" then
		app:close(overlay)
	else
		return false
	end
	return true
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.EqualizerRenameState>
---@param window wonderland.RenderWindow
---@return wonderland.Element
function equalizerRename.view(app, overlay, window)
	local state = overlay.state
	local name = state.name
	local ctx = app:ui(window)
	local body = dialog.new(app, window, 380)
	body:field({
		name = "equalizerPresetName",
		value = state.draft or "",
		placeholder = "Preset name",
		oninput = |value| -> { type = "equalizerEditDraft", value = value },
		onsubmit = || -> { type = "saveEqualizerPresetRename", name = name, value = state.draft }
	})
	return body:view({
		title = "Rename preset",
		dismiss = false,
		z = 132,
		actions = {
			dialog.button(app, ctx, "Delete", { type = "deleteEqualizerPreset", name = name }, "danger"),
			dialog.button(app, ctx, "Cancel", { type = "cancelEqualizerPresetRename" }),
			dialog.button(app, ctx, "Save", { type = "saveEqualizerPresetRename", name = name, value = state.draft }, "primary")
		}
	})
end

return equalizerRename
