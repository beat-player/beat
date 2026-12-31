-- What words sound like, roughly, and how far two of those are apart. A small speech model writes "death punk" for Daft
-- Punk: the letters are wrong, but it sounds almost the same.
local fold = require("beat.music.search_fold")

local sound = {}

---@type table<number, string>
local ONES = { [0] = "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven",
	"twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen" }
---@type table<number, string>
local TENS = { [2] = "twenty", [3] = "thirty", [4] = "forty", [5] = "fifty", [6] = "sixty", [7] = "seventy", [8] = "eighty", [9] = "ninety" }

--- A number as it is said.
---@param value number # A whole one, not negative
---@return string
function sound.number(value)
	if value < 20 then return ONES[value] or "" end
	if value < 100 then
		local rest = value % 10
		return assert(TENS[math.floor(value / 10)]) .. (rest > 0 and " " .. assert(ONES[rest]) or "")
	end
	-- Years: nineteen ninety nine, two thousand one.
	if value >= 1100 and value < 2100 and math.floor(value / 100) ~= 20 or value >= 2010 and value < 2100 then
		local rest = value % 100
		local last = rest == 0 and "hundred" or rest < 10 and "oh " .. assert(ONES[rest]) or sound.number(rest)
		return sound.number(math.floor(value / 100)) .. " " .. last
	end
	if value < 1000 then
		local rest = value % 100
		return assert(ONES[math.floor(value / 100)]) .. " hundred" .. (rest > 0 and " " .. sound.number(rest) or "")
	end
	if value < 1000000 then
		local rest = value % 1000
		return sound.number(math.floor(value / 1000)) .. " thousand" .. (rest > 0 and " " .. sound.number(rest) or "")
	end
	return (tostring(value):gsub("%d", |digit| -> assert(ONES[tonumber(digit)]) .. " "))
end

--- Plain words: no accents, no punctuation, and numbers written out.
---@param text string
---@return string
function sound.words(text)
	text = text:gsub("&", " and "):gsub("%+", " plus "):gsub("'", ""):gsub("\226\128\153", "")
	-- What stands for a letter in a name: Deadmau5, A$AP, Ke$ha, P!nk.
	text = text:gsub("(%a)5%f[%W]", "%1s"):gsub("%$", "s"):gsub("(%a)!(%a)", "%1i%2")
	text = fold.text(text):lower()
	text = text:gsub("%d+", |digits| -> " " .. sound.number(assert(tonumber(digits))) .. " ")
	return (text:gsub("[^a-z ]", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

-- In this order: what is made by one is read by the next. Upper case is done.
---@type string[][]
local SAME = {
	{ "tch", "C" }, { "sch", "sk" }, { "ph", "f" }, { "gh", "g" }, { "ck", "k" }, { "cs", "ks" }, { "qu", "kw" }, { "q", "k" },
	{ "x", "ks" }, { "wh", "w" }, { "kn", "n" }, { "wr", "r" }, { "dge", "j" }, { "ce", "se" }, { "ci", "si" }, { "cy", "si" },
	{ "ch", "C" }, { "c", "k" }, { "z", "s" }, { "ee", "i" }, { "ea", "i" }, { "ie", "i" }, { "ey", "i" }, { "ay", "e" },
	{ "ai", "e" }, { "y", "i" }, { "oo", "u" }, { "ou", "u" }, { "ow", "u" }, { "au", "o" }, { "aw", "o" }, { "dt", "t" }
}

--- What the words sound like, with a letter for each sound. Where one word ends does not matter.
---@param words string # From `sound.words`
---@return string
function sound.key(words)
	local key = words:gsub(" ", "")
	for _, pair in ipairs(SAME) do key = key:gsub(assert(pair[1]), assert(pair[2])) end
	return (key:gsub("(.)%1+", "%1"))
end

-- How much it costs to leave a sound out, and to say another one instead. Vowels are heard worst.
local VOWEL_COST, CONSONANT_COST, OTHER_VOWEL, ALIKE = 0.5, 1, 0.4, 0.5
local MAX_KEY = 64

local ffi = require("ffi")
local cost = ffi.new("float[128]")
local change = ffi.new("float[128][128]")
for a = 0, 127 do
	local isVowel = a > 0 and ("aeiou"):find(string.char(a), 1, true) ~= nil
	cost[a] = isVowel and VOWEL_COST or CONSONANT_COST
	for b = 0, 127 do
		local both = isVowel and b > 0 and ("aeiou"):find(string.char(b), 1, true) ~= nil
		change[a][b] = a == b and 0 or both and OTHER_VOWEL or 1
	end
end
for pair in ("bp dt gk vf mn sj jC lr bv td Cs"):gmatch("%S+") do
	local a, b = pair:byte(1, 2)
	change[a][b], change[b][a] = ALIKE, ALIKE
end

--- How much there is to get wrong.
---@param key string
---@return number
function sound.weight(key)
	local sum = 0
	for at = 1, math.min(#key, MAX_KEY) do sum += cost[key:byte(at) % 128] end
	return sum
end

---@class beat.voice.Table # How far the start of a key is from each start of what was heard; a row for each letter of it
---@field rows ffi.cdata*
---@field heard ffi.cdata*
---@field length number

---@return beat.voice.Table
function sound.table()
	return { rows = ffi.new("float[?][65]", MAX_KEY * 3 + 1), heard = ffi.new("uint8_t[65]"), length = 0 }
end

---@param into beat.voice.Table
---@param key string
function sound.hear(into, key)
	local length = math.min(#key, MAX_KEY)
	into.length = length
	local rows, heard = into.rows, into.heard
	rows[0][0] = 0
	for at = 1, length do
		heard[at] = key:byte(at) % 128
		rows[0][at] = rows[0][at - 1] + cost[heard[at]]
	end
end

--- Goes on from a row with more letters, and answers the row it got to.
---@param into beat.voice.Table
---@param row number
---@param key string
---@param from number # The first letter of the key which is new
---@return number row
function sound.extend(into, row, key, from)
	local rows, heard, length = into.rows, into.heard, into.length
	for at = from, math.min(#key, MAX_KEY) do
		local letter = key:byte(at) % 128
		local gone, costs = cost[letter], change[letter]
		local last, now = rows[row], rows[row + 1]
		local left = last[0] + gone
		now[0] = left
		for column = 1, length do
			local best = last[column - 1] + costs[heard[column]]
			local without = last[column] + gone
			if without < best then best = without end
			left += cost[heard[column]]
			if left < best then best = left end
			now[column] = best
			left = best
		end
		row += 1
	end
	return row
end

local pairTable = sound.table()

--- How far two keys are apart.
---@param a string
---@param b string
---@return number
function sound.distance(a, b)
	sound.hear(pairTable, a)
	return pairTable.rows[sound.extend(pairTable, 0, b, 1)][pairTable.length]
end

return sound
