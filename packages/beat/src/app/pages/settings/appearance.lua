-- How beat looks, among the settings: every skin in a list, beside a picture of beat in the one that is pointed at, when
-- it turns by itself, what there is to change about the one that is on, and the ways to get someone else's.
local wonderland = require("wonderland")
local fs = require("fs")
local ui = require("beat-ui")
local measure = require("beat.app.components.helpers.measure")
local settingsList = require("beat.app.components.settings_list")
local slider = require("beat.app.components.slider")
local themePicture = require("beat.app.components.theme_picture")
local themeParts = require("beat.app.components.theme_parts")
local themeColors = require("beat.app.components.theme_colors")
local systemTheme = require("beat.app.services.appearance.system")
local themeModule = require("beat.app.services.appearance.theme")
local ThemeInstall = require("beat.app.services.appearance.theme_install")
local platform = require("beat.platform")
local pointerOff = require("beat.app.components.helpers.pointer_off")
local scrollBar = require("beat.app.components.helpers.scroll_bar")
local sections = require("beat.app.pages.settings.sections")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@type beat.CustomMessage
local INSTALL = { type = "themesInstall", custom = true }
---@type beat.ThemePickMessage
local PICK = { type = "themePick" }
---@type beat.CreateThemeMessage
local CREATE = { type = "createTheme" }
---@type beat.EditSkinMessage
local EDIT = { type = "editSkin" }
---@type beat.ShareSkinMessage
local SHARE = { type = "shareSkin" }
---@type beat.EditSkinMessage
local NEW = { type = "editSkin", isNew = true }
---@type beat.AnyMessage
local RESET_LOOK = { type = "resetLook" }
---@type beat.OpenThemesMessage
local OPEN_FOLDER = { type = "openThemes" }
---@type beat.CustomMessage
local NAMED = { type = "themesNamed", custom = true }
local CUSTOM_ACCENT = { type = "open", overlay = "accent_picker" }

-- The list of skins, and how it is scrolled.
local LIST_KEY = "skins:list"
local LIST_WIDTH, LIST_ROW, LIST_HEADING, LIST_HEIGHT = 290, 54, 36, 430
-- How tall a picture of beat is for its width.
local SHAPE = 0.64
-- From this on there is a picture beside it.
local BESIDE = 600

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
local TURNS = {
	{ label = "Never", value = "off", message = { type = "themeAuto", off = true } },
	{ label = "By time", value = "time", message = { type = "themeAuto", by = "time" } }
}
if systemTheme.supported then
	table.insert(TURNS, 2, { label = "With the system", value = "system", message = { type = "themeAuto", by = "system" } })
end

-- The field a theme's name is typed in, in the place of the name.
local NAME_FIELD = "themeName"

---@class beat.pages.AppearancePart
local themes = {}

local THEME_DROP = { icon = "add", title = "Drop a skin or a picture", copy = "A skin is added, and a picture goes behind the window" }

---@return beat.DropHint
function themes.dropHint() return THEME_DROP end

--- A picture dropped on this page goes behind the window. Skins are taken everywhere, before a page is asked.
---@param app beat.App
---@param _page beat.PageInstance
---@param paths string[]
---@return boolean
function themes.drop(app, _page, paths)
	for _, path in ipairs(paths) do
		if fs.isfile(path) and ThemeInstall.isPictureFile(path) then
			app:act({ type = "pictureImport", path = path })
			return true
		end
	end
	app:act({ type = "toast", text = "Drop a skin, a ." .. table.concat(app.services.themeInstall:extensions(), " or .") .. ", or a picture", tone = "error" })
	return true
end

---@class beat.ThemesState: beat.PageState
---@field url string # What the link field holds
---@field naming string? # The theme whose name is being typed in place
---@field name string? # And what is typed, which may not be a name yet
---@field listed string? # The skin the list was last scrolled to
---@field over string? # The theme the pointer is on, until `pointer_off.lua` says it has left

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
	if message.type == "theme" then
		local file = app.services.appearance:fileFor(message.name)
		if file ~= nil and not app.services.appearance.usable(file) then
			app:act({ type = "toast", text = "That skin isn't made for phones", tone = "error" })
			return true
		end
	end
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
	if message.type == "scroll" and message.key == LIST_KEY then
		app.serviceCollection:handle(message)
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

--- What the skin that is on is called. One a person made is renamed by pressing the name, which is saved as it is typed:
--- leaving the field, however it is left, is being done with it.
---@param kit beat.pages.ThemesKit
---@param card beat.components.ThemeChoice
---@param width number
---@return wonderland.Element
local function nameView(kit, card, width)
	local theme = kit.theme
	local height = theme:px(36)
	if kit.naming == card.id then
		local handler = handlersFor(kit.app)
		return ui.field(kit.ctx, {
			name = NAME_FIELD,
			value = kit.name or card.name,
			placeholder = "Name",
			oninput = handler.name,
			onsubmit = handler.named,
			width = math.min(width, theme:px(320)),
			height = height
		})
	end
	local ink = theme:s("heading"):text(theme:type("xl")):weight("bold"):fg(theme:color("text"))
	local own = math.min(width, math.ceil(measure.width(kit.app, card.name, ink) or measure.estimate(card.name, theme:type("xl"), 0.6)) + 1)
	local name = text(card.name):style(theme:s("heading"):w(own):text(theme:type("xl")):weight("bold"):fg(theme:color("text")):ellipsis())
	local line = div():style(sty():row():w(width):h(height):gap(theme:px(6)):align("center")):children(name)
	if card.own then
		local rename = { type = "themesNaming", custom = true, id = card.id }
		name:onClick(rename)
		if own + theme:px(40) < width then line:children(ui.iconButton(kit.ctx, { name = "edit", size = theme:px(28), onClick = rename, key = "themes.rename" })) end
	end
	-- What it is, for as many words as there is room for after the name.
	local left = width - own - (card.own and theme:px(40) or 0)
	for _, tag in ipairs(card.tags or {}) do
		local badge, wide = settingsList.badge(kit.app, tag)
		left = left - wide - theme:px(6)
		if left < 0 then break end
		line:children(badge)
	end
	return line
end

--- What can be done with the skin that is on.
---@param kit beat.pages.ThemesKit
---@param card beat.components.ThemeChoice
---@param width number
---@param height number
---@return wonderland.Element
local function buttonsView(kit, card, width, height)
	local theme, ctx = kit.theme, kit.ctx
	local gap = theme:px(8)
	local buttons = div():style(sty():row():w(width):h(height):gap(gap):align("center"))
	local left = width
	---@param label string
	---@param message beat.AnyMessage
	---@param variant "primary"|"secondary"|"quiet"
	---@param key string
	---@param icon string?
	local function add(label, message, variant, key, icon)
		local wide = ui.buttonWidth(ctx, label, icon ~= nil, theme:px(84))
		if wide > left then return end
		left -= wide + gap
		buttons:children(ui.button(ctx, { label = label, icon = icon, variant = variant, onClick = message, height = height, width = wide, key = key }))
	end
	if ctx.mobile then
		add(card.own and "New skin" or "Make a copy", CREATE, "secondary", "themes.copy")
	else
		add(card.own and "Edit skin" or "Copy and edit", EDIT, "primary", "themes.edit", "edit")
		if card.own and not platform.web then add("Share", SHARE, "secondary", "themes.share") end
	end
	if card.own then add("Remove", { type = "open", overlay = "theme_delete", theme = card.id }, "quiet", "themes.remove") end
	return buttons
end

--- Beat in a skin: as it looked when that was on, or drawn from its colors until it was.
---@param kit beat.pages.ThemesKit
---@param card beat.components.ThemeChoice
---@param width number
---@param height number
---@return wonderland.Element
local function previewView(kit, card, width, height)
	local theme = kit.theme
	local picture = kit.app.services.skinPreviews:of(card.id)
	local radius = theme:radius("sm", "cards")
	if picture ~= nil then
		return div():style(sty():size(width, height):radius(radius):border(theme:stroke("cards"), theme:color("border"))):canvas(|canvas| -> canvas:image(picture, 0, 0, canvas.width, canvas.height))
	end
	local drawn, drawnHeight = themePicture.view(theme, card.look, math.min(width, math.floor(height / 0.62)), false)
	return div():style(sty():row():w(width):h(height):align("center"):justify("center")):children(div():style(sty():h(drawnHeight)):children(drawn))
end

-- The line between those somebody has and those beat comes with.
---@class beat.pages.ThemesLine
---@field top number
---@field height number
---@field title string?
---@field card beat.components.ThemeChoice?

local linesMade ---@type { cards: beat.components.ThemeChoice[], cache: unknown, lines: beat.pages.ThemesLine[], height: number }?

---@param theme beat.Theme
---@param cards beat.components.ThemeChoice[]
---@return beat.pages.ThemesLine[]
---@return number height
local function linesOf(theme, cards)
	local cache = theme:cache()
	if linesMade ~= nil and linesMade.cards == cards and linesMade.cache == cache then return linesMade.lines, linesMade.height end
	local lines, top = {}, 0 ---@type beat.pages.ThemesLine[], number
	---@param title string
	---@param isOne fun(card: beat.components.ThemeChoice): boolean
	local function add(title, isOne)
		local found = {} ---@type beat.components.ThemeChoice[]
		for _, card in ipairs(cards) do
			if isOne(card) then found[#found + 1] = card end
		end
		if #found == 0 then return end
		table.sort(found, |a, b| -> a.name:lower() < b.name:lower())
		lines[#lines + 1] = { top = top, height = theme:px(LIST_HEADING), title = title }
		top += theme:px(LIST_HEADING)
		for _, card in ipairs(found) do
			lines[#lines + 1] = { top = top, height = theme:px(LIST_ROW), card = card }
			top += theme:px(LIST_ROW)
		end
	end
	local given = {} ---@type table<string, boolean>
	for _, name in ipairs(themeModule.builtIn()) do given[name] = true end
	add("Yours", |card| -> card.own == true)
	add("From plugins", |card| -> card.own ~= true and not given[card.id])
	add("From beat", |card| -> given[card.id] == true)
	linesMade = { cards = cards, cache = cache, lines = lines, height = top }
	return lines, top
end

---@param kit beat.pages.ThemesKit
---@param card beat.components.ThemeChoice
---@param width number
---@return wonderland.Element
local function buildRow(kit, card, width)
	local theme = kit.theme
	local isOn = theme.name == card.id
	local pad, gap, height, thumb = theme:px(10), theme:px(12), theme:px(LIST_ROW), theme:px(56)
	local words = width - pad * 2 - thumb - gap - (isOn and theme:px(18) + gap or 0)
	---@param fill string?
	local function look(fill)
		local made = sty():row():w(width):h(height):pad(0, pad, 0, pad):gap(gap):align("center"):radius(theme:radius("sm", "rows"))
		return fill ~= nil and made:bg(fill) or made
	end
	local about = card.note or (card.tags ~= nil and card.own and table.concat(card.tags, ", ")) or nil
	local names = div():style(sty():column():w(words):h(height):justify("center")):children(
		text(card.name):style(theme:s():w(words):text(theme:type("base")):weight(isOn and "bold" or "medium"):fg(theme:color("text")):ellipsis())
	)
	if about ~= nil then names:children(text(about):style(theme:s():w(words):text(theme:type("xs")):fg(theme:color(card.note ~= nil and "danger" or "muted")):ellipsis())) end
	local row = div():style(look(isOn and theme:color("accent", 0.14) or nil)):hover(look(isOn and theme:color("accent", 0.2) or theme:color("hover")))
		:onClick({ type = "theme", name = card.id }):onMouseMove(handlersFor(kit.app).over(card.id)):onContextMenu({ type = "open", overlay = "menu", menu = "skin", theme = card.id })
		:children((themePicture.view(theme, card.look, thumb, false)), names)
	if isOn then row:children(ui.icon(kit.ctx, { name = "check", size = theme:px(18), colour = theme:color("accent") })) end
	return row
end

-- What each row was made from, by the skin.
local rowsMade = {} ---@type table<string, { card: beat.components.ThemeChoice, cache: unknown, width: number, isOn: boolean }>

--- A skin in the list: a press turns it on.
---@param kit beat.pages.ThemesKit
---@param card beat.components.ThemeChoice
---@param width number
---@return wonderland.Element
local function rowView(kit, card, width)
	local cache, isOn, made = kit.theme:cache(), kit.theme.name == card.id, rowsMade[card.id]
	if made == nil or made.card ~= card or made.cache ~= cache or made.width ~= width or made.isOn ~= isOn then
		made = { card = card, cache = cache, width = width, isOn = isOn }
		rowsMade[card.id] = made
	end
	return wonderland.memo("skinRow\0" .. card.id, made, function() return buildRow(kit, card, width) end)
end

--- All the skins under each other, in a box of its own, however many there are: only the ones that are seen are made.
---@param kit beat.pages.ThemesKit
---@param page beat.PageInstance
---@param cards beat.components.ThemeChoice[]
---@param width number
---@param height number
---@return wonderland.Element
local function listView(kit, page, cards, width, height)
	local theme, scroll = kit.theme, kit.app.services.scroll
	local lines, total = linesOf(theme, cards)
	local most = math.max(0, total - height)
	scroll:setLimit(LIST_KEY, most)
	if page.state.listed ~= theme.name then
		-- The one that is on is in sight, when this is opened and when it is another.
		for _, line in ipairs(lines) do
			local card = line.card
			if card ~= nil and card.id == theme.name then
				local offset = scroll:offset(LIST_KEY)
				if page.state.listed == nil or line.top < offset or line.top + line.height > offset + height then
					scroll.offsets[LIST_KEY], scroll.targets[LIST_KEY] = math.max(0, math.min(most, line.top - (height - line.height) / 2)), nil
				end
			end
		end
		page.state.listed = theme.name
	end
	local offset = math.min(most, scroll:offset(LIST_KEY))
	local inner = width - (most > 0 and scrollBar.width(theme, 6) or 0)
	local list = div():style(sty():column():w(inner):h(total))
	local first, last = nil, 0 ---@type number?, number
	for _, line in ipairs(lines) do
		if line.top + line.height > offset - height * 0.5 and line.top < offset + height * 1.5 then
			if first == nil then
				first = line.top
				if line.top > 0 then list:children(div():style(sty():w(inner):h(line.top))) end
			end
			last = line.top + line.height
			if line.card ~= nil then
				list:children(rowView(kit, line.card, inner))
			else
				list:children(div():style(sty():row():w(inner):h(line.height):pad(0, 0, theme:px(6), theme:px(10)):align("end")):children(
					text(assert(line.title)):style(theme:s():text(theme:type("sm")):weight("bold"):fg(theme:color("muted")))
				))
			end
		end
	end
	if last < total then list:children(div():style(sty():w(inner):h(total - last))) end
	local box = scrollBar.style(theme, sty():column():w(width):h(height), 6, 32)
	return scrollBar.draw(theme, div():style(box):scroll(offset):onScroll(|by, to| -> { type = "scroll", key = LIST_KEY, max = most, by = by, to = to })):children(list)
end

--- The list of skins, and beat in one of them: the one that is on, or whichever the pointer is over.
---@param kit beat.pages.ThemesKit
---@param page beat.PageInstance
---@param cards beat.components.ThemeChoice[]
---@param window wonderland.RenderWindow
---@return wonderland.Element
---@return number height
local function browser(kit, page, cards, window)
	local theme, column = kit.theme, kit.column
	local pad, stroke = theme:px(10), theme:stroke("cards")
	local isBeside = column >= theme:px(BESIDE)
	local height = math.min(theme:px(LIST_HEIGHT), math.max(theme:px(300), window.height * (isBeside and 0.62 or 0.5)))
	local _, total = linesOf(theme, cards)
	if not isBeside then height = math.min(height, total + (pad + stroke) * 2) end
	height = math.floor(height)
	local tall = height - (pad + stroke) * 2
	local listWidth = isBeside and theme:px(LIST_WIDTH) or column - (pad + stroke) * 2
	local box = theme:fill(sty():row():w(column):h(height):pad(pad):gap(theme:px(18)):radius(theme:radius("md", "cards")), "surface"):border(stroke, theme:color("border"))
	local panel = ui.edge(div():style(box), theme:edge("cards")):children(listView(kit, page, cards, listWidth, tall))
	local on, seen = nil, nil ---@type beat.components.ThemeChoice?, beat.components.ThemeChoice?
	for _, card in ipairs(cards) do
		if card.id == theme.name then on = card end
		if card.id == kit.over then seen = card end
	end
	if not isBeside or on == nil then return panel, height end

	local card = seen or on
	local width = column - (pad + stroke) * 2 - theme:px(18) - listWidth
	local nameHeight, buttons, gap = theme:px(36), theme:px(40), theme:px(10)
	local seenHeight = math.floor(math.min(tall - nameHeight - buttons - gap * 2, width * SHAPE))
	local seenWidth = math.floor(seenHeight / SHAPE)
	local name = nameView(kit, card, width)
	-- The room for the buttons stays, so that the picture is where it was while the pointer goes along the list.
	local under = card == on and buttonsView(kit, on, width, buttons) or div():style(sty():row():w(width):h(buttons):align("start"))
	if card ~= on and card.note ~= nil then under:children(text(card.note):style(theme:s():w(width):text(theme:type("sm")):fg(theme:color("danger")):ellipsis())) end
	panel:children(div():style(sty():column():w(width):h(tall):gap(gap):justify("center")):children(previewView(kit, card, seenWidth, seenHeight), name, under))
	return panel, height
end

--- The skins a search finds, each to be turned on where it is.
---@param app beat.App
---@param query string
---@param column number
---@return beat.components.SettingsItem[]
function themes.matching(app, query, column)
	local theme = app.services.appearance.theme
	local rows, width = {}, theme:px(64) ---@type beat.components.SettingsItem[], number
	for _, card in ipairs(themePicture.choices(app)) do
		if #rows < 12 and sections.isMatch(query, "skin " .. card.name .. " " .. table.concat(card.tags or {}, " ")) then
			local picture, height = themePicture.view(theme, card.look, width, theme.name == card.id)
			rows[#rows + 1] = settingsList.row(app, { label = card.name, description = theme.name == card.id and "On" or nil, width = column, onClick = { type = "theme", name = card.id }, control = picture, controlWidth = width, controlHeight = height })
		end
	end
	return rows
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
	local width = ui.buttonWidth(kit.ctx, button, false, theme:px(134))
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
	local size, gap, pill = theme:px(28), theme:px(8), math.max(ui.buttonWidth(ctx, "Album", false, theme:px(84)), ui.buttonWidth(ctx, "Custom"))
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
	for first = 1, #themeColors.list, columns do
		local cells = {}
		for at = first, math.min(first + columns - 1, #themeColors.list) do
			local token = assert(themeColors.list[at])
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
						text(themeColors.describe(file, name)):style(madeStyle)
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
	local width, gap = math.max(ui.buttonWidth(kit.ctx, "Change", false, theme:px(100)), ui.buttonWidth(kit.ctx, "Remove")), theme:px(8)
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

--- Everything about the theme that is on, for a phone: there is no room for the editor on one.
---@param kit beat.pages.ThemesKit
---@return wonderland.Element
---@return number height
local function customizeAll(kit)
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
	rows[#rows + 1] = switchRow(kit, "Round artist pictures", theme.roundArtists, { type = "roundArtists", value = not theme.roundArtists })
	rows[#rows + 1] = switchRow(kit, "Artist under each track", theme.trackArtists, { type = "trackArtists", value = not theme.trackArtists })
	rows[#rows + 1] = switchRow(kit, "Long names scroll", theme.scrollText, { type = "scrollText", value = not theme.scrollText })
	-- Only for a skin that has any of them.
	local values = kit.app.services.settings.values
	if next(theme.sounds) ~= nil then rows[#rows + 1] = switchRow(kit, "Sounds of the skin", values.skinSounds, { type = "skinSounds", value = not values.skinSounds }) end
	if theme.overlay ~= nil then rows[#rows + 1] = switchRow(kit, "Cursor of the skin", not values.ownCursor, { type = "ownCursor", value = not values.ownCursor }) end
	rows[#rows + 1] = switchRow(kit, "Play buttons on covers", theme.coverPlay, { type = "coverPlay", value = not theme.coverPlay })
	rows[#rows + 1] = chooseRow(kit, "Click effect", PRESSES, theme.press)
	if file ~= nil then
		rows[#rows + 1] = colorsItem(kit, file)
	else
		rows[#rows + 1] = buttonRow(kit, "Colors", "Make a copy", CREATE, "The built-in skins keep theirs. Copy this one to change them and the style of each part.")
	end
	return settingsList.group(app, { title = file ~= nil and "Customize " .. file.name or "Customize the built-in skins", rows = rows, width = kit.column })
end

--- What is for whoever looks at the skin that is on rather than for how it is made: all else is the editor's. A
--- plugin's skin has neither.
---@param kit beat.pages.ThemesKit
---@return wonderland.Element?
---@return number height
local function customize(kit)
	local app = kit.app
	local appearance = app.services.appearance
	local file = appearance.file
	if file?.plugin ~= nil then return nil, 0 end
	local rows = { accentRow(kit), chooseRow(kit, "Scale", SCALES, appearance:scaleChoice()) }
	if file == nil and appearance:isChanged() then
		rows[3] = buttonRow(kit, "Earlier changes", "Reset", RESET_LOOK, "Corners, fonts and such that were set for all of beat's own skins")
	end
	return settingsList.group(app, { title = "Quick changes", rows = rows, width = kit.column })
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
---@param key "light"|"dark"
---@param label string
---@param choices beat.components.ThemeChoice[]
---@param chosen string
---@param message fun(id: string): beat.Message
---@return beat.components.SettingsItem
local function sideItem(kit, key, label, choices, chosen, message)
	local theme = kit.theme
	local padX, padY, gap = theme:px(16), theme:px(14), theme:px(10)
	local labelHeight = math.floor(theme:type("base") * 1.3)
	local strip, stripHeight = themePicture.strip(key, theme, choices, chosen, kit.inner, 96, message)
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
			kit, "light", time and "From " .. clock(values.autoFrom) or "While the system is light", choices, light.id,
			|id| -> { type = "themeAuto", light = id }
		)
		rows[#rows + 1] = sideItem(
			kit, "dark", time and "From " .. clock(values.autoTo) or "While the system is dark", choices, dark.id,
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
	local addWidth, gap = ui.buttonWidth(kit.ctx, "Add", false, theme:px(76)), theme:px(8)
	local fieldWidth = kit.stacked and kit.inner - addWidth - gap or math.min(theme:px(330), kit.inner - addWidth - gap - theme:px(170))
	local rows = {
		settingsList.row(kit.app, {
			label = "Someone else's, from a link",
			width = kit.column,
			control = div():style(sty():row():w(fieldWidth + gap + addWidth):h(theme:px(38)):gap(gap):align("center")):children(
				ui.field(kit.ctx, {
					name = "themeUrl",
					value = page.state.url or "",
					placeholder = "https://example.com/skin.zip",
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
	if not kit.ctx.mobile then table.insert(rows, 1, buttonRow(kit, "Your own", "New skin", NEW, "Opens the editor. Ctrl+Shift+S does from anywhere")) end
	if platform.themeFiles then rows[#rows + 1] = buttonRow(kit, "Skins folder", "Open folder", OPEN_FOLDER) end
	return settingsList.group(kit.app, { title = "Get more", rows = rows, width = kit.column })
end

--- What is asked when the pointer is anywhere but on a skin.
---@param app beat.App
---@return fun(): beat.AnyMessage?
function themes.off(app) return handlersFor(app).off end

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@param column number
---@return wonderland.Element
---@return number height
function themes.body(app, page, window, column)
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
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
	local stack = sections.stack(column, theme:px(28))
	local cards = themePicture.choices(app)
	stack:add(browser(kit, page, cards, window))
	-- Above what changes with the theme: dragging the day can turn to the other one, and what is being
	-- dragged must not move for it.
	stack:add(turning(kit))
	if ctx.mobile then
		stack:add(customizeAll(kit))
		-- Not for a plugin's theme, which is not changed.
		local file = app.services.appearance.file
		if file?.plugin == nil then stack:add(background(kit)) end
		if file ~= nil and file.plugin == nil then stack:add(partsGroup(kit)) end
	else
		local quick, quickHeight = customize(kit)
		if quick ~= nil then stack:add(quick, quickHeight) end
	end
	stack:add(adding(kit, page))
	return stack:view()
end

return themes
