-- The light and the dark side of a box that stands out of what is around it, or is set into it: a line along each
-- side, which goes around the corners of a round one. A skin can have a picture there instead, which is the whole box.
local picture = require("beat-ui.picture")

local edge = {}

---@class beat.ui.Edge
---@field light wonderland.Color
---@field dark wonderland.Color
---@field isSunken boolean
---@field width number # Of the lines, in pixels
---@field picture beat.ui.Picture? # What the box is drawn with instead
---@field pressed beat.ui.Picture? # And while it is held
---@field tint wonderland.Color? # The color those are drawn through
---@field draw fun(canvas: wonderland.Canvas): unknown? # Draws it around the element that is given it

local mixed = { r = 0, g = 0, b = 0, a = 0 }

--- Draws one around a box.
---@param canvas wonderland.Canvas
---@param look beat.ui.Edge
---@param x number
---@param y number
---@param width number
---@param height number
---@param radius number
---@param isSunken boolean
function edge.box(canvas, look, x, y, width, height, radius, isSunken)
	local drawn = look.picture
	if drawn ~= nil then
		picture.nine(canvas, isSunken and look.pressed or drawn, x, y, width, height, look.tint)
		return
	end
	local first, last = look.light, look.dark
	if isSunken then first, last = last, first end
	local line = look.width
	radius = math.max(0, math.min(radius, width / 2, height / 2))
	if width - radius * 2 > 0 then
		canvas:rect(x + radius, y, width - radius * 2, line, first, 0)
		canvas:rect(x + radius, y + height - line, width - radius * 2, line, last, 0)
	end
	local tall = height - radius * 2 - (radius == 0 and line * 2 or 0)
	if tall > 0 then
		local top = y + (radius == 0 and line or radius)
		canvas:rect(x, top, line, tall, first, 0)
		canvas:rect(x + width - line, top, line, tall, last, 0)
	end
	if radius < 1 then return end
	-- Each corner in short lines, from the one color to the other on the two that lie between them.
	local steps = math.max(2, math.ceil(radius / 2))
	local inner = radius - line / 2
	for corner = 0, 3 do
		local centreX = (corner == 0 or corner == 3) and x + width - radius or x + radius
		local centreY = corner < 2 and y + height - radius or y + radius
		for step = 0, steps - 1 do
			local from, to = (corner + step / steps) * math.pi / 2, (corner + (step + 1) / steps) * math.pi / 2
			local middle = (from + to) / 2
			local share = math.max(0, math.min(1, (math.cos(middle) + math.sin(middle)) * 0.7 + 0.5))
			mixed.r, mixed.g = first.r + (last.r - first.r) * share, first.g + (last.g - first.g) * share
			mixed.b, mixed.a = first.b + (last.b - first.b) * share, first.a + (last.a - first.a) * share
			canvas:line(centreX + math.cos(from) * inner, centreY + math.sin(from) * inner,
				centreX + math.cos(to) * inner, centreY + math.sin(to) * inner, line, mixed)
		end
	end
end

---@param light wonderland.Color
---@param dark wonderland.Color
---@param isSunken boolean
---@param width number
---@return beat.ui.Edge
function edge.new(light, dark, isSunken, width)
	---@type beat.ui.Edge
	local look = { light = light, dark = dark, isSunken = isSunken, width = width, draw = function(_canvas) end }
	look.draw = function(canvas)
		edge.box(canvas, look, canvas.boxX, canvas.boxY, canvas.boxWidth, canvas.boxHeight, canvas.boxRadius, isSunken)
	end
	return look
end

--- Gives a box its edge, where the theme has one for it.
---@param element wonderland.Element
---@param look beat.ui.Edge?
---@return wonderland.Element
function edge.attach(element, look)
	return look ~= nil and element:canvas(look.draw) or element
end

return edge
