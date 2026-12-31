-- A picture drawn on a canvas, for what a skin draws itself: whole, or in nine pieces so that its corners stay as they
-- are however large the box is. A canvas of wonderland has shapes of one color only, but what it writes them with takes
-- a picture as well. Each is one texture however many boxes and sizes it is drawn at, and nothing is made in a frame.
local Quads = require("wonderland.util.quad_batch")

local picture = {}

--- A picture and how it is cut.
---@class beat.ui.Picture
---@field texture number
---@field u0 number # Which part of the texture it is
---@field v0 number
---@field u1 number
---@field v1 number
---@field width number # In its own pixels
---@field height number
---@field left number # How much of each side keeps its size
---@field top number
---@field right number
---@field bottom number
---@field scale number # How many pixels of the screen one of its own is
---@field isHollow boolean? # Only its sides are drawn: a frame

local WHITE = Quads.colour(1, 1, 1, 1)
--- As it is.
picture.WHITE = WHITE

--- The color a picture is drawn through, as a canvas keeps it.
---@param r number
---@param g number
---@param b number
---@param a number
---@return number
function picture.tint(r, g, b, a) return Quads.colour(r, g, b, a) end

--- A piece of which nothing shows. It is written all the same, outside of the screen: a frame in which only a canvas is
--- drawn again keeps which quads are of which picture, so how many a picture is may not change.
---@param store wonderland.Canvas.Store
---@param look beat.ui.Picture
local function hidden(store, look)
	local batch = store.batch
	local r = batch.request
	r.left, r.top, r.right, r.bottom = -2, 2, -2, 2
	r.z, r.colour, r.texture, r.uv0, r.uv1 = store.z, 0, look.texture, 0, 0
	r.own, r.blur, r.border, r.spread = 0, 0, 0, 0
	batch:quadFrom()
end

--- Draws a part of a picture over a box, cut off where the canvas is.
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
---@param tint number
---@param most number? # How far to the right it is drawn at most
local function part(canvas, look, fromX, fromY, toX, toY, x, y, width, height, tint, most)
	local store = canvas.store
	if width <= 0 or height <= 0 then return hidden(store, look) end
	local clip = store.clip
	local left, top = store.left + x, store.top + y
	local right, bottom = left + width, top + height
	local limit = clip.right
	if most ~= nil and store.left + most < limit then limit = store.left + most end
	local drawnLeft, drawnTop = math.max(left, clip.left), math.max(top, clip.top)
	local drawnRight, drawnBottom = math.min(right, limit), math.min(bottom, clip.bottom)
	if drawnRight <= drawnLeft or drawnBottom <= drawnTop then return hidden(store, look) end

	local perX, perY = (toX - fromX) / width, (toY - fromY) / height
	local wide, tall = (look.u1 - look.u0) / look.width, (look.v1 - look.v0) / look.height
	local u0, v0 = look.u0 + (fromX + (drawnLeft - left) * perX) * wide, look.v0 + (fromY + (drawnTop - top) * perY) * tall
	local u1, v1 = look.u0 + (toX - (right - drawnRight) * perX) * wide, look.v0 + (toY - (bottom - drawnBottom) * perY) * tall

	local batch = store.batch
	local r = batch.request
	r.left, r.top = drawnLeft / store.halfWidth - 1, 1 - drawnTop / store.halfHeight
	r.right, r.bottom = drawnRight / store.halfWidth - 1, 1 - drawnBottom / store.halfHeight
	r.z, r.colour, r.texture = store.z, tint, look.texture
	r.uv0 = math.floor(u0 * 65535 + 0.5) + math.floor(v0 * 65535 + 0.5) * 65536
	r.uv1 = math.floor(u1 * 65535 + 0.5) + math.floor(v1 * 65535 + 0.5) * 65536
	r.own, r.blur, r.border, r.spread = 0, 0, 0, 0
	batch:quadFrom()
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
---@param tint number? # Default as it is
---@param most number? # How far to the right it is drawn at most: what is filled of a slider
function picture.nine(canvas, look, x, y, width, height, tint, most)
	tint = tint or WHITE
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
