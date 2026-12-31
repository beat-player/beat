-- A picture drawn on a canvas, for what a skin draws itself: whole, or in nine pieces so that its corners stay as they
-- are however large the box is. Each is one texture however many boxes and sizes it is drawn at, and nothing is made in
-- a frame.
local picture = {}

--- A picture and how it is cut. Its size is in its own pixels.
---@class beat.ui.Picture: wonderland.Asset
---@field left number # How much of each side keeps its size
---@field top number
---@field right number
---@field bottom number
---@field scale number # How many pixels of the screen one of its own is
---@field isHollow boolean? # Only its sides are drawn: a frame

-- Which part is drawn, written again for each.
---@type wonderland.UV
local piece = { u0 = 0, v0 = 0, u1 = 1, v1 = 1 }

--- Draws a part of a picture over a box.
---@param canvas wonderland.Canvas
---@param look beat.ui.Picture
---@param fromX number # Which part, in its own pixels
---@param fromY number
---@param toX number
---@param toY number
---@param x number
---@param y number
---@param width number
---@param height number
---@param tint wonderland.Color? # Default as it is
---@param most number? # How far to the right it is drawn at most
local function part(canvas, look, fromX, fromY, toX, toY, x, y, width, height, tint, most)
	if most ~= nil and x + width > most then
		local seen = most - x
		if seen <= 0 then return end
		toX, width = fromX + (toX - fromX) * seen / width, seen
	end
	piece.u0, piece.v0 = fromX / look.width, fromY / look.height
	piece.u1, piece.v1 = toX / look.width, toY / look.height
	canvas:image(look, x, y, width, height, piece, tint)
end
picture.part = part

--- Draws a picture over a box in nine pieces: the corners at their own size, the sides stretched along and the middle
--- both ways.
---@param canvas wonderland.Canvas
---@param look beat.ui.Picture
---@param x number
---@param y number
---@param width number
---@param height number
---@param tint wonderland.Color? # Default as it is
---@param most number? # How far to the right it is drawn at most: what is filled of a slider
function picture.nine(canvas, look, x, y, width, height, tint, most)
	local scale = look.scale
	local left, right, top, bottom = look.left * scale, look.right * scale, look.top * scale, look.bottom * scale
	-- A box smaller than its corners has smaller ones.
	local share = math.min(1, width / math.max(1, left + right), height / math.max(1, top + bottom))
	left, right = math.floor(left * share + 0.5), math.floor(right * share + 0.5)
	top, bottom = math.floor(top * share + 0.5), math.floor(bottom * share + 0.5)
	local innerX, innerY = look.width - look.right, look.height - look.bottom
	local middleX, middleY = width - left - right, height - top - bottom
	part(canvas, look, 0, 0, look.left, look.top, x, y, left, top, tint, most)
	part(canvas, look, look.left, 0, innerX, look.top, x + left, y, middleX, top, tint, most)
	part(canvas, look, innerX, 0, look.width, look.top, x + width - right, y, right, top, tint, most)
	part(canvas, look, 0, look.top, look.left, innerY, x, y + top, left, middleY, tint, most)
	if not look.isHollow then part(canvas, look, look.left, look.top, innerX, innerY, x + left, y + top, middleX, middleY, tint, most) end
	part(canvas, look, innerX, look.top, look.width, innerY, x + width - right, y + top, right, middleY, tint, most)
	part(canvas, look, 0, innerY, look.left, look.height, x, y + height - bottom, left, bottom, tint, most)
	part(canvas, look, look.left, innerY, innerX, look.height, x + left, y + height - bottom, middleX, bottom, tint, most)
	part(canvas, look, innerX, innerY, look.width, look.height, x + width - right, y + height - bottom, right, bottom, tint, most)
end

return picture
