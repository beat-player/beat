-- Themes a person wrote: one JSON file each in the `themes` folder beside the settings, read again
-- whenever one changes, so a theme is edited with the app open. What a file may say is in
-- `docs/themes.md`. A mistake in one is said beside its name in the settings and costs only the line
-- it is on: the theme is drawn without it rather than not at all.
local fs = require("fs")
local json = require("json")
local path = require("path")
local paths = require("beat.paths")
local theme = require("beat.app.services.appearance.theme")
local tone = require("beat.app.services.appearance.tone")
local gradient = require("beat.app.services.appearance.gradient")
local widgets = require("beat.app.services.appearance.widgets")

---@class beat.ThemeFile
---@field id string # What the settings keep: "file:" and the file's name
---@field name string # What it is called
---@field file string # The name of the file
---@field plugin string? # The plugin it came with, when it did not come from a file
---@field tags string[]? # A word or two each on what it is, shown beside its name
---@field palette table<string, string> # Its colors, as they are now
---@field tones table<string, beat.Tone> # The ones that are said in terms of another
---@field gradients table<string, beat.GradientStop[]> # And those that are more than one
---@field said table<string, string> # And how each was written
---@field picture string? # The file of the one behind the window, in the folder of the themes
---@field pictureBlur number? # In percent
---@field visualizer string? # The file of the script that draws it, in the same folder
---@field background string? # And of one that draws what is behind the whole window
---@field overlay string? # And what is over it
---@field coverColors string[]? # What covers are drawn in, from dark to bright
---@field coverPixels number? # And in how many squares a side
---@field fontBold string? # The file of the font for what is bold, beside that of `font`
---@field accent string? # A color, or a tone of the cover that is playing
---@field font string?
---@field fontSize number?
---@field density number?
---@field parts table<string, beat.ThemePart?>
---@field corners number?
---@field border number?
---@field scale number?
---@field sidebar number?
---@field glass number? # How much of the desktop is seen through the window, in percent
---@field glassPage number? # And how much of that through the page
---@field glassTint number? # How soft the blur is, in percent
---@field roundArtists boolean?
---@field trackArtists boolean?
---@field scrollText boolean?
---@field compactLists boolean?
---@field mobile boolean? # False for one that isn't for phones, nor for a window that is as narrow as one
---@field icons string? # The folder its icons are in, in the one of the themes
---@field images table<string, beat.SkinImage?>? # What it draws itself
---@field iconTint boolean? # False for icons in colors of their own
---@field playButtons boolean?
---@field marks table<beat.MarkName, beat.SkinMark?>?
---@field sounds table<string, { file: string, volume: number }>?
---@field stage beat.SkinStage? # A script that is all of some pages
---@field fonts table<string, { file: string, bold: string? }>? # More of them, by what the skin calls each
---@field coverOpacity number? # In percent
---@field pictures table<string, string?>? # Those its scripts can draw, by the name of the file without its folder
---@field press ("ripple"|"glow"|"sink"|"none")?
---@field playerBar beat.PlayerBarLayout?
---@field topbarLayout beat.PlayerBarLayout?
---@field sidebarLayout beat.PlayerBarLayout?
---@field asideLayout beat.PlayerBarLayout?
---@field titleBar boolean? # False for one that draws the window's own title bar
---@field pages table<string, beat.PlayerBarLayout?>? # What is on each page it says something of
---@field problem string? # The first thing wrong with it

local files = {}

local CORNERS = { square = 0, soft = 1, round = 2 }
-- More of them, or longer ones, and there is no room for the name.
local MOST_TAGS, LONGEST_TAG = 4, 24
local DENSITIES = { compact = 0.8, normal = 1, roomy = 1.2 }

---@return string
function files.folder()
	return paths.file("themes")
end

---@param value unknown
---@param least number
---@param most number
---@return number?
local function within(value, least, most)
	if type(value) ~= "number" or value ~= value then return nil end
	return math.max(least, math.min(most, value))
end

--- What a skin says of the pictures it draws the app with.
---@param said unknown
---@param wrong fun(text: string)
---@return table<string, beat.SkinImage?>?
local function readImages(said, wrong)
	if type(said) ~= "table" then
		wrong('"images" should be a list like { "buttons": "button.png" }')
		return nil
	end
	local made = {} ---@type table<string, beat.SkinImage?>
	for name, entry in pairs(said --[[@as table<unknown, unknown>]]) do
		local fields = (type(entry) == "table" and entry or { file = entry }) --[[@as table<string, unknown>]]
		if type(name) ~= "string" or not theme.isImage(name) then
			wrong('Nothing called "' .. tostring(name) .. '" can have an image')
		elseif not theme.isPicture(fields.file) then
			wrong('The image of "' .. name .. '" should be the name of a file in the skins folder')
		else
			local own = { file = fields.file } ---@type beat.SkinImage
			local slice = fields.slice
			if type(slice) == "number" then slice = { slice, slice, slice, slice } end
			if slice ~= nil then
				local sides = {} ---@type number[]
				for at = 1, 4 do sides[at] = type(slice) == "table" and within(slice[at], 0, 1024) or nil end
				if #sides == 4 then own.slice = sides else wrong('The "slice" of "' .. name .. '" should be a number, or four: left, top, right and bottom') end
			end
			if fields.pressed ~= nil then
				if theme.isPicture(fields.pressed) then own.pressed = fields.pressed --[[@as string]] else wrong('The "pressed" of "' .. name .. '" should be the name of a file in the skins folder') end
			end
			if fields.scale ~= nil then
				own.scale = within(fields.scale, 0.1, 8)
				if own.scale == nil then wrong('The "scale" of "' .. name .. '" should be a number') end
			end
			if type(fields.pixels) == "boolean" then own.pixels = fields.pixels end
			if type(fields.tile) == "boolean" or fields.tile == "across" then own.tile = fields.tile end
			if fields.frames ~= nil then
				own.frames = within(fields.frames, 1, 200)
				if own.frames == nil then wrong('The "frames" of "' .. name .. '" should be a number') end
			end
			made[name] = own
		end
	end
	return made
end

--- The pictures a skin draws with, as its file says them.
---@param images table<string, beat.SkinImage?>
---@return string
function files.writeImages(images)
	local names = {} ---@type string[]
	for name in pairs(images) do names[#names + 1] = name end
	table.sort(names)
	local lines = {} ---@type string[]
	for at, name in ipairs(names) do
		local own = assert(images[name])
		local parts = { '"file": ' .. json.encode(own.file) }
		if own.pressed ~= nil then parts[#parts + 1] = '"pressed": ' .. json.encode(own.pressed) end
		if own.slice ~= nil then parts[#parts + 1] = '"slice": [' .. table.concat(own.slice, ", ") .. "]" end
		if own.scale ~= nil then parts[#parts + 1] = '"scale": ' .. own.scale end
		if own.pixels ~= nil then parts[#parts + 1] = '"pixels": ' .. tostring(own.pixels) end
		if own.tile ~= nil then parts[#parts + 1] = '"tile": ' .. (own.tile == "across" and '"across"' or tostring(own.tile)) end
		if own.frames ~= nil then parts[#parts + 1] = '"frames": ' .. own.frames end
		lines[at] = '\t\t"' .. name .. '": { ' .. table.concat(parts, ", ") .. " }"
	end
	return lines[1] ~= nil and "{\n" .. table.concat(lines, ",\n") .. "\n\t}" or "{}"
end

local MOST_PICTURES = 32
local MARKS = { "playing", "loading", "play", "cover" }
local MOST_FONTS, MOST_SOUNDS = 8, 32

--- The sounds of a skin, by when they are heard or by a name of its own.
---@param said unknown
---@param wrong fun(problem: string)
---@return table<string, { file: string, volume: number }>?
local function readSounds(said, wrong)
	if type(said) ~= "table" then wrong('"sounds" should be a list like { "press": "click.wav" }') return nil end
	local made, count = {}, 0 ---@type table<string, { file: string, volume: number }>, number
	for name, value in pairs(said --[[@as table<string, unknown>]]) do
		local own = (type(value) == "table" and value or { file = value }) --[[@as table<string, unknown>]]
		count += 1
		if type(name) ~= "string" or count > MOST_SOUNDS or not theme.isSound(own.file) or own.volume ~= nil and within(own.volume, 0, 100) == nil then
			wrong('"sounds" takes up to 32 files that end in .wav, .ogg, .mp3, .flac or .opus, or { "file": "a.wav", "volume": 50 }')
		else
			made[name] = { file = own.file --[[@as string]], volume = (within(own.volume or 100, 0, 100) or 100) / 100 }
		end
	end
	return next(made) ~= nil and made or nil
end

--- The fonts a skin has besides the one all is written in.
---@param said unknown
---@param wrong fun(problem: string)
---@return table<string, { file: string, bold: string? }>?
local function readFonts(said, wrong)
	if type(said) ~= "table" then wrong('"fonts" should be a list like { "heading": "pop.ttf" }') return nil end
	local made, count = {}, 0 ---@type table<string, { file: string, bold: string? }>, number
	for name, value in pairs(said --[[@as table<string, unknown>]]) do
		local own = (type(value) == "table" and value or { file = value }) --[[@as table<string, unknown>]]
		count += 1
		if type(name) ~= "string" or name == "bold" or name:find("bold$") ~= nil or count > MOST_FONTS or type(own.file) ~= "string" or not own.file:match("%S") or own.bold ~= nil and not theme.isFont(own.bold) then
			wrong('"fonts" takes up to 8, each the name of a font or of a font file, or { "file": "a.ttf", "bold": "b.ttf" }')
		else
			made[name] = { file = own.file --[[@as string]], bold = own.bold --[[@as string?]] }
		end
	end
	return next(made) ~= nil and made or nil
end

--- What a skin has instead of what beat draws over covers.
---@param said unknown
---@param wrong fun(problem: string)
---@return table<beat.MarkName, beat.SkinMark?>?
local function readMarks(said, wrong)
	if type(said) ~= "table" then wrong('"marks" should be a list like { "playing": "bars.lua" }') return nil end
	local marks = {} ---@type table<beat.MarkName, beat.SkinMark?>
	for name, value in pairs(said --[[@as table<string, unknown>]]) do
		local isKnown = false
		for _, known in ipairs(MARKS) do isKnown = isKnown or known == name end
		local own = {} ---@type beat.SkinMark
		if not isKnown then
			wrong('There is no mark called "' .. tostring(name) .. '"')
		elseif value == false then
			own.hidden = true
		else
			local options = (type(value) == "table" and value or { file = value }) --[[@as table<string, unknown>]]
			if options.file ~= nil then
				if theme.isPicture(options.file) then own.file = options.file --[[@as string]] else wrong('The mark "' .. name .. '" should be false, or the name of a picture or a .lua file') end
			end
			if options.size ~= nil then
				own.size = name == "play" and within(options.size, 16, 400) or nil
				if own.size == nil then wrong('The "size" of a mark is for "play", and a number from 16 to 400') end
			end
			if options.at == "center" or options.at == "corner" then own.at = options.at elseif options.at ~= nil then wrong('A mark is "at" the corner or the center') end
		end
		if next(own) ~= nil then marks[name --[[@as beat.MarkName]]] = own end
	end
	return next(marks) ~= nil and marks or nil
end

--- The same as it is written in a file.
---@param marks table<beat.MarkName, beat.SkinMark?>
---@return string
function files.writeMarks(marks)
	local parts = {}
	for _, name in ipairs(MARKS) do
		local own = marks[name --[[@as beat.MarkName]]]
		if own?.hidden then
			parts[#parts + 1] = '"' .. name .. '": false'
		elseif own ~= nil then
			local says = {}
			if own.file ~= nil then says[#says + 1] = '"file": ' .. json.encode(own.file) end
			if own.size ~= nil then says[#says + 1] = '"size": ' .. own.size end
			if own.at ~= nil then says[#says + 1] = '"at": "' .. own.at .. '"' end
			parts[#parts + 1] = '"' .. name .. '": { ' .. table.concat(says, ", ") .. " }"
		end
	end
	return "{ " .. table.concat(parts, ", ") .. " }"
end

--- One theme from what its file holds.
---@param file string # The file's name
---@param bytes string
---@return beat.ThemeFile
function files.parse(file, bytes)
	local stem = file:gsub("%.json$", "")
	local ok, decoded = pcall(function() return json.decode(bytes):unpack() end)
	local data = ok and type(decoded) == "table" and decoded --[[@as table<string, unknown>]] or nil
	if data == nil then
		local made = files.from("file:" .. stem, stem, {})
		made.file, made.problem = file, "Not valid JSON"
		return made
	end
	local made = files.from("file:" .. stem, stem, data)
	made.file = file
	return made
end

--- One theme from what it says of itself, wherever that was read.
---@param id string
---@param name string # What it is called when it does not say
---@param data table<string, unknown>
---@return beat.ThemeFile
function files.from(id, name, data)
	---@type beat.ThemeFile
	local made = { id = id, name = name, file = "", palette = (theme.basePalette()), tones = {}, gradients = {}, said = {}, parts = {} }

	---@param text string
	local function wrong(text)
		if made.problem == nil then made.problem = text end
	end

	if type(data.name) == "string" and data.name:match("%S") then made.name = data.name end
	if data.tags ~= nil then
		local tags = {} ---@type string[]
		for at, tag in ipairs(type(data.tags) == "table" and data.tags --[[@as unknown[] ]] or {}) do
			if at <= MOST_TAGS and type(tag) == "string" and tag:match("%S") and #tag <= LONGEST_TAG then tags[#tags + 1] = tag end
		end
		if tags[1] ~= nil then made.tags = tags elseif type(data.tags) ~= "table" then wrong('"tags" should be a list of words') end
	end
	local palette, base = theme.basePalette(data.base)
	if data.base ~= nil and data.base ~= base then wrong('No base theme called "' .. tostring(data.base) .. '"') end
	made.palette = palette

	if type(data.colors) == "table" then
		local tokens = {}
		for token in pairs(data.colors) do tokens[#tokens + 1] = tostring(token) end
		table.sort(tokens)
		for _, token in ipairs(tokens) do
			local said = data.colors[token]
			local value = tone.parse(said)
			local stops = value == nil and gradient.parse(said) or nil
			if token ~= "accent" and not theme.isToken(token) then
				wrong('No color called "' .. token .. '"')
			elseif stops ~= nil then
				if theme.isFill(token) then
					made.gradients[token], made.said[token] = stops, said --[[@as string]]
				else
					wrong('"' .. token .. '" can only be one color')
				end
			elseif value == nil then
				wrong('"' .. token .. '" is not a color like #1b1e24 or album -80')
			elseif token == "accent" then
				if value.base == "accent" then
					wrong("The accent can't be made from itself")
				elseif tone.plain(value) then
					made.accent = value.base:sub(1, 7)
				else
					made.accent = said --[[@as string]]
				end
			elseif tone.plain(value) then
				palette[token] = tone.colour(value, "", "")
			else
				made.tones[token], made.said[token] = value, said --[[@as string]]
			end
		end
	elseif data.colors ~= nil then
		wrong('"colors" should be a list of names and colors')
	end

	if data.font ~= nil then
		if type(data.font) == "string" and data.font:match("%S") then made.font = data.font else wrong('"font" should be a font\'s name') end
	end
	if data.fontBold ~= nil then
		if theme.isFont(data.fontBold) then made.fontBold = data.fontBold --[[@as string]] else wrong('"fontBold" should be the name of a font file in the themes folder') end
	end
	if data.fonts ~= nil then made.fonts = readFonts(data.fonts, wrong) end
	if data.sounds ~= nil then made.sounds = readSounds(data.sounds, wrong) end
	if data.coverOpacity ~= nil then
		made.coverOpacity = within(data.coverOpacity, 0, 100)
		if made.coverOpacity == nil then wrong('"coverOpacity" should be a number') end
	end
	if data.corners ~= nil then
		made.corners = type(data.corners) == "string" and CORNERS[data.corners] or within(data.corners, 0, 4)
		if made.corners == nil then wrong('"corners" should be square, soft, round or a number') end
	end
	if data.border ~= nil then
		made.border = within(data.border, 0, 6)
		if made.border == nil then wrong('"border" should be a number') end
	end
	if data.scale ~= nil then
		made.scale = within(data.scale, 0.75, 1.5)
		if made.scale == nil then wrong('"scale" should be a number') end
	end
	if data.fontSize ~= nil then
		made.fontSize = within(data.fontSize, 0.75, 1.25)
		if made.fontSize == nil then wrong('"fontSize" should be a number') end
	end
	if data.picture ~= nil then
		local name = type(data.picture) == "string" and data.picture or ""
		if theme.isPicture(name) then made.picture = name end
		if made.picture == nil and name ~= "" then wrong('"picture" should be the name of a file in the themes folder') end
	end
	if data.visualizer ~= nil then
		if theme.isScript(data.visualizer) then made.visualizer = data.visualizer --[[@as string]]
		elseif data.visualizer ~= "" then wrong('"visualizer" should be the name of a .lua file in the themes folder') end
	end
	for _, key in ipairs({ "background", "overlay" }) do
		local said = data[key]
		if said ~= nil then
			if theme.isScript(said) then made[key] = said
			elseif said ~= "" then wrong('"' .. key .. '" should be the name of a .lua file in the themes folder') end
		end
	end
	if data.coverColors ~= nil then
		local list, isRight = {}, type(data.coverColors) == "table" ---@type string[], boolean
		for at, said in ipairs(isRight and data.coverColors --[[@as unknown[] ]] or {}) do
			if type(said) == "string" and said:match("^#%x%x%x%x%x%x$") then list[at] = said else isRight = false end
		end
		if isRight and #list >= 2 and #list <= 8 then made.coverColors = list else wrong('"coverColors" should be a list of 2 to 8 colors like "#5eead4"') end
	end
	if data.coverPixels ~= nil then
		made.coverPixels = within(data.coverPixels, 16, 256)
		if made.coverPixels == nil then wrong('"coverPixels" should be a number') end
	end
	if data.pictureBlur ~= nil then
		made.pictureBlur = within(data.pictureBlur, 0, 100)
		if made.pictureBlur == nil then wrong('"pictureBlur" should be a number') end
	end
	if data.density ~= nil then
		made.density = type(data.density) == "string" and DENSITIES[data.density] or within(data.density, 0.7, 1.4)
		if made.density == nil then wrong('"density" should be compact, normal, roomy or a number') end
	end
	for _, part in ipairs(theme.parts()) do
		local said = data[part.key]
		if type(said) == "table" then
			---@cast said table<string, unknown>
			-- "theme" is what the page writes for a part that is to follow the theme again.
			local corners, border = said.corners, said.border
			local own = {} ---@type beat.ThemePart
			if corners ~= nil and corners ~= "theme" then
				own.corners = type(corners) == "string" and CORNERS[corners] or within(corners, 0, 4)
				if own.corners == nil then wrong('The corners of "' .. part.key .. '" should be square, soft, round or a number') end
			end
			if border ~= nil and border ~= "theme" then
				own.border = part.lines and within(border, 0, 6) or nil
				if own.border == nil then wrong(part.lines and 'The border of "' .. part.key .. '" should be a number' or '"' .. part.key .. '" has no border') end
			end
			if part.bar then
				local width, arrows = said.width, said.arrows
				if width ~= nil and width ~= "theme" then
					own.width = within(width, 6, 28)
					if own.width == nil then wrong('The width of "scrollbars" should be a number') end
				end
				if arrows == true then own.arrows = true elseif arrows ~= nil and arrows ~= false and arrows ~= "theme" then wrong('"arrows" should be true or false') end
			end
			local edge, gap = said.edge, said.gap
			if said.pad ~= nil then own.pad = part.frame and within(said.pad, 0, 80) or nil end
			if said.head ~= nil then own.head = part.frame and within(said.head, 0, 80) or nil end
			if edge ~= nil and edge ~= "theme" then
				if part.edges and (edge == "raised" or edge == "sunken" or edge == "flat") then own.edge = edge else wrong('The edge of "' .. part.key .. '" should be raised, sunken or flat') end
			end
			if gap ~= nil then
				own.gap = part.frame and within(gap, 0, 32) or nil
				if own.gap == nil then wrong(part.frame and 'The gap of "panels" should be a number' or '"' .. part.key .. '" has no gap') end
			end
			if next(own) ~= nil then made.parts[part.key] = own end
		elseif said ~= nil then
			wrong('"' .. part.key .. '" should be a list like { "corners": 0 }')
		end
	end
	if data.sidebar ~= nil then
		made.sidebar = within(data.sidebar, 200, 600)
		if made.sidebar == nil then wrong('"sidebar" should be a number') end
	end
	for _, key in ipairs({ "glass", "glassPage", "glassTint" }) do
		local value = data[key]
		if value ~= nil then
			made[key] = within(value, 0, 100)
			if made[key] == nil then wrong('"' .. key .. '" should be a number') end
		end
	end
	for _, key in ipairs({ "roundArtists", "trackArtists", "scrollText", "compactLists", "playButtons", "iconTint", "mobile", "titleBar" }) do
		local value = data[key]
		if type(value) == "boolean" then made[key] = value elseif value ~= nil then wrong('"' .. key .. '" should be true or false') end
	end
	if data.marks ~= nil then made.marks = readMarks(data.marks, wrong) end
	if data.pictures ~= nil then
		local list = {} ---@type table<string, string?>
		for at, said in ipairs(type(data.pictures) == "table" and data.pictures --[[@as unknown[] ]] or {}) do
			if at <= MOST_PICTURES and theme.isPicture(said) then list[assert((said --[[@as string]]):match("[^/]+$"))] = said --[[@as string]] else wrong('"pictures" should be up to 32 names of files in the themes folder') end
		end
		made.pictures = list
	end
	if data.press == "ripple" or data.press == "glow" or data.press == "sink" or data.press == "none" then
		made.press = data.press
	elseif data.press ~= nil then
		wrong('"press" should be ripple, glow, sink or none')
	end
	if data.icons ~= nil and data.icons ~= "" then
		if theme.isPicture(data.icons) then made.icons = data.icons --[[@as string]] else wrong('"icons" should be the name of a folder or a font in the themes folder') end
	end
	if data.images ~= nil then made.images = readImages(data.images, wrong) end
	for _, area in ipairs(widgets.ORDER) do
		if data[area] ~= nil then made[area] = widgets.parse(data[area], wrong, area) end
	end
	if data.stage ~= nil then
		local said = (type(data.stage) == "table" and data.stage or {}) --[[@as table<string, unknown>]]
		local pages, count = {}, 0 ---@type table<string, boolean>, number
		for _, name in ipairs((type(said.pages) == "table" and said.pages or {}) --[[@as unknown[] ]]) do
			if theme.STAGES[name] then
				pages[name --[[@as string]]] = true
				count += 1
			else
				wrong('"stage" can\'t be for ' .. tostring(name))
			end
		end
		if theme.isScript(said.file) and count > 0 then made.stage = { file = said.file --[[@as string]], pages = pages }
		else wrong('"stage" should be like { "file": "world.lua", "pages": ["home", "album"] }') end
	end
	if data.pages ~= nil then made.pages = widgets.parsePages(data.pages, wrong) end
	-- Without a bar the music is stopped somewhere else, or there is one.
	if made.playerBar?.isHidden and not widgets.playsOnTop(made.topbarLayout) and (made.sidebarLayout == nil or widgets.first(made.sidebarLayout, |widget| -> widget.widget == "controls") == nil) then made.playerBar.isHidden = nil end
	-- Whatever a skin takes out, the settings can be reached: that is where another one is chosen.
	if made.topbarLayout ~= nil and widgets.first(made.topbarLayout, widgets.isSettings) == nil and (made.sidebarLayout == nil or widgets.first(made.sidebarLayout, widgets.isSettings) == nil) then
		made.topbarLayout.right = made.topbarLayout.right or {}
		table.insert(made.topbarLayout.right, { widget = "settings" })
	end
	return made
end

--- One value to change in a theme's file.
---@class beat.ThemeEdit
---@field within string? # "colors" or a part of the app, or nothing for the file itself
---@field key string
---@field value string|number|boolean
---@field isRaw boolean? # The value is JSON already: a list, or fields

--- Where a string that starts here ends.
---@param bytes string
---@param from number
---@return number
local function stringEnd(bytes, from)
	local at = from + 1
	while at <= #bytes do
		local byte = bytes:sub(at, at)
		if byte == "\\" then at = at + 1 elseif byte == '"' then return at end
		at = at + 1
	end
	return #bytes
end

--- Where a list or the fields that start here end.
---@param bytes string
---@param from number
---@return number
local function blockEnd(bytes, from)
	local depth, at = 0, from
	while at <= #bytes do
		local byte = bytes:sub(at, at)
		if byte == '"' then
			at = stringEnd(bytes, at)
		elseif byte == "{" or byte == "[" then
			depth = depth + 1
		elseif byte == "}" or byte == "]" then
			depth = depth - 1
			if depth == 0 then return at end
		end
		at = at + 1
	end
	return #bytes
end

--- A theme's file with one value changed, and everything else in it as the person who wrote it left
--- it: what order it is in, how it is indented, and what beat does not know about.
---@param bytes string
---@param edit beat.ThemeEdit
---@return string
function files.edited(bytes, edit)
	local value = type(edit.value) == "string" and not edit.isRaw and json.encode(edit.value) or tostring(edit.value)
	---@type (string|false)[]
	local parents = {}
	local key ---@type string?
	local at, inside = 1, nil ---@type number, number?
	while at <= #bytes do
		local byte = bytes:sub(at, at)
		if (byte == "{" or byte == "[") and key == edit.key and ((edit.within == nil and #parents == 1) or (#parents == 2 and parents[2] == edit.within)) then
			return bytes:sub(1, at - 1) .. value .. bytes:sub(blockEnd(bytes, at) + 1)
		elseif byte == "{" or byte == "[" then
			parents[#parents + 1] = byte == "{" and (key or "") or false
			key = nil
			if (#parents == 1 and edit.within == nil) or (#parents == 2 and parents[2] == edit.within) then inside = at end
		elseif byte == "}" or byte == "]" then
			parents[#parents] = nil
			key = nil
		elseif byte == "," then
			key = nil
		elseif byte:match("[%w%-\"]") then
			local last = byte == '"' and stringEnd(bytes, at) or (bytes:find("[^%w%-%+%.]", at) or #bytes + 1) - 1
			local here = (edit.within == nil and #parents == 1) or (#parents == 2 and parents[2] == edit.within)
			if key ~= nil then
				if here and key == edit.key then return bytes:sub(1, at - 1) .. value .. bytes:sub(last + 1) end
			elseif byte == '"' and bytes:match("^%s*:", last + 1) then
				key = bytes:sub(at + 1, last - 1)
			end
			at = last
		end
		at = at + 1
	end

	if inside == nil then
		if edit.within == nil then return bytes end
		return files.edited(files.withList(bytes, edit.within), edit)
	end
	local rest = bytes:sub(inside + 1)
	local indent = rest:match("^%s*\n([ \t]*)") or (edit.within ~= nil and "\t\t" or "\t")
	local comma = rest:match("^%s*}") and "" or ","
	return bytes:sub(1, inside) .. "\n" .. indent .. '"' .. edit.key .. '": ' .. value .. comma .. rest
end

--- A file that says nothing of its colors, or of a part of the app, with an empty list to put it in.
---@param bytes string
---@param name string
---@return string
function files.withList(bytes, name)
	local first = bytes:find("{", 1, true) or #bytes
	local comma = bytes:match("^%s*}", first + 1) and "" or ","
	return bytes:sub(1, first) .. '\n\t"' .. name .. '": {}' .. comma .. bytes:sub(first + 1)
end

--- Writes changes to a theme's file.
---@param file string # Its name
---@param edits beat.ThemeEdit[]
---@return boolean written
function files.change(file, edits)
	local at = path.join(files.folder(), file)
	local bytes = fs.read(at)
	if bytes == nil then return false end
	for _, edit in ipairs(edits) do bytes = files.edited(bytes, edit) end
	return fs.write(at, bytes) == true
end

--- What a theme's file has in it.
---@param file string
---@return string?
function files.bytes(file) return fs.read(path.join(files.folder(), file)) end

--- Puts back what one had in it.
---@param file string
---@param bytes string
---@return boolean written
function files.restore(file, bytes) return fs.write(path.join(files.folder(), file), bytes) == true end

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
	if made.problem == "Not valid JSON" then return nil, "That isn't a skin file" end
	fs.mkdirAll(files.folder())
	if not fs.write(path.join(files.folder(), name), bytes) then return nil, "Couldn't write to the skins folder" end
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

--- Writes a theme to start from: the one that is on, with everything there is to change in it.
---@param from beat.Theme
---@param accent string # As it was chosen: a color, or "album"
---@param scale number # Without the screen's density, which is not the theme's
---@param said table<string, string> # The colors that were said in terms of others, as they were
---@return string? file # Its name
function files.create(from, accent, scale, said)
	local folder = files.folder()
	fs.mkdirAll(folder)
	local name, number = "my-theme.json", 1
	while fs.exists(path.join(folder, name)) do
		number = number + 1
		name = "my-theme-" .. number .. ".json"
	end

	local tokens = theme.tokens()
	for _, token in ipairs(theme.optional(from.colors)) do tokens[#tokens + 1] = token end
	local lines = {
		"{",
		'	"name": "My skin' .. (number > 1 and " " .. number or "") .. '",',
		'	"base": "' .. (from.isDark and "night" or "day") .. '",',
		'	"corners": ' .. from.corners .. ",",
		'	"border": ' .. from.border .. ",",
		'	"glass": ' .. math.floor(from.glass * 100 + 0.5) .. ",",
		'	"glassPage": ' .. math.floor(from.glassPage * 100 + 0.5) .. ",",
		'	"glassTint": ' .. math.floor(from.glassTint * 100 + 0.5) .. ",",
		'	"scale": ' .. scale .. ",",
		'	"font": ' .. json.encode(from.font) .. ",",
		'	"fontSize": ' .. from.letters / from.scale .. ",",
		'	"density": ' .. from.density .. ",",
		'	"picture": ' .. json.encode(from.picture or "") .. ",",
		'	"pictureBlur": ' .. math.floor(from.pictureBlur * 100 + 0.5) .. ",",
		'	"sidebar": ' .. from.sidebar .. ",",
		'	"roundArtists": ' .. tostring(from.roundArtists) .. ",",
		'	"trackArtists": ' .. tostring(from.trackArtists) .. ",",
		'	"scrollText": ' .. tostring(from.scrollText) .. ",",
		'	"compactLists": ' .. tostring(from.compactLists) .. ",",
		'	"playButtons": ' .. tostring(from.coverPlay) .. ",",
		'	"mobile": ' .. tostring(not from.isDesktop) .. ",",
		'	"press": "' .. from.press .. '",',
		'	"colors": {',
		'		"accent": "' .. accent .. '",'
	}
	for _, key in ipairs({ "fontBold", "visualizer", "background", "overlay" }) do
		local own = from[key] --[[@as string?]]
		if own ~= nil then table.insert(lines, #lines - 1, '	"' .. key .. '": ' .. json.encode(own) .. ",") end
	end
	if from.coverColors ~= nil then table.insert(lines, #lines - 1, '	"coverColors": ' .. json.encode(from.coverColors) .. ",") end
	if from.coverOpacity < 1 then table.insert(lines, #lines - 1, '	"coverOpacity": ' .. math.floor(from.coverOpacity * 100 + 0.5) .. ",") end
	if from.ownFonts ~= nil then table.insert(lines, #lines - 1, '	"fonts": ' .. json.encode(from.ownFonts) .. ",") end
	if from.stage ~= nil then
		local pages = {} ---@type string[]
		for name in pairs(from.stage.pages) do pages[#pages + 1] = name end
		table.sort(pages)
		table.insert(lines, #lines - 1, '	"stage": ' .. json.encode({ file = from.stage.file, pages = pages }) .. ",")
	end
	if next(from.sounds) ~= nil then
		local said = {} ---@type table<string, { file: string, volume: number }>
		for name, own in pairs(from.sounds) do said[name] = { file = own.file, volume = math.floor(own.volume * 100 + 0.5) } end
		table.insert(lines, #lines - 1, '	"sounds": ' .. json.encode(said) .. ",")
	end
	if next(from.marks) ~= nil then table.insert(lines, #lines - 1, '	"marks": ' .. files.writeMarks(from.marks) .. ",") end
	if next(from.pictures) ~= nil then
		local list = {} ---@type string[]
		for _, file in pairs(from.pictures) do list[#list + 1] = file end
		table.sort(list)
		table.insert(lines, #lines - 1, '	"pictures": ' .. json.encode(list) .. ",")
	end
	if from.coverPixels ~= nil then table.insert(lines, #lines - 1, '	"coverPixels": ' .. from.coverPixels .. ",") end
	if not from.hasTitleBar then table.insert(lines, #lines - 1, '	"titleBar": false,') end
	if from.icons ~= nil then table.insert(lines, #lines - 1, '	"icons": ' .. json.encode(from.icons) .. ',\n	"iconTint": ' .. tostring(from.iconTint) .. ",") end
	if next(from.images) ~= nil then table.insert(lines, #lines - 1, '	"images": ' .. files.writeImages(from.images) .. ",") end
	for _, area in ipairs(widgets.ORDER) do
		local layout = from[area] --[[@as beat.PlayerBarLayout?]]
		if layout ~= nil then table.insert(lines, #lines - 1, '	"' .. area .. '": ' .. widgets.write(layout) .. ",") end
	end
	if from.pages ~= nil then table.insert(lines, #lines - 1, '	"pages": ' .. widgets.writePages(from.pages) .. ",") end
	-- Before the colors: what the parts of the one that is on have for themselves.
	for _, part in ipairs(theme.parts()) do
		local own = from.parts[part.key]
		if own ~= nil then
			local says = {}
			if own.corners ~= nil then says[#says + 1] = '"corners": ' .. own.corners end
			if own.border ~= nil then says[#says + 1] = '"border": ' .. own.border end
			if own.edge ~= nil then says[#says + 1] = '"edge": "' .. own.edge .. '"' end
			if own.head ~= nil then says[#says + 1] = '"head": ' .. own.head end
			if own.gap ~= nil then says[#says + 1] = '"gap": ' .. own.gap end
			if own.width ~= nil then says[#says + 1] = '"width": ' .. own.width end
			if own.arrows then says[#says + 1] = '"arrows": true' end
			table.insert(lines, #lines - 1, '	"' .. part.key .. '": { ' .. table.concat(says, ", ") .. " },")
		end
	end
	for at, token in ipairs(tokens) do
		lines[#lines + 1] = '		"' .. token .. '": "' .. (said[token] or token == "play" and from.colors.play == from.colors.accent and "accent" or assert(from.colors[token])) .. '"' .. (at < #tokens and "," or "")
	end
	lines[#lines + 1] = "	}"
	lines[#lines + 1] = "}"
	if not fs.write(path.join(folder, name), table.concat(lines, "\n") .. "\n") then return nil end
	return name
end

return files
