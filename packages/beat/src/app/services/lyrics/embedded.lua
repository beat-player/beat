-- The lyrics somebody put into a song's own file. It is read on a thread, so there is nothing of the app in here.
local embedded = {}

-- More than lyrics and a cover take.
local MOST = 24 * 1024 * 1024

---@param bytes string
---@param at number
---@param count number
---@return number
local function big(bytes, at, count)
	local value = 0
	for index = at, at + count - 1 do value = value * 256 + (bytes:byte(index) or 0) end
	return value
end

---@param bytes string
---@param at number
---@return number
local function little(bytes, at)
	local a, b, c, d = bytes:byte(at, at + 3)
	return d ~= nil and a + b * 256 + c * 65536 + d * 16777216 or 0
end

---@param text string?
---@return boolean
local function isTimed(text) return text ~= nil and text:find("%[%d+:%d") ~= nil end

--- The comments of FLAC, Vorbis and Opus: of several, the one that has times.
---@param bytes string
---@param at number
---@return string?
local function fromComments(bytes, at)
	at = at + 4 + little(bytes, at)
	local count, found = little(bytes, at), nil ---@type number, string?
	at = at + 4
	for _ = 1, math.min(count, 10000) do
		local size = little(bytes, at)
		if at + 3 + size > #bytes then break end
		local key = bytes:sub(at + 4, math.min(at + 3 + size, at + 60)):match("^([^=]+)=")
		local name = key ~= nil and key:upper() or ""
		if key ~= nil and (name == "LYRICS" or name == "SYNCEDLYRICS" or name == "UNSYNCEDLYRICS" or name == "UNSYNCED LYRICS") then
			local text = bytes:sub(at + 5 + #key, at + 3 + size)
			if text:find("%S") and (found == nil or isTimed(text) and not isTimed(found)) then found = text end
		end
		at = at + 4 + size
	end
	return found
end

---@param file file*
---@return string?
local function fromFlac(file)
	while true do
		local head = file:read(4)
		if head == nil or #head < 4 then return nil end
		local kind, size = assert(head:byte(1)), big(head, 2, 3)
		if kind % 128 == 4 then
			local bytes = file:read(size)
			return bytes ~= nil and fromComments(bytes, 1) or nil
		end
		if kind >= 128 then return nil end
		file:seek("cur", size)
	end
end

---@param file file*
---@return string?
local function fromOgg(file)
	local parts, count, total = {}, 0, 0 ---@type string[], number, number
	file:seek("set", 0)
	-- The comments are the second packet, however many pages it is on.
	while total < MOST do
		local head = file:read(27)
		if head == nil or #head < 27 or head:sub(1, 4) ~= "OggS" then return nil end
		local segments = (file:read(assert(head:byte(27))) or "") --[[@as string]]
		for index = 1, #segments do
			local size = assert(segments:byte(index))
			local bytes = (size > 0 and file:read(size) or "") --[[@as string]]
			total += size
			if count == 1 then parts[#parts + 1] = bytes end
			if size < 255 then
				count += 1
				if count == 2 then
					local packet = table.concat(parts)
					if packet:sub(1, 8) == "OpusTags" then return fromComments(packet, 9) end
					if packet:sub(1, 7) == "\3vorbis" then return fromComments(packet, 8) end
					return nil
				end
			end
		end
	end
	return nil
end

---@param codepoint number
---@return string
local function character(codepoint)
	if codepoint < 0x80 then return string.char(codepoint) end
	if codepoint < 0x800 then return string.char(0xC0 + math.floor(codepoint / 64), 0x80 + codepoint % 64) end
	if codepoint < 0x10000 then return string.char(0xE0 + math.floor(codepoint / 4096), 0x80 + math.floor(codepoint / 64) % 64, 0x80 + codepoint % 64) end
	return string.char(0xF0 + math.floor(codepoint / 262144), 0x80 + math.floor(codepoint / 4096) % 64, 0x80 + math.floor(codepoint / 64) % 64, 0x80 + codepoint % 64)
end

--- A text of an ID3 tag up to where it ends.
---@param bytes string
---@param at number
---@param encoding number
---@return string text
---@return number after
local function textAt(bytes, at, encoding)
	if encoding == 3 or encoding == 0 then
		local stop = bytes:find("\0", at, true) or #bytes + 1
		local text = bytes:sub(at, stop - 1)
		if encoding == 0 then text = text:gsub("[\128-\255]", |letter| -> character(assert(letter:byte()))) end
		return text, stop + 1
	end
	local made, isBig = {}, encoding == 2 ---@type string[], boolean
	while at + 1 <= #bytes do
		local one, two = bytes:byte(at, at + 1)
		local unit = isBig and one * 256 + two or two * 256 + one
		at = at + 2
		if unit == 0 then break end
		if unit == 0xFFFE then
			isBig = not isBig
		elseif unit >= 0xD800 and unit < 0xDC00 and at + 1 <= #bytes then
			local three, four = bytes:byte(at, at + 1)
			local low = isBig and three * 256 + four or four * 256 + three
			at = at + 2
			made[#made + 1] = character(0x10000 + (unit - 0xD800) * 1024 + (low - 0xDC00))
		elseif unit ~= 0xFEFF then
			made[#made + 1] = character(unit)
		end
	end
	return table.concat(made), at
end

---@param bytes string
---@return string?
local function fromTimed(bytes)
	-- Anything but thousandths is counted in frames of the file.
	local encoding = bytes:byte(1) or 0
	if bytes:byte(5) ~= 2 then return nil end
	local _, at = textAt(bytes, 7, encoding)
	local entries, hasBreaks = {}, false ---@type { at: number, text: string }[], boolean
	while at < #bytes do
		local text, after = textAt(bytes, at, encoding)
		if after + 3 > #bytes then break end
		entries[#entries + 1] = { at = big(bytes, after, 4) / 1000, text = text }
		hasBreaks = hasBreaks or #entries > 1 and text:find("^[\r\n]") ~= nil
		at = after + 4
	end
	local lines = {} ---@type string[]
	---@param open string
	---@param seconds number
	---@param close string
	---@return string
	local function stamp(open, seconds, close) return ("%s%02d:%06.3f%s"):format(open, math.floor(seconds / 60), seconds % 60, close) end
	for index, entry in ipairs(entries) do
		local text = (entry.text:gsub("[\r\n]", ""))
		-- Where a new line begins with a break, all else is a syllable of the last one.
		if not hasBreaks then
			lines[#lines + 1] = stamp("[", entry.at, "]") .. text
		elseif index == 1 or entry.text:find("^[\r\n]") then
			lines[#lines + 1] = stamp("[", entry.at, "]") .. stamp("<", entry.at, ">") .. text
		else
			lines[#lines] = assert(lines[#lines]) .. stamp("<", entry.at, ">") .. text
		end
	end
	return lines[1] ~= nil and table.concat(lines, "\n") or nil
end

---@param file file*
---@param head string
---@return string?
local function fromId3(file, head)
	local rest = (file:read(6) or "") --[[@as string]]
	local version, flags = head:byte(4) or 0, rest:byte(2) or 0
	if #rest < 6 then return nil end
	local size = big(rest, 3, 1) * 2097152 + big(rest, 4, 1) * 16384 + big(rest, 5, 1) * 128 + big(rest, 6, 1)
	if size > MOST then return nil end
	local bytes = (file:read(size) or "") --[[@as string]]
	if flags >= 128 and version < 4 then bytes = bytes:gsub("\255%z", "\255") end
	local at, found = 1, nil ---@type number, string?
	if math.floor(flags / 64) % 2 == 1 and version >= 3 then
		local own = big(bytes, 1, 4)
		if version >= 4 then own = bytes:byte(1) * 2097152 + bytes:byte(2) * 16384 + bytes:byte(3) * 128 + bytes:byte(4) else own = own + 4 end
		at = at + own
	end
	local short = version == 2
	while at + (short and 6 or 10) <= #bytes do
		local name = bytes:sub(at, at + (short and 2 or 3))
		if not name:find("^%w+$") then break end
		local length = big(bytes, at + (short and 3 or 4), short and 3 or 4)
		if version >= 4 then length = bytes:byte(at + 4) * 2097152 + bytes:byte(at + 5) * 16384 + bytes:byte(at + 6) * 128 + bytes:byte(at + 7) end
		local from = at + (short and 6 or 10)
		if name == "USLT" or name == "ULT" then
			local frame = bytes:sub(from, from + length - 1)
			local encoding = frame:byte(1) or 0
			local _, after = textAt(frame, 5, encoding)
			local text = textAt(frame, after, encoding)
			if text:find("%S") and (found == nil or isTimed(text)) then found = text end
		elseif name == "SYLT" or name == "SLT" then
			local text = fromTimed(bytes:sub(from, from + length - 1))
			if text ~= nil then return text end
		end
		at = from + length
	end
	if found ~= nil then return found end
	-- A FLAC file can have one of these before it.
	file:seek("set", 10 + size)
	return file:read(4) == "fLaC" and fromFlac(file) or nil
end

---@param file file*
---@param last number # Where what it is in ends
---@param path string[]
---@param depth number
---@return string?
local function fromAtoms(file, last, path, depth)
	while true do
		local start = file:seek() or last
		if start + 8 > last then return nil end
		local head = file:read(8)
		if head == nil or #head < 8 then return nil end
		local size, own = big(head, 1, 4), 8
		if size == 1 then size, own = big(file:read(8) or "", 1, 8), 16 end
		if size == 0 then size = last - start end
		if size < own then return nil end
		if head:sub(5, 8) == path[depth] then
			if path[depth + 1] == nil then
				if size > MOST then return nil end
				local bytes = file:read(size - own) or ""
				return bytes:sub(5, 8) == "data" and bytes:sub(17) or nil
			end
			if path[depth] == "meta" then file:seek("cur", 4) end
			return fromAtoms(file, start + size, path, depth + 1)
		end
		file:seek("set", start + size)
	end
end

---@param name string
---@return string?
function embedded.read(name)
	local file = io.open(name, "rb")
	if file == nil then return nil end
	local isFine, found = pcall(function()
		local head = file:read(4) or ""
		if head == "fLaC" then return fromFlac(file) end
		if head == "OggS" then return fromOgg(file) end
		if head:sub(1, 3) == "ID3" then return fromId3(file, head) end
		if (file:read(4) or "") == "ftyp" then
			local last = file:seek("end")
			file:seek("set", 0)
			return fromAtoms(file, assert(last), { "moov", "udta", "meta", "ilst", "\169lyr" }, 1)
		end
		return nil
	end)
	file:close()
	return isFine and found or nil
end

return embedded
