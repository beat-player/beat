-- Words on a canvas, in any font a label can have: the same glyphs, from the same sheets, put where a canvas is. What it
-- takes is what `Canvas:image` does, so it could be a part of that.
local bit = require("bit")

local canvasText = {}

-- A size has a sheet of its own, and a script may grow a word a little with every frame: above this, letters are drawn
-- out of the next larger of a few sizes.
local EXACT, STEP, MOST = 48, 24, 192

---@type table<unknown, table<string, wonderland.font.Font|false>>
local fonts = setmetatable({}, { __mode = "k" })

--- The line in the size it is kept in, and how much smaller it is to be.
---@param app beat.App
---@param family string
---@param weight number
---@param size number
---@param text string
---@param room number?
---@return wonderland.font.Run?
---@return number scale
local function runOf(app, family, weight, size, text, room)
	local manager = app.renderPlugin?.sharedResources?.fontManager
	if manager == nil or size < 1 then return nil, 1 end
	local height = size <= EXACT and math.floor(size + 0.5) or math.min(MOST, math.ceil(size / STEP) * STEP)
	local byKey = fonts[manager]
	if byKey == nil then
		byKey = {}
		fonts[manager] = byKey
	end
	local key = family .. "\0" .. weight .. "\0" .. height
	local font = byKey[key]
	if font == nil then
		font = manager:resolve({ family = family, pixelHeight = height, weight = weight, italic = false }) or false
		byKey[key] = font
	end
	if not font then return nil, 1 end
	local scale = size <= EXACT and 1 or size / height
	return font:getRun(text, room ~= nil and room > 0 and room / scale or nil), scale
end

--- How much room a line takes.
---@param app beat.App
---@param family string
---@param weight number
---@param size number
---@param text string
---@return number width
---@return number height
function canvasText.measure(app, family, weight, size, text)
	local run, scale = runOf(app, family, weight, size, text, nil)
	if run == nil then return #text * size * 0.55, size * 1.3 end
	return run.width * scale, run.height * scale
end

---@param canvas wonderland.Canvas
---@param app beat.App
---@param family string
---@param weight number
---@param text string
---@param x number # Its left edge, its middle or its right edge, as `align` says
---@param y number # Its top
---@param size number
---@param color number # As a frame has it, red lowest
---@param align number # 0, 1 or 2
---@param room number? # What is wider ends in three dots
function canvasText.draw(canvas, app, family, weight, text, x, y, size, color, align, room)
	local run, scale = runOf(app, family, weight, size, text, room)
	local glyphs, lines = run?.glyphs, run?.lines
	if run == nil or glyphs == nil or lines == nil then return end
	local store = canvas.store
	local clip, batch, halfWidth, halfHeight = store.clip, store.batch, store.halfWidth, store.halfHeight
	local request, isWhole = batch.request, scale == 1
	request.z, request.colour, request.blur, request.border, request.spread = store.z, color, 0, 0, 0
	for line = 0, run.lineCount - 1 do
		local own = assert(lines[line])
		local from = store.left + x - own.width * scale * align / 2
		for at = own.first, own.first + own.count - 1 do
			local glyph = assert(glyphs[at])
			if glyph.width > 0 then
				local left, top = from + glyph.x * scale, store.top + y + glyph.y * scale
				if isWhole then left, top = math.floor(left + 0.5), math.floor(top + 0.5) end
				local wide, tall = glyph.width * scale, glyph.height * scale
				local right, bottom = left + wide, top + tall
				local l, t, r, b = math.max(left, clip.left), math.max(top, clip.top), math.min(right, clip.right), math.min(bottom, clip.bottom)
				if r > l and b > t then
					request.left, request.top = l / halfWidth - 1, 1 - t / halfHeight
					request.right, request.bottom = r / halfWidth - 1, 1 - b / halfHeight
					request.texture, request.own = glyph.texture, glyph.own
					if l == left and t == top and r == right and b == bottom then
						request.uv0, request.uv1 = glyph.uv0, glyph.uv1
					else
						-- The same share of its picture is cut off.
						local uv0, uv1 = glyph.uv0 % 4294967296, glyph.uv1 % 4294967296
						local u0, v0 = uv0 % 65536, math.floor(uv0 / 65536)
						local across, down = (uv1 % 65536 - u0) / wide, (math.floor(uv1 / 65536) - v0) / tall
						request.uv0 = bit.tobit(math.floor(u0 + (l - left) * across + 0.5) + math.floor(v0 + (t - top) * down + 0.5) * 65536)
						request.uv1 = bit.tobit(math.floor(u0 + (r - left) * across + 0.5) + math.floor(v0 + (b - top) * down + 0.5) * 65536)
					end
					batch:quadFrom()
				end
			end
		end
	end
	batch.hasImages = true
end

return canvasText
