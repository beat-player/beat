-- Back on the first page of a phone leaves the app, and a back gesture is easy to make by accident:
-- the app asks first. Back again, or a tap beside the panel, keeps it open.
local confirmDialog = require("beat.app.overlays.confirm_dialog")

---@type beat.CancelLeaveMessage
local CANCEL = { type = "cancelLeave" }
---@type beat.ConfirmLeaveMessage
local CONFIRM = { type = "confirmLeave" }

return confirmDialog.overlay({
	width = 340,
	confirm = CONFIRM,
	cancel = CANCEL,
	confirmLabel = "Leave",
	cancelLabel = "Stay",
	tone = "primary",
	new = || -> {},
	describe = || -> "Leave beat?",
	run = |app| -> app:leave()
})
