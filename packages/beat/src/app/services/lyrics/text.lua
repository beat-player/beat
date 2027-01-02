-- The words of a song, and when each of them is sung. They are written as an `.lrc` file has them: a time before every
-- line, and one before every word where that is known too. Without any times they are only lines.
local utf8 = require("utf8")

local lyricsText = {}

-- A rest that is at least this long is shown as one.
local REST = 5
-- How long the last line is sung.
local LAST = 8

---@class beat.LyricsWord
---@field at number
---@field text string # With the space after it
---@field ends number?

---@class beat.LyricsLine
---@field at number # In seconds; nought where nobody knows
---@field ends number
---@field text string # Nothing for a rest, or for the room between two verses
---@field words beat.LyricsWord[]?

---@class beat.Lyrics
---@field lines beat.LyricsLine[]
---@field isSynced boolean
---@field hasWords boolean

---@param minutes string
---@param seconds string
---@return number
local function timeOf(minutes, seconds) return (tonumber(minutes) or 0) * 60 + (tonumber((seconds:gsub(":", "."))) or 0) end

---@param text string
---@return string
local function trimmed(text) return (text:gsub("^%s+", ""):gsub("%s+$", "")) end

--- The words of a line that has a time before each.
---@param said string
---@param from number # When the line starts
---@return beat.LyricsWord[]? words
---@return string text
---@return number? ends
local function wordsOf(said, from)
	if not said:find("<%d+:%d") then return nil, trimmed(said), nil end
	local words, text, ends = {}, "", nil ---@type beat.LyricsWord[], string, number?
	-- What is before the first time starts with the line.
	local lead = said:match("^([^<]*)<") or ""
	if lead:find("%S") then words[1] = { at = from, text = lead } end
	for minutes, seconds, word in said:gmatch("<(%d+):([%d%.:]+)>([^<]*)") do
		local at = timeOf(minutes, seconds)
		local last = words[#words]
		if last ~= nil and last.ends == nil then last.ends = at end
		if word:find("%S") then words[#words + 1] = { at = at, text = word } else ends = at end
	end
	if words[1] == nil then return nil, "", ends end
	local head, tail = words[1], assert(words[#words])
	head.text = head.text:gsub("^%s+", "")
	tail.text = tail.text:gsub("%s+$", "")
	for _, word in ipairs(words) do text ..= word.text end
	return words, text, ends
end

--- Rests are lines of their own, and short ones none.
---@param lines beat.LyricsLine[]
---@return beat.LyricsLine[]
local function rested(lines)
	local made = {} ---@type beat.LyricsLine[]
	local first = lines[1]
	if first ~= nil and first.text ~= "" and first.at >= REST then made[1] = { at = 0, ends = first.at, text = "" } end
	for at, line in ipairs(lines) do
		local following = lines[at + 1]
		local last = line.words?.[#(line.words or {})]
		local own = last?.ends
		line.ends = own ~= nil and (following == nil or own <= following.at) and own or following ~= nil and following.at or line.at + LAST
		if line.text ~= "" then
			made[#made + 1] = line
			if last ~= nil and last.ends == nil then last.ends = line.ends end
			if following ~= nil and following.text ~= "" and following.at - line.ends >= REST then made[#made + 1] = { at = line.ends, ends = following.at, text = "" } end
		elseif following ~= nil and line.ends - line.at >= REST then
			made[#made + 1] = line
		end
	end
	return made
end

--- Reads either kind.
---@param raw string
---@return beat.Lyrics
function lyricsText.parse(raw)
	raw = raw:gsub("^\239\187\191", ""):gsub("\r\n?", "\n")
	local timed, plain, shift, hasWords = {}, {}, 0, false ---@type beat.LyricsLine[], beat.LyricsLine[], number, boolean
	for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
		local times, rest = {}, line ---@type number[], string
		while true do
			local minutes, seconds, after = rest:match("^%s*%[(%d+):([%d%.:]+)%](.*)$")
			if minutes == nil then break end
			times[#times + 1], rest = timeOf(minutes, seconds), after
		end
		if times[1] ~= nil then
			for _, at in ipairs(times) do
				local words, text, ends = wordsOf(rest, at)
				hasWords = hasWords or words ~= nil
				if words ~= nil and ends ~= nil then assert(words[#words]).ends = ends end
				timed[#timed + 1] = { at = at, ends = at, text = text, words = words }
			end
		else
			local offset = line:match("^%s*%[offset:%s*([%+%-]?%d+)%s*%]")
			-- One that is greater has them sooner.
			if offset ~= nil then shift = -(tonumber(offset) or 0) / 1000 end
			if not line:find("^%s*%[%a+:.*%]%s*$") then
				local text = trimmed(line)
				if text ~= "" or plain[1] ~= nil and plain[#plain].text ~= "" then plain[#plain + 1] = { at = 0, ends = 0, text = text } end
			end
		end
	end
	if timed[1] == nil then
		if plain[1] ~= nil and plain[#plain].text == "" then plain[#plain] = nil end
		return { lines = plain, isSynced = false, hasWords = false }
	end
	local order = {} ---@type table<beat.LyricsLine, number>
	for at, line in ipairs(timed) do
		order[line] = at
		line.at = math.max(0, line.at + shift)
		for _, word in ipairs(line.words or {}) do
			word.at = math.max(0, word.at + shift)
			if word.ends ~= nil then word.ends = math.max(0, word.ends + shift) end
		end
	end
	table.sort(timed, function(one, other)
		if one.at ~= other.at then return one.at < other.at end
		return assert(order[one]) < assert(order[other])
	end)
	return { lines = rested(timed), isSynced = true, hasWords = hasWords }
end

---@param open string
---@param seconds number
---@param close string
---@return string
local function stamp(open, seconds, close)
	local thousandths = math.floor(seconds * 1000 + 0.5)
	return ("%s%02d:%02d.%03d%s"):format(open, math.floor(thousandths / 60000), math.floor(thousandths / 1000) % 60, thousandths % 1000, close)
end

--- Writes those that have times.
---@param lines beat.LyricsLine[]
---@return string
function lyricsText.write(lines)
	local made = {} ---@type string[]
	for at, line in ipairs(lines) do
		local words = line.words
		if words == nil then
			made[at] = stamp("[", line.at, "]") .. line.text
		else
			local parts = { stamp("[", line.at, "]") } ---@type string[]
			for _, word in ipairs(words) do parts[#parts + 1] = stamp("<", word.at, ">") .. word.text end
			local ends = words[#words]?.ends
			if ends ~= nil then parts[#parts + 1] = stamp("<", ends, ">") end
			made[at] = table.concat(parts)
		end
	end
	return table.concat(made, "\n")
end

local ESCAPES = { n = "\n", t = "\t", r = "", ["0"] = "", ['"'] = '"', ["\\"] = "\\", ["/"] = "/", [" "] = " " } ---@type table<string, string?>

--- A value of YAML that is on one line.
---@param said string
---@return string? # Nothing for one that goes on
local function scalar(said)
	local first = said:sub(1, 1)
	if first == "'" then
		local inside = said:match("^'(.*)'%s*$")
		return inside ~= nil and (inside:gsub("''", "'")) or nil
	elseif first == '"' then
		local inside = said:match('^"(.*)"%s*$')
		if inside == nil then return nil end
		inside = inside:gsub("\\x(%x%x)", |code| -> utf8.char(assert(tonumber(code, 16)))):gsub("\\u(%x%x%x%x)", |code| -> utf8.char(assert(tonumber(code, 16))))
		return (inside:gsub("\\(.)", |letter| -> ESCAPES[letter] or letter))
	elseif first == "|" or first == ">" or first == "&" or first == "*" then
		return nil
	end
	return trimmed(said)
end

--- Reads the file LRCLIB has for songs it knows each word of. It is YAML, of which only what those files have is known here;
--- what is anything else is left to the lines without words.
---@param raw string
---@return beat.LyricsLine[]?
function lyricsText.readFile(raw)
	local from = raw:find("\nlines:%s*\n")
	if from == nil then return nil end
	local lines = {} ---@type beat.LyricsLine[]
	local line, word ---@type beat.LyricsLine?, beat.LyricsWord?
	for said in raw:sub(from + 1):gmatch("[^\n]+") do
		local indent, dash, key, value = said:match("^(%s*)(%-?)%s*([%a_]+):%s*(.-)%s*$")
		if indent == nil or key == nil or value == nil then return nil end
		if indent == "" and dash == "" then
			if key ~= "lines" then break end
		elseif dash == "-" and indent == "" then
			if key ~= "text" then return nil end
			local text = scalar(value)
			if text == nil then return nil end
			line, word = { at = 0, ends = 0, text = trimmed(text) }, nil
			lines[#lines + 1] = line
		elseif line == nil then
			return nil
		elseif dash == "-" then
			if key ~= "text" then return nil end
			local text = scalar(value)
			if text == nil then return nil end
			word = { at = line.at, text = text }
			line.words = line.words or {}
			line.words[#line.words + 1] = word
		elseif key == "words" then
			word = nil
		elseif key == "start_ms" or key == "end_ms" then
			local seconds = tonumber(value)
			if seconds == nil then return nil end
			seconds = seconds / 1000
			if word ~= nil then
				if key == "start_ms" then word.at = seconds else word.ends = seconds end
			elseif key == "start_ms" then
				line.at = seconds
			else
				line.ends = seconds
			end
		end
	end
	for _, own in ipairs(lines) do
		local last = own.words?.[#(own.words or {})]
		if last ~= nil and last.ends == nil and own.ends > last.at then last.ends = own.ends end
	end
	return lines[1] ~= nil and lines or nil
end

return lyricsText
