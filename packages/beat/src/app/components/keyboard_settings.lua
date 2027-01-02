-- Which keys do what, to be changed: the templates, and under them each action with its keys. A press on those waits for
-- another.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local keymap = require("beat.app.services.keyboard.keymap")
local measure = require("beat.app.components.helpers.measure")
local styles = require("beat.app.components.helpers.styles")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local keyboardSettings = {}

local TEMPLATE, ROW, KEY, GAP, HEADING = 40, 40, 28, 8, 40
local WAITING = "Press a key…"
---@type beat.OpenMessage
local RESET_ALL = {
	type = "open", overlay = "confirm_action", title = "Reset all shortcuts?",
	lines = { "Every shortcut you changed goes back to how it was. This cannot be undone." },
	label = "Reset", sends = { type = "keyReset" }
}
---@type beat.KeyWaitMessage
local NO_WAIT = { type = "keyWait" }

---@class beat.KeyboardSettingsStyles
---@field name wonderland.StyleBuilder?
---@field key wonderland.StyleBuilder
---@field none wonderland.StyleBuilder
---@field waiting wonderland.StyleBuilder
---@field heading wonderland.StyleBuilder
---@field about wonderland.StyleBuilder
---@field row wonderland.StyleBuilder
---@field hover wonderland.StyleBuilder
---@field keys wonderland.StyleBuilder
---@field aboutSize number

---@param app beat.App
---@param ctx beat.PluginSettingsContext
---@return wonderland.Element
---@return number height
function keyboardSettings.view(app, ctx)
	local theme, width = app.services.appearance.theme, ctx.width
	local service = assert(app.services.keyboard)
	local uiContext = app:ui(app.window or { width = width, height = width } --[[@as wonderland.RenderWindow]])
	local map, changed = service.map, service:changed()
	local gap, keyHeight, rowHeight = theme:px(GAP), theme:px(KEY), theme:px(ROW)
	local pad = theme:px(10)
	local keysWidth = math.floor(width * 0.56)
	local kept = styles.of(theme, "keyboardSettings", width) --[[@as beat.KeyboardSettingsStyles]]
	if kept.name == nil then
		kept.aboutSize = theme:type("sm")
		kept.name = theme:s():w(width - keysWidth):text(theme:type("base")):weight("medium"):fg(theme:color("text")):ellipsis()
		kept.key = theme:s():text(theme:type("sm")):weight("semibold"):fg(theme:color("text"))
		kept.none = theme:s():text(theme:type("sm")):fg(theme:color("faint"))
		kept.waiting = theme:s():text(theme:type("sm")):weight("semibold"):fg(theme.accentInk)
		kept.heading = theme:s():w(width):text(theme:type("base")):weight("bold"):fg(theme:color("accent"))
		kept.about = theme:s():text(kept.aboutSize):fg(theme:color("muted"))
		-- A row is wider than what is in it, so that its highlight has room around the words.
		local function row() return sty():row():w(width + pad * 2):h(rowHeight):margin(0, -pad, 0, -pad):pad(0, pad, 0, pad):align("center") end
		kept.row, kept.hover = row(), row():radius(theme:radius("sm", "rows")):bg(theme:color("hover"))
		kept.keys = sty():row():w(keysWidth):h(rowHeight):gap(theme:px(6)):align("center"):justify("end")
	end

	local page, height = div(), 0
	---@param element wonderland.Element
	---@param tall number
	local function add(element, tall)
		page:children(element)
		height += tall
	end

	local columns = width >= theme:px(520) and 3 or 2
	local cell, tall = math.floor((width - gap * (columns - 1)) / columns), theme:px(TEMPLATE)
	for first = 1, #keymap.templates, columns do
		local line = div():style(sty():row():w(width):h(tall + gap):gap(gap))
		for at = first, math.min(#keymap.templates, first + columns - 1) do
			local template = assert(keymap.templates[at])
			line:children(ui.button(uiContext, {
				label = template.name, variant = template == map.template and "primary" or "secondary", onClick = { type = "keyTemplate", value = template.id }, width = cell, height = tall, key = "keyboard." .. template.id
			}))
		end
		add(line, tall + gap)
	end
	local lineHeight = math.ceil(kept.aboutSize * 1.4)
	for _, line in ipairs(measure.wrap(app, map.template.about, kept.about, kept.aboutSize, width, 4)) do
		add(div():style(sty():row():w(width):h(lineHeight):align("center")):children(text(line):style(kept.about)), lineHeight)
	end

	local heading = theme:px(HEADING)
	for _, group in ipairs(keymap.groups) do
		add(div():style(sty():row():w(width):h(heading):pad(0, 0, theme:px(4), 0):align("end")):children(text(group.title):style(kept.heading)), heading)
		for _, action in ipairs(group.actions) do
			local isWaiting = service.waiting == action.id
			local keys = div():style(kept.keys)
			if changed[action.id] ~= nil then
				keys:children(ui.iconButton(uiContext, { name = "repeat", size = keyHeight, onClick = { type = "keyReset", action = action.id }, key = "keyboard.reset." .. action.id }))
			end
			local list = map.keys[action.id] or {}
			---@param label string
			---@param style wonderland.StyleBuilder
			---@param fill string?
			local function chip(label, style, fill)
				local wide = math.max(keyHeight, math.ceil(measure.width(app, label, style) or measure.estimate(label, kept.aboutSize, 0.6)) + theme:px(18))
				local box = sty():row():w(wide):h(keyHeight):align("center"):justify("center"):radius(theme:radius("sm", "buttons"))
				if fill ~= nil then theme:fill(box, fill):border(theme:stroke("buttons"), theme:color("border")) end
				keys:children(div():style(box):children(text(label):style(style)))
			end
			if isWaiting then
				chip(WAITING, kept.waiting, "accent")
			elseif #list == 0 then
				chip("None", kept.none)
			else
				for at = 1, math.min(#list, 2) do chip(keymap.name(assert(list[at])), kept.key, "button") end
			end
			add(div():style(kept.row):hover(kept.hover)
				:onClick(isWaiting and NO_WAIT or { type = "keyWait", action = action.id }):children(text(action.label):style(kept.name), keys), rowHeight)
		end
	end
	if next(changed) ~= nil then
		local wide, high = ui.buttonWidth(uiContext, "Reset all of them", false, theme:px(190)), theme:px(36)
		add(div():style(sty():row():w(width):h(high + gap * 2):align("end")):children(ui.button(uiContext, { label = "Reset all of them", onClick = RESET_ALL, width = math.min(width, wide), height = high, key = "keyboard.reset" })), high + gap * 2)
	end
	return page:style(sty():column():w(width):h(height)), height
end

return keyboardSettings
