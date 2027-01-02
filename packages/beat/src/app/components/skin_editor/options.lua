-- What the skin editor has on its right: everything that can be changed of the widget that is chosen, of a part of the
-- window, or of the whole skin.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local iconGlyph = require("beat-ui.icon").glyph
local metrics = require("beat.app.components.helpers.metrics")
local measure = require("beat.app.components.helpers.measure")
local themeColors = require("beat.app.components.theme_colors")
local themeParts = require("beat.app.components.theme_parts")
local themeModule = require("beat.app.services.appearance.theme")
local settingsList = require("beat.app.components.settings_list")
local slider = require("beat.app.components.slider")
local places = require("beat.app.components.chrome.bar_places")
local widgets = require("beat.app.services.appearance.widgets")
local barEdit = require("beat.app.services.appearance.bar_edit")
local sidebar = require("beat.app.components.chrome.sidebar")
local playerBar = require("beat.app.components.chrome.player_bar")
local pageLayout = require("beat.app.components.page_layout")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local options = {}

options.FIELD = "skinEditorText"

---@param action string
---@param fields table<string, unknown>?
---@return beat.CustomMessage
function options.edit(action, fields)
	local message = fields or {}
	message.type, message.custom, message.action = "barEdit", true, action
	return message --[[@as beat.CustomMessage]]
end

local edit = options.edit

---@class beat.components.SkinEditorChoice
---@field label string
---@field message beat.AnyMessage
---@field selected boolean

---@class beat.components.SkinEditorKit
---@field app beat.App
---@field ctx beat.ui.Context
---@field theme beat.Theme
---@field state beat.SkinEditorState
---@field list { element: wonderland.Element, height: number, isLine: boolean? }[] # A line is close to the one under it
---@field most number # How wide each is

--- One of several, in as many lines as their names need.
---@param app beat.App
---@param list beat.components.SkinEditorChoice[]
---@param width number
---@return wonderland.Element
---@return number height
function options.choices(app, list, width)
	local theme = app.services.appearance.theme
	local size, tall, pad = theme:type("sm"), theme:px(28), theme:px(2)
	local plain = theme:s():text(size):weight("semibold"):fg(theme:color("muted"))
	local chosen = theme:s():text(size):weight("semibold"):fg(theme.accentInk)
	local widest = 0
	for _, choice in ipairs(list) do
		widest = math.max(widest, measure.width(app, choice.label, plain) or measure.estimate(choice.label, size, 0.6))
	end
	local room = width - pad * 2
	local columns = math.max(1, math.min(#list, math.floor(room / (widest + theme:px(10)))))
	-- Five in lines of four leaves one alone.
	local rows = math.ceil(#list / columns)
	columns = math.ceil(#list / rows)
	local cell = math.floor(room / columns)
	local lines = {} ---@type wonderland.Element[]
	for row = 1, rows do
		local cells = {} ---@type wonderland.Element[]
		for at = (row - 1) * columns + 1, math.min(row * columns, #list) do
			local choice = assert(list[at])
			local style = sty():row():w(cell):h(tall):align("center"):justify("center"):radius(theme:radius("sm", "controls"))
			if choice.selected then style:bg(theme:color("accent")) end
			local button = div():style(style):onClick(choice.message):children(text(choice.label):style(choice.selected and chosen or plain))
			if not choice.selected then
				button:hover(sty():row():w(cell):h(tall):align("center"):justify("center"):radius(theme:radius("sm", "controls")):bg(theme:color("text", 0.08)))
			end
			cells[#cells + 1] = button
		end
		lines[row] = div():style(sty():row():w(room):h(tall)):children(cells)
	end
	local height = rows * tall + pad * 2
	return div():style(sty():column():w(width):h(height):pad(pad):radius(theme:radius("sm", "controls")):bg(theme:color("text", 0.07))):children(lines), height
end

--- One more that can be changed: what it is called, and under that what it is changed with.
---@param kit beat.components.SkinEditorKit
---@param label string
---@param control wonderland.Element
---@param height number
---@param value string? # Said at the other end of the line
---@param isActive boolean? # The arrow keys are for it
local function add(kit, label, control, height, value, isActive)
	local theme = kit.theme
	local words = theme:px(22)
	local style = theme:s():text(theme:type("sm")):fg(theme:color(isActive and "accent" or "muted"))
	local line = div():style(sty():row():w(kit.most):h(words):justify("space-between")):children(text(label):style(style))
	if value ~= nil then line:children(text(value):style(theme:s():text(theme:type("sm")):fg(theme:color("text")))) end
	kit.list[#kit.list + 1] = { element = div():style(sty():column():w(kit.most):h(words + height)):children(line, control), height = words + height }
end

---@param kit beat.components.SkinEditorKit
---@param label string
---@param key string
---@param value unknown # What it is now
---@param choices unknown[][] # What each says, and what it is kept as
local function pick(kit, label, key, value, choices)
	local list = {} ---@type beat.components.SkinEditorChoice[]
	for at, choice in ipairs(choices) do
		list[at] = { label = choice[1] --[[@as string]], message = edit("set", { key = key, value = choice[2] }), selected = value == choice[2] }
	end
	add(kit, label, options.choices(kit.app, list, kit.most))
end

--- Something dragged from one number to another. The one that was dragged last is what the arrow keys are for.
---@param kit beat.components.SkinEditorKit
---@param label string
---@param key string # What it is known by among the others
---@param value number
---@param least number
---@param most number
---@param make fun(value: number): beat.CustomMessage?
---@param shown string?
---@param step number? # How far it goes at once
local function slide(kit, label, key, value, least, most, make, shown, step)
	local theme, height = kit.theme, kit.theme:px(26)
	local by = step or 1
	---@param to number
	local function changed(to)
		local message = make(math.floor(to / by + 0.5) * by)
		if message ~= nil then message.slider = key end
		return message
	end
	kit.state.sliders[key] = function(steps)
		local to = math.max(least, math.min(most, value + steps * by))
		return changed(to)
	end
	add(kit, label, slider.view(kit.app, {
		width = kit.most,
		height = height,
		value = math.max(least, math.min(most, value)),
		min = least,
		max = most,
		instance = "skinEditor." .. key,
		onchange = function(to) return changed(to) or edit("moved") end,
		trackColour = theme:color("text", 0.16),
		fillColour = theme:color("accent"),
		thumbColour = theme:color("text")
	}), height, shown or tostring(math.floor(value + 0.5)), kit.state.slider == key)
end

---@param kit beat.components.SkinEditorKit
---@param label string
---@param key string
---@param value number
---@param least number
---@param most number
---@param make (fun(value: number): unknown)? # What it is kept as; the number itself otherwise
---@param shown string? # What is said of it
local function amount(kit, label, key, value, least, most, make, shown)
	slide(kit, label, key, value, least, most, function(to)
		local kept = to ---@type unknown
		if make ~= nil then kept = make(to) end
		-- Out of nothing, one step is as far as the first that is something.
		if make ~= nil and kept == nil and to > value and to > 0 then
			for further = to, most do
				kept = make(further)
				if kept ~= nil then break end
			end
		end
		return edit("set", { key = key, value = kept })
	end, shown)
end

---@param kit beat.components.SkinEditorKit
---@param label string
---@param isOn boolean
---@param message beat.CustomMessage
local function switch(kit, label, isOn, message)
	local theme = kit.theme
	local toggle, toggleWidth = settingsList.toggle(kit.app, { on = isOn, onClick = message })
	local size = theme:type("sm")
	local words, line = theme:s():text(size):fg(theme:color("muted")), math.ceil(size * 1.35)
	-- In two lines where the font is too wide for one.
	local lines = measure.wrap(kit.app, label, words, size, kit.most - toggleWidth - theme:px(10), 2)
	local height = math.max(theme:px(34), #lines * line + theme:px(6))
	local said = div():style(sty():column():w(kit.most - toggleWidth - theme:px(10)):h(#lines * line))
	for _, each in ipairs(lines) do said:children(div():style(sty():row():h(line):align("center")):children(text(each):style(words))) end
	kit.list[#kit.list + 1] = { height = height, element = div():style(sty():row():w(kit.most):h(height):align("center"):justify("space-between")):children(said, toggle) }
end

---@param value number
---@return number? # Nought is what it is without being told
local function orNothing(value) return value > 0 and value or nil end

local PLAYER_BUTTONS = { "shuffle", "previous", "play", "next", "repeat", "queue", "more", "equalizer", "lyrics" }
local LETTERS = { { "XS", "xs" }, { "S", "sm" }, { "M", "base" }, { "L", "lg" }, { "XL", "xl" }, { "XXL", "xxl" }, { "Hero", "hero" } }
local COLOURS = { { "Text", nil }, { "Soft", "muted" }, { "Accent", "accent" }, { "Display", "displayText" } }
local SIDES = { { "Left", nil }, { "Center", "center" }, { "Right", "end" } }

--- A part of the skin: which of its colors are for it, and what else can be said of it.
---@class beat.components.SkinPart
---@field label string
---@field colors string[]
---@field style string? # Its corners and lines, by what the theme calls them
---@field area beat.WidgetArea?
---@field images string[]? # And what of it can be drawn

---@type table<string, beat.components.SkinPart>
options.PARTS = {
	page = { label = "Page", colors = { "bg", "text", "muted", "faint", "border" }, images = { "page" } },
	sidebarLayout = { label = "Sidebar", colors = { "sidebar", "current" }, images = { "sidebar" }, area = "sidebarLayout" },
	asideLayout = { label = "Side panel", colors = {}, area = "asideLayout" },
	topbarLayout = { label = "Top bar", colors = { "topbar" }, images = { "topbar" }, area = "topbarLayout" },
	playerBar = { label = "Player bar", colors = { "bar" }, images = { "bar" }, area = "playerBar" },
	buttons = { label = "Buttons", colors = { "button", "buttonHover", "buttonText" }, images = { "buttons", "primary" }, style = "buttons" },
	play = { label = "Play buttons", colors = { "play" }, images = { "play" }, style = "play" },
	fields = { label = "Text boxes", colors = { "field" }, images = { "fields" }, style = "fields" },
	covers = { label = "Covers", colors = {}, style = "covers" },
	rows = { label = "Rows and links", colors = { "current", "hover", "active", "stripe" }, images = { "rows" }, style = "rows" },
	cards = { label = "Cards", colors = { "surface" }, images = { "cards" }, style = "cards" },
	menus = { label = "Menus", colors = { "menu" }, images = { "menus" }, style = "menus" },
	dialogs = { label = "Dialogs", colors = { "elevated" }, images = { "dialogs" }, style = "dialogs" },
	controls = { label = "Switches and choices", colors = {}, style = "controls" },
	displays = { label = "Displays", colors = { "display", "displayText" }, images = { "display", "digits" } },
	sliders = { label = "Sliders", colors = {}, images = { "sliderTrack", "sliderFill", "sliderThumb" } },
	scrollbars = { label = "Scrollbars", colors = { "button", "buttonText", "field" }, images = { "scrollTrack", "scrollThumb", "scrollUp", "scrollDown" }, style = "scrollbars" },
	panels = { label = "Panels and edges", colors = { "frame", "edgeLight", "edgeDark" }, style = "panels" },
	messages = { label = "Warnings", colors = { "danger", "warning", "success" } }
}
local ORDER = { "page", "sidebarLayout", "asideLayout", "topbarLayout", "playerBar", "buttons", "play", "fields", "covers", "rows", "cards", "menus", "dialogs", "sliders", "scrollbars", "controls", "displays", "panels", "messages" }
--- Which part of the window what is chosen is, for one that has widgets: the page is the one that is shown.
---@param state beat.SkinEditorState
---@return beat.WidgetArea?
function options.areaOf(state)
	if state.part == "page" then return "page:" .. state.preview.page.kind end
	return options.PARTS[state.part]?.area
end

-- What a menu bar and a tree can have, by what a skin calls it.
---@type table<string, string>
local NAMES = {
	file = "File", view = "View", play = "Play", tools = "Tools", help = "Help",
	recent = "Recently added", artists = "Artists", albums = "Albums", genres = "Genres", years = "Years", playlists = "Playlists"
}

-- Which of those says how a widget looks.
local LOOKS = { controls = "play", links = "rows", playlists = "rows", tree = "rows", queue = "rows", artists = "rows", menu = "menus", search = "fields" }

--- Something the skin has a message for already, as one step to undo.
---@param key string
---@param message beat.AnyMessage
---@return beat.CustomMessage
local function style(key, message) return edit("style", { key = key, message = message }) end

--- A line that opens something.
---@param kit beat.components.SkinEditorKit
---@param label string
---@param value string?
---@param message beat.CustomMessage
---@param swatch string? # A color, before the label
local function opens(kit, label, value, message, swatch)
	local theme, app = kit.theme, kit.app
	local height, size, pad = theme:px(34), theme:px(20), theme:px(8)
	---@param fill string?
	local function face(fill)
		local made = sty():row():w(kit.most):h(height):pad(0, pad, 0, pad):gap(pad):align("center"):radius(theme:radius("sm", "controls"))
		if fill ~= nil then made:bg(fill) end
		return made
	end
	local small = theme:s():text(theme:type("sm")):fg(theme:color("text"))
	local room = kit.most - pad * 2 - (swatch ~= nil and size + pad or 0)
	local line = div():style(face(theme:color("text", 0.05))):hover(face(theme:color("text", 0.12))):onClick(message)
	if swatch ~= nil then line:children(div():style(sty():size(size, size):radius(theme:radius("circle")):bg(swatch):border(math.max(1, theme:px(1)), theme:color("text", 0.25)))) end
	local own = math.min(room, math.ceil(measure.width(app, label, small) or measure.estimate(label, theme:type("sm"), 0.55)) + 1)
	line:children(text(label):style(theme:s():w(own):text(theme:type("sm")):fg(theme:color("text")):ellipsis()))
	local rest = room - own - pad
	if value ~= nil and rest > theme:px(24) then
		-- As wide as it is: a box any narrower than its text ends it in an ellipsis.
		local tiny = theme:s():text(theme:type("xs")):fg(theme:color("muted"))
		local wide = math.min(rest, math.ceil(measure.width(app, value, tiny) or measure.estimate(value, theme:type("xs"), 0.55)) + 2)
		line:children(div():style(sty():row():w(rest):h(height):align("center"):justify("end")):children(
			text(value):style(theme:s():w(wide):text(theme:type("xs")):fg(theme:color("muted")):ellipsis())
		))
	end
	kit.list[#kit.list + 1] = { element = line, height = height, isLine = true }
end

--- The colors of a part, each opening the picker on itself.
---@param kit beat.components.SkinEditorKit
---@param tokens string[]
local function colourRows(kit, tokens)
	local theme, file = kit.theme, kit.app.services.appearance.file
	if file == nil then return end
	for _, token in ipairs(tokens) do
		opens(kit, themeColors.name(token), themeColors.describe(file, token), edit("color", { token = token, label = themeColors.name(token) }), theme:color(theme.colors[token] ~= nil and token or "bg"))
	end
end

---@param kit beat.components.SkinEditorKit
---@param label string
---@param key string
---@param value unknown
---@param choices { label: string, value: (number|string)?, message: beat.AnyMessage }[]
local function styles(kit, label, key, value, choices)
	local list = {} ---@type beat.components.SkinEditorChoice[]
	for at, choice in ipairs(choices) do list[at] = { label = choice.label, message = style(key, choice.message), selected = value == choice.value } end
	add(kit, label, options.choices(kit.app, list, kit.most))
end

--- The corners, lines and edges of one part, which are the skin's until it says others.
---@param kit beat.components.SkinEditorKit
---@param name string
local function partStyle(kit, name)
	local part = themeParts.named(name)
	if part == nil then return end
	local own = kit.theme.parts[name] or {}
	---@param label string
	---@param key "corners"|"border"|"edge"
	---@param choices { label: string, value: (number|string)? }[]
	local function choose(label, key, choices)
		local made = {} ---@type { label: string, value: (number|string)?, message: beat.AnyMessage }[]
		for at, choice in ipairs(choices) do made[at] = { label = choice.label, value = choice.value, message = { type = "themePart", part = name, key = key, value = choice.value } } end
		styles(kit, label, name .. key, own[key], made)
	end
	if part.corners then choose("Corners", "corners", themeParts.CORNERS) end
	if part.lines then choose("Lines", "border", themeParts.LINES) end
	if part.edges then choose("Edges", "edge", themeParts.EDGES) end
end

---@type { label: string, value: number, message: beat.AnyMessage }[]
local CORNERS = {
	{ label = "Square", value = 0, message = { type = "roundness", value = "square" } },
	{ label = "Soft", value = 1, message = { type = "roundness", value = "soft" } },
	{ label = "Round", value = 2, message = { type = "roundness", value = "round" } }
}
local LINES, SPACING = {}, {} ---@type { label: string, value: number, message: beat.AnyMessage }[], { label: string, value: number, message: beat.AnyMessage }[]
for at, line in ipairs({ { "None", 0 }, { "Thin", 1 }, { "Normal", 2 }, { "Thick", 4 } }) do
	LINES[at] = { label = line[1] --[[@as string]], value = line[2] --[[@as number]], message = { type = "border", value = line[2] --[[@as number]] } }
end
for at, room in ipairs({ { "Compact", 0.8 }, { "Normal", 1 }, { "Roomy", 1.2 } }) do
	SPACING[at] = { label = room[1] --[[@as string]], value = room[2] --[[@as number]], message = { type = "density", value = room[2] --[[@as number]] } }
end

---@type { label: string, value: string, message: beat.AnyMessage }[]
local PRESSES = {
	{ label = "Ripple", value = "ripple", message = { type = "pressLook", value = "ripple" } },
	{ label = "Glow", value = "glow", message = { type = "pressLook", value = "glow" } },
	{ label = "Press in", value = "sink", message = { type = "pressLook", value = "sink" } },
	{ label = "Nothing", value = "none", message = { type = "pressLook", value = "none" } }
}

--- What is behind the window, a picture or the desktop, and how much of it is seen.
---@param kit beat.components.SkinEditorKit
local function background(kit)
	local theme, picture = kit.theme, kit.theme.picture
	opens(kit, "Background picture", picture ~= nil and picture:match("([^/]+)$") or "None", edit("backdrop"))
	if picture ~= nil then opens(kit, "Remove the picture", nil, style("picture", { type = "themePicture", name = "" })) end
	---@param label string
	---@param key "glass"|"glassPage"|"glassTint"|"pictureBlur"
	---@param value number # From nought to one
	---@param most number
	local function share(label, key, value, most)
		local percent = math.floor(value * 100 + 0.5)
		slide(kit, label, key, percent, 0, most, function(to) return style(key, { type = key, value = to } --[[@as beat.AnyMessage]]) end, percent .. "%", 5)
	end
	if picture ~= nil then
		share("Seen through the bars", "glass", theme.glass, 100)
		share("Seen through the page", "glassPage", theme.glassPage, 100)
		share("Blur", "pictureBlur", theme.pictureBlur, 100)
	elseif kit.app.window?.hasAlpha then
		share("Desktop seen through", "glass", theme.glass, 80)
		share("Through the page", "glassPage", theme.glassPage, 100)
		-- Windows has only the soft one to give.
		if not themeModule.hasPane then share("Soften colors", "glassTint", theme.glassTint, 100) end
	end
end

--- What is the same for all of the skin, and the way to each of its parts.
---@param kit beat.components.SkinEditorKit
local function whole(kit)
	local app, theme = kit.app, kit.theme
	local appearance = app.services.appearance
	opens(kit, "Take this page from another skin", nil, edit("taking", { value = true, part = "page" }))
	local chosen, names = appearance:accentChoice(), appearance:accents()
	local tall, gap = theme:px(34), theme:px(6)
	local size = math.min(theme:px(26), math.floor((kit.most - gap * (#names - 1)) / #names))
	local swatches = {} ---@type wonderland.Element[]
	for at, name in ipairs(names) do
		local isOn = chosen == name or chosen == appearance:pickedColour(name)
		swatches[at] = div():style(sty():size(size, size):radius(theme:radius("circle")):bg(appearance:accentColour(name)):align("center"):justify("center"))
			:onClick(style("accent", { type = "accent", name = name }))
		if isOn then swatches[at]:children(ui.icon(kit.ctx, { name = "check", size = theme:px(14), colour = appearance:accentInk(name) })) end
	end
	add(kit, "Accent", div():style(sty():row():w(kit.most):h(tall):gap(gap):align("center")):children(swatches), tall)
	opens(kit, "From the cover", chosen == "album" and "On" or nil, style("accent", { type = "accent", name = "album" }))
	opens(kit, "Any other color", nil, edit("color"), theme:color("accent"))
	opens(kit, "Font", theme.fontFamily, edit("font"))
	styles(kit, "Corners", "corners", theme.corners, CORNERS)
	styles(kit, "Lines", "border", theme.border, LINES)
	styles(kit, "Spacing", "density", theme.density, SPACING)
	styles(kit, "Click effect", "press", theme.press, PRESSES)
	switch(kit, "Long names scroll", theme.scrollText, style("scrollText", { type = "scrollText", value = not theme.scrollText }))
	switch(kit, "Play buttons on covers", theme.coverPlay, style("coverPlay", { type = "coverPlay", value = not theme.coverPlay }))
	if theme.coverPlay then
		local own = theme.marks.play
		local isMiddle = own?.at == "center"
		switch(kit, "In the middle of them", isMiddle, style("marks", { type = "skinMark", name = "play", value = { file = own?.file, size = own?.size, at = not isMiddle and "center" or nil } }))
	end
	for _, name in ipairs({ "playing", "loading" }) do
		local isHidden = theme.marks[name --[[@as beat.MarkName]]]?.hidden == true
		switch(kit, name == "playing" and "Mark on what plays" or "Mark while loading", not isHidden, style("marks", { type = "skinMark", name = name --[[@as beat.MarkName]], value = not isHidden and { hidden = true } or nil }))
	end
	switch(kit, "Phone layout", not theme.isDesktop, style("mobile", { type = "skinMobile", value = theme.isDesktop }))
	background(kit)
	add(kit, "Parts", div(), 0)
	for _, name in ipairs(ORDER) do opens(kit, assert(options.PARTS[name]).label, nil, edit("part", { value = name })) end
end

-- What each of the pictures a skin can draw with is called.
---@type table<string, string>
local IMAGE_NAMES = {
	buttons = "Image", primary = "Main button image", sliderTrack = "Line image", sliderFill = "Filled image", sliderThumb = "Handle image", digits = "Numbers image",
	scrollTrack = "Groove image", scrollThumb = "Handle image", scrollUp = "Up image", scrollDown = "Down image",
	page = "Frame image"
}
local HAS_PRESSED = { buttons = true, primary = true, play = true }

--- What something is drawn with, and how that is cut.
---@param kit beat.components.SkinEditorKit
---@param name string
local function imageRows(kit, name)
	local own = kit.app.services.appearance.file?.images?.[name]
	local label = IMAGE_NAMES[name] or "Image"
	opens(kit, label, own ~= nil and own.file:match("([^/]+)$") or "None", edit("image", { name = name, key = "file" }))
	if own == nil then return end
	if HAS_PRESSED[name] then opens(kit, "While pressed", own.pressed ~= nil and own.pressed:match("([^/]+)$") or "The same", edit("image", { name = name, key = "pressed" })) end
	if name ~= "sliderThumb" and name ~= "digits" then
		slide(kit, "Corners that keep their size", name .. "slice", own.slice?.[1] or 0, 0, 64, function(to) return edit("imageSet", { name = name, key = "slice", value = to > 0 and { to, to, to, to } or nil }) end,
			own.slice == nil and "a third" or nil)
	end
	slide(kit, "Size", name .. "scale", math.floor((own.scale or 1) * 100 + 0.5), 25, 400, function(to) return edit("imageSet", { name = name, key = "scale", value = to ~= 100 and to / 100 or nil }) end,
		math.floor((own.scale or 1) * 100 + 0.5) .. "%", 25)
	switch(kit, "Sharp pixels", own.pixels == true, edit("imageSet", { name = name, key = "pixels", value = own.pixels ~= true or nil }))
	opens(kit, "Remove the image", nil, edit("imageSet", { name = name }))
end

--- What can be had from elsewhere for a part of the window, and taken from it.
---@param kit beat.components.SkinEditorKit
---@param isPage boolean
local function exchange(kit, isPage)
	opens(kit, isPage and "Take this page from another skin" or "Take it from another skin", nil, edit("taking", { value = true }))
	opens(kit, "Copy all of it", "Ctrl+A, Ctrl+C", edit("copyAll"))
	opens(kit, "Paste", "Ctrl+V", edit("paste"))
end

--- The other skins that have something of their own for a part of the window.
---@param kit beat.components.SkinEditorKit
---@param area beat.WidgetArea
function options.taking(kit, area)
	local theme, now = kit.theme, widgets.write(assert(kit.state.layouts[area]))
	local sources = options.sources(kit.app, area)
	local words = theme:s():text(theme:type("sm")):fg(theme:color("muted"))
	local line = math.ceil(theme:type("sm") * 1.4)
	local said = sources[1] ~= nil and "Press one to see it here. Undo goes back." or "No other skin has this part of its own."
	local lines = measure.wrap(kit.app, said, words, theme:type("sm"), kit.most, 3)
	local block = div():style(sty():column():w(kit.most):h(#lines * line))
	for _, each in ipairs(lines) do block:children(div():style(sty():row():h(line):align("center")):children(text(each):style(words))) end
	kit.list[#kit.list + 1] = { element = block, height = #lines * line }
	for _, source in ipairs(sources) do
		opens(kit, source.name, widgets.write(source.layout) == now and "Is here" or nil, edit("takeFrom", { id = source.id }))
	end
end

---@param app beat.App
---@param area beat.WidgetArea
---@return { id: string, name: string, layout: beat.PlayerBarLayout }[]
function options.sources(app, area)
	local made, kind, appearance = {}, widgets.pageOf(area), app.services.appearance ---@type { id: string, name: string, layout: beat.PlayerBarLayout }[], string?, beat.AppearanceService
	for _, file in ipairs(appearance.files) do
		local layout = (kind ~= nil and file.pages?.[kind] or kind == nil and file[area] or nil) --[[@as beat.PlayerBarLayout?]]
		if layout ~= nil and file ~= appearance.file and file.id ~= appearance.file?.id then made[#made + 1] = { id = file.id, name = file.name, layout = layout } end
	end
	table.sort(made, |one, other| -> one.name:lower() < other.name:lower())
	return made
end

--- One part of the skin.
---@param kit beat.components.SkinEditorKit
---@param name string
local function ofPart(kit, name)
	local theme, part = kit.theme, assert(options.PARTS[name])
	local area = options.areaOf(kit.state)
	local layout = (area ~= nil and kit.state.layouts[area] or nil) --[[@as beat.PlayerBarLayout?]]
	local isPage = area ~= nil and widgets.pageOf(area) ~= nil
	if layout ~= nil then exchange(kit, isPage) end
	colourRows(kit, part.colors)
	if layout ~= nil and part.area == "playerBar" then
		amount(kit, "Height", "height", metrics.playerBarHeight(theme) / theme.scale, 48, 180)
		amount(kit, "Space at the ends", "padding", layout.padding or 24, 0, 80)
		amount(kit, "Space between", "gap", layout.gap or 10, 0, 50)
		pick(kit, "Middle", "between", layout.between == true, { { "Of the window", false }, { "Between the sides", true } })
		local isOn = false
		for _, behind in ipairs(layout.behind or {}) do isOn = isOn or behind.widget == "visualizer" end
		switch(kit, "Visualizer behind", isOn, edit("behind", { value = not isOn }))
	elseif layout ~= nil and part.area == "topbarLayout" then
		amount(kit, "Height", "height", layout.height or 64, 40, 120)
		amount(kit, "Space at the ends", "padding", layout.padding or 32, 0, 80)
		amount(kit, "Space between", "gap", layout.gap or 10, 0, 50)
		pick(kit, "Middle", "between", layout.between == true, { { "Of the bar", false }, { "Between the sides", true } })
	elseif layout ~= nil and isPage then
		amount(kit, "Space between", "gap", layout.gap or 18, 0, 80)
		pick(kit, "Side", "align", layout.align, { { "Left", nil }, { "Center", "center" }, { "Right", "end" } })
		if area == "page:player" then switch(kit, "Visualizer behind", layout.visualizer ~= false, edit("set", { key = "visualizer", value = layout.visualizer == false })) end
		opens(kit, "Put this page back", nil, edit("resetPage"))
	elseif layout ~= nil then
		slide(kit, "Width", "sidebar", theme.sidebar, 200, 360, function(to) return style("sidebar", { type = "sidebarWidth", width = to }) end)
		amount(kit, "Space at the sides", "padding", layout.padding or 16, 0, 40)
		amount(kit, "Space between", "gap", layout.gap or 4, 0, 40)
		pick(kit, "Side", "align", layout.align or "center", { { "Left", "start" }, { "Center", "center" }, { "Right", "end" } })
	end
	if name == "scrollbars" then
		-- As thin as they are without a skin is not to say anything of them.
		local own = theme.parts.scrollbars
		slide(kit, "Width", "scrollWidth", own?.width or own ~= nil and 15 or 8, 8, 28, function(to)
			return style("scrollWidth", { type = "themePart", part = "scrollbars", key = "width", value = to > 8 and to or nil })
		end, own == nil and "as they are" or nil)
		switch(kit, "Arrows at the ends", own?.arrows == true, style("scrollArrows", { type = "themePart", part = "scrollbars", key = "arrows", value = own?.arrows ~= true or nil }))
	end
	if part.style ~= nil then partStyle(kit, part.style) end
	for _, image in ipairs(part.images or {}) do imageRows(kit, image) end
	if name == "covers" then
		switch(kit, "Round artist pictures", theme.roundArtists, style("roundArtists", { type = "roundArtists", value = not theme.roundArtists }))
	elseif name == "rows" then
		switch(kit, "Compact lists", theme.compactLists, style("compactLists", { type = "compactLists", value = not theme.compactLists }))
		switch(kit, "Artist under each track", theme.trackArtists, style("trackArtists", { type = "trackArtists", value = not theme.trackArtists }))
	end
end

--- What can be changed of the widget that is chosen, of the part of the skin that is, or of all of it.
---@param kit beat.components.SkinEditorKit
function options.fill(kit)
	kit.state.sliders = {}
	local app, theme, state = kit.app, kit.theme, kit.state
	local widget = state.chosen
	if widget == nil then
		if state.picked ~= nil then return end
		if state.part == "skin" then whole(kit) else ofPart(kit, state.part) end
		return
	end
	local _, _, parent, area = barEdit.find(state.layouts, widget)
	local isColumn = (area == "sidebarLayout" or area == "asideLayout") and parent?.widget ~= "row"
	local kind = widget.widget
	local size = type(widget.size) == "number" and widget.size --[[@as number]] or nil
	local wide = type(widget.width) == "number" and widget.width --[[@as number]] or nil
	local isPage = area ~= nil and widgets.pageOf(area) ~= nil
	if kind == "part" then
		local part = pageLayout.part(app.registry:surfaceOf(kit.state.preview.page.kind), widget.part)
		local isSquare = false
		for _, option in ipairs(part?.options or {}) do
			if option == "rows" then
				amount(kit, "Rows", "rows", widget.rows or 1, 1, 12)
			elseif option == "lines" then
				switch(kit, "Plain lines", widget.lines == true, edit("set", { key = "lines", value = widget.lines ~= true or nil }))
			elseif option == "size" then
				pick(kit, "Letters", "size", widget.size, LETTERS)
			elseif option == "weight" then
				pick(kit, "Weight", "weight", widget.weight, { { "As it is", nil }, { "Normal", "regular" }, { "Bold", "bold" } })
			elseif option == "color" then
				pick(kit, "Color", "color", widget.color, { { "As it is", nil }, { "Text", "text" }, { "Soft", "muted" }, { "Accent", "accent" } })
			elseif option == "align" then
				pick(kit, "Side", "align", widget.align ~= "start" and widget.align or nil, SIDES)
			elseif option == "square" then
				isSquare = true
			else
				switch(kit, "Heading", widget.heading ~= false, edit("set", { key = "heading", value = widget.heading == false }))
			end
		end
		local share = type(widget.width) == "string" and tonumber((widget.width --[[@as string]]):match("^[%d%.]+")) or nil
		if isSquare and share == nil then amount(kit, "Size", "width", wide or 224, 24, 500) else amount(kit, "Width", "width", share or 100, 20, 100, function(value) return value < 100 and value .. "%" or nil end, share ~= nil and math.floor(share + 0.5) .. "%" or "100%") end
	elseif kind == "cover" then
		amount(kit, "Size", "size", size or isColumn and theme.sidebar - 32 or 40, 20, isPage and 400 or isColumn and 330 or 120)
	elseif kind == "text" then
		local own = state.draft ~= nil or widget.show ~= nil and widgets.template(widget) == widget.show
		local list = {} ---@type beat.components.SkinEditorChoice[]
		for at, choice in ipairs({ { "Title", "title" }, { "Artist", "artist" }, { "Album", "album" }, { "Time", "time" } }) do
			list[at] = { label = assert(choice[1]), message = edit("set", { key = "show", value = choice[2] }), selected = not own and (widget.show or "title") == choice[2] }
		end
		list[5] = { label = "Own words", message = edit("own"), selected = own }
		add(kit, "Says", options.choices(kit.app, list, kit.most))
		if own then
			local tall = theme:px(34)
			add(kit, "{title} {artist} {album} {position} {duration} {side}", ui.field(kit.ctx, {
				name = options.FIELD,
				value = state.draft or widget.show or "",
				placeholder = "{artist} - {title}",
				width = kit.most,
				height = tall,
				oninput = function(value) return edit("typed", { value = value }) end,
				onsubmit = function() return edit("moved") end
			}), tall)
		end
		if theme.images.digits ~= nil then switch(kit, "Numbers from the skin", widget.digits == true, edit("set", { key = "digits", value = widget.digits ~= true or nil })) end
		pick(kit, "Letters", "size", widget.size or "base", LETTERS)
		pick(kit, "Weight", "weight", widget.weight, { { "Normal", nil }, { "Medium", "semibold" }, { "Bold", "bold" } })
		pick(kit, "Color", "color", widget.color ~= "text" and widget.color or nil, COLOURS)
		pick(kit, "Side", "align", widget.align ~= "start" and widget.align or nil, SIDES)
		amount(kit, "Width", "width", wide or isColumn and theme.sidebar - 32 or 210, 40, isPage and 1000 or 600)
	elseif kind == "progress" then
		local share = type(widget.width) == "string" and tonumber((widget.width --[[@as string]]):match("^[%d%.]+")) or nil
		local isFixed = wide ~= nil
		pick(kit, "Length", "width", share ~= nil and "50%" or isFixed and 240 or nil, { { "All there is", nil }, { "Of the window", "50%" }, { "Fixed", 240 } })
		if share ~= nil then
			amount(kit, "Of the window", "width", share, 10, 100, function(value) return value .. "%" end, math.floor(share + 0.5) .. "%")
		elseif isFixed then
			amount(kit, "Width", "width", assert(wide), 120, 900)
		end
		amount(kit, "Thickness", "thickness", widget.thickness or 3, 1, 16)
		pick(kit, "Color", "color", widget.color ~= "text" and widget.color or nil, COLOURS)
		switch(kit, "Handle", widget.thumb ~= false, edit("set", { key = "thumb", value = widget.thumb == false }))
		switch(kit, "Times", widget.clocks == true, edit("set", { key = "clocks", value = widget.clocks ~= true }))
	elseif kind == "controls" then
		local has = {} ---@type table<string, true>
		for _, name in ipairs(widget.buttons or places.BUTTONS) do has[name] = true end
		local made, gap, tall = {}, theme:px(4), theme:px(34) ---@type wonderland.Element[], number, number
		-- What opens beside the player opens nowhere else.
		local known = area == "page:player" and PLAYER_BUTTONS or places.BUTTONS
		local cell = math.floor((kit.most - gap * (#known - 1)) / #known)
		for at, name in ipairs(known) do
			local isOn, mark = has[name] == true, playerBar.markOf(name)
			local function face(alpha) return sty():size(cell, tall):radius(theme:radius("sm", "controls")):align("center"):justify("center"):bg(theme:color(isOn and "accent" or "text", alpha)) end
			made[at] = div():style(face(isOn and 1 or 0.08)):hover(face(isOn and 0.85 or 0.16)):onClick(edit("button", { name = name })):children(
				mark ~= nil and mark(app, kit.ctx, theme:px(17)) or iconGlyph(kit.ctx, name, theme:px(17), isOn and theme.accentInk or theme:color("faint"))
			)
		end
		add(kit, "Buttons", div():style(sty():row():gap(gap):w(kit.most):h(tall)):children(made), tall)
		amount(kit, "Size", "size", size or 28, 16, 60)
		amount(kit, "Play button", "playSize", widget.playSize or 38, 16, 90)
		amount(kit, "Space between", "gap", widget.gap or 10, 0, 40)
		switch(kit, "With faces", widget.keys == true, edit("set", { key = "keys", value = widget.keys ~= true or nil }))
		if widget.keys then amount(kit, "Width", "keyWidth", widget.keyWidth or size or 28, 16, 100) end
	elseif kind == "volume" then
		if area == "playerBar" then pick(kit, "Slider", "slider", widget.slider == "open" and "open" or nil, { { "Comes out", nil }, { "Always there", "open" } }) end
		amount(kit, "Size", "size", size or 30, 16, 60)
		if widget.slider == "open" or area ~= "playerBar" then amount(kit, "Width", "width", wide or 100, 40, 300) end
	elseif kind == "rating" then
		amount(kit, "Size", "size", size or 16, 8, 40)
	elseif kind == "open" then
		amount(kit, "Size", "size", size or 30, 16, 60)
	elseif kind == "back" or kind == "forward" or kind == "tasks" or kind == "settings" then
		amount(kit, "Size", "size", size or 32, 16, 60)
	elseif kind == "search" then
		amount(kit, "Width", "width", wide or 0, 0, 800, function(value) return value >= 120 and value or nil end, wide == nil and "100%" or nil)
	elseif kind == "links" then
		local has, isAll = {}, widget.pages == nil ---@type table<string, true>, boolean
		for _, name in ipairs(widget.pages or {}) do has[name] = true end
		for _, page in ipairs(sidebar.pages(app)) do
			local isOn = has[page.name] == true or isAll and page.name ~= "settings"
			switch(kit, page.label, isOn, edit("page", { name = page.name, value = not isOn }))
		end
		if not isColumn then switch(kit, "Names", widget.labels ~= false, edit("set", { key = "labels", value = widget.labels == false })) end
	elseif kind == "menu" or kind == "tree" then
		local key = kind == "menu" and "menus" or "branches"
		local all, said = kind == "menu" and widgets.MENUS or widgets.BRANCHES, widget.menus or widget.branches
		local has = {} ---@type table<string, true>
		for _, name in ipairs(said or all) do has[name] = true end
		for _, name in ipairs(all) do
			local list = {} ---@type string[]
			for _, other in ipairs(all) do
				if (has[other] == true) ~= (other == name) then list[#list + 1] = other end
			end
			-- Not the last of them: without any there is nothing there to take hold of.
			switch(kit, NAMES[name] or name, has[name] == true, edit("set", { key = key, value = list[1] ~= nil and list or said }))
		end
	elseif kind == "playlists" then
		amount(kit, "How many", "count", widget.count or 3, 0, 12)
		switch(kit, "Heading", widget.heading ~= false, edit("set", { key = "heading", value = widget.heading == false }))
		switch(kit, "New playlist button", widget.create ~= false, edit("set", { key = "create", value = widget.create == false }))
	elseif kind == "fader" then
		amount(kit, "Band, 0 is the preamp", "band", widget.band or 0, 0, 10)
		amount(kit, "Width", "width", wide or 20, 8, 80)
		amount(kit, "Height", "height", widget.height or 120, 30, 400)
	elseif kind == "curve" then
		amount(kit, "Width", "width", wide or 240, 40, 1000)
		amount(kit, "Height", "height", widget.height or 60, 10, 400)
		pick(kit, "Color", "color", widget.color, COLOURS)
	elseif kind == "visualizer" then
		amount(kit, "Width", "width", wide or isColumn and theme.sidebar - 32 or 120, 40, 600)
		amount(kit, "Height", "height", widget.height or 32, 8, 160)
	elseif kind == "picture" then
		local tall = theme:px(34)
		add(kit, "Picture", ui.button(kit.ctx, { label = "Choose another", onClick = edit("pick"), height = tall, width = kit.most, key = "skinEditor.picture" }), tall)
		amount(kit, "Width", "width", wide or widget.height or 40, 8, 600)
		amount(kit, "Height", "height", widget.height or 40, 8, 160)
	elseif kind == "free" then
		amount(kit, "Width", "width", wide or 160, 16, 1200)
		amount(kit, "Height", "height", widget.height or 60, 16, 300)
	elseif kind == "spacer" then
		amount(kit, isColumn and "Height" or "Width", "width", wide or 16, 2, 400)
	elseif kind == "row" or kind == "stack" then
		pick(kit, "What is in it", "widget", kind, { { "Side by side", "row" }, { "Stacked", "stack" } })
		pick(kit, "Filled", "fill", widget.fill, { { "No", nil }, { "Display", "display" }, { "Button", "button" }, { "Card", "surface" } })
		pick(kit, "Edge", "edge", widget.edge, { { "None", nil }, { "Raised", "raised" }, { "Sunken", "sunken" } })
		amount(kit, "Space around", "pad", widget.pad or 0, 0, 30, orNothing)
		amount(kit, "Space between", "gap", widget.gap or 8, 0, 40)
		amount(kit, "Width", "width", wide or 0, 0, 800, function(value) return value >= 20 and value or nil end, wide == nil and "as needed" or nil)
		if kind == "stack" then pick(kit, "Side", "align", widget.align ~= "start" and widget.align or nil, SIDES) end
	else
		-- One of a plugin says itself what can be changed.
		local fields = widget --[[@as table<string, unknown>]]
		for _, option in ipairs((widgets.definitionOf(kind)?.options or {}) --[[@as beat.WidgetOption[] ]]) do
			local value = fields[option.key]
			if option.choices ~= nil then
				pick(kit, option.label, option.key, value, option.choices)
			elseif option.least ~= nil and option.most ~= nil then
				amount(kit, option.label, option.key, tonumber(value) or option.default or option.least, option.least, option.most)
			else
				switch(kit, option.label, value == true, edit("set", { key = option.key, value = value ~= true or nil }))
			end
		end
	end
	local look = LOOKS[kind]
	if look ~= nil then opens(kit, "Colors and shape", assert(options.PARTS[look]).label, edit("part", { value = look })) end
	-- In a free box that is where it is, and that can be as large as a window of its own.
	local isPlaced = parent?.widget == "free"
	local far, low = isPlaced and 1200 or 100, isPlaced and 300 or 60
	amount(kit, "Move across", "x", widget.x or 0, -far, far, function(value) return value ~= 0 and value or nil end)
	amount(kit, "Move down", "y", widget.y or 0, -low, low, function(value) return value ~= 0 and value or nil end)
end

return options
