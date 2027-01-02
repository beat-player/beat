-- A skin as one file: a zip with its `skin.json` and every picture that names, which is what is sent to someone. It is
-- opened once, when it is added, into the skins folder, and from then on it is a skin like any other. For threads:
-- nothing here is of the app's.
local fs = require("fs")
local path = require("path")
local json = require("json")
local Archive = require("archive")

local skinArchive = {}

local MANIFEST = "skin.json"
-- What a skin can bring. A zip from somewhere else is not to put anything else in the folder.
local KINDS = { png = true, jpg = true, jpeg = true, bmp = true, gif = true, tga = true, ttf = true, otf = true, lua = true, wav = true, ogg = true, mp3 = true, flac = true, opus = true }
local MOST_FILES, MOST_BYTES, MOST_UNPACKED = 600, 64 * 1024 * 1024, 192 * 1024 * 1024

---@param name string
---@return boolean
local function isKnownKind(name)
	local kind = name:match("%.(%w+)$")
	return kind ~= nil and KINDS[kind:lower()] == true
end

--- Every value that could be the name of a file, and what it is the value of.
---@param value unknown
---@param key unknown
---@param each fun(value: string, key: unknown)
local function strings(value, key, each)
	if type(value) == "string" then
		each(value, key)
	elseif type(value) == "table" then
		for name, field in pairs(value --[[@as table<unknown, unknown>]]) do strings(field, name, each) end
	end
end

---@param text string
---@return table<string, unknown>?
local function decode(text)
	local ok, made = pcall(function() return json.decode(text):unpack() end)
	return ok and type(made) == "table" and made --[[@as table<string, unknown>]] or nil
end

--- The same file with other names in it, and everything else as whoever wrote it left it.
---@param text string
---@param names table<string, string> # What each becomes
---@return string
function skinArchive.renamed(text, names)
	local parts, at = {}, 1 ---@type string[], number
	while true do
		local first = text:find('"', at, true)
		if first == nil then break end
		local last = first + 1
		while last <= #text and text:sub(last, last) ~= '"' do last = last + (text:sub(last, last) == "\\" and 2 or 1) end
		local said = text:sub(first + 1, last - 1)
		-- What is followed by a colon is the name of something and not what it is.
		local to = not text:match("^%s*:", last + 1) and (names[said] or names[(said:gsub("\\/", "/"))]) or nil
		parts[#parts + 1] = text:sub(at, first - 1) .. (to ~= nil and json.encode(to) or text:sub(first, last))
		at = last + 1
	end
	parts[#parts + 1] = text:sub(at)
	return table.concat(parts)
end

---@param name string
---@param taken table<string, true>
---@return string
local function free(name, taken)
	local stem, kind = name:match("^(.*)(%.[^.]*)$")
	local made, number = name, 1
	while taken[made:lower()] do
		number = number + 1
		made = (stem or name) .. "-" .. number .. (kind or "")
	end
	taken[made:lower()] = true
	return made
end

--- Writes a skin and all it draws with to one file.
---@param folder string # The skins folder
---@param file string # The name of the skin's file there
---@param into string # The folder it goes to
---@param title string # What the skin is called
---@return string? written
---@return string? err
function skinArchive.pack(folder, file, into, title)
	local text = fs.read(path.join(folder, file))
	local data = text ~= nil and decode(text) or nil
	if text == nil or data == nil then return nil, "The skin could not be read" end
	local contents, names = {}, {} ---@type table<string, string>, table<string, string>
	local taken = { [MANIFEST] = true } ---@type table<string, true>
	strings(data, nil, function(value, key)
		if names[value] ~= nil or value == "" or value:find("..", 1, true) or value:find("[\\:]") or value:sub(1, 1) == "/" then return end
		local from = path.join(folder, value)
		if key == "icons" and fs.isdir(from) then
			local entries = fs.readdir(from)
			local own = free("icons", taken)
			names[value] = own
			if entries ~= nil then
				for entry in entries do
					local bytes = isKnownKind(entry.name) and fs.read(path.join(from, entry.name)) or nil
					if bytes ~= nil then contents[own .. "/" .. entry.name] = bytes end
				end
			end
		elseif isKnownKind(value) and fs.isfile(from) then
			local bytes = fs.read(from)
			if bytes == nil then return end
			local own = free(path.basename(value), taken)
			names[value], contents[own] = own, bytes
		end
	end)
	contents[MANIFEST] = skinArchive.renamed(text, names)

	local stem = (title:gsub("[^%w%-_ ]", ""):match("^%s*(.-)%s*$") or "")
	if stem == "" then stem = "skin" end
	local target, number = path.join(into, stem .. ".zip"), 1
	while fs.exists(target) do
		number = number + 1
		target = path.join(into, stem .. " " .. number .. ".zip")
	end
	-- Under another name until it is whole, so that a write that fails leaves nothing that looks like a skin.
	local part = path.join(into, "." .. stem .. ".partial.zip")
	local saved, problem = Archive.new(contents):save(part)
	if not saved or not fs.move(part, target) then
		fs.delete(part)
		return nil, problem or "The file could not be written"
	end
	return target, nil
end

--- How much a zip says it comes to, before any of it is opened.
---@param bytes string
---@return number files
---@return number total
local function sizeOf(bytes)
	---@param at number
	---@param length number
	local function number(at, length)
		local value = 0
		for index = length - 1, 0, -1 do value = value * 256 + (bytes:byte(at + index) or 0) end
		return value
	end
	-- The list of what is in it is at its end, and what says where that begins comes after it.
	local last = #bytes - 21
	while last > 0 and bytes:sub(last, last + 3) ~= "PK\5\6" do last = last - 1 end
	local count, total, at = 0, 0, last > 0 and number(last + 16, 4) + 1 or #bytes
	while bytes:sub(at, at + 3) == "PK\1\2" do
		count, total = count + 1, total + number(at + 24, 4)
		at = at + 46 + number(at + 28, 2) + number(at + 30, 2) + number(at + 32, 2)
	end
	return count, total
end

-- How much of the end of a zip is looked at for what is in it: the list of its files is there.
local LIST_BYTES = 256 * 1024

--- Whether a zip is a skin, without opening it. A backup is one too, and can have skins in it.
---@param from string
---@return boolean
function skinArchive.isSkin(from)
	local file = io.open(from, "rb")
	if file == nil then return false end
	local size = file:seek("end") or 0
	file:seek("set", math.max(0, size - LIST_BYTES))
	local list = file:read("*a") or ""
	file:close()
	return list:find(MANIFEST, 1, true) ~= nil and list:find("beat-backup.json", 1, true) == nil
end

--- Reads all that is in a zip, unless it comes to more than a skin does.
---@param from string
---@return table<string, { content: string? }>? entries # By where each is in it
---@return string? err
function skinArchive.open(from)
	local bytes = fs.read(from)
	if bytes == nil then return nil, "Couldn't read that file" end
	if bytes:sub(1, 2) ~= "PK" then return nil, "That isn't a skin file" end
	local count, total = sizeOf(bytes)
	if #bytes > MOST_BYTES or count > MOST_FILES or total > MOST_UNPACKED then return nil, "That skin is too large" end
	local opened, entries = pcall(function() return Archive.new(bytes):_decode() end)
	if not opened or entries == nil then return nil, "That skin file is damaged" end
	return entries, nil
end

-- What a skin draws with: the bytes of a file, or those of each in a folder of icons.
---@class beat.SkinSource
---@field file fun(name: string): string?
---@field folder fun(name: string): table<string, string>?

---@param folder string
---@return beat.SkinSource
local function sourceOf(folder)
	---@param name string
	---@return string?
	local function place(name)
		if name == "" or name:find("..", 1, true) or name:find("[\\:]") or name:sub(1, 1) == "/" then return nil end
		return path.join(folder, name)
	end
	return {
		file = function(name)
			local at = isKnownKind(name) and place(name) or nil
			return at ~= nil and fs.isfile(at) and fs.read(at) or nil
		end,
		folder = function(name)
			local at = place(name)
			local entries = at ~= nil and fs.isdir(at) and fs.readdir(at) or nil
			if at == nil or entries == nil then return nil end
			local icons = {} ---@type table<string, string>
			for entry in entries do
				if isKnownKind(entry.name) then icons[entry.name] = fs.read(path.join(at, entry.name)) end
			end
			return icons
		end
	}
end

--- Whether two skins are the same: all they say, and what is in the files they name, whatever those are called.
---@param one unknown
---@param two unknown
---@param from beat.SkinSource # Where the files of the first are
---@param to beat.SkinSource
---@param key unknown # What these are the value of
---@return boolean
local function isSame(one, two, from, to, key)
	if type(one) ~= type(two) then return false end
	if type(one) == "table" then
		local first, second = one --[[@as table<unknown, unknown>]], two --[[@as table<unknown, unknown>]]
		for name in pairs(second) do
			if first[name] == nil then return false end
		end
		for name, value in pairs(first) do
			if not isSame(value, second[name], from, to, name) then return false end
		end
		return true
	end
	if type(one) ~= "string" then return one == two end
	local said, other = one --[[@as string]], two --[[@as string]]
	if key == "icons" then
		local first, second = from.folder(said), to.folder(other)
		if first == nil or second == nil then return first == second and said == other end
		for name in pairs(second) do
			if first[name] == nil then return false end
		end
		for name, bytes in pairs(first) do
			if second[name] ~= bytes then return false end
		end
		return true
	end
	local first, second = from.file(said), to.file(other)
	if first == nil and second == nil then return said == other end
	return first == second
end

--- The skin in the folder that is the same as this one, if there is one.
---@param folder string
---@param text string # Its file
---@param from beat.SkinSource? # Where what it draws with is, in that folder unless this says so
---@return string? file
function skinArchive.find(folder, text, from)
	local data = decode(text)
	local entries = data ~= nil and fs.isdir(folder) and fs.readdir(folder) or nil
	if data == nil or entries == nil then return nil end
	local there = sourceOf(folder)
	for entry in entries do
		local known = entry.name:match("%.json$") ~= nil and fs.read(path.join(folder, entry.name)) or nil
		local other = known ~= nil and decode(known) or nil
		if other ~= nil and isSame(data, other, from or there, there, nil) then return entry.name end
	end
	return nil
end

--- Puts a skin and what it draws with in the skins folder, under a name that isn't taken. All of it, or nothing. One that
--- is there already stays the only one.
---@param folder string
---@param name string # What its file would be called, without `.json`
---@param text fun(own: string): string # The skin's file, for the name it got, which is that of its own folder too
---@param contents table<string, string> # What goes into that folder
---@return string? file # The name of the skin's file
---@return string? err
---@return boolean? isKnown # It was there
function skinArchive.save(folder, name, text, contents)
	fs.mkdirAll(folder)
	local start = name .. "/"
	local known = skinArchive.find(folder, text(name), {
		file = function(said) return said:sub(1, #start) == start and contents[said:sub(#start + 1)] or nil end,
		folder = function(said)
			local under, icons = said:sub(#start + 1) .. "/", nil ---@type string, table<string, string>?
			if said:sub(1, #start) ~= start then return nil end
			for file, bytes in pairs(contents) do
				if file:sub(1, #under) == under then
					icons = icons or {}
					icons[file:sub(#under + 1)] = bytes
				end
			end
			return icons
		end
	})
	if known ~= nil then return known, nil, true end
	local own, number = name, 1
	while fs.exists(path.join(folder, own .. ".json")) or fs.exists(path.join(folder, own)) do
		number = number + 1
		own = name .. "-" .. number
	end
	local place, isWritten = path.join(folder, own), true
	for file, content in pairs(contents) do
		local into = path.join(place, file)
		fs.mkdirAll(path.dirname(into))
		isWritten = isWritten and fs.write(into, content) == true
	end
	-- Last, since it is what makes it a skin.
	if isWritten and fs.write(path.join(folder, own .. ".json"), text(own)) then return own .. ".json", nil end
	fs.rmdir(place)
	return nil, "Couldn't write to the skins folder"
end

--- Opens a skin into the skins folder.
---@param from string # The zip
---@param folder string
---@param name string # What its file would be called, without `.json`
---@return string? file # The name of the skin's file
---@return string? err
---@return boolean? isKnown # It was there
function skinArchive.unpack(from, folder, name)
	local entries, problem = skinArchive.open(from)
	if entries == nil then return nil, problem end
	return skinArchive.place(entries, folder, name)
end

--- Copies a skin into the skins folder from a folder of its own, which is what a zip of one is made of.
---@param from string
---@param folder string
---@param name string # What its file would be called, without `.json`
---@return string? file # The name of the skin's file
---@return string? err
---@return boolean? isKnown # It was there
function skinArchive.take(from, folder, name)
	local entries, count, total = {}, 0, 0 ---@type table<string, { content: string? }>, number, number
	---@param under string
	---@param depth number
	local function read(under, depth)
		local there = depth <= 4 and count <= MOST_FILES and fs.readdir(path.join(from, under)) or nil
		if there == nil then return end
		for entry in there do
			local own, kind = under .. entry.name, entry.type
			local place = path.join(from, own)
			if kind == "unknown" then kind = fs.stat(place)?.type or kind end
			if kind == "dir" then
				read(own .. "/", depth + 1)
			elseif kind == "file" and (own == MANIFEST or isKnownKind(own)) then
				count, total = count + 1, total + (fs.stat(place)?.size or 0)
				if count > MOST_FILES or total > MOST_UNPACKED then return end
				entries[own] = { content = fs.read(place) }
			end
		end
	end
	read("", 1)
	if count > MOST_FILES or total > MOST_UNPACKED then return nil, "That skin is too large" end
	return skinArchive.place(entries, folder, name)
end

--- Puts a skin into the skins folder, from what is in its file.
---@param entries table<string, { content: string? }>
---@param folder string
---@param name string # What its file would be called, without `.json`
---@return string? file # The name of the skin's file
---@return string? err
---@return boolean? isKnown # It was there
function skinArchive.place(entries, folder, name)
	-- Zipped with the folder it was in, it is all one deeper.
	local base ---@type string?
	for entry in pairs(entries) do
		local under = entry:match("^(.-)skin%.json$")
		if under ~= nil and (under == "" or under:match("^[^/]+/$")) and (base == nil or #under < #base) then base = under end
	end
	if base == nil then return nil, "There is no skin.json in that file" end
	local text = entries[base .. MANIFEST]?.content
	local data = text ~= nil and decode(text) or nil
	if text == nil or data == nil then return nil, "The skin.json in that file isn't valid" end

	-- Only what the skin draws with is taken out, whatever else is in there.
	local names, taken, contents = {}, {}, {} ---@type table<string, string>, table<string, true>, table<string, string>
	strings(data, nil, function(value, key)
		if names[value] ~= nil or value == "" or value:find("..", 1, true) or value:find("[\\:]") or value:sub(1, 1) == "/" then return end
		local entry = entries[base .. value]
		if entry ~= nil and entry.content ~= nil and isKnownKind(value) then
			local file = free(assert(value:match("([^/]+)$")), taken)
			names[value], contents[file] = file, entry.content
		elseif key == "icons" then
			local isThere, under = false, base .. value .. "/"
			local into = free(value:match("([^/]+)/?$") or "icons", taken)
			for other, icon in pairs(entries) do
				local file = other:sub(1, #under) == under and other:sub(#under + 1) or nil
				if file ~= nil and icon.content ~= nil and file:match("^[^/\\:]+$") and isKnownKind(file) then
					isThere = true
					contents[into .. "/" .. file] = icon.content
				end
			end
			if isThere then names[value] = into end
		end
	end)
	return skinArchive.save(folder, name, function(own)
		local placed = {} ---@type table<string, string>
		for value, file in pairs(names) do placed[value] = own .. "/" .. file end
		return skinArchive.renamed(text, placed)
	end, contents)
end

return skinArchive
