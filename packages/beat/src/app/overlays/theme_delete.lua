-- Asks before a theme is removed: someone may have spent an evening on it.
local dialog = require("beat.app.components.dialog")
local trash = require("beat.trash")

---@type beat.DismissMessage
local CANCEL = { type = "dismiss" }
---@type beat.ConfirmRemoveThemeMessage
local CONFIRM = { type = "confirmRemoveTheme" }

---@class beat.ThemeDeleteState: beat.OverlayState
---@field id string
---@field name string

---@class beat.ThemeDeleteOverlay: beat.OverlaySurface
local themeDelete = { leaves = true }

---@param app beat.App
---@param params beat.OverlayParams
---@return beat.ThemeDeleteState?
function themeDelete.new(app, params)
	local file = type(params.theme) == "string" and app.services.appearance:fileFor(params.theme) or nil
	if file == nil or file.plugin ~= nil then return nil end
	return { id = file.id, name = file.name }
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.ThemeDeleteState>
---@param message beat.AnyMessage
function themeDelete.update(app, overlay, message)
	if message.type ~= "confirmRemoveTheme" then return false end
	app:close(overlay)
	app:act({ type = "themeRemove", id = overlay.state.id })
	return true
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.ThemeDeleteState>
---@param window wonderland.RenderWindow
function themeDelete.view(app, overlay, window)
	local ctx = app:ui(window)
	local body = dialog.new(app, window, 400)
	local bin = trash.container()
	body:copy(bin ~= nil and "Its file goes to the " .. bin .. "." or "Its file is deleted. This cannot be undone.")
	return body:view({
		title = "Delete “" .. overlay.state.name .. "”?",
		dismiss = CANCEL,
		actions = {
			dialog.button(app, ctx, "Cancel", CANCEL),
			dialog.button(app, ctx, "Delete", CONFIRM, "danger")
		}
	})
end

return themeDelete
