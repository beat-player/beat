-- The name of something that shows only a picture, or not all of its name, in a small box for over it.
local wonderland = require("wonderland")
local cache = require("beat-ui.cache")
local measure = require("beat.app.components.helpers.measure")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local tooltip = {}

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function measureStyle(ctx) return ctx:s():text(ctx:type("sm")):weight("semibold") end

---@param ctx beat.ui.Context
---@param width number
---@return wonderland.StyleBuilder
local function boxStyle(ctx, width)
	return sty()
		:w(width):h(ctx:px(30)):row():align("center"):pad(0, ctx:px(8), 0, ctx:px(8)):radius(ctx:radius("sm", "menus"))
		:bg(ctx:color("elevated")):border(ctx:stroke("menus"), ctx:color("border")):shadow(0, ctx:px(4), ctx:px(14), "#00000099")
end

---@param ctx beat.ui.Context
---@param width number
---@return wonderland.StyleBuilder
local function nameStyle(ctx, width) return ctx:s():w(width):text(ctx:type("sm")):weight("semibold"):fg(ctx:color("text")) end

---@param app beat.App
---@param ctx beat.ui.Context
---@param value string
---@return wonderland.Element
---@return number width
---@return number height
function tooltip.view(app, ctx, value)
	local theme = app.services.appearance.theme
	-- The box is as wide as the run Wonderland measured, so emoji and other wide glyphs keep
	-- their own padding rather than being sized by a byte count.
	local measured = measure.width(app, value, cache.of(ctx, measureStyle, "tooltipMeasure") --[[@as wonderland.StyleBuilder]])
	local ink = math.min(theme:px(180), math.max(theme:px(8), math.ceil(measured or measure.estimate(value, theme:type("sm"), 0.45))))
	local width = ink + theme:px(8) * 2 + theme:px(1) * 2
	local box = cache.of(ctx, boxStyle, "tooltipBox", width) --[[@as wonderland.StyleBuilder]]
	local name = cache.of(ctx, nameStyle, "tooltipName", ink) --[[@as wonderland.StyleBuilder]]
	return div():style(box):children(text(value):style(name)), width, theme:px(30)
end

return tooltip
