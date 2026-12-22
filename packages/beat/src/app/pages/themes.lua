-- The themes page: every theme as a small picture of the app wearing it, what there is to change about
-- the one that is on, when it turns by itself, and the ways to get another one.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local metrics = require("beat.app.components.helpers.metrics")
local settingsList = require("beat.app.components.settings_list")
local themePicture = require("beat.app.components.theme_picture")
local systemTheme = require("beat.app.services.appearance.system")
local platform = require("beat.platform")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@type beat.CustomMessage
local INSTALL = { type = "themesInstall", custom = true }
---@type beat.ThemePickMessage
local PICK = { type = "themePick" }
---@type beat.CreateThemeMessage
local CREATE = { type = "createTheme" }
---@type beat.OpenThemesMessage
local OPEN_FOLDER = { type = "openThemes" }
local BACK = { type = "navigate", page = { kind = "settings" } }
local CUSTOM_ACCENT = { type = "open", overlay = "accent_picker" }

-- How wide a picture is allowed to get before another column goes in beside it.
local CARD_WIDTH = 250

-- How far one press moves the time a theme turns at.
local TIME_STEP = 30

---@alias beat.pages.ThemesChoice { label: string, message: beat.AnyMessage, value: string|number }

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
local SCALES = {
	{ label = "90%", value = 0.9, message = { type = "uiScale", value = 0.9 } },
	{ label = "100%", value = 1, message = { type = "uiScale", value = 1 } },
	{ label = "125%", value = 1.25, message = { type = "uiScale", value = 1.25 } }
}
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
	{ "surface", "Cards" },
	{ "elevated", "Menus" },
	{ "hover", "Hovered" },
	{ "active", "Pressed" },
	{ "text", "Text" },
	{ "muted", "Soft text" },
	{ "faint", "Faint text" },
	{ "border", "Lines" },
	{ "danger", "Errors" },
	{ "success", "Success" }
}

---@type beat.PageSurface
local themes = {}

---@class beat.ThemesState: beat.PageState
---@field url string # What the link field holds
---@field name string? # What the name field holds, while it is not a name yet

---@return beat.ThemesState
function themes.new()
	return { url = "" }
end

---@class beat.pages.ThemesHandlers
---@field url fun(value: string)
---@field install fun(): beat.AnyMessage
---@field name fun(value: string): beat.AnyMessage
---@field named fun(): beat.AnyMessage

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
			url = function(value) app.page.state.url = value end,
			---@return beat.AnyMessage
			install = function() return INSTALL end,
			---@param value string
			---@return beat.AnyMessage
			name = function(value)
				app.page.state.name = value
				return { type = "themeName", value = value }
			end,
			---@return beat.AnyMessage
			named = function() return { type = "keep" } end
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
	if message.type == "theme" or message.type == "createTheme" then page.state.name = nil end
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
		text(card.name):style(
			theme:s():w(words):pad(0, 0, 0, theme:px(4)):text(theme:type("base")):weight("semibold")
				:fg(theme:color("text")):ellipsis()
		)
	)
	if card.own then
		row:children(ui.iconButton(kit.ctx, { name = "close", size = small, onClick = { type = "themeRemove", id = card.id } }))
	end

	local element = div()
		:style(sty():column():w(width):h(height)):hover(sty():column():w(width):h(height):bright(1.06))
		:onClick({ type = "theme", name = card.id })
		:children(picture, row)
	if card.note ~= nil then
		element:children(text(card.note):style(
			theme:s():w(width):h(noteHeight):pad(0, 0, 0, theme:px(4)):text(theme:type("sm")):fg(theme:color("danger")):ellipsis()
		))
	end
	return element, height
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
	for first = 1, #cards, columns do
		local row, rowHeight = {}, 0
		for at = first, math.min(first + columns - 1, #cards) do
			local element, tall = cardView(kit, assert(cards[at]), cardWidth)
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

--- A row whose answer is gone through one at a time, back and forward.
---@param kit beat.pages.ThemesKit
---@param label string
---@param value string
---@param back beat.AnyMessage
---@param forward beat.AnyMessage
---@return beat.components.SettingsItem
local function stepRow(kit, label, value, back, forward)
	local theme = kit.theme
	local size, words = theme:px(32), theme:px(120)
	local width = size * 2 + words
	local control = div():style(sty():row():w(width):h(size):align("center")):children(
		ui.iconButton(kit.ctx, { name = "chevronLeft", size = size, onClick = back }),
		div():style(sty():row():w(words):h(size):align("center"):justify("center")):children(
			text(value):style(theme:s():text(theme:type("sm")):weight("semibold"):fg(theme:color("text")):ellipsis())
		),
		ui.iconButton(kit.ctx, { name = "chevronRight", size = size, onClick = forward })
	)
	return settingsList.row(kit.app, { label = label, width = kit.column, control = control, controlWidth = width, controlHeight = size })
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

--- Every color of a theme someone made, each opening the picker on itself.
---@param kit beat.pages.ThemesKit
---@return beat.components.SettingsItem
local function colorsItem(kit)
	local theme = kit.theme
	local columns = kit.stacked and 2 or 4
	local padX, padY = theme:px(16), theme:px(14)
	local cellHeight = theme:px(40)
	local inner = kit.column - padX * 2 - theme:stroke() * 2
	local cellWidth = math.floor(inner / columns)
	local size = theme:px(24)
	local rows, height = {}, padY * 2
	for first = 1, #TOKENS, columns do
		local cells = {}
		for at = first, math.min(first + columns - 1, #TOKENS) do
			local token = assert(TOKENS[at])
			local name, label = assert(token[1]), assert(token[2])
			local function cell()
				return sty():row():w(cellWidth):h(cellHeight):pad(0, theme:px(8), 0, theme:px(8)):gap(theme:px(10)):align("center")
					:radius(theme:radius("sm"))
			end
			cells[#cells + 1] = div()
				:style(cell()):hover(cell():bg(theme:color("hover", 0.6)))
				:onClick({ type = "open", overlay = "accent_picker", token = name, label = label .. " color" })
				:children(
					div():style(
						sty():size(size, size):radius(theme:radius("circle")):bg(theme:color(name))
							:border(math.max(1, theme:px(1)), theme:color("text", 0.25))
					),
					text(label):style(
						theme:s():w(cellWidth - size - theme:px(26)):text(theme:type("sm")):fg(theme:color("text")):ellipsis()
					)
				)
		end
		rows[#rows + 1] = div():style(sty():row():w(inner):h(cellHeight)):children(cells)
		height = height + cellHeight
	end
	return {
		element = div():style(sty():column():wrel(1.0):h(height):pad(padY, padX - theme:px(8), padY, padX - theme:px(8))):children(rows),
		height = height
	}
end

--- Everything about the theme that is on.
---@param kit beat.pages.ThemesKit
---@param page beat.PageInstance
---@return wonderland.Element
---@return number height
local function customize(kit, page)
	local app, theme = kit.app, kit.theme
	local appearance = app.services.appearance
	local file = appearance.file
	local rows = {}
	if file ~= nil then
		local handler = handlersFor(app)
		local width = kit.stacked and kit.inner or theme:px(240)
		rows[1] = settingsList.row(app, {
			label = "Name",
			width = kit.column,
			control = ui.field(kit.ctx, {
				name = "themeName",
				value = page.state.name or file.name,
				placeholder = "Name",
				oninput = handler.name,
				onsubmit = handler.named,
				width = width
			}),
			controlWidth = width,
			controlHeight = theme:px(38)
		})
	end
	rows[#rows + 1] = accentRow(kit)
	rows[#rows + 1] = chooseRow(kit, "Corners", CORNERS, theme.corners)
	rows[#rows + 1] = chooseRow(kit, "Lines", LINES, theme.border)
	rows[#rows + 1] = chooseRow(kit, "Scale", SCALES, appearance:scaleChoice())
	if not kit.ctx.mobile then rows[#rows + 1] = chooseRow(kit, "Sidebar", WIDTHS, theme.sidebar) end
	rows[#rows + 1] = switchRow(kit, "Round artist pictures", theme.roundArtists, { type = "roundArtists", value = not theme.roundArtists })
	rows[#rows + 1] = switchRow(kit, "Play buttons on covers", theme.coverPlay, { type = "coverPlay", value = not theme.coverPlay })
	if file ~= nil then
		rows[#rows + 1] = colorsItem(kit)
	else
		rows[#rows + 1] = buttonRow(kit, "Colors", "Make a copy", CREATE, "The built-in themes keep theirs. Copy this one to change them.")
	end
	return settingsList.group(app, { title = file ~= nil and "Customize " .. file.name or "Customize the built-in themes", rows = rows, width = kit.column })
end

---@param minutes number
---@return string
local function clock(minutes)
	return string.format("%d:%02d", math.floor(minutes / 60), minutes % 60)
end

--- The theme before or after another in the list, round its ends.
---@param choices beat.components.ThemeChoice[]
---@param id string
---@param by number
---@return string
local function beside(choices, id, by)
	for at, choice in ipairs(choices) do
		if choice.id == id then return assert(choices[(at - 1 + by) % #choices + 1]).id end
	end
	return assert(choices[1]).id
end

---@param choices beat.components.ThemeChoice[]
---@param id string
---@return string
local function nameOf(choices, id)
	for _, choice in ipairs(choices) do
		if choice.id == id then return choice.name end
	end
	return "Gone"
end

--- When the theme turns by itself, and between which two.
---@param kit beat.pages.ThemesKit
---@return wonderland.Element
---@return number height
local function turning(kit)
	local values = kit.app.services.settings.values
	local auto = values.theme == "auto"
	local rows = { chooseRow(kit, "Switch themes", TURNS, auto and values.autoBy or "off") }
	if auto then
		local choices = themePicture.choices(kit.app)
		local light, dark = values.autoLight, values.autoDark
		rows[#rows + 1] = stepRow(
			kit, "Light theme", nameOf(choices, light),
			{ type = "themeAuto", light = beside(choices, light, -1) }, { type = "themeAuto", light = beside(choices, light, 1) }
		)
		rows[#rows + 1] = stepRow(
			kit, "Dark theme", nameOf(choices, dark),
			{ type = "themeAuto", dark = beside(choices, dark, -1) }, { type = "themeAuto", dark = beside(choices, dark, 1) }
		)
		if values.autoBy == "time" then
			local from, to = values.autoFrom, values.autoTo
			rows[#rows + 1] = stepRow(
				kit, "Light from", clock(from),
				{ type = "themeAuto", from = (from - TIME_STEP) % 1440 }, { type = "themeAuto", from = (from + TIME_STEP) % 1440 }
			)
			rows[#rows + 1] = stepRow(
				kit, "Dark from", clock(to),
				{ type = "themeAuto", to = (to - TIME_STEP) % 1440 }, { type = "themeAuto", to = (to + TIME_STEP) % 1440 }
			)
		end
	end
	return settingsList.group(kit.app, { title = "Light and dark", rows = rows, width = kit.column })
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
		buttonRow(kit, "From a file", "Choose file", PICK, platform.themeFiles and "Or drop it anywhere on this page" or nil),
		buttonRow(kit, "Your own", "New theme", CREATE, "Starts as a copy of the one you're using")
	}
	-- A phone keeps its files where nothing else can open them.
	if platform.themeFiles then rows[#rows + 1] = buttonRow(kit, "Themes folder", "Open folder", OPEN_FOLDER) end
	return settingsList.group(kit.app, { title = "Add a theme", rows = rows, width = kit.column })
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
		inner = column - theme:px(16) * 2 - theme:stroke() * 2,
		stacked = settingsList.stacked(app, column)
	}
	local titleHeight = math.floor(theme:type("xxl") * 1.25)
	local gap = theme:px(28)

	local title = text("Themes"):style(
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
	add(customize(kit, page))
	add(turning(kit))
	add(adding(kit, page))

	app.services.scroll:setLimit(app:pageKey(), metrics.pageScrollLimit(app, window, height))
	local body = div():style(sty():column():w(column):h(height):gap(gap)):children(children)
	if mobile then return body end
	return div():style(sty():row():wrel(1.0):h(height):justify("center")):children(body)
end

return themes
