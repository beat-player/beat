-- What a skin puts in the player bar, the top bar and the sidebar: a list of widgets for each part of them, read from
-- the skin's file and written back to one. Where each of them ends up is worked out in `components/chrome/bar_places.lua`.
local json = require("json")
local theme = require("beat.app.services.appearance.theme")

local widgets = {}

-- The least of a button that has to be in the window.
local SEEN = 14

--- More than anyone has room for: a file from somewhere else is not to keep the app busy.
widgets.MOST = 40

--- One thing in the bar. What it does not say is up to the widget. Sizes are before the scale.
---@class beat.Widget
---@field widget string
---@field items beat.Widget[]? # In a row or a stack, or where each says in a free box
---@field gap number?
---@field width (number|string)? # A string is a share of the window, as "80%", or as wide as the "sidebar" or the "aside" is
---@field height number?
---@field size (number|string)? # A string is one of the heights text has
---@field playSize number?
---@field x number? # How far it is moved from where it would be
---@field y number?
---@field align string?
---@field show string?
---@field weight string?
---@field font string? # One of the skin's, by its name for it
---@field digits boolean? # Written with the numbers the skin drew
---@field color string?
---@field buttons string[]?
---@field thickness number?
---@field thumb boolean?
---@field clocks boolean?
---@field slider string?
---@field icon boolean? # Whether there is one before the slider of the volume
---@field file string?
---@field letters boolean? # Written with the letters the skin drew
---@field band number? # Of a fader: nought is the preamp
---@field lines boolean? # Tracks as plain lines
---@field colors string[]? # Of a visualizer, from its floor up
---@field script string? # The file of what draws a visualizer
---@field isHidden boolean? # Buttons that are in a picture already: only where to press
---@field pad number? # In a row or a stack, around what is in it; of links and a tree, at their sides
---@field fill string? # And what it is filled with
---@field edge string?
---@field keys boolean? # Controls with a face of their own
---@field keyWidth number?
---@field isPlain boolean? # Controls whose play button is an icon like the others, links without a box around the page that is open
---@field capitals boolean? # Links in capital letters
---@field icons boolean? # And whether they have icons
---@field all boolean? # A row over the artists that is for all of them
---@field times boolean? # Whether a queue says how long each song is
---@field pictures table<string, string>? # And the ones drawn by the skin, by the button
---@field pages string[]? # Which pages links go to
---@field labels boolean? # Whether those say so
---@field count number? # How many playlists
---@field heading boolean?
---@field create boolean? # Whether there is a button for a new one under them
---@field menus string[]? # Which menus a menu bar has
---@field branches string[]? # And what a tree of the library has
---@field part string? # Which of a page's own parts it is; "page" is all of it
---@field rows number? # How many rows of covers one of those has
---@field current boolean? # Whether a queue begins with what plays

--- Which of the window's parts a list of widgets is for.
--- One of the bars, or a page: "page:" and its kind. The full player is "page:player".
---@alias beat.WidgetArea "playerBar"|"topbarLayout"|"sidebarLayout"|"asideLayout"|string

---@class beat.PlayerBarLayout
---@field height number?
---@field padding number? # Left of the first widget and right of the last
---@field gap number? # Between the widgets of a group
---@field apart number? # The least there is between two groups
---@field align string? # In the sidebar, where what is narrower than it goes
---@field isFixed boolean? # A sidebar that is as wide as the skin says, whatever the window is
---@field isBelow boolean? # A top bar that is under the page
---@field isWide boolean? # One that is over the sidebar as well
---@field width number? # Of what is on the right of the page
---@field isAlways boolean? # That, or the player bar, is there without music too
---@field isHidden boolean? # There is no player bar: what it has is in the sidebar
---@field between boolean? # The middle one is centred between the others rather than in the window
---@field behind beat.Widget[]? # Under everything else, each as large as the bar
---@field top beat.Widget[]? # Along the edges, across the whole window
---@field bottom beat.Widget[]?
---@field left beat.Widget[]?
---@field center beat.Widget[]?
---@field right beat.Widget[]?
---@field items beat.Widget[]? # On a page, from its top to its end
---@field visualizer boolean? # Behind the full player

---@type ("behind"|"top"|"left"|"center"|"right"|"bottom"|"items")[]
widgets.GROUPS = { "behind", "top", "left", "center", "right", "bottom", "items" }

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

--- The top bar and the sidebar as they are without a skin. Those are not drawn from this, but the same comes out.
---@type beat.PlayerBarLayout
widgets.TOPBAR = {
	padding = 32,
	gap = 10,
	apart = 18,
	left = { { widget = "back" }, { widget = "forward" }, { widget = "search" } },
	right = { { widget = "tasks" }, { widget = "settings" } }
}
---@type beat.PlayerBarLayout
widgets.SIDEBAR = {
	padding = 16,
	gap = 4,
	top = { { widget = "logo" }, { widget = "divider" }, { widget = "links" }, { widget = "divider" }, { widget = "spacer", width = 16 }, { widget = "playlists" } }
}

---@class beat.WidgetAreaKind
---@field label string
---@field default beat.PlayerBarLayout
---@field groups string[]
---@field rules table<string, beat.WidgetRule>

local BUTTONS = { shuffle = true, previous = true, play = true, pause = true, stop = true, next = true, ["repeat"] = true, library = true, player = true, queue = true, more = true, equalizer = true,
	close = true, minimize = true, maximize = true, folder = true, clear = true, search = true, settings = true, home = true, playlists = true, equalizerPower = true, lyrics = true }
local WORDS = { title = "{title}", artist = "{artist}", album = "{album}", time = "{position} / {duration}" }
local FIELDS = { title = true, artist = true, album = true, position = true, duration = true, khz = true, side = true, year = true, format = true,
	page = true, songs = true, albums = true, length = true, queued = true }

--- What can be said of a thing: a number between two others, one of some words, or a check of its own, which answers
--- what it comes to and nothing where it is wrong.
---@alias beat.WidgetRule number[] | table<string, true> | (fun(value: unknown): unknown)

---@param value unknown
local function boolean(value) if type(value) == "boolean" then return value end return nil end

---@param value unknown
local function width(value)
	if value == "sidebar" or value == "aside" then return value end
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

--- Pages by the name each is known by, a plugin's among them.
---@param value unknown
local function pages(value)
	if type(value) ~= "table" then return nil end
	local list = {} ---@type string[]
	for at, name in ipairs(value --[[@as unknown[] ]]) do
		if type(name) ~= "string" or #name > 80 or at > 20 then return nil end
		list[at] = name
	end
	return list[1] ~= nil and list or nil
end

--- What a tree of the library can have, in the order it has it.
---@type string[]
widgets.BRANCHES = { "recent", "artists", "albums", "genres", "years", "playlists" }
---@type string[]
widgets.MENUS = { "beat", "file", "view", "play", "tools", "help" }

--- A check for a list of a few names, each once at most.
---@param known string[]
---@return fun(value: unknown): unknown
local function someOf(known)
	return function(value)
		if type(value) ~= "table" then return nil end
		local list, isLeft = {}, {} ---@type string[], table<unknown, true?>
		for _, name in ipairs(known) do isLeft[name] = true end
		for at, name in ipairs(value --[[@as unknown[] ]]) do
			if not isLeft[name] then return nil end
			isLeft[name], list[at] = nil, name --[[@as string]]
		end
		return list[1] ~= nil and list or nil
	end
end

-- What a button can look like, besides the names of the buttons.
local FACES = { shuffle = true, shuffleOn = true, previous = true, play = true, pause = true, stop = true, next = true, ["repeat"] = true, repeatOn = true, library = true, player = true, queue = true, more = true, equalizer = true, equalizerPower = true, equalizerPowerOn = true, folder = true, home = true, settings = true, playlists = true, search = true, lyrics = true }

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

---@param value unknown
local function script(value) return theme.isScript(value) and value or nil end

---@param value unknown
local function name(value) return type(value) == "string" and #value <= 80 and value ~= "" and value or nil end

--- The colors of a visualizer from its floor up.
---@param value unknown
local function barColors(value)
	if type(value) ~= "table" then return nil end
	local list = {} ---@type string[]
	for at, one in ipairs(value --[[@as unknown[] ]]) do
		if type(one) ~= "string" or not one:match("^#%x%x%x%x%x%x$") or at > 32 then return nil end
		list[at] = one
	end
	return list[1] ~= nil and list or nil
end

--- One of the fonts of the skin, by its name for it.
---@param value unknown
---@return string?
local function fontName(value) return type(value) == "string" and #value <= 40 and value:match("^[%w _%-]+$") or nil end

local EDGE = { raised = true, sunken = true }
local SIDE = { start = true, center = true, ["end"] = true }

-- What each widget can be told, besides where it is.
---@type table<string, table<string, beat.WidgetRule>>
local RULES = {
	cover = { size = { 16, 400 } },
	text = {
		show = shown, font = fontName, digits = boolean, letters = boolean, gap = { 0, 40 }, width = width, align = SIDE, color = colour,
		size = { xs = true, sm = true, base = true, md = true, lg = true, xl = true, xxl = true, hero = true },
		weight = { regular = true, medium = true, semibold = true, bold = true }
	},
	progress = { width = width, thickness = { 1, 40 }, thumb = boolean, clocks = boolean, color = colour },
	controls = { size = { 6, 80 }, playSize = { 6, 120 }, gap = { 0, 80 }, buttons = buttons, keys = boolean, keyWidth = { 8, 200 }, pictures = pictures, isHidden = boolean, isPlain = boolean },
	volume = { size = { 16, 80 }, slider = { popup = true, open = true }, icon = boolean, width = width },
	open = { size = { 16, 80 } },
	visualizer = { width = width, height = { 4, 1200 }, colors = barColors, script = script },
	fader = { band = { 0, 10 }, width = { 4, 200 }, height = { 16, 600 } },
	curve = { width = width, height = { 8, 600 }, colors = barColors, color = colour },
	drag = { width = width, height = { 1, 1200 }, edge = { corner = true } },
	picture = { file = file, width = width, height = { 4, 300 } },
	spacer = { width = width },
	logo = {},
	links = { pages = pages, labels = boolean, pad = { 0, 60 }, isPlain = boolean, capitals = boolean, icons = boolean, gap = { 0, 80 }, width = { 40, 240 } },
	playlists = { count = { 0, 12 }, heading = boolean, create = boolean },
	divider = {},
	menu = { menus = someOf(widgets.MENUS) },
	tree = { branches = someOf(widgets.BRANCHES), pad = { 0, 60 } },
	queue = { current = boolean, size = { 24, 120 }, times = boolean },
	artists = { size = { 24, 120 }, all = boolean },
	letters = { size = { 10, 40 } },
	part = {
		part = name, font = fontName, width = width, rows = { 1, 12 }, heading = boolean, lines = boolean, align = SIDE, color = colour,
		size = { xs = true, sm = true, base = true, md = true, lg = true, xl = true, xxl = true, hero = true },
		weight = { regular = true, medium = true, semibold = true, bold = true }
	},
	rating = { size = { 8, 60 } },
	back = { size = { 16, 80 } },
	forward = { size = { 16, 80 } },
	search = { width = width },
	tasks = { size = { 16, 80 } },
	settings = { size = { 16, 80 } },
	row = { gap = { 0, 200 }, width = width, height = { 1, 300 }, pad = { 0, 40 }, fill = fill, edge = EDGE },
	free = { file = file, width = { 16, 1200 }, height = { 16, 600 } },
	stack = { gap = { 0, 200 }, width = width, height = { 1, 300 }, align = SIDE, pad = { 0, 40 }, fill = fill, edge = EDGE }
}
--- For the widgets of plugins: what a field of one can be checked with, besides two numbers it is between and the words it can be.
---@type table<string, beat.WidgetRule>
widgets.checks = { width = width, color = colour, font = fontName, boolean = boolean, side = SIDE, weight = { regular = true, medium = true, semibold = true, bold = true } }

--- A widget of a plugin.
---@class beat.WidgetDefinition
---@field label string # What the skin editor calls it
---@field short string?
---@field icon string
---@field height number # Before the scale, unless the skin says
---@field width number? # In a bar. Beside the page and on one it is as wide as that
---@field fields table<string, beat.WidgetRule>? # What a skin can say of it. Every widget has `x` and `y`
---@field make table<string, unknown>? # What a new one says
---@field options beat.WidgetOption[]? # What can be changed of it in the skin editor
---@field draw beat.components.chrome.WidgetDraw

---@class beat.WidgetOption
---@field key string
---@field label string
---@field least number? # Of a number
---@field most number?
---@field default number?
---@field choices unknown[][]? # Or what each is called and what it is kept as

---@type table<string, beat.WidgetDefinition?>
widgets.added = {}

-- What is the same for all of them.
local NUDGE = { -1200, 1200 }
-- In what order they are written.
local ORDER = { "part", "band", "rows", "lines", "current", "show", "font", "file", "digits", "letters", "colors", "script", "isHidden", "isPlain", "capitals", "icons", "all", "times", "buttons", "pages", "menus", "branches", "labels", "count", "heading", "create", "size", "playSize", "width", "height", "thickness", "keys", "keyWidth", "gap", "pad", "fill", "edge", "align", "weight", "color", "thumb", "clocks", "slider", "icon", "x", "y" }

---@param kind string
---@param definition beat.WidgetDefinition
---@return fun() undo
function widgets.add(kind, definition)
	if RULES[kind] ~= nil then error("widget " .. kind .. " is registered twice", 0) end
	local fields = definition.fields or {}
	RULES[kind], widgets.added[kind] = fields, definition
	local isKnown = {} ---@type table<string, true?>
	for _, key in ipairs(ORDER) do isKnown[key] = true end
	local own = {} ---@type string[]
	for key in pairs(fields) do
		if not isKnown[key] then own[#own + 1] = key end
	end
	table.sort(own)
	for _, key in ipairs(own) do ORDER[#ORDER + 1] = key end
	return function()
		if widgets.added[kind] == definition then RULES[kind], widgets.added[kind] = nil, nil end
	end
end

---@param kind string
---@return beat.WidgetDefinition?
function widgets.definitionOf(kind) return widgets.added[kind] end

--- Those of the plugins that were there before the app was built again.
function widgets.clearAdded()
	for kind in pairs(widgets.added) do RULES[kind] = nil end
	widgets.added = {}
end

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

--- Whether others are inside of it.
---@param kind unknown
---@return boolean
function widgets.isBox(kind) return kind == "row" or kind == "stack" or kind == "free" end

-- What a page has, and nothing else.
local PAGES_ONLY = { part = true } ---@type table<string, true?>
-- What is as tall as there is room for, and what is a part of the sidebar.
local SIDES_ONLY = { queue = true, artists = true } ---@type table<string, true?>
local SIDEBAR_ONLY = { playlists = true, tree = true } ---@type table<string, true?>

--- Reads one list of widgets. One that is wrong is left out, or what is wrong of it, and the rest is still there.
---@param said unknown
---@param where string
---@param wrong fun(text: string)
---@param count { left: number }
---@param area beat.WidgetArea
---@return beat.Widget[]
local function readList(said, where, wrong, count, area)
	local list = {} ---@type beat.Widget[]
	if type(said) ~= "table" or said[1] == nil and next(said) ~= nil then
		wrong('"' .. where .. '" of the ' .. widgets.kindOf(area).label .. ' should be a list of widgets')
		return list
	end
	for _, entry in ipairs(said --[[@as unknown[] ]]) do
		local fields = (type(entry) == "table" and entry or { widget = entry }) --[[@as table<string, unknown>]]
		local kind = fields.widget
		local rules = type(kind) == "string" and RULES[kind] or nil
		if rules == nil then
			wrong('No widget called "' .. tostring(kind) .. '"')
		elseif count.left == 0 then
			wrong("Too many widgets in the " .. widgets.kindOf(area).label)
			return list
		elseif not widgets.fits(area, kind --[[@as string]]) then
			wrong('"' .. kind .. '" can only be ' .. (PAGES_ONLY[kind --[[@as string]]] and "on a page" or SIDES_ONLY[kind --[[@as string]]] and "beside the page" or "in the sidebar"))
		else
			count.left = count.left - 1
			local made = { widget = kind } --[[@as table<string, unknown>]]
			for key, value in pairs(fields) do
				local rule = (key == "x" or key == "y") and NUDGE or rules[key]
				if key == "items" and widgets.isBox(kind) then
					made.items = readList(value, kind --[[@as string]], wrong, count, area)
				elseif key ~= "widget" then
					if rule == nil then
						wrong('A "' .. kind .. '" has no "' .. tostring(key) .. '"')
					else
						made[key] = checked(rule, value)
						if made[key] == nil then wrong('The "' .. key .. '" of a "' .. kind .. '" is not right') end
					end
				end
			end
			if widgets.isBox(kind) and made.items == nil then made.items = {} end
			if kind == "picture" and made.file == nil then wrong('A "picture" needs a "file"') else list[#list + 1] = made --[[@as beat.Widget]] end
		end
	end
	return list
end

---@type table<string, beat.WidgetRule>
local BAR = { height = { 40, 240 }, padding = { 0, 200 }, gap = { 0, 200 }, apart = { 0, 400 }, between = boolean, isHidden = boolean, isAlways = boolean }

---@type table<beat.WidgetArea, beat.WidgetAreaKind>
widgets.AREAS = {
	playerBar = { label = "player bar", default = widgets.DEFAULT, groups = widgets.GROUPS, rules = BAR },
	topbarLayout = {
		label = "top bar", default = widgets.TOPBAR, groups = { "left", "center", "right" },
		rules = { height = { 30, 160 }, padding = { 0, 200 }, gap = { 0, 200 }, apart = { 0, 400 }, between = boolean, isBelow = boolean, isWide = boolean }
	},
	sidebarLayout = { label = "sidebar", default = widgets.SIDEBAR, groups = { "top", "bottom" }, rules = { padding = { 0, 60 }, gap = { 0, 80 }, align = SIDE, isFixed = boolean } },
	asideLayout = { label = "side panel", default = {}, groups = { "top", "bottom" }, rules = { width = { 160, 480 }, padding = { 0, 60 }, gap = { 0, 80 }, align = SIDE, isAlways = boolean } }
}
---@type beat.WidgetArea[]
widgets.ORDER = { "topbarLayout", "sidebarLayout", "asideLayout", "playerBar" }

--- Whether a widget can be in a part of the window. A list of playlists is as tall as there is room for.
---@param area beat.WidgetArea
---@param kind string
---@return boolean
function widgets.fits(area, kind)
	if PAGES_ONLY[kind] then return widgets.pageOf(area) ~= nil end
	if area == "asideLayout" then return not SIDEBAR_ONLY[kind] and kind ~= "links" and kind ~= "logo" end
	return not SIDEBAR_ONLY[kind] and not SIDES_ONLY[kind] or area == "sidebarLayout"
end

---@type beat.WidgetAreaKind
local PAGE = { label = "page", default = {}, groups = { "items" }, rules = { gap = { 0, 200 }, align = SIDE, visualizer = boolean } }

--- What a part of the window can have. Every page can have the same.
---@param area beat.WidgetArea
---@return beat.WidgetAreaKind
function widgets.kindOf(area) return widgets.AREAS[area] or PAGE end

--- Which page an area is, for one that is a page.
---@param area beat.WidgetArea
---@return string?
function widgets.pageOf(area) return area:match("^page:(.+)$") end

-- Where the skin is changed from stays as it is, whatever a skin says.
local FIXED = { settings = true, themes = true, plugins = true }

--- Whether a skin can say what is on a page.
---@param kind string
---@return boolean
function widgets.canArrange(kind) return not FIXED[kind] end

--- Whether a widget is one of a page's own parts, or has one in it.
---@param widget beat.Widget
---@return boolean
function widgets.hasPart(widget)
	if widget.widget == "part" then return true end
	for _, item in ipairs(widget.items or {}) do
		if widgets.hasPart(item) then return true end
	end
	return false
end

---@param list beat.Widget[]
---@param is fun(widget: beat.Widget): boolean
---@return beat.Widget?
local function firstIn(list, is)
	for _, widget in ipairs(list) do
		if is(widget) then return widget end
		local inside = widget.items ~= nil and firstIn(widget.items, is) or nil
		if inside ~= nil then return inside end
	end
	return nil
end

--- The first widget of a layout that is one of some.
---@param layout beat.PlayerBarLayout
---@param is fun(widget: beat.Widget): boolean
---@return beat.Widget?
function widgets.first(layout, is)
	for _, group in ipairs(widgets.GROUPS) do
		local found = firstIn(layout[group] --[[@as beat.Widget[]?]] or {}, is)
		if found ~= nil then return found end
	end
	return nil
end

--- Whether a skin has in its bars what the desktop's title bar is for: something to move the window by and to close it with.
---@param topbar beat.PlayerBarLayout?
---@param sidebar beat.PlayerBarLayout?
---@return boolean
function widgets.canLoseFrame(topbar, sidebar)
	local canDrag, canClose = false, false
	for _, layout in ipairs({ topbar or {}, sidebar or {} }) do
		canDrag = canDrag or widgets.first(layout, |widget| -> widget.widget == "drag" and widget.edge == nil) ~= nil
		canClose = canClose or widgets.first(layout, function(widget)
			for _, button in ipairs(widget.widget == "controls" and widget.buttons or {}) do
				if button == "close" then return true end
			end
			return false
		end) ~= nil
	end
	return canDrag and canClose
end

---@param widget beat.Widget
---@return boolean
local function canPlay(widget)
	if widget.widget ~= "controls" then return false end
	for _, button in ipairs(widget.buttons or { "play" }) do
		if button == "play" then return true end
	end
	return false
end

--- Whether the music is started and stopped from the top bar, which leaves the player bar nothing to be there for.
---@param topbar beat.PlayerBarLayout?
---@return boolean
function widgets.playsOnTop(topbar) return topbar ~= nil and widgets.first(topbar, canPlay) ~= nil end

--- Whether anything is in the panel on the right.
---@param layout beat.PlayerBarLayout?
---@return boolean
function widgets.hasAside(layout) return layout?.top?.[1] ~= nil or layout?.bottom?.[1] ~= nil end

--- What is in the player bar. A skin that has none has the one of beat where there is no room for what it has instead.
---@param layout beat.PlayerBarLayout?
---@return beat.PlayerBarLayout
function widgets.barOf(layout) return layout ~= nil and not layout.isHidden and layout or widgets.DEFAULT end

--- Whether one of a skin's ways into the settings can be seen and pressed: in the window, and not a speck.
---@param list beat.BarPlace[]
---@param width number # Of what they are in, as is the height
---@param height number
---@return boolean
function widgets.canReachSettings(list, width, height)
	for _, place in ipairs(list) do
		if widgets.isSettings(place.widget) then
			local across = math.min(width, place.x + place.width) - math.max(0, place.x)
			local down = math.min(height, place.y + place.height) - math.max(0, place.y)
			if across >= SEEN and down >= SEEN then return true end
		end
	end
	return false
end

--- Whether a widget is a way into the settings.
---@param widget beat.Widget
---@return boolean
function widgets.isSettings(widget)
	if widget.widget == "settings" then return true end
	for _, button in ipairs(widget.widget == "controls" and widget.buttons or {}) do
		if button == "settings" then return true end
	end
	if widget.widget == "menu" then
		for _, menu in ipairs(widget.menus or widgets.MENUS) do
			if menu == "tools" then return true end
		end
	end
	for _, page in ipairs(widget.widget == "links" and widget.pages or {}) do
		if page == "settings" then return true end
	end
	return false
end

--- The bar a skin's file describes.
---@param said unknown
---@param wrong fun(text: string)
---@param area beat.WidgetArea? # Default the player bar
---@return beat.PlayerBarLayout?
function widgets.parse(said, wrong, area)
	area = area or "playerBar"
	local kind = widgets.kindOf(area)
	if type(said) ~= "table" then
		wrong('"' .. area .. '" should be a list like { "' .. (area == "sidebarLayout" and "top" or widgets.pageOf(area) ~= nil and "items" or "left") .. '": ["cover"] }')
		return nil
	end
	local made, count = {}, { left = widgets.MOST } ---@type table<string, unknown>, { left: number }
	for _, group in ipairs(kind.groups) do
		if said[group] ~= nil then made[group] = readList(said[group], group, wrong, count, area) end
	end
	for key, value in pairs(said --[[@as table<string, unknown>]]) do
		local rule = kind.rules[key]
		if rule ~= nil then
			made[key] = checked(rule, value)
			if made[key] == nil then wrong('The "' .. key .. '" of the ' .. kind.label .. ' is not right') end
		elseif made[key] == nil then
			wrong('The ' .. kind.label .. ' has no "' .. tostring(key) .. '"')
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
		if type(value) == "table" then
			local names = {}
			for at, name in ipairs(value --[[@as string[] ]]) do names[at] = json.encode(name) end
			parts[#parts + 1] = '"' .. key .. '": [' .. table.concat(names, ", ") .. "]"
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
	for _, key in ipairs({ "height", "padding", "gap", "apart", "between", "align", "isFixed", "isHidden", "isBelow", "isWide", "width", "visualizer" }) do
		local value = fields[key]
		if value ~= nil then lines[#lines + 1] = '\t\t"' .. key .. '": ' .. (type(value) == "string" and json.encode(value) or tostring(value)) end
	end
	for _, group in ipairs(widgets.GROUPS) do
		local list = layout[group] --[[@as beat.Widget[]?]]
		if list ~= nil and list[1] ~= nil then lines[#lines + 1] = '\t\t"' .. group .. '": ' .. widgets.writeList(list, "\t\t") end
	end
	return "{\n" .. table.concat(lines, ",\n") .. "\n\t}"
end

--- What a skin says of the pages, by their kind.
---@param said unknown
---@param wrong fun(text: string)
---@return table<string, beat.PlayerBarLayout?>?
function widgets.parsePages(said, wrong)
	if type(said) ~= "table" then
		wrong('"pages" should be a list like { "home": { "items": [] } }')
		return nil
	end
	local made = {} ---@type table<string, beat.PlayerBarLayout?>
	for kind, layout in pairs(said --[[@as table<unknown, unknown>]]) do
		if type(kind) ~= "string" or not widgets.canArrange(kind) then
			wrong('The page "' .. tostring(kind) .. '" stays as it is')
		else
			local own = widgets.parse(layout, wrong, "page:" .. kind)
			-- One that says nothing of what is on it is the one beat has.
			if own?.items?.[1] ~= nil then made[kind] = own end
		end
	end
	return next(made) ~= nil and made or nil
end

---@param pages table<string, beat.PlayerBarLayout?>
---@return string
function widgets.writePages(pages)
	local kinds, lines = {}, {} ---@type string[], string[]
	for kind in pairs(pages) do kinds[#kinds + 1] = kind end
	table.sort(kinds)
	for at, kind in ipairs(kinds) do lines[at] = "\t\t" .. json.encode(kind) .. ": " .. widgets.write(assert(pages[kind])):gsub("\n", "\n\t") end
	return lines[1] ~= nil and "{\n" .. table.concat(lines, ",\n") .. "\n\t}" or "{}"
end

return widgets
