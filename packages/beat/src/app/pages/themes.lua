-- The themes page: every theme as a small picture of the app wearing it, when it turns by itself, what
-- there is to change about the one that is on, and the ways to get someone else's.
local wonderland = require("wonderland")
local fs = require("fs")
local ui = require("beat-ui")
local metrics = require("beat.app.components.helpers.metrics")
local settingsList = require("beat.app.components.settings_list")
local slider = require("beat.app.components.slider")
local themePicture = require("beat.app.components.theme_picture")
local themeParts = require("beat.app.components.theme_parts")
local systemTheme = require("beat.app.services.appearance.system")
local themeModule = require("beat.app.services.appearance.theme")
local tone = require("beat.app.services.appearance.tone")
local ThemeInstall = require("beat.app.services.appearance.theme_install")
local platform = require("beat.platform")
local pointerOff = require("beat.app.components.helpers.pointer_off")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@type beat.CustomMessage
local INSTALL = { type = "themesInstall", custom = true }
---@type beat.ThemePickMessage
local PICK = { type = "themePick" }
---@type beat.CreateThemeMessage
local CREATE = { type = "createTheme" }
---@type beat.OpenMessage
local EDIT_BAR = { type = "open", overlay = "bar_editor" }
---@type beat.OpenThemesMessage
local OPEN_FOLDER = { type = "openThemes" }
local BACK = { type = "navigate", page = { kind = "settings" } }
---@type beat.CustomMessage
local NAMED = { type = "themesNamed", custom = true }
local CUSTOM_ACCENT = { type = "open", overlay = "accent_picker" }

-- How wide a picture is allowed to get before another column goes in beside it.
local CARD_WIDTH = 250

-- How finely the time a theme turns at is dragged, and the least there is of either, in minutes.
local TIME_STEP = 15
local LEAST = 60

---@alias beat.pages.ThemesChoice { label: string, message: beat.AnyMessage, value: string|number }

-- What a press on anything looks like.
---@type beat.pages.ThemesChoice[]
local PRESSES = {
	{ label = "Ripple", value = "ripple", message = { type = "pressLook", value = "ripple" } },
	{ label = "Glow", value = "glow", message = { type = "pressLook", value = "glow" } },
	{ label = "Press in", value = "sink", message = { type = "pressLook", value = "sink" } },
	{ label = "Nothing", value = "none", message = { type = "pressLook", value = "none" } }
}

---@type beat.pages.ThemesChoice[]
local CORNERS = {
	{ label = "Square", value = 0, message = { type = "roundness", value = "square" } },
	{ label = "Soft", value = 1, message = { type = "roundness", value = "soft" } },
	{ label = "Round", value = 2, message = { type = "roundness", value = "round" } }
}
---@type beat.pages.ThemesChoice[]
local LINES = {
	{ label = "None", value = 0, message = { type = "border", value = 0 } },
	{ label = "Thin", value = 1, message = { type = "border", value = 1 } },
	{ label = "Normal", value = 2, message = { type = "border", value = 2 } },
	{ label = "Thick", value = 4, message = { type = "border", value = 4 } }
}
---@type beat.pages.ThemesChoice[]
local DENSITIES = {
	{ label = "Compact", value = 0.8, message = { type = "density", value = 0.8 } },
	{ label = "Normal", value = 1, message = { type = "density", value = 1 } },
	{ label = "Roomy", value = 1.2, message = { type = "density", value = 1.2 } }
}
---@type beat.AnyMessage
local CHOOSE_FONT = { type = "open", overlay = "theme_font" }
---@type beat.pages.ThemesChoice[]
local SCALES = {
	{ label = "90%", value = 0.9, message = { type = "uiScale", value = 0.9 } },
	{ label = "100%", value = 1, message = { type = "uiScale", value = 1 } }
}
if platform.maxScale >= 1.25 then
	SCALES[3] = { label = "125%", value = 1.25, message = { type = "uiScale", value = 1.25 } }
end
---@type beat.pages.ThemesChoice[]
local WIDTHS = {
	{ label = "Narrow", value = 220, message = { type = "sidebarWidth", width = 220 } },
	{ label = "Balanced", value = 264, message = { type = "sidebarWidth", width = 264 } },
	{ label = "Wide", value = 320, message = { type = "sidebarWidth", width = 320 } }
}
---@type beat.pages.ThemesChoice[]
local TURNS = {
	{ label = "Never", value = "off", message = { type = "themeAuto", off = true } },
	{ label = "By time", value = "time", message = { type = "themeAuto", by = "time" } }
}
if systemTheme.supported then
	TURNS[3] = { label = "With the system", value = "system", message = { type = "themeAuto", by = "system" } }
end

-- What a theme is made of, in the words for where it is seen.
local TOKENS = {
	{ "bg", "Page" },
	{ "sidebar", "Sidebar" },
	{ "topbar", "Top bar" },
	{ "buttonText", "Button text" },
	{ "current", "Current page" },
	{ "frame", "Frame" },
	{ "display", "Display" },
	{ "displayText", "Display text" },
	{ "stripe", "Every other row" },
	{ "edgeLight", "Light edge" },
	{ "edgeDark", "Dark edge" },
	{ "bar", "Player bar" },
	{ "surface", "Cards" },
	{ "elevated", "Dialogs" },
	{ "menu", "Menus" },
	{ "button", "Buttons" },
	{ "buttonHover", "Buttons, hovered" },
	{ "play", "Play buttons" },
	{ "field", "Text boxes" },
	{ "hover", "Hovered" },
	{ "active", "Selected" },
	{ "text", "Text" },
	{ "muted", "Soft text" },
	{ "faint", "Faint text" },
	{ "border", "Lines" },
	{ "danger", "Errors" },
	{ "success", "Success" },
	{ "warning", "Warnings" }
}

-- The field a theme's name is typed in, in the place of the name.
local NAME_FIELD = "themeName"

---@type beat.PageSurface
local themes = {}

---@return beat.Route
function themes.restore() return { kind = "themes" } end

local THEME_DROP = { icon = "add", title = "Drop a skin or a picture", copy = "A skin is added, and a picture goes behind the window" }

---@return beat.DropHint
function themes.dropHint() return THEME_DROP end

--- A theme file dropped on this page is added to the themes folder.
---@param app beat.App
---@param _page beat.PageInstance
---@param paths string[]
---@return boolean
function themes.drop(app, _page, paths)
	for _, path in ipairs(paths) do
		if fs.isfile(path) and path:sub(-5):lower() == ".json" then
			app:act({ type = "themeImport", path = path })
			return true
		end
		if fs.isfile(path) and ThemeInstall.isPictureFile(path) then
			app:act({ type = "pictureImport", path = path })
			return true
		end
	end
	app:act({ type = "toast", text = "Drop a .json skin file or a picture", tone = "error" })
	return true
end

---@class beat.ThemesState: beat.PageState
---@field url string # What the link field holds
---@field naming string? # The theme whose name is being typed in place
---@field name string? # And what is typed, which may not be a name yet
---@field over string? # The theme the pointer is on, until `pointer_off.lua` says it has left

---@return beat.ThemesState
function themes.new()
	return { url = "" }
end

---@class beat.pages.ThemesHandlers
---@field url fun(value: string)
---@field install fun(): beat.AnyMessage
---@field name fun(value: string): beat.AnyMessage
---@field named fun(): beat.AnyMessage
---@field off fun(): beat.AnyMessage? # The pointer is on the page and not on a theme
---@field over fun(id: string): (fun(): beat.AnyMessage?)

---@type table<beat.App, beat.pages.ThemesHandlers>
local handlers = setmetatable({}, { __mode = "k" })

---@param app beat.App
---@return beat.pages.ThemesHandlers
local function handlersFor(app)
	local kept = handlers[app]
	if kept == nil then
		---@type beat.pages.ThemesHandlers
		kept = {
			---@param value string
			url = function(value) app.navigator.page.state.url = value end,
			---@return beat.AnyMessage
			install = function() return INSTALL end,
			---@param value string
			---@return beat.AnyMessage
			name = function(value)
				app.navigator.page.state.name = value
				return { type = "themeName", id = app.navigator.page.state.naming, value = value }
			end,
			---@return beat.AnyMessage
			named = function() return NAMED end,
			---@return beat.AnyMessage?
			off = function()
				return pointerOff(app)
			end,
			---@param id string
			over = function(id)
				---@return beat.AnyMessage?
				return function()
					if app.navigator.page.state.over == id then return nil end
					return { type = "themesOver", custom = true, id = id }
				end
			end
		}
		handlers[app] = kept
	end
	return kept
end

---@param app beat.App
---@param page beat.PageInstance
---@param message beat.AnyMessage
---@return boolean
function themes.update(app, page, message)
	local state = page.state
	if message.type == "theme" or message.type == "createTheme" then state.naming = nil end
	if message.type == "themesNaming" then
		local file = app.services.appearance:fileFor(message.id)
		if file ~= nil then
			state.naming, state.name = file.id, file.name
			app:focusField(NAME_FIELD, #file.name)
			app:refresh()
		end
		return true
	end
	if message.type == "themesNamed" then
		state.naming = nil
		app:focusField(nil)
		app:refresh()
		return true
	end
	if message.type == "themesOver" then
		page.state.over = message.id
		app:refresh()
		return true
	end
	if message.type ~= "themesInstall" then return false end
	local url = page.state.url
	page.state.url = ""
	app:act({ type = "themeInstall", url = type(url) == "string" and url or "" })
	return true
end

--- What the page's own pieces are built with.
---@class beat.pages.ThemesKit
---@field app beat.App
---@field ctx beat.ui.Context
---@field theme beat.Theme
---@field column number
---@field inner number
---@field stacked boolean
---@field over string? # The theme the pointer is on
---@field naming string? # The theme whose name has the keyboard
---@field name string? # What is typed there

--- What a theme is called, under its picture. One a person made is renamed by pressing the name,
--- which is saved as it is typed: leaving the field, however it is left, is being done with it.
---@param kit beat.pages.ThemesKit
---@param card beat.components.ThemeChoice
---@param width number
---@return wonderland.Element
local function nameView(kit, card, width)
	local theme = kit.theme
	if kit.naming == card.id then
		local handler = handlersFor(kit.app)
		return ui.field(kit.ctx, {
			name = NAME_FIELD,
			value = kit.name or card.name,
			placeholder = "Name",
			oninput = handler.name,
			onsubmit = handler.named,
			width = width,
			height = theme:px(30)
		})
	end
	---@return wonderland.StyleBuilder
	local function style()
		return theme:s():w(width):pad(0, 0, 0, theme:px(4)):text(theme:type("base")):weight("semibold")
			:fg(theme:color("text")):ellipsis()
	end
	local name = text(card.name):style(style())
	if card.own then
		name:hover(style():radius(theme:radius("sm", "rows")):bg(theme:color("hover")))
			:onClick({ type = "themesNaming", custom = true, id = card.id })
	end
	return name
end

---@param kit beat.pages.ThemesKit
---@param card beat.components.ThemeChoice
---@param width number
---@return wonderland.Element
---@return number height
local function cardView(kit, card, width)
	local theme = kit.theme
	local on = theme.name == card.id
	local rowHeight = theme:px(34)
	local small = theme:px(30)
	local words = width - (card.own and small + theme:px(6) or 0) - theme:px(4)
	local noteHeight = card.note ~= nil and math.ceil(theme:type("sm") * 1.4) or 0
	local picture, pictureHeight = themePicture.view(theme, card.look, width, on)
	local height = pictureHeight + rowHeight + noteHeight

	local row = div():style(sty():row():w(width):h(rowHeight):align("center"):justify("space-between")):children(
		nameView(kit, card, words)
	)
	-- There is no pointer to put on one with a finger.
	local touch = platform.android or platform.ios
	if card.own and (touch or kit.over == card.id) then
		row:children(ui.iconButton(kit.ctx, { name = "close", size = small, onClick = { type = "open", overlay = "theme_delete", theme = card.id } }))
	end

	local element = div()
		:style(sty():column():w(width):h(height)):hover(sty():column():w(width):h(height):bright(1.06))
		:onClick({ type = "theme", name = card.id }):onMouseMove(handlersFor(kit.app).over(card.id))
		:children(picture, row)
	if card.own then element:onContextMenu({ type = "open", overlay = "theme_rename", theme = card.id }) end
	if card.note ~= nil then
		element:children(text(card.note):style(
			theme:s():w(width):h(noteHeight):pad(0, 0, 0, theme:px(4)):text(theme:type("sm")):fg(theme:color("danger")):ellipsis()
		))
	end
	return element, height
end

--- The place after the last theme, where the next one goes.
---@param kit beat.pages.ThemesKit
---@param width number
---@return wonderland.Element
---@return number height
local function newCard(kit, width)
	local theme = kit.theme
	local pictureHeight, rowHeight = math.floor(width * 0.62), theme:px(34)
	local height = pictureHeight + rowHeight
	---@param fill string
	local function box(fill)
		return sty():size(width, pictureHeight):row():align("center"):justify("center"):radius(width * 0.05)
			:bg(fill):border(math.max(1, theme:px(2)), theme:color("text", 0.14))
	end
	return div():style(sty():column():w(width):h(height)):onClick(CREATE):children(
		div():style(box(theme:color("text", 0.03))):hover(box(theme:color("text", 0.08))):onClick(CREATE):children(
			ui.icon(kit.ctx, { name = "add", size = theme:px(30), colour = theme:color("muted") })
		),
		div():style(sty():row():w(width):h(rowHeight):align("center")):children(
			text("New skin"):style(
				theme:s():w(width):pad(0, 0, 0, theme:px(4)):text(theme:type("base")):weight("semibold")
					:fg(theme:color("text")):ellipsis()
			)
		)
	), height
end

--- Every theme, as many to a line as there is room for.
---@param kit beat.pages.ThemesKit
---@return wonderland.Element
---@return number height
local function shelf(kit)
	local theme, width = kit.theme, kit.column
	local cards = themePicture.choices(kit.app)
	local gap = theme:px(16)
	local columns = math.max(2, math.ceil((width + gap) / (theme:px(CARD_WIDTH) + gap)))
	local cardWidth = math.floor((width - gap * (columns - 1)) / columns)
	local rows, height = {}, 0
	for first = 1, #cards + 1, columns do
		local row, rowHeight = {}, 0
		for at = first, math.min(first + columns - 1, #cards + 1) do
			local card = cards[at]
			local element, tall
			if card ~= nil then element, tall = cardView(kit, card, cardWidth) else element, tall = newCard(kit, cardWidth) end
			row[#row + 1] = element
			rowHeight = math.max(rowHeight, tall)
		end
		rows[#rows + 1] = div():style(sty():row():w(width):h(rowHeight):gap(gap)):children(row)
		height = height + rowHeight + (first > 1 and theme:px(10) or 0)
	end
	return div():style(sty():column():w(width):h(height):gap(theme:px(10))):children(rows), height
end

--- A row whose answer is one of a few.
---@param kit beat.pages.ThemesKit
---@param label string
---@param choices beat.pages.ThemesChoice[]
---@param value string|number
---@param description string?
---@return beat.components.SettingsItem
local function chooseRow(kit, label, choices, value, description)
	local theme = kit.theme
	local options = {}
	for at, choice in ipairs(choices) do
		options[at] = { label = choice.label, message = choice.message, selected = choice.value == value }
	end
	local limit = kit.stacked and kit.inner or kit.inner - theme:px(96)
	local control, width = settingsList.segmented(kit.app, { options = options })
	if width > limit then control, width = settingsList.segmented(kit.app, { options = options, width = limit }) end
	return settingsList.row(kit.app, {
		label = label,
		description = description,
		width = kit.column,
		control = control,
		controlWidth = width,
		controlHeight = theme:px(settingsList.SEGMENTED_HEIGHT)
	})
end

---@param kit beat.pages.ThemesKit
---@param label string
---@param on boolean
---@param message beat.Message
---@return beat.components.SettingsItem
local function switchRow(kit, label, on, message)
	local control, width = settingsList.toggle(kit.app, { on = on, onClick = message })
	return settingsList.row(kit.app, {
		label = label,
		width = kit.column,
		control = control,
		controlWidth = width,
		controlHeight = kit.theme:px(26)
	})
end

---@param kit beat.pages.ThemesKit
---@param label string
---@param button string
---@param message beat.AnyMessage
---@param description string?
---@return beat.components.SettingsItem
local function buttonRow(kit, label, button, message, description)
	local theme = kit.theme
	local width = theme:px(134)
	return settingsList.row(kit.app, {
		label = label,
		description = description,
		width = kit.column,
		control = ui.button(kit.ctx, { label = button, onClick = message, height = theme:px(32), width = width }),
		controlWidth = width
	})
end

--- The accent: the presets, the cover that is playing, and any other color.
---@param kit beat.pages.ThemesKit
---@return beat.components.SettingsItem
local function accentRow(kit)
	local app, ctx, theme = kit.app, kit.ctx, kit.theme
	local appearance = app.services.appearance
	local chosen = appearance:accentChoice()
	local names = appearance:accents()
	local size, gap, pill = theme:px(28), theme:px(8), theme:px(84)
	local width = #names * (size + gap) + pill * 2 + gap
	if width > kit.inner then
		size, gap = theme:px(20), theme:px(5)
		width = #names * (size + gap) + pill * 2 + gap
	end

	local parts = {}
	local preset = false
	for _, name in ipairs(names) do
		-- A theme's own file has the color rather than beat's name for it.
		local on = chosen == name or chosen == appearance:pickedColour(name)
		preset = preset or on
		local swatch = div()
			:style(sty():size(size, size):radius(theme:radius("circle")):bg(appearance:accentColour(name)):align("center"):justify("center"))
			:onClick({ type = "accent", name = name })
		if on then swatch:children(ui.icon(ctx, { name = "check", size = theme:px(14), colour = appearance:accentInk(name) })) end
		parts[#parts + 1] = swatch
	end
	parts[#parts + 1] = ui.button(ctx, {
		label = "Album",
		variant = chosen == "album" and "primary" or "secondary",
		onClick = { type = "accent", name = "album" },
		height = theme:px(32),
		width = pill
	})
	parts[#parts + 1] = ui.button(ctx, {
		label = "Custom",
		variant = chosen ~= "album" and not preset and "primary" or "secondary",
		onClick = CUSTOM_ACCENT,
		height = theme:px(32),
		width = pill
	})
	return settingsList.row(app, {
		label = "Accent",
		width = kit.column,
		control = div():style(sty():row():w(width):h(theme:px(32)):gap(gap):align("center")):children(parts),
		controlWidth = width
	})
end

-- What each color is called, to say which one another is the same as.
---@type table<string, string>
local TOKEN_NAMES = {}
for _, token in ipairs(TOKENS) do TOKEN_NAMES[assert(token[1])] = assert(token[2]) end

--- What a color is made of, in words.
---@param file beat.ThemeFile
---@param token string
---@return string
local function madeOf(file, token)
	local stops = file.gradients[token]
	if stops ~= nil then return "Gradient, " .. #stops .. " colors" end
	local made = file.tones[token]
	if made ~= nil then return tone.describe(made) end
	local colour = file.palette[token]
	if colour ~= nil then return colour:sub(1, 7) end
	if themeModule.follows(token) == nil then return token == "topbar" and "Same as page" or "Not used" end
	return "Same as " .. (TOKEN_NAMES[themeModule.follows(token) or ""] or ""):lower()
end

--- Every color of a theme someone made, each opening the picker on itself.
---@param kit beat.pages.ThemesKit
---@param file beat.ThemeFile
---@return beat.components.SettingsItem
local function colorsItem(kit, file)
	local theme = kit.theme
	local columns = kit.stacked and 2 or 3
	local padX, padY = theme:px(16), theme:px(14)
	local cellHeight = theme:px(54)
	local inner = kit.column - padX * 2 - theme:stroke("cards") * 2
	local cellWidth = math.floor(inner / columns)
	local size, gap, side = theme:px(32), theme:px(12), theme:px(8)
	local words = cellWidth - size - gap - side * 2
	---@param fill string?
	local function cell(fill)
		local made = sty()
			:row():w(cellWidth):h(cellHeight):pad(0, side, 0, side):gap(gap):align("center"):radius(theme:radius("sm", "rows"))
		if fill ~= nil then made:bg(fill) end
		return made
	end
	local nameHeight, madeHeight = math.ceil(theme:type("sm") * 1.25), math.ceil(theme:type("xs") * 1.25)
	local nameStyle = theme:s():w(words):h(nameHeight):text(theme:type("sm")):weight("medium"):fg(theme:color("text")):ellipsis()
	local madeStyle = theme:s():w(words):h(madeHeight):text(theme:type("xs")):fg(theme:color("muted")):ellipsis()
	local rows, height = {}, padY * 2
	for first = 1, #TOKENS, columns do
		local cells = {}
		for at = first, math.min(first + columns - 1, #TOKENS) do
			local token = assert(TOKENS[at])
			local name, label = assert(token[1]), assert(token[2])
			cells[#cells + 1] = div()
				:style(cell()):hover(cell(theme:color("hover", 0.6)))
				:onClick({ type = "open", overlay = "accent_picker", token = name, label = label })
				:children(
					div():style(
						sty():size(size, size):radius(theme:radius("circle")):bg(theme:color(theme.colors[name] ~= nil and name or "bg"))
							:border(math.max(1, theme:px(1)), theme:color("text", 0.25))
					),
					div():style(sty():column():w(words):h(nameHeight + madeHeight)):children(
						text(label):style(nameStyle),
						text(madeOf(file, name)):style(madeStyle)
					)
				)
		end
		rows[#rows + 1] = div():style(sty():row():w(inner):h(cellHeight)):children(cells)
		height = height + cellHeight
	end
	return {
		element = div():style(sty():column():wrel(1.0):h(height):pad(padY, padX - side, padY, padX - side)):children(rows),
		height = height
	}
end

-- The most of the desktop the slider lets through: past this there is little left to read on.
local MOST_GLASS = 80
-- How far apart the marks on a slider are, in percent.
local GLASS_STEP = 10

---@param type "glass" | "glassPage" | "glassTint" | "pictureBlur"
---@return fun(value: number): beat.Message
local function glassTo(type)
	return function(value) return { type = type, value = math.floor(value / GLASS_STEP + 0.5) * GLASS_STEP } end
end
local GLASS_CHANGED, PAGE_CHANGED, TINT_CHANGED, BLUR_CHANGED = glassTo("glass"), glassTo("glassPage"), glassTo("glassTint"), glassTo("pictureBlur")
---@type beat.AnyMessage
local PICK_PICTURE = { type = "picturePick" }
---@type beat.AnyMessage
local NO_PICTURE = { type = "themePicture", name = "" }

--- A row dragged from none to `most` percent, a mark at a time.
---@param kit beat.pages.ThemesKit
---@param label string
---@param description string
---@param value number # From nought to one
---@param most number
---@param onchange fun(value: number): beat.Message
---@return beat.components.SettingsItem
local function slideRow(kit, label, description, value, most, onchange)
	local app, theme = kit.app, kit.theme
	local gap, words, height = theme:px(12), theme:px(44), theme:px(24)
	local width = kit.stacked and kit.inner or theme:px(320)
	local percent = math.floor(value * 100 + 0.5)
	return settingsList.row(app, {
		label = label,
		description = description,
		width = kit.column,
		control = div():style(sty():row():w(width):h(height):gap(gap):align("center")):children(
			slider.view(app, {
				width = width - gap - words,
				height = height,
				value = math.min(most, percent),
				max = most,
				ticks = most / GLASS_STEP,
				onchange = onchange,
				instance = label,
				trackColour = theme:color("text", 0.16),
				fillColour = theme:color("accent"),
				thumbColour = theme:color("text")
			}),
			div():style(sty():row():w(words):h(height):align("center"):justify("end")):children(
				text(percent .. "%"):style(theme:s():text(theme:type("sm")):fg(theme:color("muted")))
			)
		),
		controlWidth = width,
		controlHeight = height
	})
end

--- What is behind the window -- a picture, or the desktop where the system can show it -- and how much of it is seen.
---@param kit beat.pages.ThemesKit
---@return wonderland.Element
---@return number height
local function background(kit)
	local app, theme = kit.app, kit.theme
	local picture = theme.picture
	local width, gap = theme:px(100), theme:px(8)
	local buttons = { ui.button(kit.ctx, { label = picture ~= nil and "Change" or "Choose", onClick = PICK_PICTURE, height = theme:px(32), width = width }) }
	if picture ~= nil then buttons[2] = ui.button(kit.ctx, { label = "Remove", onClick = NO_PICTURE, height = theme:px(32), width = width }) end
	local total = #buttons * width + (#buttons - 1) * gap
	local rows = {
		settingsList.row(app, {
			label = "Picture",
			description = picture ~= nil and picture:match("([^/]+)$") or "Behind the whole window",
			width = kit.column,
			control = div():style(sty():row():w(total):h(theme:px(32)):gap(gap)):children(buttons),
			controlWidth = total
		})
	}
	if picture ~= nil then
		rows[2] = slideRow(kit, "Sidebar and player bar", "How much of the picture shows through", theme.glass, 100, GLASS_CHANGED)
		rows[3] = slideRow(kit, "Main panel", "How much of it shows through the page", theme.glassPage, 100, PAGE_CHANGED)
		rows[4] = slideRow(kit, "Blur", "Makes text easier to read on it", theme.pictureBlur, 100, BLUR_CHANGED)
	elseif app.window?.hasAlpha then
		rows[2] = slideRow(kit, "Window", "How much of your desktop shows through", theme.glass, MOST_GLASS, GLASS_CHANGED)
		rows[3] = slideRow(kit, "Main panel", "Compared with the sidebar", theme.glassPage, 100, PAGE_CHANGED)
		-- Windows has only the soft one to give.
		if not themeModule.hasPane then rows[4] = slideRow(kit, "Soften colors", "Lower is more vivid", theme.glassTint, 100, TINT_CHANGED) end
	end
	return settingsList.group(app, { title = "Background", rows = rows, width = kit.column })
end

--- Everything about the theme that is on.
---@param kit beat.pages.ThemesKit
---@return wonderland.Element
---@return number height
local function customize(kit)
	local app, theme = kit.app, kit.theme
	local appearance = app.services.appearance
	local file = appearance.file
	local rows = {}
	if file ~= nil and file.plugin ~= nil then
		rows[1] = buttonRow(kit, "From the " .. file.plugin .. " plugin", "Make a copy", CREATE, "Copy it to change it")
		return settingsList.group(app, { title = "Customize " .. file.name, rows = rows, width = kit.column })
	end
	rows[#rows + 1] = accentRow(kit)
	rows[#rows + 1] = chooseRow(kit, "Corners", CORNERS, theme.corners)
	rows[#rows + 1] = chooseRow(kit, "Lines", LINES, theme.border)
	rows[#rows + 1] = buttonRow(kit, "Font", "Choose", CHOOSE_FONT, theme.fontFamily)
	rows[#rows + 1] = chooseRow(kit, "Spacing", DENSITIES, theme.density)
	rows[#rows + 1] = chooseRow(kit, "Scale", SCALES, appearance:scaleChoice())
	if not kit.ctx.mobile then rows[#rows + 1] = chooseRow(kit, "Sidebar", WIDTHS, theme.sidebar) end
	rows[#rows + 1] = switchRow(kit, "Round artist pictures", theme.roundArtists, { type = "roundArtists", value = not theme.roundArtists })
	if not kit.ctx.mobile then rows[#rows + 1] = switchRow(kit, "Compact lists", theme.compactLists, { type = "compactLists", value = not theme.compactLists }) end
	rows[#rows + 1] = switchRow(kit, "Artist under each track", theme.trackArtists, { type = "trackArtists", value = not theme.trackArtists })
	rows[#rows + 1] = switchRow(kit, "Play buttons on covers", theme.coverPlay, { type = "coverPlay", value = not theme.coverPlay })
	rows[#rows + 1] = chooseRow(kit, "Click effect", PRESSES, theme.press)
	if file ~= nil then
		if not kit.ctx.mobile then rows[#rows + 1] = buttonRow(kit, "Player bar", "Edit", EDIT_BAR, "Choose what is in it and drag it into place") end
		rows[#rows + 1] = colorsItem(kit, file)
	else
		rows[#rows + 1] = buttonRow(kit, "Colors", "Make a copy", CREATE, "The built-in skins keep theirs. Copy this one to change them, the player bar and the style of each part.")
	end
	return settingsList.group(app, { title = file ~= nil and "Customize " .. file.name or "Customize the built-in skins", rows = rows, width = kit.column })
end

--- What a part of the app has instead of the corners and lines of the theme.
---@param kit beat.pages.ThemesKit
---@return wonderland.Element
---@return number height
local function partsGroup(kit)
	local theme = kit.theme
	local rows = {}
	for at, part in ipairs(themeParts.list) do
		rows[at] = settingsList.row(kit.app, {
			label = part.label,
			description = themeParts.describe(theme.parts[part.key]),
			width = kit.column,
			onClick = { type = "open", overlay = "theme_part", part = part.key },
			control = ui.icon(kit.ctx, { name = "chevronRight", size = theme:px(16), colour = theme:color("muted") }),
			controlWidth = theme:px(16),
			controlHeight = theme:px(16)
		})
	end
	return settingsList.group(kit.app, { title = "Style of each part", rows = rows, width = kit.column })
end

---@param minutes number
---@return string
local function clock(minutes)
	return string.format("%d:%02d", math.floor(minutes / 60), minutes % 60)
end

-- What the day is drawn from, written before it is: there is one of them on the screen.
---@class beat.pages.ThemesDay
---@field from number
---@field to number
---@field now number
---@field light beat.components.ThemeLook
---@field dark beat.components.ThemeLook
---@field scale number
---@field line string
local day = {} --[[@as beat.pages.ThemesDay]]

--- The sun or the moon, in the accent of the theme it stands for.
---@param c wonderland.Canvas
---@param look beat.components.ThemeLook
---@param from number # Where its part of the day is
---@param to number
---@param moon boolean
local function drawSky(c, look, from, to, moon)
	local size = 18 * day.scale
	if to - from < size * 2 then return end
	local x, y = (from + to - size) / 2, (c.height - size) / 2
	c:rect(x, y, size, size, look.accent, size / 2)
	if moon then c:rect(x + size * 0.36, y - size * 0.14, size, size, look.palette.bg or "#000000", size / 2) end
end

--- The whole day, midnight to midnight, each part of it in the page of the theme it has, with what
--- divides them to be dragged and a mark where it is now.
---@param c wonderland.Canvas
local function drawDay(c)
	local w, h, edge = c.width, c.height, 10 * day.scale
	local first, last = math.min(day.from, day.to) / 1440 * w, math.max(day.from, day.to) / 1440 * w
	-- A day that runs past midnight is the outside of the two times, and the night is between them.
	local inside, outside = day.light, day.dark
	local over = day.from > day.to
	if over then inside, outside = outside, inside end
	c:rect(0, 0, w, h, outside.palette.bg or "#000000", edge)
	c:rect(first, 0, last - first, h, inside.palette.bg or "#ffffff")
	drawSky(c, inside, first, last, over)
	if first >= w - last then drawSky(c, outside, 0, first, not over) else drawSky(c, outside, last, w, not over) end

	local dot, line = 8 * day.scale, 2 * day.scale
	local now = math.max(dot / 2, math.min(w - dot / 2, day.now / 1440 * w))
	c:rect(now - line / 2, 0, line, h, day.line)
	c:rect(now - dot / 2, 0, dot, dot, day.line, dot / 2)

	local grip, tall = 8 * day.scale, h * 0.62
	for at = 1, 2 do
		local x = math.max(grip, math.min(w - grip, at == 1 and first or last))
		c:rect(x - grip / 2 - 1, (h - tall) / 2 - 1, grip + 2, tall + 2, "#00000066", grip / 2 + 1)
		c:rect(x - grip / 2, (h - tall) / 2, grip, tall, "#ffffff", grip / 2)
	end
end

-- Which of the two is being dragged, and when it last was: one that was let go of a moment ago is not
-- the one the next press means.
local held, heldAt = "from", 0

---@param a number
---@param b number
---@return number # How far apart two times are, the shorter way round
local function apart(a, b)
	local away = math.abs(a - b) % 1440
	return math.min(away, 1440 - away)
end

---@param x number
---@param _y number
---@param width number
local function dragDay(x, _y, width)
	local minute = math.floor(x / width * 1440 / TIME_STEP + 0.5) * TIME_STEP % 1440
	local now = wonderland.time.now()
	if now - heldAt > 0.5 then held = apart(minute, day.from) <= apart(minute, day.to) and "from" or "to" end
	heldAt = now
	local other = held == "from" and day.to or day.from
	if apart(minute, other) < LEAST then return nil end
	return held == "from" and { type = "themeAuto", from = minute } or { type = "themeAuto", to = minute }
end

--- The day, and the hours under it.
---@param kit beat.pages.ThemesKit
---@param light beat.components.ThemeChoice
---@param dark beat.components.ThemeChoice
---@return beat.components.SettingsItem
local function dayItem(kit, light, dark)
	local theme, values = kit.theme, kit.app.services.settings.values
	local date = os.date("*t") --[[@as osdate]]
	day.from, day.to, day.now = values.autoFrom, values.autoTo, date.hour * 60 + date.min
	day.light, day.dark = assert(light.look), assert(dark.look)
	day.scale, day.line = theme.scale, theme:color("accent")

	local padX, padY = theme:px(16), theme:px(16)
	local bar, hours = theme:px(52), math.ceil(theme:type("xs") * 1.4)
	local height = padY * 2 + bar + theme:px(6) + hours
	local marks = div():style(sty():row():w(kit.inner):h(hours):justify("space-between"))
	for hour = 0, 24, 6 do
		marks:children(text(clock(hour * 60)):style(theme:s():text(theme:type("xs")):fg(theme:color("muted"))))
	end
	return {
		element = div():style(sty():column():wrel(1.0):h(height):pad(padY, padX, padY, padX):gap(theme:px(6))):children(
			div():style(sty():w(kit.inner):h(bar):radius(10 * theme.scale):border(math.max(1, theme:px(1)), theme:color("text", 0.18)))
				:canvas(drawDay):onDrag(dragDay),
			marks
		),
		height = height
	}
end

--- One of the two: when it is on, and which theme it is.
---@param kit beat.pages.ThemesKit
---@param label string
---@param choices beat.components.ThemeChoice[]
---@param chosen string
---@param message fun(id: string): beat.Message
---@return beat.components.SettingsItem
local function sideItem(kit, label, choices, chosen, message)
	local theme = kit.theme
	local padX, padY, gap = theme:px(16), theme:px(14), theme:px(10)
	local labelHeight = math.floor(theme:type("base") * 1.3)
	local strip, stripHeight = themePicture.strip(theme, choices, chosen, kit.inner, 96, message)
	local height = padY * 2 + labelHeight + gap + stripHeight
	return {
		element = div():style(sty():column():wrel(1.0):h(height):pad(padY, padX, padY, padX):gap(gap)):children(
			text(label):style(
				theme:s():w(kit.inner):h(labelHeight):text(theme:type("base")):weight("medium"):fg(theme:color("text")):ellipsis()
			),
			strip
		),
		height = height
	}
end

---@param choices beat.components.ThemeChoice[]
---@param id string
---@param other string # When that one is gone
---@return beat.components.ThemeChoice
local function choiceOf(choices, id, other)
	local instead
	for _, choice in ipairs(choices) do
		if choice.id == id then return choice end
		if choice.id == other then instead = choice end
	end
	return assert(instead)
end

--- When the theme turns by itself, and between which two.
---@param kit beat.pages.ThemesKit
---@return wonderland.Element
---@return number height
local function turning(kit)
	local values = kit.app.services.settings.values
	local auto = values.theme == "auto"
	local rows = { chooseRow(kit, "Switch by itself", TURNS, auto and values.autoBy or "off") }
	if auto then
		local choices = themePicture.choices(kit.app)
		local light = choiceOf(choices, values.autoLight, "day")
		local dark = choiceOf(choices, values.autoDark, "night")
		local time = values.autoBy == "time"
		if time then rows[#rows + 1] = dayItem(kit, light, dark) end
		rows[#rows + 1] = sideItem(
			kit, time and "From " .. clock(values.autoFrom) or "While the system is light", choices, light.id,
			|id| -> { type = "themeAuto", light = id }
		)
		rows[#rows + 1] = sideItem(
			kit, time and "From " .. clock(values.autoTo) or "While the system is dark", choices, dark.id,
			|id| -> { type = "themeAuto", dark = id }
		)
	end
	return settingsList.group(kit.app, { title = "Two skins", rows = rows, width = kit.column })
end

---@param kit beat.pages.ThemesKit
---@param page beat.PageInstance
---@return wonderland.Element
---@return number height
local function adding(kit, page)
	local theme = kit.theme
	local handler = handlersFor(kit.app)
	local addWidth, gap = theme:px(76), theme:px(8)
	local fieldWidth = kit.stacked and kit.inner - addWidth - gap or math.min(theme:px(330), kit.inner - addWidth - gap - theme:px(170))
	local rows = {
		settingsList.row(kit.app, {
			label = "From a link",
			width = kit.column,
			control = div():style(sty():row():w(fieldWidth + gap + addWidth):h(theme:px(38)):gap(gap):align("center")):children(
				ui.field(kit.ctx, {
					name = "themeUrl",
					value = page.state.url or "",
					placeholder = "https://example.com/theme.json",
					oninput = handler.url,
					onsubmit = handler.install,
					width = fieldWidth
				}),
				ui.button(kit.ctx, { label = "Add", variant = "primary", onClick = INSTALL, height = theme:px(32), width = addWidth })
			),
			controlWidth = fieldWidth + gap + addWidth,
			controlHeight = theme:px(38)
		}),
		buttonRow(kit, "From a file", "Choose file", PICK, platform.themeFiles and "Or drop it anywhere on this page" or nil)
	}
	-- A phone keeps its files where nothing else can open them.
	if platform.themeFiles then rows[#rows + 1] = buttonRow(kit, "Skins folder", "Open folder", OPEN_FOLDER) end
	return settingsList.group(kit.app, { title = "Add someone else's", rows = rows, width = kit.column })
end

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@return wonderland.Element
function themes.view(app, page, window)
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local mobile = metrics.mobile(app, window.width)
	local column = settingsList.columnWidth(app, metrics.contentWidth(app, window.width))
	---@type beat.pages.ThemesKit
	local kit = {
		app = app,
		ctx = ctx,
		theme = theme,
		column = column,
		inner = column - theme:px(16) * 2 - theme:stroke("cards") * 2,
		stacked = settingsList.stacked(app, column),
		over = page.state.over,
		naming = ctx:focused(NAME_FIELD) and page.state.naming or nil,
		name = page.state.name
	}
	local titleHeight = math.floor(theme:type("xxl") * 1.25)
	local gap = theme:px(28)

	local title = text("Skins"):style(
		theme:s():h(titleHeight):text(theme:type("xxl")):weight("bold"):fg(theme:color("text"))
	)
	local children = {}
	local height = titleHeight
	if mobile then
		children[1] = title
	else
		children[1] = div():style(sty():row():w(column):h(titleHeight):align("center"):justify("space-between")):children(
			title,
			ui.button(ctx, { label = "Back to settings", onClick = BACK, height = theme:px(32), width = theme:px(150) })
		)
	end

	---@param element wonderland.Element
	---@param elementHeight number
	local function add(element, elementHeight)
		children[#children + 1] = element
		height = height + gap + elementHeight
	end
	add(shelf(kit))
	-- Above what changes with the theme: dragging the day can turn to the other one, and what is being
	-- dragged must not move for it.
	add(turning(kit))
	add(customize(kit))
	-- Not for a plugin's theme, which is not changed.
	local file = app.services.appearance.file
	if file?.plugin == nil then add(background(kit)) end
	if file ~= nil and file.plugin == nil then add(partsGroup(kit)) end
	add(adding(kit, page))

	app.services.scroll:setLimit(app.navigator:key(), metrics.pageScrollLimit(app, window, height))
	local body = div():style(sty():column():w(column):h(height):gap(gap)):children(children)
	if mobile then return body end
	return div():style(sty():row():wrel(1.0):h(height):justify("center")):onMouseMove(handlersFor(app).off):children(body)
end

return themes
