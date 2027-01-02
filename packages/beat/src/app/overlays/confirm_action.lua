-- Asks before something that can't be taken back: whoever opens it says what it is about, and what is sent when the
-- answer is yes.
local confirmDialog = require("beat.app.overlays.confirm_dialog")

---@class beat.ConfirmActionState: beat.OverlayState
---@field title string
---@field lines string[]
---@field label string # Of the button that goes ahead
---@field tone ("danger"|"primary")?
---@field sends beat.Message # What that does

---@type beat.CancelActionMessage
local CANCEL = { type = "cancelAction" }
---@type beat.ConfirmActionMessage
local CONFIRM = { type = "confirmAction" }

return confirmDialog.overlay({
	width = 440,
	-- Above the dialog it may have been opened from.
	z = 140,
	confirm = CONFIRM,
	cancel = CANCEL,
	new = function(_, params)
		if type(params.title) ~= "string" or type(params.sends) ~= "table" then return nil end
		---@type beat.ConfirmActionState
		return { title = params.title, lines = params.lines or {}, label = params.label or "Continue", tone = params.tone, sends = params.sends }
	end,
	---@param state beat.ConfirmActionState
	describe = function(_, state, body)
		for _, line in ipairs(state.lines) do body:copy(line) end
		return state.title
	end,
	---@param state beat.ConfirmActionState
	run = |app, state| -> app:act(state.sends)
})
