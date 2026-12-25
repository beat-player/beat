-- The dialogs built around one name: a field with the caret in it as soon as the dialog opens and
-- out of it when it closes, its draft, whatever else the dialog says under it, and Cancel beside the
-- button that goes ahead. Each overlay built from it says only what the name is for.
local dialog = require("beat.app.components.dialog")

---@type beat.DismissMessage
local DISMISS = { type = "dismiss" }
---@type beat.KeepMessage
local KEEP = { type = "keep" }

---@class beat.NameDialogState: beat.OverlayState
---@field draft string

---@class beat.NameDialogSpec
---@field title string
---@field field string # The field's name, which the caret goes to
---@field placeholder string
---@field typed string # The message type the field sends as it is typed into
---@field width number
---@field confirmLabel string
---@field needsName boolean? # The confirm button is quiet until the draft has a name
---@field dismiss false? # A press beside the panel does nothing rather than closing it
---@field z number?
---@field new fun(app: beat.App, params: beat.OverlayParams): beat.NameDialogState?
---@field submit fun(state: beat.NameDialogState): table # What Enter and the confirm button send
---@field remove (fun(state: beat.NameDialogState): table)? # A Delete button's message, before Cancel
--- What the dialog says under the field.
---@field content (fun(app: beat.App, state: any, body: beat.components.Dialog))?
---@field update (fun(app: beat.App, overlay: beat.OverlayInstance, message: beat.AnyMessage): boolean?)?

local nameDialog = {}

---@param spec beat.NameDialogSpec
---@return beat.OverlaySurface
function nameDialog.overlay(spec)
	local typed = |value| -> { type = spec.typed, value = value }

	---@type beat.OverlaySurface
	local surface = {
		leaves = true,
		new = function(app, params)
			local state = spec.new(app, params)
			if state == nil then return nil end
			local length = #state.draft
			app:focusField(spec.field, length > 0 and length or nil)
			return state
		end
	}

	function surface.close(app)
		app:focusField(nil)
	end

	function surface.update(app, overlay, message)
		if message.type == spec.typed then
			overlay.state.draft = message.value or ""
			app:refresh()
			return true
		end
		return spec.update ~= nil and spec.update(app, overlay, message) or false
	end

	function surface.view(app, overlay, window)
		local state = overlay.state --[[@as beat.NameDialogState]]
		local ctx = app:ui(window)
		local body = dialog.new(app, window, spec.width)
		body:field({
			name = spec.field,
			value = state.draft,
			placeholder = spec.placeholder,
			oninput = typed,
			onsubmit = || -> spec.submit(state)
		})
		if spec.content ~= nil then spec.content(app, state, body) end

		local ready = not spec.needsName or state.draft:match("%S") ~= nil
		local actions = {}
		if spec.remove ~= nil then actions[1] = dialog.button(app, ctx, "Delete", spec.remove(state), "danger") end
		actions[#actions + 1] = dialog.button(app, ctx, "Cancel", DISMISS)
		actions[#actions + 1] = dialog.button(
			app, ctx, spec.confirmLabel, ready and spec.submit(state) or KEEP, ready and "primary" or "secondary"
		)
		return body:view({ title = spec.title, dismiss = spec.dismiss, z = spec.z, actions = actions })
	end

	return surface
end

return nameDialog
