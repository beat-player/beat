-- The names over the columns of a list with one line for each thing. One that the list can be sorted by is pressed for
-- it, and the one it is sorted by has a mark.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local iconGlyph = require("beat-ui.icon").glyph
local styles = require("beat.app.components.helpers.styles")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local columnHead = {}

---@class beat.components.Column
---@field label string
---@field width number
---@field message beat.AnyMessage? # Sorts by it
---@field sorted boolean?

---@class beat.components.ColumnHeadStyles
---@field bar wonderland.StyleBuilder
---@field label wonderland.StyleBuilder
---@field chosen wonderland.StyleBuilder
---@field cells table<number, { base: wonderland.StyleBuilder, hover: wonderland.StyleBuilder }>

---@param theme beat.Theme
---@return number
function columnHead.height(theme) return theme:type("xs") + theme:px(10) end

---@param app beat.App
---@param ctx beat.ui.Context
---@param columns beat.components.Column[]
---@param width number
---@return wonderland.Element
function columnHead.view(app, ctx, columns, width)
	local theme = app.services.appearance.theme
	local height, mark = columnHead.height(theme), theme:type("xs")
	local look = theme:edge("buttons")
	-- Where buttons are keys the bar is made of the same.
	local ink, chosenInk = look ~= nil and theme:color("buttonText") or theme:color("faint"), theme:color(look ~= nil and "buttonText" or "text")
	local s = styles.of(theme, "columnHead", width) --[[@as beat.components.ColumnHeadStyles]]
	if s.bar == nil then
		s.bar = sty():row():w(width):h(height):pad(0, theme:px(10), 0, theme:px(10)):gap(theme:px(12)):align("center"):radius(look ~= nil and theme:radius("sm", "buttons") or 0)
		if look ~= nil then theme:fill(s.bar, "button") end
		s.label = theme:s():text(theme:type("xs")):weight("semibold"):fg(ink)
		s.chosen = theme:s():text(theme:type("xs")):weight("bold"):fg(chosenInk)
		s.cells = {}
	end
	local bar = ui.edge(div():style(s.bar), look)
	for at, column in ipairs(columns) do
		local cell = s.cells[column.width]
		if cell == nil then
			local function box() return sty():row():w(column.width):h(height):align("center"):gap(theme:px(3)) end
			cell = { base = box(), hover = box():bg(theme:color("hover", 0.5)) }
			s.cells[column.width] = cell
		end
		local made = div():style(cell.base):children(text(column.label):style(column.sorted and s.chosen or s.label))
		if column.sorted then made:children(iconGlyph(ctx, "chevronDown", mark, chosenInk)) end
		if column.message ~= nil then ui.ripple(made:hover(cell.hover):onClick(column.message), "columnHead" .. at, ink) end
		bar:children(made)
	end
	return bar
end

return columnHead
