-- A color said in terms of another one. A theme can write any of its colors as something to start from
-- and how far to go from there:
--
--   "#1b1e24"             a color
--   "album -85"           the cover's color, 85% of the way to black
--   "accent +20 @40"      the accent, 20% of the way to white, 40% opaque
--   "album -60 bass+25"   and up to 25% further towards white as the bass hits
--
-- What moves one is called a signal: a number from nought to one that beat, or a plugin, keeps by name.
local tone = {}

---@class beat.Tone
---@field base string # "album", "accent" or a color
---@field shift number # Towards white, or black below nought, in hundredths
---@field alpha number? # How opaque, in hundredths; as much as the base is when it does not say
---@field signals { name: string, amount: number }[]

---@param text string
---@return string?
local function hexOf(text)
	local digits = text:match("^#(%x+)$")
	if digits == nil then return nil end
	if #digits == 3 or #digits == 4 then digits = digits:gsub("%x", "%0%0") end
	return (#digits == 6 or #digits == 8) and "#" .. digits:lower() or nil
end

---@param text string
---@return beat.Tone?
local function read(text)
	local made = nil ---@type beat.Tone?
	for word in text:gmatch("%S+") do
		if made == nil then
			local base = (word == "album" or word == "accent") and word or hexOf(word)
			if base == nil then return nil end
			made = { base = base, shift = 0, signals = {} }
		else
			local number = tonumber(word:match("^[+-]%d+%.?%d*$"))
			local alpha = tonumber(word:match("^@(%d+%.?%d*)$"))
			local name, amount = word:match("^([%a][%w_:%-]-)([+-]%d+%.?%d*)$")
			if number ~= nil then
				made.shift = math.max(-100, math.min(100, number))
			elseif alpha ~= nil then
				made.alpha = math.max(0, math.min(100, alpha))
			elseif name ~= nil then
				made.signals[#made.signals + 1] = { name = name, amount = math.max(-100, math.min(100, assert(tonumber(amount)))) }
			else
				return nil
			end
		end
	end
	return made
end

-- What was read, by what it was read from: there are as many as there are colors in the themes.
---@type table<string, beat.Tone|false>
local known = {}

---@param text unknown
---@return beat.Tone? # Nothing where it is not one
function tone.parse(text)
	if type(text) ~= "string" then return nil end
	local kept = known[text]
	if kept == nil then
		kept = read(text) or false
		known[text] = kept
	end
	return kept or nil
end

--- Whether it is a color by itself, that nothing changes.
---@param made beat.Tone
---@return boolean
function tone.plain(made)
	return made.base:byte() == 35 and made.shift == 0 and #made.signals == 0
end

---@param made beat.Tone
---@return string
function tone.write(made)
	local text = made.base
	local shift = math.floor(made.shift + 0.5)
	if shift ~= 0 then text = text .. (" %+d"):format(shift) end
	for _, signal in ipairs(made.signals) do text = text .. (" %s%+d"):format(signal.name, math.floor(signal.amount + 0.5)) end
	if made.alpha ~= nil then text = text .. (" @%d"):format(math.floor(made.alpha + 0.5)) end
	return text
end

--- A color moved towards white, or towards black.
---@param colour string
---@param shift number # From -100 to 100
---@param alpha number? # In hundredths
---@return string
function tone.shifted(colour, shift, alpha)
	local r = tonumber(colour:sub(2, 3), 16) or 0
	local g = tonumber(colour:sub(4, 5), 16) or 0
	local b = tonumber(colour:sub(6, 7), 16) or 0
	local toward, share = shift > 0 and 255 or 0, math.min(1, math.abs(shift) / 100)
	local made = ("#%02x%02x%02x"):format(
		math.floor(r + (toward - r) * share + 0.5),
		math.floor(g + (toward - g) * share + 0.5),
		math.floor(b + (toward - b) * share + 0.5)
	)
	if alpha ~= nil then return made .. ("%02x"):format(math.floor(alpha * 2.55 + 0.5)) end
	return made .. colour:sub(8, 9)
end

--- The color it comes to.
---@param made beat.Tone
---@param album string
---@param accent string
---@param signals table<string, number>? # At rest without them
---@return string
function tone.colour(made, album, accent, signals)
	local base = made.base == "album" and album or made.base == "accent" and accent or made.base
	local shift = made.shift
	if signals ~= nil then
		for _, signal in ipairs(made.signals) do shift = shift + signal.amount * (signals[signal.name] or 0) end
	end
	return tone.shifted(base, math.max(-100, math.min(100, shift)), made.alpha)
end

return tone
