-- Text as search compares it: lowercase, accents taken off Latin letters, punctuation turned into
-- single spaces and apostrophes dropped, so "Beyoncé", "BEYONCE" and "beyonce" are one word, and
-- "Don't" and "dont" are too. Letters of other scripts are kept as they are written.
--
-- A fold walks the bytes once into one reused C buffer and makes one string at the end: no
-- per-character strings, no patterns. A string.buffer standing in for that buffer is a C method
-- call per character, and a loop carrying those does not close as a trace -- it returns to its
-- caller and the compiler gives it up. The tables below are filled once when the file loads.
local ffi = require("ffi")

local byte = string.byte

local fold = {}

-- What an ASCII byte becomes: the byte to write, SPACE for a separator, or DROP for nothing. The
-- codes are numbers, so a fold writes them rather than copying a one-character string each.
local SPACE, DROP = -1, -2
---@type table<number, number>
local asciiFold = {}
for code = 0, 127 do asciiFold[code] = SPACE end
for code = 48, 57 do asciiFold[code] = code end -- 0-9
for code = 97, 122 do asciiFold[code] = code end -- a-z
for code = 65, 90 do asciiFold[code] = code + 32 end -- A-Z
asciiFold[39] = DROP -- ' is inside a word, not between two

-- Accented Latin letters and the letter each one is typed as, one character per code point from
-- the start of a range; "_" marks a code point with no plain letter, and the few that fold to two
-- letters are set after.
---@type { [1]: integer, [2]: string }[]
local RANGES = {
	-- U+00C0: Latin-1 Supplement capitals and small letters.
	{ 0x00C0, "aaaaaa_ceeeeiiiidnooooo ouuuuy_saaaaaa_ceeeeiiiidnooooo ouuuuy_y" },
	-- U+0100: Latin Extended-A.
	{ 0x0100, "aaaaaaccccccccddddeeeeeeeeeegggggggghhhhiiiiiiiiii__jjkkkllllllllllnnnnnnnnnoooooo__rrrrrrsssssssstttttt"
		.. "uuuuuuuuuuuuwwyyyzzzzzzs" },
	-- U+01CD: the caron vowels of Latin Extended-B.
	{ 0x01CD, "aaiioouuuuuuuuuu" },
}
local TWO_LETTERS = {
	[0x00C6] = "ae", [0x00E6] = "ae", [0x00DE] = "th", [0x00FE] = "th", [0x00DF] = "ss",
	[0x0132] = "ij", [0x0133] = "ij", [0x0152] = "oe", [0x0153] = "oe"
}
-- Quotes, dashes and spaces from outside ASCII, which a title copied from the web carries.
local SEPARATORS = { 0x00A0, 0x2010, 0x2011, 0x2012, 0x2013, 0x2014, 0x2015, 0x201C, 0x201D, 0x2026 }
local DROPPED = { 0x2018, 0x2019, 0x02BC }

---@type table<number, number|string>
local codeFold = {}
for _, range in ipairs(RANGES) do
	local first, letters = range[1], range[2]
	for at = 1, #letters do
		local letter = letters:sub(at, at)
		if letter == " " then
			codeFold[first + at - 1] = SPACE
		elseif letter ~= "_" then
			codeFold[first + at - 1] = byte(letter)
		end
	end
end
for code, letters in pairs(TWO_LETTERS) do codeFold[code] = letters end
for _, code in ipairs(SEPARATORS) do codeFold[code] = SPACE end
for _, code in ipairs(DROPPED) do codeFold[code] = DROP end

-- The bytes of the fold being made, handed out again for every call. Folding never makes a text
-- longer than it was: a letter that stands for two is written from a two-byte code point.
local out = ffi.new("uint8_t[?]", 512)
local outSize = 512

--- One character outside ASCII: the folded result -- a byte, SPACE, DROP or a two-letter string --
--- and the number of bytes it took. A byte whose code point has no plain letter is kept as it is.
---@param value string
---@param at number
---@param b number
---@return number|string|nil result
---@return number width
local function nonAscii(value, at, b)
	-- A UTF-8 lead byte says how many bytes the character takes; a stray continuation byte is kept
	-- as one, so text that is not valid UTF-8 still folds to something searchable.
	local width = b >= 0xF0 and 4 or b >= 0xE0 and 3 or b >= 0xC0 and 2 or 1
	local code
	if width == 2 then
		code = (b - 0xC0) * 64 + (byte(value, at + 1) or 0x80) - 0x80
	elseif width == 3 then
		code = ((b - 0xE0) * 64 + (byte(value, at + 1) or 0x80) - 0x80) * 64 + (byte(value, at + 2) or 0x80) - 0x80
	end
	local mapped = code ~= nil and codeFold[code] or nil
	if mapped ~= nil then return mapped, width end
	return value:sub(at, at + width - 1), width
end

--- `value` folded for search, with single spaces between words and none at either end.
---@param value string?
---@return string
function fold.text(value)
	if value == nil or value == "" then return "" end
	local length = #value
	local buf = out
	if length + 4 > outSize then
		outSize = length + 4
		out = ffi.new("uint8_t[?]", outSize)
		buf = out
	end
	local wrote, owed = false, false
	local at, n = 1, 0
	while at <= length do
		local b = byte(value, at)
		if b < 0x80 then
			local result = asciiFold[b]
			if result == SPACE then
				owed = wrote
			elseif result ~= DROP then
				if owed then
					buf[n] = 32
					n = n + 1
					owed = false
				end
				buf[n] = result
				n = n + 1
				wrote = true
			end
			at = at + 1
		else
			local result, width = nonAscii(value, at, b)
			if result == SPACE then
				owed = wrote
			elseif result ~= DROP then
				if owed then
					buf[n] = 32
					n = n + 1
					owed = false
				end
				if type(result) == "number" then
					buf[n] = result
					n = n + 1
				else
					local letters = result --[[@as string]]
					local size = #letters
					buf[n] = byte(letters, 1)
					if size > 1 then
						buf[n + 1] = byte(letters, 2)
						if size > 2 then
							buf[n + 2] = byte(letters, 3)
							if size > 3 then buf[n + 3] = byte(letters, 4) end
						end
					end
					n = n + size
				end
				wrote = true
			end
			at = at + width
		end
	end
	return ffi.string(buf, n)
end

return fold
