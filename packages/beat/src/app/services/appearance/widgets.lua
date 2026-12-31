-- What a skin puts in the player bar: a list of widgets for each part of it, read from the skin's file and written
-- back to one. Where each of them ends up is worked out in `components/chrome/bar_places.lua`.
local json = require("json")
local theme = require("beat.app.services.appearance.theme")

local widgets = {}

--- More than anyone has room for: a file from somewhere else is not to keep the app busy.
widgets.MOST = 40

--- One thing in the bar. What it does not say is up to the widget. Sizes are before the scale.
---@class beat.Widget
---@field widget string
---@field items beat.Widget[]? # In a row or a stack
---@field gap number?
---@field width (number|string)? # A string is a share of the window, as "80%"
---@field height number?
---@field size (number|string)? # A string is one of the heights text has
---@field playSize number?
---@field x number? # How far it is moved from where it would be
---@field y number?
---@field align string?
---@field show string?
---@field weight string?
---@field color string?
---@field buttons string[]?
---@field thickness number?
---@field thumb boolean?
---@field clocks boolean?
---@field slider string?
---@field file string?
---@field pad number? # In a row or a stack, around what is in it
---@field fill string? # And what it is filled with
---@field edge string?
---@field keys boolean? # Controls with a face of their own
---@field keyWidth number?
---@field pictures table<string, string>? # And the ones drawn by the skin, by the button

---@class beat.PlayerBarLayout
---@field height number?
---@field padding number? # Left of the first widget and right of the last
---@field gap number? # Between the widgets of a group
---@field apart number? # The least there is between two groups
---@field between boolean? # The middle one is centred between the others rather than in the window
---@field behind beat.Widget[]? # Under everything else, each as large as the bar
---@field top beat.Widget[]? # Along the edges, across the whole window
---@field bottom beat.Widget[]?
---@field left beat.Widget[]?
---@field center beat.Widget[]?
---@field right beat.Widget[]?

---@type ("behind"|"top"|"left"|"center"|"right"|"bottom")[]
widgets.GROUPS = { "behind", "top", "left", "center", "right", "bottom" }

--- The bar beat has when a skin says nothing of it.
---@type beat.PlayerBarLayout
widgets.DEFAULT = {
	between = true,
	behind = { { widget = "visualizer" } },
	left = { { widget = "controls" } },
	center = {
		{
			widget = "stack",
			gap = 5,
			-- The cover is what is centred: the seek bar hangs under it.
			height = 40,
			items = {
				{
					widget = "row",
					gap = 10,
					items = {
						{ widget = "cover" },
						{
							widget = "stack",
							gap = 2,
							items = {
								{ widget = "text", show = "title", weight = "semibold" },
								{ widget = "text", show = "artist", size = "sm", color = "muted" }
							}
						}
					}
				},
				{ widget = "progress", width = "80%" }
			}
		}
	},
	right = { { widget = "open" }, { widget = "volume" } },
	gap = 8
}

local BUTTONS = { shuffle = true, previous = true, play = true, next = true, ["repeat"] = true }
local WORDS = { title = "{title}", artist = "{artist}", album = "{album}", time = "{position} / {duration}" }
local FIELDS = { title = true, artist = true, album = true, position = true, duration = true }

--- What can be said of a thing: a number between two others, one of some words, or a check of its own, which answers
--- what it comes to and nothing where it is wrong.
---@alias beat.WidgetRule number[] | table<string, true> | (fun(value: unknown): unknown)

---@param value unknown
local function boolean(value) if type(value) == "boolean" then return value end return nil end

---@param value unknown
local function width(value)
	if type(value) == "string" then
		local share = tonumber(value:match("^(%d+%.?%d*)%%$"))
		return share ~= nil and share > 0 and share <= 100 and value or nil
	end
	return type(value) == "number" and math.max(1, math.min(4000, value)) or nil
end

---@param value unknown
local function colour(value)
	if type(value) ~= "string" then return nil end
	return (theme.isToken(value) or value == "accent" or value:match("^#%x%x%x%x%x%x$") ~= nil) and value or nil
end

---@param value unknown
local function shown(value)
	if type(value) ~= "string" or #value > 200 then return nil end
	if WORDS[value] ~= nil then return value end
	local isKnown = value:find("%S") ~= nil
	for field in value:gmatch("{(.-)}") do isKnown = isKnown and FIELDS[field] == true end
	return isKnown and value or nil
end

---@param value unknown
local function buttons(value)
	if type(value) ~= "table" then return nil end
	local list = {} ---@type string[]
	for at, name in ipairs(value --[[@as unknown[] ]]) do
		if BUTTONS[name] == nil or at > 10 then return nil end
		list[at] = name --[[@as string]]
	end
	return list[1] ~= nil and list or nil
end

-- What a button can look like, besides the names of the buttons.
local FACES = { shuffle = true, previous = true, play = true, pause = true, next = true, ["repeat"] = true }

---@param value unknown
local function pictures(value)
	if type(value) ~= "table" then return nil end
	local made = {} ---@type table<string, string>
	for name, file in pairs(value --[[@as table<unknown, unknown>]]) do
		if type(name) ~= "string" or not FACES[name] and not FACES[name:match("^(.-)Pressed$") or ""] or not theme.isPicture(file) then return nil end
		made[name] = file --[[@as string]]
	end
	return next(made) ~= nil and made or nil
end

---@param value unknown
local function fill(value) return type(value) == "string" and theme.isFill(value) and value or nil end

---@param value unknown
local function file(value) return theme.isPicture(value) and value or nil end

local EDGE = { raised = true, sunken = true }
local SIDE = { start = true, center = true, ["end"] = true }

-- What each widget can be told, besides where it is.
---@type table<string, table<string, beat.WidgetRule>>
local RULES = {
	cover = { size = { 16, 200 } },
	text = {
		show = shown, width = width, align = SIDE, color = colour,
		size = { xs = true, sm = true, base = true, md = true, lg = true, xl = true, xxl = true },
		weight = { regular = true, medium = true, semibold = true, bold = true }
	},
	progress = { width = width, thickness = { 1, 40 }, thumb = boolean, clocks = boolean, color = colour },
	controls = { size = { 16, 80 }, playSize = { 16, 120 }, gap = { 0, 80 }, buttons = buttons, keys = boolean, keyWidth = { 16, 200 }, pictures = pictures },
	volume = { size = { 16, 80 }, slider = { popup = true, open = true }, width = width },
	open = { size = { 16, 80 } },
	visualizer = { width = width, height = { 4, 300 } },
	picture = { file = file, width = width, height = { 4, 300 } },
	spacer = { width = width },
	row = { gap = { 0, 200 }, width = width, height = { 1, 300 }, pad = { 0, 40 }, fill = fill, edge = EDGE },
	stack = { gap = { 0, 200 }, width = width, height = { 1, 300 }, align = SIDE, pad = { 0, 40 }, fill = fill, edge = EDGE }
}
-- What is the same for all of them.
local NUDGE = { -500, 500 }
-- In what order they are written.
local ORDER = { "show", "file", "buttons", "size", "playSize", "width", "height", "thickness", "keys", "keyWidth", "gap", "pad", "fill", "edge", "align", "weight", "color", "thumb", "clocks", "slider", "x", "y" }

---@param rule beat.WidgetRule
---@param value unknown
---@return unknown # Nil where it is wrong
local function checked(rule, value)
	if type(rule) == "function" then return rule(value) end
	local range = rule --[[@as number[] ]]
	local least, most = range[1], range[2]
	if least ~= nil and most ~= nil then
		if type(value) ~= "number" or value ~= value then return nil end
		return math.max(least, math.min(most, value))
	end
	return type(value) == "string" and (rule --[[@as table<string, true>]])[value] and value or nil
end

--- Whether a text can say this.
---@param value unknown
---@return boolean
function widgets.canShow(value) return shown(value) ~= nil end

--- What a text says before anything is put into it.
---@param widget beat.Widget
---@return string
function widgets.template(widget)
	local show = widget.show or "title"
	return WORDS[show] or show
end

--- Reads one list of widgets. One that is wrong is left out, or what is wrong of it, and the rest is still there.
---@param said unknown
---@param where string
---@param wrong fun(text: string)
---@param count { left: number }
---@return beat.Widget[]
local function readList(said, where, wrong, count)
	local list = {} ---@type beat.Widget[]
	if type(said) ~= "table" or said[1] == nil and next(said) ~= nil then
		wrong('"' .. where .. '" of the player bar should be a list of widgets')
		return list
	end
	for _, entry in ipairs(said --[[@as unknown[] ]]) do
		local fields = (type(entry) == "table" and entry or { widget = entry }) --[[@as table<string, unknown>]]
		local kind = fields.widget
		local rules = type(kind) == "string" and RULES[kind] or nil
		if rules == nil then
			wrong('No widget called "' .. tostring(kind) .. '"')
		elseif count.left == 0 then
			wrong("Too many widgets in the player bar")
			return list
		else
			count.left = count.left - 1
			local made = { widget = kind } --[[@as table<string, unknown>]]
			for key, value in pairs(fields) do
				local rule = (key == "x" or key == "y") and NUDGE or rules[key]
				if key == "items" and (kind == "row" or kind == "stack") then
					made.items = readList(value, kind --[[@as string]], wrong, count)
				elseif key ~= "widget" then
					if rule == nil then
						wrong('A "' .. kind .. '" has no "' .. tostring(key) .. '"')
					else
						made[key] = checked(rule, value)
						if made[key] == nil then wrong('The "' .. key .. '" of a "' .. kind .. '" is not right') end
					end
				end
			end
			if (kind == "row" or kind == "stack") and made.items == nil then made.items = {} end
			if kind == "picture" and made.file == nil then wrong('A "picture" needs a "file"') else list[#list + 1] = made --[[@as beat.Widget]] end
		end
	end
	return list
end

---@type table<string, beat.WidgetRule>
local BAR = { height = { 40, 240 }, padding = { 0, 200 }, gap = { 0, 200 }, apart = { 0, 400 }, between = boolean }

--- The bar a skin's file describes.
---@param said unknown
---@param wrong fun(text: string)
---@return beat.PlayerBarLayout?
function widgets.parse(said, wrong)
	if type(said) ~= "table" then
		wrong('"playerBar" should be a list like { "left": ["cover"] }')
		return nil
	end
	local made, count = {}, { left = widgets.MOST } ---@type table<string, unknown>, { left: number }
	for _, group in ipairs(widgets.GROUPS) do
		if said[group] ~= nil then made[group] = readList(said[group], group, wrong, count) end
	end
	for key, value in pairs(said --[[@as table<string, unknown>]]) do
		if BAR[key] ~= nil then
			made[key] = checked(BAR[key], value)
			if made[key] == nil then wrong('The "' .. key .. '" of the player bar is not right') end
		elseif made[key] == nil then
			wrong('The player bar has no "' .. tostring(key) .. '"')
		end
	end
	return made --[[@as beat.PlayerBarLayout]]
end

---@param widget beat.Widget
---@param indent string
---@return string
local function written(widget, indent)
	local fields = widget --[[@as table<string, unknown>]]
	local parts = { '"widget": ' .. json.encode(widget.widget) }
	for _, key in ipairs(ORDER) do
		local value = fields[key]
		if key == "buttons" and type(value) == "table" then
			local names = {}
			for at, name in ipairs(value --[[@as string[] ]]) do names[at] = json.encode(name) end
			parts[#parts + 1] = '"buttons": [' .. table.concat(names, ", ") .. "]"
		elseif value ~= nil then
			parts[#parts + 1] = json.encode(key) .. ": " .. (type(value) == "string" and json.encode(value) or tostring(value))
		end
	end
	if widget.pictures ~= nil then
		local names = {} ---@type string[]
		for name, file in pairs(widget.pictures) do names[#names + 1] = json.encode(name) .. ": " .. json.encode(file) end
		table.sort(names)
		parts[#parts + 1] = '"pictures": { ' .. table.concat(names, ", ") .. " }"
	end
	if widget.items ~= nil then parts[#parts + 1] = '"items": ' .. widgets.writeList(widget.items, indent) end
	return "{ " .. table.concat(parts, ", ") .. " }"
end

---@param list beat.Widget[]
---@param indent string
---@return string
function widgets.writeList(list, indent)
	if list[1] == nil then return "[]" end
	local lines = {} ---@type string[]
	for at, widget in ipairs(list) do lines[at] = indent .. "\t" .. written(widget, indent .. "\t") end
	return "[\n" .. table.concat(lines, ",\n") .. "\n" .. indent .. "]"
end

--- A bar as a skin's file says it.
---@param layout beat.PlayerBarLayout
---@return string
function widgets.write(layout)
	local fields, lines = layout --[[@as table<string, unknown>]], {} ---@type table<string, unknown>, string[]
	for _, key in ipairs({ "height", "padding", "gap", "apart", "between" }) do
		if fields[key] ~= nil then lines[#lines + 1] = '\t\t"' .. key .. '": ' .. tostring(fields[key]) end
	end
	for _, group in ipairs(widgets.GROUPS) do
		local list = layout[group] --[[@as beat.Widget[]?]]
		if list ~= nil and list[1] ~= nil then lines[#lines + 1] = '\t\t"' .. group .. '": ' .. widgets.writeList(list, "\t\t") end
	end
	return "{\n" .. table.concat(lines, ",\n") .. "\n\t}"
end

return widgets
