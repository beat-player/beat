-- A color that goes from one to another, from the top of what it fills to its bottom, or across it. A theme writes it as the colors
-- on the way, each one that `tone.lua` can read, with where it is reached if they are not evenly apart:
--
--   "#4a5568 > #1b1e24"
--   "accent +35 > accent +10 50% > accent -15 50% > accent"     a hard edge in the middle, as glass has
--   "across #3a4560 > #0a0e1a"     from the left to the right
local tone = require("beat.app.services.appearance.tone")

local gradient = {}

-- Which ones go from left to right rather than from top to bottom.
---@type table<beat.GradientStop[] | beat.GradientColour[], true?>
local across = setmetatable({}, { __mode = "k" })

---@param list beat.GradientStop[] | beat.GradientColour[]
---@return boolean
function gradient.isAcross(list) return across[list] == true end

---@param list beat.GradientStop[] | beat.GradientColour[]
---@param isAcross boolean
function gradient.setAcross(list, isAcross) across[list] = isAcross or nil end

--- More than this is a picture.
gradient.MOST = 6

---@class beat.GradientStop
---@field tone beat.Tone
---@field at number # From 0 to 1

---@class beat.GradientColour
---@field r number # From 0 to 255, as the others
---@field g number
---@field b number
---@field a number
---@field at number

---@param text unknown
---@return beat.GradientStop[]? # Nil where it is not one
function gradient.parse(text)
	if type(text) ~= "string" or not text:find(">", 1, true) then return nil end
	local stops, places = {}, {} ---@type beat.GradientStop[], table<number, number>
	local rest = text:match("^%s*across%s+(.*)$")
	if rest ~= nil then text = rest end
	for part in (text .. ">"):gmatch("([^>]*)>") do
		local place = tonumber(part:match("(%d+%.?%d*)%%"))
		local made = tone.parse((part:gsub("%d+%.?%d*%%", "")))
		if made == nil or #stops == gradient.MOST then return nil end
		stops[#stops + 1] = { tone = made, at = 0 }
		if place ~= nil then places[#stops] = math.min(1, place / 100) end
	end
	-- Those that do not say where they are lie evenly between those that do.
	places[1], places[#stops] = places[1] or 0, places[#stops] or 1
	local last = 1
	for index = 1, #stops do
		local place = places[index]
		if place ~= nil then
			local from = assert(places[last])
			place = math.max(from, place)
			places[index] = place
			for between = last, index do
				assert(stops[between]).at = index == last and place or from + (place - from) * (between - last) / (index - last)
			end
			last = index
		end
	end
	gradient.setAcross(stops, rest ~= nil)
	return stops
end

---@param stops beat.GradientStop[]
---@return string
function gradient.write(stops)
	local parts = {} ---@type string[]
	for index, stop in ipairs(stops) do
		local isEven = math.abs(stop.at - (index - 1) / (#stops - 1)) < 0.005
		parts[index] = tone.write(stop.tone) .. (isEven and "" or (" %d%%"):format(math.floor(stop.at * 100 + 0.5)))
	end
	return (gradient.isAcross(stops) and "across " or "") .. table.concat(parts, " > ")
end

---@param stops beat.GradientStop[]
---@param album string
---@param accent string
---@return beat.GradientColour[]
function gradient.colours(stops, album, accent)
	local list = {} ---@type beat.GradientColour[]
	for index, stop in ipairs(stops) do
		local colour = tone.colour(stop.tone, album, accent)
		---@param from number
		---@param other number
		local function channel(from, other) return tonumber(colour:sub(from, from + 1), 16) or other end
		list[index] = { r = channel(2, 0), g = channel(4, 0), b = channel(6, 0), a = channel(8, 255), at = stop.at }
	end
	gradient.setAcross(list, gradient.isAcross(stops))
	return list
end

--- The color at one place on the way.
---@param colours beat.GradientColour[]
---@param at number
---@return number r
---@return number g
---@return number b
---@return number a
function gradient.colourAt(colours, at)
	local before = assert(colours[1])
	for index = 2, #colours do
		local after = assert(colours[index])
		if at < after.at then
			local room = after.at - before.at
			local share = room > 0 and math.max(0, at - before.at) / room or 0
			return before.r + (after.r - before.r) * share, before.g + (after.g - before.g) * share, before.b + (after.b - before.b) * share, before.a + (after.a - before.a) * share
		end
		before = after
	end
	return before.r, before.g, before.b, before.a
end

--- The one color that says most of it, where there can only be one: what is written on it has to be read there.
---@param colours beat.GradientColour[]
---@return string
function gradient.average(colours)
	local r, g, b, a = 0, 0, 0, 0
	for index = 1, 16 do
		local red, green, blue, alpha = gradient.colourAt(colours, (index - 0.5) / 16)
		r, g, b, a = r + red / 16, g + green / 16, b + blue / 16, a + alpha / 16
	end
	return ("#%02x%02x%02x%02x"):format(math.floor(r + 0.5), math.floor(g + 0.5), math.floor(b + 0.5), math.floor(a + 0.5))
end

--- The same one, lighter: what a button is under the pointer.
---@param colours beat.GradientColour[]
---@param share number # From 0 to 1
---@return beat.GradientColour[]
function gradient.lighter(colours, share)
	local list = {} ---@type beat.GradientColour[]
	for index, colour in ipairs(colours) do
		list[index] = { r = colour.r + (255 - colour.r) * share, g = colour.g + (255 - colour.g) * share, b = colour.b + (255 - colour.b) * share, a = colour.a, at = colour.at }
	end
	gradient.setAcross(list, gradient.isAcross(colours))
	return list
end

--- One color all the way.
---@param colour string
---@return beat.GradientColour[]
function gradient.solid(colour)
	return gradient.colours({ { tone = assert(tone.parse(colour)), at = 0 }, { tone = assert(tone.parse(colour)), at = 1 } }, "", "")
end

---@param base beat.Tone
---@param by number
---@param at number
---@return beat.GradientStop
local function moved(base, by, at)
	return { tone = { base = base.base, shift = math.max(-100, math.min(100, base.shift + by)), alpha = base.alpha }, at = at }
end

--- What a color becomes when it is made into one: lighter at the top, or with the edge that light has on glass.
---@param base beat.Tone
---@param kind "smooth"|"glossy"
---@return beat.GradientStop[]
function gradient.from(base, kind)
	if kind == "smooth" then return { moved(base, 14, 0), moved(base, -20, 1) } end
	return { moved(base, 40, 0), moved(base, 16, 0.5), moved(base, -14, 0.5), moved(base, 8, 1) }
end

return gradient
