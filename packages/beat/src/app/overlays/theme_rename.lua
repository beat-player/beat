-- Renaming a theme someone made, asked for by right-clicking it. The name can also be pressed and
-- typed in place on the themes page; both send the one message the appearance service answers.
local dialog = require("beat.app.components.dialog")

local FIELD = "themeRename"

---@type beat.DismissMessage
local CANCEL = { type = "dismiss" }
---@type beat.CustomMessage
local SAVE = { type = "themeRenameSave", custom = true }

---@param value string
---@return beat.CustomMessage
local function typed(value)
	return { type = "themeRenameDraft", custom = true, value = value }
end

---@return beat.CustomMessage
local function submit()
	return SAVE
end

---@class beat.ThemeRenameState: beat.OverlayState
---@field id string
---@field draft string

---@class beat.ThemeRenameOverlay: beat.OverlaySurface
local themeRename = { leaves = true }

---@param app beat.App
---@param params beat.OverlayParams
---@return beat.ThemeRenameState?
function themeRename.new(app, params)
	local file = type(params.theme) == "string" and app.services.appearance:fileFor(params.theme) or nil
	if file == nil or file.plugin ~= nil then return nil end
	app:focusField(FIELD, #file.name)
	return { id = file.id, draft = file.name }
end

---@param app beat.App
---@param _overlay beat.OverlayInstance<beat.ThemeRenameState>
function themeRename.close(app, _overlay)
	app:focusField(nil)
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.ThemeRenameState>
---@param message beat.AnyMessage
function themeRename.update(app, overlay, message)
	local state = overlay.state
	if message.type == "themeRenameDraft" then
		state.draft = message.value or ""
		app:refresh()
	elseif message.type == "themeRenameSave" then
		-- A theme has to be called something, so the dialog waits for a name.
		if not state.draft:match("%S") then return true end
		app:close(overlay)
		app:act({ type = "themeName", id = state.id, value = state.draft })
	else
		return false
	end
	return true
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.ThemeRenameState>
---@param window wonderland.RenderWindow
function themeRename.view(app, overlay, window)
	local ctx = app:ui(window)
	local body = dialog.new(app, window, 380)
	body:field({
		name = FIELD,
		value = overlay.state.draft,
		placeholder = "Theme name",
		oninput = typed,
		onsubmit = submit
	})
	return body:view({
		title = "Rename theme",
		dismiss = CANCEL,
		actions = {
			dialog.button(app, ctx, "Cancel", CANCEL),
			dialog.button(app, ctx, "Save", SAVE, "primary")
		}
	})
end

return themeRename
