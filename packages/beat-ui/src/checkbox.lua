-- A check box that records a switch: a square box with the icon face's check drawn in it when it
-- is on, and a larger invisible hit area around it. The click sends the message the caller gives
-- it; the component does not keep the state itself, so the row that shows a switch and the value
-- the app saved can never disagree.
local wonderland = require("wonderland")
local icon = require("beat-ui.icon")
local cache = require("beat-ui.cache")

local div, sty = wonderland.div, wonderland.sty

local checkbox = {}

---@class beat.ui.CheckboxProps
---@field checked boolean # Whether the box is drawn on
---@field onClick beat.ui.Click # The message a click sends
---@field size number? # The box itself; default px(20)
---@field target number? # The clickable square around it; default px(32)

---@class beat.ui.CheckboxStyles
---@field box wonderland.StyleBuilder
---@field target wonderland.StyleBuilder

--- A row of switches is one box size drawn on or off, and one hit area around it.
---@param ctx beat.ui.Context
---@param size number
---@param target number
---@param checked boolean
---@return beat.ui.CheckboxStyles
local function checkboxStyles(ctx, size, target, checked)
	local box = sty():size(size, size):radius(ctx:radius("sm", "controls")):align("center"):justify("center")
	if checked then
		box:bg(ctx:color("accent")):border(ctx:stroke("controls"), ctx:color("accent"))
	else
		box:border(ctx:px(1.5), ctx:color("muted"))
	end
	return { box = box, target = sty():size(target, target):align("center"):justify("center") }
end

---@param ctx beat.ui.Context
---@param props beat.ui.CheckboxProps
---@return wonderland.Element
function checkbox.view(ctx, props)
	local size = props.size or ctx:px(20)
	local checked = props.checked == true
	local styles = cache.of(ctx, checkboxStyles, "checkbox", size, props.target or ctx:px(32), checked) --[[@as beat.ui.CheckboxStyles]]

	local content = {}
	if checked then
		content[1] = icon.view(ctx, {
			name = "check",
			size = math.max(ctx:px(14), math.floor(size * 0.7 + 0.5)),
			colour = ctx.accentInk
		})
	end

	return div():style(styles.target):onClick(props.onClick):children({ div():style(styles.box):children(content) })
end

return { view = checkbox.view }
