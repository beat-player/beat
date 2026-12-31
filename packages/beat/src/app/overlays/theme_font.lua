-- What the text of a theme is set in: the font that comes with beat, or one of this machine, each written in itself.
local wonderland = require("wonderland")
local scrollBar = require("beat.app.components.helpers.scroll_bar")
local ui = require("beat-ui")
local quicksand = require("beat-ui.font")
local dialog = require("beat.app.components.dialog")
local measure = require("beat.app.components.helpers.measure")
local Scroll = require("beat.app.services.scroll")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local FIELD, LIST_KEY = "themeFontSearch", "theme_font"
---@type beat.DismissMessage
local CLOSE = { type = "dismiss" }
-- What the list leaves of the window: the dialog's edges, title, search field and button.
local AROUND_LIST = 230
local ROW, MOST_ROWS = 40, 9
-- A font of the machine that is wider than this next to Quicksand is set smaller, as words have to fit where they are.
local SAMPLE, WIDEST = "Recently listened Little Dark Age Settings 03:47", 1.16
-- Families of pictures and signs, which have no letters.
local NO_LETTERS = { "emoji", "symbol", "icons", "dingbats", "math", "awesome", "barcode", "music" }

---@class beat.ThemeFontState: beat.OverlayState
---@field search string
---@field installed string[]? # Once it was drawn
---@field scrollMax number
---@field scroll fun(by: number?, to: number?): beat.Message

---@class beat.ThemeFontOverlay: beat.OverlaySurface
local themeFont = { leaves = true }

---@param value string
---@return beat.CustomMessage
local function typed(value) return { type = "themeFontSearch", custom = true, value = value } end

---@return beat.AnyMessage
local function submit() return CLOSE end

---@param app beat.App
---@return string[]? # Nil while nothing was drawn, and in a browser, which does not tell
local function installedFonts(app)
	local registry = app.renderPlugin?.sharedResources?.fontManager?.registry --[[@as { families: (fun(self: table): string[])? }?]]
	local families = registry?.families
	if registry == nil or families == nil then return nil end
	local list = {} ---@type string[]
	for _, family in ipairs(families(registry)) do
		local plain, isWords = family:lower(), family:sub(1, 1) ~= "."
		for _, sign in ipairs(NO_LETTERS) do isWords = isWords and plain:find(sign, 1, true) == nil end
		if isWords and family ~= quicksand then list[#list + 1] = family end
	end
	return list
end

---@param app beat.App
---@return beat.ThemeFontState
function themeFont.new(app)
	app.services.scroll:reset(LIST_KEY)
	---@type beat.ThemeFontState
	local state = { search = "", scrollMax = 0, scroll = function() return CLOSE end }
	state.scroll = |by, to| -> { type = "scroll", key = LIST_KEY, max = state.scrollMax, by = by, to = to }
	return state
end

---@param app beat.App
function themeFont.close(app) app:focusField(nil) end

--- How big a font is set to fit where Quicksand does.
---@param app beat.App
---@param name string
---@return number
local function sizeOf(app, name)
	if name == quicksand then return 1 end
	local own = measure.width(app, SAMPLE, sty():font(name):text(20))
	local usual = measure.width(app, SAMPLE, sty():font(quicksand):text(20))
	if own == nil or usual == nil then return 1 end
	return math.max(0.75, math.min(1, math.floor(usual * WIDEST / own * 100) / 100))
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.ThemeFontState>
---@param message beat.AnyMessage
function themeFont.update(app, overlay, message)
	if message.type == "themeFontSearch" then
		overlay.state.search = message.value or ""
		app.services.scroll:reset(LIST_KEY)
		app:refresh()
	elseif message.type == "themeFontPick" then
		app:act({ type = "themeFont", name = message.name, size = sizeOf(app, message.name) })
	else
		return false
	end
	return true
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.ThemeFontState>
---@param window wonderland.RenderWindow
function themeFont.view(app, overlay, window)
	local state, ctx, theme = overlay.state, app:ui(window), app.services.appearance.theme
	local body = dialog.new(app, window, 440, true)
	body:field({ name = FIELD, value = state.search, placeholder = "Search fonts", oninput = typed, onsubmit = submit })

	state.installed = state.installed or installedFonts(app)
	local installed = state.installed or {}
	local wanted = state.search:lower()
	local shown = {} ---@type string[]
	for _, list in ipairs({ { quicksand }, installed }) do
		for _, name in ipairs(list) do
			if name:lower():find(wanted, 1, true) ~= nil then shown[#shown + 1] = name end
		end
	end

	local rowHeight = theme:px(ROW)
	local most = math.floor((window.height - theme:px(AROUND_LIST)) / rowHeight)
	local listHeight = rowHeight * math.max(2, math.min(MOST_ROWS, most, 1 + #installed))
	state.scrollMax = math.max(0, #shown * rowHeight - listHeight)
	local offset = math.min(app.services.scroll:offset(LIST_KEY), state.scrollMax)
	local width = state.scrollMax > 0 and body.inner - scrollBar.width(theme, 6) - theme:px(2) or body.inner
	local first, last, above = Scroll.slices(#shown, 1, rowHeight, offset, listHeight)
	local rows = {} ---@type wonderland.Element[]
	if above > 0 then rows[1] = div():style(sty():w(width):h(above)) end
	for at = first, last do
		local name = assert(shown[at])
		local isOn = name == theme.fontFamily
		local words = { text(name):style(sty():font(name):w(width - theme:px(170)):text(theme:type("base")):fg(theme:color("text")):ellipsis()) }
		if isOn then
			words[2] = ui.icon(ctx, { name = "check", size = theme:px(16), colour = theme:color("accent") })
		elseif name == quicksand then
			words[2] = text("Comes with beat"):style(theme:s():text(theme:type("sm")):fg(theme:color("faint")))
		end
		rows[#rows + 1] = ui.listRow(ctx, { height = rowHeight, width = width, justify = "space-between", onClick = { type = "themeFontPick", custom = true, name = name }, children = words, key = "font." .. name })
	end
	local below = #shown * rowHeight - above - math.max(0, last - first + 1) * rowHeight
	if below > 0 then rows[#rows + 1] = div():style(sty():w(width):h(below)) end
	body:add(scrollBar.draw(theme, div():style(scrollBar.style(theme, sty():column():w(body.inner):h(listHeight), 6, 32))
		:scroll(offset):onScroll(state.scroll)):children(rows), listHeight)
	return body:view({ title = "Font", actions = { dialog.button(app, ctx, "Done", CLOSE, "primary") } })
end

return themeFont
