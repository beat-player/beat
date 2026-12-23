-- Back on the first page of a phone leaves the app, and a back gesture is easy to make by accident:
-- the app asks first. Back again, or a tap beside the panel, keeps it open.
local dialog = require("beat.app.components.dialog")


---@class beat.ConfirmLeaveOverlay: beat.OverlaySurface
local confirmLeave = { leaves = true }

function confirmLeave.new()
	return {}
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.OverlayState>
---@param message beat.AnyMessage
function confirmLeave.update(app, overlay, message)
	if message.type == "confirmLeave" then
		app:close(overlay)
		app:leave()
		return true
	elseif message.type == "cancelLeave" then
		app:close(overlay)
		return true
	end
	return false
end

---@param app beat.App
---@param window wonderland.RenderWindow
function confirmLeave.view(app, _, window)
	local ctx = app:ui(window)
	return dialog.new(app, window, 340):view({
		title = "Leave beat?",
		dismiss = { type = "cancelLeave" },
		actions = {
			dialog.button(app, ctx, "Stay", { type = "cancelLeave" }),
			dialog.button(app, ctx, "Leave", { type = "confirmLeave" }, "primary")
		}
	})
end

return confirmLeave
