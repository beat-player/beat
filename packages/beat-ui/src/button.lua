-- A word the app offers as an action: one filled, outlined or plain box, an optional glyph before
-- the text, and the message a click sends.
--
-- The variant decides how the button sits on the surface under it. `primary` is the accent-filled
-- action a screen offers once; `secondary` keeps the raised fill and adds a hairline border, so it
-- reads on a page, a card and the elevated panel of a dialog alike; `quiet` has no fill until the
-- pointer is over it and is for a third, less important action; `danger` is what cannot be undone.
local wonderland = require("wonderland")
local icon = require("beat-ui.icon")
local cache = require("beat-ui.cache")
local measure = require("beat-ui.measure")
local ripple = require("beat-ui.ripple")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local button = {}

---@class beat.ui.ButtonProps
---@field label string # What the button says
---@field onClick beat.ui.Click # The message a click sends
---@field variant "primary"|"secondary"|"quiet"|"danger"? # Default "secondary"
---@field width number? # A fixed width; default the label's own width
---@field height number? # Default px(36)
---@field icon string? # An icon name drawn before the label
---@field key string? # Keeps the press mark on this button across frames; default its place in the frame

---@class beat.ui.ButtonStyles
---@field base wonderland.StyleBuilder
---@field hover wonderland.StyleBuilder
---@field label wonderland.StyleBuilder
---@field colour string # What the label is drawn in, which the icon before it takes too

--- The variant, the geometry and whether there is a glyph are the whole of what a button's styles
--- say, so a button that says the same thing in every frame is one record of builders handed over
--- again.
---@param ctx beat.ui.Context
---@param variant "primary"|"secondary"|"quiet"|"danger"
---@param height number
---@param width number
---@param gap number
---@param hasIcon boolean
---@param isDrawn boolean # A skin has a picture for it, which is all of it but the words
---@return beat.ui.ButtonStyles
local function buttonStyles(ctx, variant, height, width, gap, hasIcon, isDrawn)
	---@type string
	local colour
	---@type string?
	local background
	---@type string?
	local hover
	---@type string?
	local border
	---@type string?
	local hoverBorder
	if variant == "primary" then
		colour = ctx.accentInk
		background = ctx:color("accent")
		hover = ctx:color("accent", 0.86)
	elseif variant == "danger" then
		colour = ctx:color("bg")
		background = ctx:color("danger")
		hover = ctx:color("danger", 0.86)
	elseif variant == "quiet" then
		colour = ctx:color("muted")
		hover = ctx:color("hover")
	else
		-- A step lighter than every panel a button sits on -- the page, a card's `surface`, a
		-- dialog's `elevated` -- so a secondary button is a button wherever it is drawn.
		colour = ctx:color("buttonText")
		border = ctx:color("border")
		hoverBorder = ctx:color("border")
	end

	local pad = 0
	local stroke = ctx:stroke("buttons")
	local radius = ctx:radius("sm", "buttons")
	local base = sty():h(height):pad(0, pad, 0, pad):row():align("center"):justify("center"):gap(gap):radius(radius)
	local hoverStyle = sty():h(height):pad(0, pad, 0, pad):row():align("center"):justify("center"):gap(gap):radius(radius)
	if variant == "secondary" then
		ctx:fill(base, "button")
		ctx:fill(hoverStyle, "buttonHover")
	elseif background ~= nil and not isDrawn then
		base:bg(background)
	end
	if isDrawn then
		hoverStyle:bright(1.1)
	else
		if border ~= nil then base:border(stroke, border) end
		if hover ~= nil and variant ~= "secondary" then hoverStyle:bg(hover) end
		if hoverBorder ~= nil then hoverStyle:border(stroke, hoverBorder) end
	end
	base:w(width)
	hoverStyle:w(width)

	return {
		base = base,
		hover = hoverStyle,
		label = ctx:s():text(ctx:type("sm")):weight("bold"):fg(colour),
		colour = colour
	}
end

-- What is left at the sides of a label that hardly fits.
local LEAST_PAD = 6

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function labelStyle(ctx) return ctx:s():text(ctx:type("sm")):weight("bold") end

---@param ctx beat.ui.Context
---@param label string
---@return number
local function labelWidth(ctx, label)
	local size = ctx:type("sm")
	local measured = ctx.measure ~= nil and ctx.measure(label, cache.of(ctx, labelStyle, "buttonLabel") --[[@as wonderland.StyleBuilder]]) or nil
	return math.ceil(measured or measure.estimate(label, size, 0.5))
end

--- How wide a button is for what it says, in the font it is said in.
---@param ctx beat.ui.Context
---@param label string
---@param hasIcon boolean?
---@param least number?
---@return number
function button.width(ctx, label, hasIcon, least)
	return math.max(least or 0, labelWidth(ctx, label) + ctx:px(14) * 2 + (hasIcon and ctx:px(16 + 6) or 0))
end

---@param ctx beat.ui.Context
---@param colour string
---@param room number
---@return wonderland.StyleBuilder
local function cutStyle(ctx, colour, room) return ctx:s():w(room):text(ctx:type("sm")):weight("bold"):fg(colour):ellipsis() end

---@param ctx beat.ui.Context
---@param props beat.ui.ButtonProps
---@return wonderland.Element
function button.view(ctx, props)
	local height = props.height or ctx:px(36)
	local variant = props.variant or "secondary"
	if variant ~= "primary" and variant ~= "quiet" and variant ~= "danger" then variant = "secondary" end
	local gap = ctx:px(6)
	local own = labelWidth(ctx, props.label)
	local width = props.width or own + ctx:px(16) * 2 + (props.icon ~= nil and (ctx:px(16) + gap) or 0)

	local look = variant ~= "quiet" and ctx:edge(variant == "primary" and "primary" or "buttons") or nil
	local styles = cache.of(ctx, buttonStyles, "button", variant, height, width, gap, props.icon ~= nil, look?.picture ~= nil) --[[@as beat.ui.ButtonStyles]]

	-- The icon and the label are handed over one at a time: a button is built on every frame of
	-- the screens it is on, and a table it is only a list of is a table that frame does not need.
	local element = div():style(styles.base):hover(styles.hover):onClick(props.onClick)

	-- The press mark is the ink of what the button says, except on the filled action, where the
	-- accent is the fill and its ink is the only thing a mark can be seen in.
	local tint = (variant == "primary" or variant == "danger") and styles.colour or ctx:color("text")
	ripple.attach(element, props.key, tint, look)

	if props.icon ~= nil then
		element:children(icon.glyph(ctx, props.icon, ctx:px(16), styles.colour))
	end
	local room = width - ctx:px(LEAST_PAD) * 2 - (props.icon ~= nil and ctx:px(16) + gap or 0)
	if own <= room then return element:children(text(props.label):style(styles.label)) end
	-- It stays inside of the button, whatever font a skin has.
	local cut = cache.of(ctx, cutStyle, "buttonCut", styles.colour, room) --[[@as wonderland.StyleBuilder]]
	return element:children(ctx.line ~= nil and ctx.line(props.label, cut, room) or text(props.label):style(cut))
end

return { view = button.view, width = button.width }
