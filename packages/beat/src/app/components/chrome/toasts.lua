-- The messages that slide in over the top right corner: a failure and what it was about, or what
-- just happened.
local wonderland = require("wonderland")
local iconGlyph = require("beat-ui.icon").glyph
local cache = require("beat-ui.cache")
local measure = require("beat.app.components.helpers.measure")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local toasts = {}

---@class beat.components.chrome.ToastStyles
---@field layer wonderland.StyleBuilder
---@field text wonderland.StyleBuilder

--- The layer and the style a toast's lines are measured in say nothing about a toast: they are the
--- same while one is up and while none is.
---@param ctx beat.ui.Context
---@param size number
---@return beat.components.chrome.ToastStyles
local function toastStyles(ctx, size)
	return {
		layer = sty():fill():offset(0, 0):z(90),
		text = ctx:s():text(size)
	}
end

--- The message a pointer over a toast sends, and the handler that sends it, made once for the toast
--- and kept on it. The handler is made here rather than in the view: a function declared in the
--- view closes an upvalue, and the compiler has to leave the frame for it on every return of the
--- frame that drew a toast.
---@param toast table<string, unknown>
---@return fun(): table
local function holdHandlerFor(toast)
	local hold = toast.holdMessage
	if hold == nil then
		hold = { type = "toastHold", at = toast.at }
		toast.holdMessage = hold
	end
	return function() return hold end
end

---@class beat.components.chrome.ToastsProps
---@field window wonderland.RenderWindow

---@param app beat.App
---@param props beat.components.chrome.ToastsProps
---@return wonderland.Element? overlay
function toasts.view(app, props)
	local window = props.window
	if #app.services.toasts.list == 0 then return nil end
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local motion = app.services.motion
	local now = wonderland.time.now()
	local children = {}
	local width = math.min(theme:px(320), window.width - theme:space(16))
	local size = theme:type("sm")
	local fixed = cache.of(ctx, toastStyles, "toasts", size) --[[@as beat.components.chrome.ToastStyles]]
	local textStyle = fixed.text
	-- The padding either side, the icon and the gap after it.
	local lineWidth = width - theme:px(14) * 2 - theme:px(18) - theme:px(10)
	local top = theme:px(76)
	local scan = app.services.scan
	local library = app.services.library.current
	local scanCard = (scan.job ~= nil and scan.islandOpen and library ~= nil and #library.tracks > 0) or scan.summary ~= nil
	if scanCard then top = top + theme:px(112) + theme:space(12) end

	local y = top
	for _, toast in ipairs(app.services.toasts.list) do
		local enter = motion.clock.reduce ? 1 : (motion:progress(toast.at, 0.18, now, motion.ease.outCubic))
		local expires = toast.expires
		local exit = motion.clock.reduce ? 1 : 1 - (motion:progress(expires - 0.3, 0.3, now, motion.ease.inCubic))
		-- Both the fade and the lift are quantised so they reuse styles instead of interning
		-- one per frame.
		local enterStep = math.floor(enter * 16 + 0.5) / 16
		local exitStep = math.floor(exit * 16 + 0.5) / 16
		local alpha = math.min(enterStep, exitStep)
		local lift = (1 - enterStep) * theme:px(8) - (1 - exitStep) * theme:px(8)
		local tone = toast.tone == "error" ? (theme:color("danger", alpha)) : (theme:color("accent", alpha))

		-- A message wraps rather than being cut short: an error is the one toast that has to be
		-- read whole. Five lines is room for a long path and what went wrong with it.
		local message = table.concat(measure.wrap(app, toast.text, textStyle, size, lineWidth, 5), "\n")
		local run = measure.run(app, message, textStyle)
		local _, breaks = message:gsub("\n", "")
		local textHeight = run?.height or (breaks + 1) * math.floor(size * 1.35 + 0.5)
		-- What a click is for is said where there is more to read.
		local hintHeight = toast.opens ~= nil and math.floor(size * 1.35 + 0.5) or 0
		local height = math.max(theme:px(48), textHeight + hintHeight + theme:px(12) * 2)
		local x = math.max(theme:space(8), window.width - width - theme:space(24))

		-- A pointer moving over this toast is what keeps it there. The handler and the message it
		-- answers with are made once per toast: a move costs no allocation, and neither does a
		-- frame that only redraws the slide.
		local holdHandler = toast.holdHandler
		if holdHandler == nil then
			holdHandler = holdHandlerFor(toast)
			toast.holdHandler = holdHandler
		end

		local dismiss = toast.dismissMessage
		if dismiss == nil then
			dismiss = { type = "dismissToast", at = toast.at }
			toast.dismissMessage = dismiss
		end

		local words = text(message):style(theme:s():w(lineWidth):h(textHeight):text(size):fg(theme:color("text", alpha)))
		children[#children + 1] = div():style(sty():w(width):h(height):row():pad(theme:px(12), theme:px(14), theme:px(12), theme:px(14)):gap(theme:px(10)):align("center"):radius(theme:radius("sm", "menus")):bg(theme:color("elevated", alpha)):offset(x, y + lift):shadow(0, theme:px(8), theme:px(24), "#00000040")):onClick(toast.opens or dismiss):onMouseMove(holdHandler):children({
			iconGlyph(ctx, toast.tone == "error" ? "close" : "check", theme:px(18), tone),
			toast.opens == nil and words or div():style(sty():column():w(lineWidth):h(textHeight + hintHeight)):children({
				words,
				text((ctx.mobile and "Tap " or "Click ") .. (toast.opens.type == "open" and "for details" or "to choose it")):style(theme:s():w(lineWidth):h(hintHeight):text(size):fg(theme:color("muted", alpha)))
			})
		})
		y = y + height + theme:px(8)
	end

	return div():style(fixed.layer):children(children)
end

return toasts
