-- The dialog that asks before something happens: what it is about, then a button that goes back and
-- one that goes ahead. Each overlay built from it says only what it looks up, what it says and what
-- going ahead does; a press beside the panel is the same as going back.
local dialog = require("beat.app.components.dialog")

---@class beat.ConfirmDialogSpec
---@field width number
---@field confirm beat.Message # What the button that goes ahead sends
---@field cancel beat.Message # What going back sends
---@field confirmLabel string? # Default "Delete"
---@field cancelLabel string? # Default "Cancel"
---@field tone ("danger"|"primary")? # Of the button that goes ahead; default danger
---@field z number? # Above a dialog that opened it
---@field new fun(app: beat.App, params: beat.OverlayParams): beat.OverlayState?
--- Adds what the dialog says and answers its title; nil when what it asks about is gone.
---@field describe fun(app: beat.App, state: any, body: beat.components.Dialog): string?
---@field run fun(app: beat.App, state: any) # Going ahead, before the dialog closes
---@field update (fun(app: beat.App, overlay: beat.OverlayInstance, message: beat.AnyMessage): boolean?)?
---@field close (fun(app: beat.App, overlay: beat.OverlayInstance))?

local confirmDialog = {}

---@param spec beat.ConfirmDialogSpec
---@return beat.OverlaySurface
function confirmDialog.overlay(spec)
	local confirmLabel = spec.confirmLabel or "Delete"
	local cancelLabel = spec.cancelLabel or "Cancel"
	local tone = spec.tone or "danger"

	---@type beat.OverlaySurface
	local surface = { leaves = true, new = spec.new, close = spec.close }

	function surface.update(app, overlay, message)
		if message.type == spec.confirm.type then
			spec.run(app, overlay.state)
			app:close(overlay)
			return true
		elseif message.type == spec.cancel.type then
			app:close(overlay)
			return true
		end
		return spec.update ~= nil and spec.update(app, overlay, message) or false
	end

	function surface.view(app, overlay, window)
		local body = dialog.new(app, window, spec.width)
		local title = spec.describe(app, overlay.state, body)
		if title == nil then return nil end
		local ctx = app:ui(window)
		local own = overlay.state --[[@as { label: string?, tone: ("danger"|"primary")? }]]
		return body:view({
			title = title,
			dismiss = spec.cancel,
			z = spec.z,
			actions = {
				dialog.button(app, ctx, cancelLabel, spec.cancel),
				dialog.button(app, ctx, own.label or confirmLabel, spec.confirm, own.tone or tone)
			}
		})
	end

	return surface
end

return confirmDialog
