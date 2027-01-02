-- What the skin editor has on its left: every widget there is, to be dragged into the window.
local wonderland = require("wonderland")
local iconGlyph = require("beat-ui.icon").glyph
local logo = require("beat.app.components.logo")
local barEdit = require("beat.app.services.appearance.bar_edit")
local options = require("beat.app.components.skin_editor.options")
local measure = require("beat.app.components.helpers.measure")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local toolbox = {}

-- One that is let go of before it is drawn as held is let go of here.
local UP = options.edit("up")
local function up() return UP end
-- What a visualizer looks like at one moment.
local LEVELS = { 0.35, 0.6, 0.9, 0.7, 1, 0.55, 0.75, 0.4, 0.25 }

--- Those bars in a box, for a visualizer that has nothing to show.
---@param canvas wonderland.Canvas
---@param x number
---@param y number
---@param width number
---@param height number
---@param colour string
function toolbox.levels(canvas, x, y, width, height, colour)
	local gap = math.max(1, math.floor(height * 0.08))
	local count = math.max(4, math.floor(width / math.max(4, height * 0.22)))
	local wide = math.max(1, (width - gap * (count - 1)) / count)
	for at = 1, count do
		local tall = height * 0.8 * assert(LEVELS[(at - 1) % #LEVELS + 1])
		canvas:rect(x + (at - 1) * (wide + gap), y + height - tall, wide, tall, colour, 0)
	end
end

---@type (fun(): beat.CustomMessage)[]
local takes = {}
---@param at number
---@return fun(): beat.CustomMessage
local function takeOf(at)
	local made = takes[at]
	if made == nil then
		made = function() return options.edit("take", { kind = at }) end
		takes[at] = made
	end
	return made
end

--- A picture of what it is, for those that no icon says it of.
---@param theme beat.Theme
---@param kind string
---@return (fun(canvas: wonderland.Canvas))?
local function drawing(theme, kind)
	local strong, soft = theme:color("text"), theme:color("text", 0.25)
	if kind == "progress" then
		return function(canvas)
			local width, middle, thick, knob = canvas.width, canvas.height / 2, theme:px(3), theme:px(9)
			local from = theme:px(8)
			canvas:rect(from, middle - thick / 2, width - from * 2, thick, soft, thick / 2)
			canvas:rect(from, middle - thick / 2, (width - from * 2) * 0.55, thick, theme:color("accent"), thick / 2)
			canvas:rect(from + (width - from * 2) * 0.55 - knob / 2, middle - knob / 2, knob, knob, strong, knob / 2)
		end
	elseif kind == "visualizer" then
		return function(canvas)
			local wide, gap = theme:px(3), theme:px(2)
			local from, most = (canvas.width - #LEVELS * (wide + gap) + gap) / 2, canvas.height - theme:px(14)
			for at, level in ipairs(LEVELS) do
				canvas:rect(from + (at - 1) * (wide + gap), canvas.height - theme:px(7) - most * level, wide, most * level, theme:color("accent"), 1)
			end
		end
	elseif kind == "divider" then
		return function(canvas)
			local thick = math.max(1, theme:px(2))
			canvas:rect(theme:px(10), canvas.height / 2 - thick / 2, canvas.width - theme:px(20), thick, strong, 0)
		end
	elseif kind == "spacer" then
		return function(canvas)
			local from, thick, tall = theme:px(12), math.max(1, theme:px(2)), theme:px(16)
			local top = (canvas.height - tall) / 2
			canvas:rect(from, top, thick, tall, strong, 0)
			canvas:rect(canvas.width - from - thick, top, thick, tall, strong, 0)
			canvas:rect(from + thick, canvas.height / 2 - thick / 2, canvas.width - from * 2 - thick * 2, thick, soft, 0)
		end
	end
	return nil
end

---@param app beat.App
---@param ctx beat.ui.Context
---@param width number
---@param kinds beat.WidgetKind[] # What there is to take
---@return wonderland.Element
---@return number height
function toolbox.view(app, ctx, width, kinds)
	local theme = app.services.appearance.theme
	local gap, words = theme:px(6), theme:px(20)
	local columns = 2
	local own = math.floor((width - gap * (columns - 1)) / columns)
	local tall, face = theme:px(66), theme:px(38)
	local function label() return theme:s():text(theme:type("xs")):weight("semibold"):fg(theme:color("text")) end
	local short = label()
	---@param alpha number
	local function card(alpha) return sty():column():w(own):h(tall):pad(theme:px(4), 0, 0, 0):align("center"):radius(theme:radius("md", "controls")):bg(theme:color("text", alpha)) end
	local rows, row = {}, nil ---@type wonderland.Element[], wonderland.Element?
	local room, widest = own - theme:px(6), 0
	---@param kind beat.WidgetKind
	local function nameOf(kind) return kind.short ~= nil and (measure.width(app, kind.label, short) or 0) > room and kind.short or kind.label end
	for _, kind in ipairs(kinds) do widest = math.max(widest, measure.width(app, nameOf(kind), short) or 0) end
	-- A font that is wide all the same is made smaller, the same for all of them.
	local size = widest > room and math.max(theme:px(8), math.floor(theme:type("xs") * room / widest)) or theme:type("xs")
	local words_ = theme:s():text(size):weight("semibold"):fg(theme:color("text"))
	-- What only this page has is what it is most likely for, so that comes first.
	local common = #barEdit.kinds()
	local ofPage = #kinds - common
	for place = 1, #kinds do
		local at = place <= ofPage and common + place or place - ofPage
		local kind = assert(kinds[at])
		local name, name_ = kind.make.widget, nameOf(kind)
		local picture = div():style(sty():row():size(theme:px(56), face):align("center"):justify("center"))
		local draw = drawing(theme, name)
		if draw ~= nil then
			picture:canvas(draw)
		elseif name == "text" then
			picture:children(text("Aa"):style(theme:s():text(theme:type("lg")):weight("bold"):fg(theme:color("text"))))
		elseif name == "logo" then
			picture:children(logo.view(app, { size = theme:px(22), colour = theme:color("accent") }))
		else
			picture:children(iconGlyph(ctx, kind.icon, theme:px(20), theme:color("text")))
		end
		if row == nil or (place - 1) % columns == 0 then
			row = div():style(sty():row():w(width):h(tall):gap(gap))
			rows[#rows + 1] = row
		end
		row:children(div():style(card(0.06)):hover(card(0.12)):onMouseDown(takeOf(at)):onMouseUp(up):children(
			picture, div():style(sty():row():w(own):h(words):align("center"):justify("center")):children(
				text(name_):style((measure.width(app, name_, words_) or 0) <= room and words_ or theme:s():w(room):text(size):weight("semibold"):fg(theme:color("text")):ellipsis())
			)
		))
	end
	local height = #rows * (tall + gap) - gap
	return div():style(sty():column():w(width):h(height):gap(gap)):children(rows), height
end

return toolbox
