-- Asks before a theme is removed: someone may have spent an evening on it.
local confirmDialog = require("beat.app.overlays.confirm_dialog")
local trash = require("beat.trash")

---@class beat.ThemeDeleteState: beat.OverlayState
---@field id string
---@field name string

---@type beat.DismissMessage
local CANCEL = { type = "dismiss" }
---@type beat.ConfirmRemoveThemeMessage
local CONFIRM = { type = "confirmRemoveTheme" }

return confirmDialog.overlay({
	width = 400,
	confirm = CONFIRM,
	cancel = CANCEL,
	new = function(app, params)
		local file = type(params.theme) == "string" and app.services.appearance:fileFor(params.theme) or nil
		if file == nil or file.plugin ~= nil then return nil end
		---@type beat.ThemeDeleteState
		return { id = file.id, name = file.name }
	end,
	---@param state beat.ThemeDeleteState
	describe = function(_, state, body)
		local bin = trash.container()
		body:copy(bin ~= nil and "Its file goes to the " .. bin .. "." or "Its file is deleted. This cannot be undone.")
		return "Delete “" .. state.name .. "”?"
	end,
	---@param state beat.ThemeDeleteState
	run = function(app, state)
		app:act({ type = "themeRemove", id = state.id })
	end
})
