-- The search pill: a magnifier, a field, and a clear mark once something is typed. The top bar
-- draws one, and a phone's search page draws one where it has no top bar field to type into.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local iconGlyph = require("beat-ui.icon").glyph
local cache = require("beat-ui.cache")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local searchField = {}

---@param value string
---@return { type: string, value: string }
local function typed(value)
	return { type = "search", value = value }
end

-- Enter in the field sends nothing: the results are already there as the query is typed. A
-- function that answers nothing is still a function, and it is made once rather than per frame.
local function submitNothing()
	return nil
end

--- The clear mark: a cross drawn in the colour it is given. It is made here so the frame that
--- draws the field defines no function.
---@param colour string
---@param weight number
---@param px4 number # How far each arm reaches, which is scaled by the theme
---@return fun(canvas: wonderland.Canvas)
local function clearDraw(colour, weight, px4)
	return function(canvas)
		local middleX, middleY = canvas.width / 2, canvas.height / 2
		local arm = math.max(3, px4)
		canvas:line(middleX - arm, middleY - arm, middleX + arm, middleY + arm, weight, colour)
		canvas:line(middleX + arm, middleY - arm, middleX - arm, middleY + arm, weight, colour)
	end
end

---@class beat.components.SearchFieldStyles
---@field area wonderland.StyleBuilder
---@field input wonderland.StyleBuilder
---@field field wonderland.StyleBuilder
---@field pill wonderland.StyleBuilder
---@field ring wonderland.StyleBuilder
---@field clearBox wonderland.StyleBuilder
---@field clearDraw fun(canvas: wonderland.Canvas)
---@field textSize number
---@field iconSize number
---@field shown table<string, wonderland.StyleBuilder>? # The value's line, by the colour of the state it is in

--- The styles of a pill at a width, a height and a state. They are kept on the theme, so a frame
--- does not intern the same builders again. A tall pill -- the phone's -- sets its text, glyphs
--- and padding larger to match: the same field a size up, not a small field in a big box.
---@param ctx beat.ui.Context
---@param width number
---@param height number
---@param focused boolean
---@param hasEnd boolean # Whether there is something behind the text
---@param size number # How large the text is, or 0 for what suits the height
---@return beat.components.SearchFieldStyles
local function buildStyles(ctx, width, height, focused, hasEnd, size)
	local large = height >= ctx:px(44)
	local textSize = size > 0 and size or large and ctx:type("base") or ctx:type("sm")
	local inner = height - ctx:px(large and 8 or 2)
	local side = ctx:px(large and 16 or 12)
	local iconSize = ctx:px(large and 20 or 16)
	local clearSize = ctx:px(large and 28 or 20)
	-- The magnifier, the clear mark and the gaps between them come out of the width the field's
	-- own box gets: what is left is the text.
	local areaWidth = width - side * 2 - iconSize - ctx:px(8) - (hasEnd and (clearSize + ctx:px(8)) or 0)
	-- One that is set into the bar is filled as the other text boxes are.
	local isSet = ctx:edge("fields") ~= nil
	local styles = {
		area = sty():w(areaWidth):h(inner):row():align("center"),
		input = sty()
			:wrel(1.0):h(inner):row():align("center"):pad(ctx:px(10), 0, ctx:px(10), 0):text(textSize)
			:fg(ctx:color("text")),
		textSize = textSize,
		field = sty():row():wrel(1.0):h(inner):gap(ctx:px(8)):align("center"),
		pill = sty()
			:row():w(width):h(height):radius(ctx:radius("full", "fields"))
			:pad(0, side, 0, side):align("center"),
		ring = sty()
			:w(width):h(height):radius(ctx:radius("full", "fields")):border(ctx:stroke("fields"), ctx:color("accent")):offset(-side, 0),
		clearBox = sty():size(clearSize, clearSize):radius(ctx:radius("full", "fields")):align("center"):justify("center"),
		clearDraw = clearDraw(ctx:color("muted"), math.max(1, ctx:px(large and 1.75 or 1.25)), ctx:px(large and 5 or 4)),
		iconSize = iconSize
	}
	ctx:fill(styles.pill, isSet and "field" or focused and "hover" or "elevated")
	return styles
end

---@class beat.components.SearchFieldProps
---@field name string # The field's focus id
---@field value string
---@field width number
---@field placeholder string
---@field height number? # The pill's height; default px(48) on a phone, px(34) otherwise
---@field textSize number?
---@field button beat.SearchButton? # A plugin's, where the clear mark is once something is typed
---@field oninput (fun(value: string): beat.Message)? # What typing sends; default the search of the library
---@field clearMessage beat.Message? # What the clear mark sends; default a search that empties the query

-- What the input is told, written again for each field: wonderland reads it and keeps nothing.
---@type wonderland.InputOpts<unknown>
local inputOpts = { name = "", value = "", oninput = typed, onsubmit = submitNothing }

-- What the clear mark sends when the caller names nothing else.
local CLEAR = { type = "search", value = "" }

---@param ctx beat.ui.Context
---@param props beat.components.SearchFieldProps
---@return wonderland.Element
function searchField.view(ctx, props)
	local focused = ctx:focused(props.name)
	local query = props.value
	local hasClear = query ~= ""
	local height = props.height or ctx:px(ctx.mobile and 48 or 34)
	local styles = cache.of(ctx, buildStyles, "searchField", props.width, height, focused, hasClear or props.button ~= nil, props.textSize or 0) --[[@as beat.components.SearchFieldStyles]]
	local shown = hasClear and query or (focused and " " or props.placeholder)
	local colour = hasClear ? (ctx:color("text")) : focused and (ctx:color("text")) or (ctx:color("faint"))

	inputOpts.name, inputOpts.value, inputOpts.oninput = props.name, query, props.oninput or typed
	local input = div():style(styles.input):input(inputOpts)
	-- The line takes the colour of the state it is in, and there are a handful of those: one style
	-- per colour, kept with the rest of what the field built.
	local shownStyles = styles.shown
	if shownStyles == nil then
		shownStyles = {}
		styles.shown = shownStyles
	end
	local shownStyle = shownStyles[colour]
	if shownStyle == nil then
		shownStyle = ctx:s():wrel(1.0):text(styles.textSize):fg(colour):ellipsis()
		shownStyles[colour] = shownStyle
	end
	input:children(text(shown):style(shownStyle))

	local field = div():style(styles.field):children(iconGlyph(ctx, "search", styles.iconSize, ctx:color("faint")))
	field:children(div():style(styles.area):children(input))

	if hasClear then
		field:children(div():style(styles.clearBox):onClick(props.clearMessage or CLEAR):canvas(
			styles.clearDraw
		))
	elseif props.button ~= nil then
		field:children(div():style(styles.clearBox):onClick(props.button.message):children(
			iconGlyph(ctx, props.button.icon, styles.iconSize, ctx:color("muted"))
		))
	end

	local pill = div():style(styles.pill):children(field)
	ui.edge(pill, ctx:edge("fields"))
	if focused then pill:children(div():style(styles.ring)) end
	return pill
end

return searchField
