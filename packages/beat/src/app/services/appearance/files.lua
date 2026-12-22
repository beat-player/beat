-- Themes a person wrote: one JSON file each in the `themes` folder beside the settings, read again
-- whenever one changes, so a theme is edited with the app open. What a file may say is in
-- `docs/themes.md`. A mistake in one is said beside its name in the settings and costs only the line
-- it is on: the theme is drawn without it rather than not at all.
local fs = require("fs")
local json = require("json")
local path = require("path")
local paths = require("beat.paths")
local theme = require("beat.app.services.appearance.theme")

---@class beat.ThemeFile
---@field id string # What the settings keep: "file:" and the file's name
---@field name string # What it is called
---@field file string # The name of the file
---@field palette table<string, string>
---@field accent string?
---@field font string?
---@field corners number?
---@field border number?
---@field problem string? # The first thing wrong with it

local files = {}

local CORNERS = { square = 0, soft = 1, round = 2 }

---@return string
function files.folder()
	return paths.file("themes")
end

--- A colour as the app takes one: six digits or eight, or the short form of either.
---@param value unknown
---@return string?
local function colour(value)
	if type(value) ~= "string" then return nil end
	local digits = value:match("^#(%x+)$")
	if digits == nil then return nil end
	if #digits == 3 or #digits == 4 then digits = digits:gsub("%x", "%0%0") end
	return (#digits == 6 or #digits == 8) and "#" .. digits:lower() or nil
end

---@param value unknown
---@param least number
---@param most number
---@return number?
local function within(value, least, most)
	if type(value) ~= "number" or value ~= value then return nil end
	return math.max(least, math.min(most, value))
end

--- One theme from what its file holds.
---@param file string # The file's name
---@param bytes string
---@return beat.ThemeFile
function files.parse(file, bytes)
	local stem = file:gsub("%.json$", "")
	---@type beat.ThemeFile
	local made = { id = "file:" .. stem, name = stem, file = file, palette = (theme.basePalette()) }
	local ok, decoded = pcall(function() return json.decode(bytes):unpack() end)
	local data = ok and type(decoded) == "table" and decoded --[[@as table<string, unknown>]] or nil
	if data == nil then
		made.problem = "Not valid JSON"
		return made
	end

	---@param text string
	local function wrong(text)
		if made.problem == nil then made.problem = text end
	end

	if type(data.name) == "string" and data.name:match("%S") then made.name = data.name end
	local palette, base = theme.basePalette(data.base)
	if data.base ~= nil and data.base ~= base then wrong('No base theme called "' .. tostring(data.base) .. '"') end
	made.palette = palette

	if type(data.colors) == "table" then
		local tokens = {}
		for token in pairs(data.colors) do tokens[#tokens + 1] = tostring(token) end
		table.sort(tokens)
		for _, token in ipairs(tokens) do
			local value = colour(data.colors[token])
			if token ~= "accent" and palette[token] == nil then
				wrong('No color called "' .. token .. '"')
			elseif value == nil then
				wrong('"' .. token .. '" is not a color like #1b1e24')
			elseif token == "accent" then
				made.accent = value:sub(1, 7)
			else
				palette[token] = value
			end
		end
	elseif data.colors ~= nil then
		wrong('"colors" should be a list of names and colors')
	end

	if data.font ~= nil then
		if type(data.font) == "string" and data.font:match("%S") then made.font = data.font else wrong('"font" should be a font\'s name') end
	end
	if data.corners ~= nil then
		made.corners = type(data.corners) == "string" and CORNERS[data.corners] or within(data.corners, 0, 4)
		if made.corners == nil then wrong('"corners" should be square, soft, round or a number') end
	end
	if data.border ~= nil then
		made.border = within(data.border, 0, 6)
		if made.border == nil then wrong('"border" should be a number') end
	end
	return made
end

--- The name a theme is kept under when it comes from somewhere else: the one it came with, without
--- anything that is not a file's name.
---@param from string # A path or an address
---@return string?
function files.nameFor(from)
	local bare = from:match("^([^?#]*)"):match("([^/\\]+)$") or ""
	local stem = bare:gsub("%.[jJ][sS][oO][nN]$", ""):gsub("%%20", " "):gsub("[^%w%-_ ]", ""):match("^%s*(.-)%s*$")
	return stem ~= nil and stem ~= "" and stem .. ".json" or nil
end

--- Puts a theme that came from somewhere else in the folder, over one of the same name.
---@param name string
---@param bytes string
---@return beat.ThemeFile? made
---@return string? problem
function files.add(name, bytes)
	local made = files.parse(name, bytes)
	if made.problem == "Not valid JSON" then return nil, "That isn't a theme file" end
	fs.mkdirAll(files.folder())
	if not fs.write(path.join(files.folder(), name), bytes) then return nil, "Couldn't write to the themes folder" end
	return made
end

--- Every theme in the folder, by name, and the bytes they were read from: what says whether they
--- have to be read again.
---@param known string? # The bytes of the last read; the same ones back mean nothing changed
---@return beat.ThemeFile[]? # Nothing where nothing changed
---@return string bytes
function files.read(known)
	local folder = files.folder()
	local names = {}
	local entries = fs.isdir(folder) and fs.readdir(folder) or nil
	if entries ~= nil then
		for entry in entries do
			if entry.name:match("^[^.].*%.json$") then names[#names + 1] = entry.name end
		end
	end
	table.sort(names)

	local parts, contents = {}, {}
	for at, name in ipairs(names) do
		contents[at] = fs.read(path.join(folder, name)) or ""
		parts[at] = name .. "\0" .. contents[at]
	end
	local bytes = table.concat(parts, "\0")
	if bytes == known then return nil, bytes end

	local list = {}
	for at, name in ipairs(names) do list[at] = files.parse(name, assert(contents[at])) end
	return list, bytes
end

--- Writes a theme to start from: the one that is on, with every colour there is to change in it.
---@param from beat.Theme
---@return string? file # Its name
function files.create(from)
	local folder = files.folder()
	fs.mkdirAll(folder)
	local name, number = "my-theme.json", 1
	while fs.exists(path.join(folder, name)) do
		number = number + 1
		name = "my-theme-" .. number .. ".json"
	end

	local tokens = {}
	for token in pairs((theme.basePalette())) do tokens[#tokens + 1] = token end
	table.sort(tokens)
	local lines = {
		"{",
		'	"name": "My theme' .. (number > 1 and " " .. number or "") .. '",',
		'	"base": "' .. (from.isDark and "night" or "day") .. '",',
		'	"colors": {',
		'		"accent": "' .. from.accentColour .. '",'
	}
	for at, token in ipairs(tokens) do
		lines[#lines + 1] = '		"' .. token .. '": "' .. assert(from.colors[token]) .. '"' .. (at < #tokens and "," or "")
	end
	lines[#lines + 1] = "	}"
	lines[#lines + 1] = "}"
	if not fs.write(path.join(folder, name), table.concat(lines, "\n") .. "\n") then return nil end
	return name
end

return files
