-- The scroll bar of everything that scrolls. It is thin and plain, unless a skin says something of it: then it is as
-- wide as that says, stands out like a button does or is drawn with the skin's own pictures, and can have an arrow at
-- each end. What is dragged is wonderland's either way.
local edge = require("beat-ui.edge")
local picture = require("beat-ui.picture")
local gradient = require("beat.app.services.appearance.gradient")
local platform = require("beat.platform")

local scrollBar = {}

local IMAGES = { "scrollTrack", "scrollThumb", "scrollUp", "scrollDown" }
local WIDTH = 15
-- Nothing of wonderland's own is to be seen where the skin draws one.
local UNSEEN = "#00000000"

--- Whether a skin has one of its own. A phone's is as thin as it is there everywhere: a finger doesn't take hold of it.
---@param theme beat.Theme
---@return boolean
local function isOwn(theme)
	if platform.android or platform.ios then return false end
	if theme.parts.scrollbars ~= nil then return true end
	for _, name in ipairs(IMAGES) do
		if theme.images[name] ~= nil then return true end
	end
	return false
end

--- How wide it is, which what is beside it has to leave to it.
---@param theme beat.Theme
---@param thin number # How wide it is without a skin, before the scale
---@return number
function scrollBar.width(theme, thin)
	if not isOwn(theme) then return theme:px(thin) end
	return theme:px(theme.parts.scrollbars?.width or WIDTH)
end

--- Puts one on what scrolls.
---@param theme beat.Theme
---@param style wonderland.StyleBuilder
---@param thin number
---@param least number # The least its thumb is, before the scale
---@return wonderland.StyleBuilder
function scrollBar.style(theme, style, thin, least)
	if not isOwn(theme) then return style:bar(theme:px(thin), theme:px(least), theme:color("faint")) end
	local width = scrollBar.width(theme, thin)
	return style:bar(width, math.max(theme:px(least), width), UNSEEN, theme.parts.scrollbars?.arrows and width or 0)
end

--- An arrow of whole pixels in the middle of a square.
---@param canvas wonderland.Canvas
---@param x number
---@param y number
---@param size number
---@param isUp boolean
---@param colour string
local function arrow(canvas, x, y, size, isUp, colour)
	local rows = math.max(2, math.floor(size * 0.24 + 0.5))
	local middle, top = x + math.floor(size / 2), y + math.floor((size - rows) / 2)
	for row = 0, rows - 1 do
		local half = isUp and row or rows - 1 - row
		canvas:rect(middle - half, top + row, half * 2 + 1, 1, colour, 0)
	end
end

--- What draws it, made once for a theme.
---@param theme beat.Theme
---@return fun(canvas: wonderland.Canvas)
local function drawOf(theme)
	local track, thumb, up, down = theme:image("scrollTrack"), theme:image("scrollThumb"), theme:image("scrollUp"), theme:image("scrollDown")
	local own = theme.parts.scrollbars?.edge
	local raised = own ~= "flat" and theme:edge("scrollbars", own == "sunken" and "sunken" or "raised") or nil
	local ground, face, ink = theme:color("field"), theme:color("button"), theme:color("buttonText")
	-- A gradient goes across it: from its top to its bottom it would be another one with every length.
	local colours, shine = theme.gradients.button, nil ---@type beat.GradientColour[]?, wonderland.Asset?
	local strip = require("beat.app.services.appearance.theme").strip
	if colours ~= nil and strip ~= nil then
		local across = gradient.lighter(colours, 0)
		gradient.setAcross(across, true)
		shine = strip(theme, across, 1)
	end

	---@param canvas wonderland.Canvas
	---@param x number
	---@param y number
	---@param width number
	---@param height number
	local function key(canvas, x, y, width, height)
		if shine ~= nil then canvas:image(shine, x, y, width, height) else canvas:rect(x, y, width, height, face, 0) end
		if raised ~= nil then edge.box(canvas, raised, x, y, width, height, 0, raised.isSunken) end
	end
	return function(canvas)
		local width, ends = canvas.barWidth, canvas.barEnds
		if width <= 0 then return end
		local x, y, height = canvas.boxX + canvas.boxWidth - width, canvas.boxY, canvas.boxHeight
		if track ~= nil then picture.nine(canvas, track, x, y, width, height) else canvas:rect(x, y, width, height, ground, 0) end
		local top, tall = math.floor(canvas.barTop + 0.5), math.floor(canvas.barThumb + 0.5)
		if thumb ~= nil then
			picture.nine(canvas, thumb, x, top, width, tall)
		else
			key(canvas, x, top, width, tall)
			-- The lines a hand finds it by, where there is room for them.
			if width >= 10 and tall >= width * 1.6 then
				local long, middle = math.floor(width * 0.45), top + math.floor(tall / 2)
				for line = -1, 1 do canvas:rect(x + math.floor((width - long) / 2), middle + line * 3, long, 1, ink, 0) end
			end
		end
		if ends <= 0 then return end
		if up ~= nil then picture.nine(canvas, up, x, y, width, ends) else
			key(canvas, x, y, width, ends)
			arrow(canvas, x, y, width, true, ink)
		end
		local last = y + height - ends
		if down ~= nil then picture.nine(canvas, down, x, last, width, ends) else
			key(canvas, x, last, width, ends)
			arrow(canvas, x, last, width, false, ink)
		end
	end
end

--- Draws the one a skin has over what it is on, which nothing else is to draw on.
---@param theme beat.Theme
---@param element wonderland.Element # With the style from above
---@return wonderland.Element
function scrollBar.draw(theme, element)
	if not isOwn(theme) then return element end
	local cache = theme:cache()
	-- The pictures come in one by one after the skin is on.
	local ready = 0
	for _, name in ipairs(IMAGES) do
		if theme.images[name] ~= nil and theme:image(name) ~= nil then ready = ready + 1 end
	end
	local kept = cache.scrollBar --[[@as { ready: number, draw: fun(canvas: wonderland.Canvas) }?]]
	if kept == nil or kept.ready ~= ready then
		kept = { ready = ready, draw = drawOf(theme) }
		cache.scrollBar = kept
	end
	return element:canvas(kept.draw)
end

return scrollBar
