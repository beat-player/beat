-- Renaming a saved equalizer preset, and deleting it from the same dialog, so a name that is no
-- longer wanted is not a trip through the settings. Whether a name is free and what renaming or
-- deleting does are the equalizer service's rules: it closes the dialog when either went through.
local nameDialog = require("beat.app.overlays.name_dialog")

---@class beat.EqualizerRenameState: beat.NameDialogState
---@field name string # The preset as it is named now

return nameDialog.overlay({
	title = "Rename preset",
	field = "equalizerPresetName",
	placeholder = "Preset name",
	typed = "equalizerEditDraft",
	width = 380,
	confirmLabel = "Save",
	dismiss = false,
	z = 132,
	new = function(app, params)
		local preset = app.services.equalizer:find(params.name)
		if preset == nil or not preset.custom then return nil end
		---@type beat.EqualizerRenameState
		return { name = preset.name, draft = preset.name }
	end,
	---@param state beat.EqualizerRenameState
	submit = |state| -> { type = "saveEqualizerPresetRename", name = state.name, value = state.draft },
	---@param state beat.NameDialogState
	remove = |state| -> {
		type = "open", overlay = "confirm_action", title = "Delete “" .. (state --[[@as beat.EqualizerRenameState]]).name .. "”?", lines = { "This cannot be undone." },
		label = "Delete", sends = { type = "deleteEqualizerPreset", name = (state --[[@as beat.EqualizerRenameState]]).name }
	}
})
