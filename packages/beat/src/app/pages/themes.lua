-- The themes page: every theme as a small picture of the app wearing it, and under those the ways to
-- get another one. Pressing a picture puts the theme on, so choosing is looking and pressing.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local metrics = require("beat.app.components.helpers.metrics")
local settingsList = require("beat.app.components.settings_list")
local themeModule = require("beat.app.services.appearance.theme")
local platform = require("beat.platform")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@type beat.CustomMessage
local INSTALL = { type = "themesInstall", custom = true }
local PICK = { type = "themePick" }
local CREATE = { type = "createTheme" }
local OPEN_FOLDER = { type = "openThemes" }
local BACK = { type = "navigate", page = { kind = "settings" } }

-- How wide a picture is allowed to get before another column goes in beside it.
local CARD_WIDTH = 250

--- What a picture of a theme is drawn from.
---@class beat.pages.ThemeLook
---@field palette table<string, string>
---@field accent string
---@field corners number
---@field border number

---@class beat.pages.ThemeCard
---@field id string
---@field name string
---@field look beat.pages.ThemeLook
---@field note string? # What is wrong with it
---@field remove boolean? # A person's own theme, which can be taken out

---@param palette table<string, string>
---@param name string
---@return string
local function tone(palette, name)
	return palette[name] or "#808080"
end

--- Draws the app in small: the sidebar, a shelf of covers and the bar, in the theme's own colors
--- and corners.
---@param look beat.pages.ThemeLook
---@return fun(canvas: wonderland.Canvas)
local function painter(look)
	return function(c)
		local p = look.palette
		local unit = c.width / 100
		local w, h = c.width, c.height
		local edge = 5 * unit
		local side = 24 * unit
		c:rect(0, 0, w, h, tone(p, "bg"), edge)
		c:rect(0, 0, side, h, tone(p, "surface"), edge)
		c:rect(edge, 0, side - edge, h, tone(p, "surface"))
		-- The sidebar: one entry is the page that is open.
		for at = 0, 3 do
			local y = (7 + at * 7) * unit
			if at == 0 then c:rect(3 * unit, y - 2 * unit, side - 6 * unit, 6 * unit, tone(p, "active"), 2 * unit * look.corners) end
			c:rect(6 * unit, y, 2 * unit, 2 * unit, at == 0 and look.accent or tone(p, "faint"), unit)
			c:rect(10 * unit, y, (at % 2 == 0 and 8 or 6) * unit, 2 * unit, at == 0 and tone(p, "text") or tone(p, "muted"), unit)
		end
		c:rect(side + 6 * unit, 7 * unit, 22 * unit, 3 * unit, tone(p, "text"), 1.5 * unit)
		local art = 19 * unit
		for at = 0, 2 do
			local x = side + (6 + at * 23) * unit
			c:rect(x, 15 * unit, art, art, at == 0 and tone(p, "active") or tone(p, "elevated"), math.min(2.5 * look.corners * unit, art / 2))
			c:rect(x, 36 * unit, 13 * unit, 1.8 * unit, tone(p, "muted"), unit)
		end
		-- The bar along the bottom, off the edges so that it needs no corners cut.
		local bar = h - 14 * unit
		if look.border > 0 then
			local line = math.max(1, look.border * 0.5 * unit)
			c:rect(3 * unit - line, bar - line, w - 6 * unit + line * 2, 11 * unit + line * 2, tone(p, "border"), 3 * look.corners * unit)
		end
		c:rect(3 * unit, bar, w - 6 * unit, 11 * unit, tone(p, "elevated"), 3 * look.corners * unit)
		c:rect(7 * unit, bar + 4.5 * unit, 14 * unit, 2 * unit, tone(p, "text"), unit)
		c:rect(w / 2 - 3.5 * unit, bar + 2 * unit, 7 * unit, 7 * unit, look.accent, 3.5 * unit)
		c:rect(w - 24 * unit, bar + 4.75 * unit, 17 * unit, 1.5 * unit, tone(p, "active"), 0.75 * unit)
		c:rect(w - 24 * unit, bar + 4.75 * unit, 10 * unit, 1.5 * unit, look.accent, 0.75 * unit)
	end
end

-- One per palette, which a theme that is read again has a new one of.
---@type table<table, { look: beat.pages.ThemeLook, paint: fun(canvas: wonderland.Canvas) }>
local painters = setmetatable({}, { __mode = "k" })

---@param look beat.pages.ThemeLook
---@return fun(canvas: wonderland.Canvas)
local function painterFor(look)
	local kept = painters[look.palette]
	if kept == nil then
		kept = { look = look, paint = painter(look) }
		painters[look.palette] = kept
	end
	kept.look.accent, kept.look.corners, kept.look.border = look.accent, look.corners, look.border
	return kept.paint
end

---@type beat.PageSurface
local themes = {}

---@class beat.ThemesState: beat.PageState
---@field url string # What the link field holds

---@return beat.ThemesState
function themes.new()
	return { url = "" }
end

---@type table<beat.App, { input: fun(value: string), submit: fun(): beat.AnyMessage }>
local handlers = setmetatable({}, { __mode = "k" })

---@param app beat.App
---@return { input: fun(value: string), submit: fun(): beat.AnyMessage }
local function handlersFor(app)
	local kept = handlers[app]
	if kept == nil then
		kept = {
			---@param value string
			input = function(value)
				local state = app.page.state
				if state ~= nil then state.url = value end
			end,
			---@return beat.AnyMessage
			submit = function() return INSTALL end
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
	if message.type ~= "themesInstall" then return false end
	local url = page.state.url
	page.state.url = ""
	app:act({ type = "themeInstall", url = type(url) == "string" and url or "" })
	return true
end

---@param app beat.App
---@param ctx beat.ui.Context
---@param card beat.pages.ThemeCard
---@param width number
---@return wonderland.Element
---@return number height
local function cardView(app, ctx, card, width)
	local theme = app.services.appearance.theme
	local on = app.services.settings.values.theme == card.id
	local ring = theme:px(3)
	-- The one that is on is drawn a little smaller, inside a ring in the accent.
	local inset = on and ring * 2 or theme:stroke()
	local frameHeight = math.floor(width * 0.62)
	local pictureWidth, pictureHeight = width - inset * 2, frameHeight - inset * 2
	local rowHeight = theme:px(34)
	local small = theme:px(30)
	local words = width - (card.remove and small + theme:px(6) or 0) - theme:px(4)
	local noteHeight = card.note ~= nil and math.ceil(theme:type("sm") * 1.4) or 0
	local height = frameHeight + rowHeight + noteHeight

	local frame = sty():size(width, frameHeight):pad(on and ring or 0):radius(width * 0.05)
		:border(on and ring or theme:stroke(), theme:color(on and "accent" or "border"))
	local row = div():style(sty():row():w(width):h(rowHeight):align("center"):justify("space-between")):children({
		text(card.name):style(
			theme:s():w(words):pad(0, 0, 0, theme:px(4)):text(theme:type("base")):weight("semibold")
				:fg(theme:color("text")):ellipsis()
		)
	})
	if card.remove then
		row:children(ui.iconButton(ctx, {
			name = "close",
			size = small,
			onClick = { type = "themeRemove", id = card.id }
		}))
	end

	local element = div()
		:style(sty():column():w(width):h(height)):hover(sty():column():w(width):h(height):bright(1.06))
		:onClick({ type = "theme", name = card.id })
		:children({
			div():style(frame):children(
				div():style(sty():size(pictureWidth, pictureHeight)):canvas(painterFor(card.look))
			),
			row
		})
	if card.note ~= nil then
		element:children(text(card.note):style(
			theme:s():w(width):h(noteHeight):pad(0, 0, 0, theme:px(4)):text(theme:type("sm")):fg(theme:color("danger")):ellipsis()
		))
	end
	return element, height
end

--- A heading and the pictures under it.
---@param app beat.App
---@param ctx beat.ui.Context
---@param title string
---@param cards beat.pages.ThemeCard[]
---@param width number
---@return wonderland.Element
---@return number height
local function shelf(app, ctx, title, cards, width)
	local theme = app.services.appearance.theme
	local gap = theme:px(16)
	local columns = math.max(2, math.ceil((width + gap) / (theme:px(CARD_WIDTH) + gap)))
	local cardWidth = math.floor((width - gap * (columns - 1)) / columns)
	local headingHeight = math.ceil(theme:type("lg") * 1.4)
	local height = headingHeight
	local children = {
		text(title):style(theme:s():h(headingHeight):text(theme:type("lg")):weight("bold"):fg(theme:color("text")))
	}
	for first = 1, #cards, columns do
		local row, rowHeight = {}, 0
		for at = first, math.min(first + columns - 1, #cards) do
			local element, tall = cardView(app, ctx, assert(cards[at]), cardWidth)
			row[#row + 1] = element
			rowHeight = math.max(rowHeight, tall)
		end
		children[#children + 1] = div():style(sty():row():w(width):h(rowHeight):gap(gap)):children(row)
		height = height + gap + rowHeight
	end
	return div():style(sty():column():w(width):h(height):gap(gap)):children(children), height
end

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@return wonderland.Element
function themes.view(app, page, window)
	local appearance = app.services.appearance
	local theme = appearance.theme
	local ctx = app:ui(window)
	local mobile = metrics.mobile(app, window.width)
	local column = settingsList.columnWidth(app, metrics.contentWidth(app, window.width))
	local inner = column - theme:px(32)
	local stacked = settingsList.stacked(app, column)
	local titleHeight = math.floor(theme:type("xxl") * 1.25)
	local gap = theme:px(28)
	local buttonHeight = theme:px(32)

	local title = text("Themes"):style(
		theme:s():h(titleHeight):text(theme:type("xxl")):weight("bold"):fg(theme:color("text"))
	)
	local children = {}
	local height = titleHeight
	if mobile then
		children[1] = title
	else
		children[1] = div():style(sty():row():w(column):h(titleHeight):align("center"):justify("space-between")):children({
			title,
			ui.button(ctx, { label = "Back to settings", onClick = BACK, height = buttonHeight, width = theme:px(150) })
		})
	end

	---@param element wonderland.Element
	---@param elementHeight number
	local function add(element, elementHeight)
		children[#children + 1] = element
		height = height + gap + elementHeight
	end

	local builtIn = {}
	for _, name in ipairs(themeModule.builtIn()) do
		builtIn[#builtIn + 1] = {
			id = name,
			name = name:sub(1, 1):upper() .. name:sub(2),
			look = { palette = themeModule.paletteNamed(name), accent = theme.accent, corners = theme.corners, border = 1 }
		}
	end
	add(shelf(app, ctx, "Built in", builtIn, column))

	if #appearance.files > 0 then
		local yours = {}
		for _, file in ipairs(appearance.files) do
			yours[#yours + 1] = {
				id = file.id,
				name = file.name,
				look = {
					palette = file.palette,
					accent = file.accent or theme.accent,
					corners = file.corners or theme.corners,
					border = file.border or 1
				},
				note = file.problem,
				remove = true
			}
		end
		add(shelf(app, ctx, "Yours", yours, column))
	end

	local handler = handlersFor(app)
	local wide = theme:px(134)
	local addWidth, fieldGap = theme:px(76), theme:px(8)
	local fieldWidth = stacked and inner - addWidth - fieldGap or math.min(theme:px(330), inner - addWidth - fieldGap - theme:px(170))
	local rows = {
		settingsList.row(app, {
			label = "From a link",
			width = column,
			control = div():style(sty():row():w(fieldWidth + fieldGap + addWidth):h(theme:px(34)):gap(fieldGap):align("center")):children({
				ui.field(ctx, {
					name = "themeUrl",
					value = page.state.url or "",
					placeholder = "https://example.com/theme.json",
					oninput = handler.input,
					onsubmit = handler.submit,
					width = fieldWidth
				}),
				ui.button(ctx, { label = "Add", variant = "primary", onClick = INSTALL, height = buttonHeight, width = addWidth })
			}),
			controlWidth = fieldWidth + fieldGap + addWidth,
			controlHeight = theme:px(34)
		}),
		settingsList.row(app, {
			label = "From a file",
			description = platform.themeFiles and "Or drop it anywhere on this page" or nil,
			width = column,
			control = ui.button(ctx, { label = "Choose file", onClick = PICK, height = buttonHeight, width = wide }),
			controlWidth = wide
		})
	}
	-- A phone keeps its files where nothing else can edit them.
	if platform.themeFiles then
		rows[#rows + 1] = settingsList.row(app, {
			label = "Make your own",
			description = "Starts from the theme you're using. Changes show as you save.",
			width = column,
			control = ui.button(ctx, { label = "New theme", onClick = CREATE, height = buttonHeight, width = wide }),
			controlWidth = wide
		})
		rows[#rows + 1] = settingsList.row(app, {
			label = "Themes folder",
			width = column,
			control = ui.button(ctx, { label = "Open folder", onClick = OPEN_FOLDER, height = buttonHeight, width = wide }),
			controlWidth = wide
		})
	end
	add(settingsList.group(app, { title = "Add a theme", rows = rows, width = column }))

	app.services.scroll:setLimit(app:pageKey(), metrics.pageScrollLimit(app, window, height))
	local body = div():style(sty():column():w(column):h(height):gap(gap)):children(children)
	if mobile then return body end
	return div():style(sty():row():wrel(1.0):h(height):justify("center")):children({ body })
end

return themes
