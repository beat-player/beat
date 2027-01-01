-- The ways the settings can be laid out. The page says what there is, as groups of rows, and this places them: one under
-- the other, one section at a time, all of them beside each other, or folded up. All but the first can be searched, which
-- shows the rows that match whichever it is.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local styles = require("beat.app.components.helpers.styles")
local settingsList = require("beat.app.components.settings_list")
local searchField = require("beat.app.components.search_field")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local layouts = { FIELD = "settingsSearch" }

---@class beat.pages.SettingsGroup
---@field id string
---@field title string
---@field icon string
---@field summary string? # What it is set to, in a few words
---@field rows beat.components.SettingsItem[]

---@class beat.pages.SettingsState: beat.PageState
---@field section string?
---@field query string?
---@field folds string? # The sections that are open, each between two commas

local NAV_WIDTH = 216
local NAV_ROW = 40
local FOLD_ROW = 58

---@type { label: string, message: beat.SettingsLayoutMessage, selected: boolean }[]
local OPTIONS = {
	{ label = "List", message = { type = "settingsLayout", value = "list" }, selected = false }, { label = "Sections", message = { type = "settingsLayout", value = "sections" }, selected = false },
	{ label = "Board", message = { type = "settingsLayout", value = "board" }, selected = false }, { label = "Folded", message = { type = "settingsLayout", value = "folded" }, selected = false }
}

---@param value string
---@return beat.SettingsSearchMessage
local function typed(value) return { type = "settingsSearch", value = value } end

--- How many columns a board has.
---@param theme beat.Theme
---@param content number
---@return number
local function boardColumns(theme, content) return content >= theme:px(1180) and 3 or content >= theme:px(700) and 2 or 1 end

--- How wide the rows are, which the page makes before they are placed.
---@param app beat.App
---@param content number
---@param isMobile boolean
---@return number
function layouts.columnWidth(app, content, isMobile)
	local theme, layout = app.services.appearance.theme, app.services.settings.values.settingsLayout
	if layout == "sections" and not isMobile and content >= theme:px(640) then return math.min(theme:px(760), content - theme:px(NAV_WIDTH + 28)) end
	if layout == "board" then
		local columns = boardColumns(theme, content)
		return math.floor((content - theme:px(20) * (columns - 1)) / columns)
	end
	return settingsList.columnWidth(app, content)
end

---@param state beat.pages.SettingsState
---@param id string
---@return boolean
local function isOpen(state, id) return (state.folds or ""):find("," .. id .. ",", 1, true) ~= nil end

---@param state beat.pages.SettingsState
---@param message beat.AnyMessage
---@return boolean # Whether it was for the page
function layouts.update(state, message)
	if message.type == "settingsSection" then
		state.section = message.id
		state.query = nil
	elseif message.type == "settingsFold" then
		local folds, id = state.folds or "", "," .. message.id .. ","
		local at = folds:find(id, 1, true)
		state.folds = at ~= nil and folds:sub(1, at - 1) .. folds:sub(at + #id) or folds .. id
	elseif message.type == "settingsSearch" then
		state.query = message.value ~= "" and message.value or nil
	else
		return false
	end
	return true
end

--- The groups with only what matches: every word is in the row, or in the name of its group.
---@param groups beat.pages.SettingsGroup[]
---@param query string
---@return beat.pages.SettingsGroup[]
function layouts.matching(groups, query)
	local found = {} ---@type beat.pages.SettingsGroup[]
	for _, group in ipairs(groups) do
		local rows = {} ---@type beat.components.SettingsItem[]
		for _, row in ipairs(group.rows) do
			local all = (group.title .. " " .. (row.label or "") .. " " .. (row.description or "")):lower()
			local isMatch = true
			for word in query:lower():gmatch("%S+") do isMatch = isMatch and all:find(word, 1, true) ~= nil end
			if isMatch then rows[#rows + 1] = row end
		end
		if #rows > 0 then found[#found + 1] = { id = group.id, title = group.title, icon = group.icon, summary = group.summary, rows = rows } end
	end
	return found
end

-- What a layout puts under each other: an element, and how tall it is.
---@class beat.components.SettingsStack
---@field theme beat.Theme
---@field width number
---@field gap number
---@field height number
---@field element wonderland.Element[]
local Stack = {}
Stack.__index = Stack

---@param theme beat.Theme
---@param width number
---@param gap number
---@return beat.components.SettingsStack
local function stackOf(theme, width, gap) return setmetatable({ theme = theme, width = width, gap = gap, height = 0, element = {} }, Stack) end

---@param element wonderland.Element
---@param height number
function Stack:add(element, height)
	if #self.element > 0 then self.height += self.gap end
	self.element[#self.element + 1] = element
	self.height += height
end

---@return wonderland.Element
---@return number height
function Stack:view() return div():style(sty():column():w(self.width):h(self.height):gap(self.gap)):children(self.element), self.height end

---@param theme beat.Theme
---@param value string
---@param width number
---@param size number
---@param weight string
---@param color string
---@return wonderland.Element
local function line(theme, value, width, size, weight, color)
	return text(value):style(theme:s():w(width):text(size):weight(weight):fg(theme:color(color)):ellipsis())
end

--- The name of a group with its picture in front.
---@param ctx beat.ui.Context
---@param theme beat.Theme
---@param group beat.pages.SettingsGroup
---@param width number
---@return wonderland.Element
---@return number height
local function heading(ctx, theme, group, width)
	local height = theme:px(30)
	return div():style(sty():row():w(width):h(height):gap(theme:px(10)):align("center")):children(
		ui.icon(ctx, { name = group.icon, size = theme:px(18), colour = theme:color("accent") }), line(theme, group.title, width - theme:px(28), theme:type("lg"), "bold", "text")
	), height
end

--- The title of the page, the way to the other layouts, and the field that searches.
---@param app beat.App
---@param ctx beat.ui.Context
---@param state beat.pages.SettingsState
---@param width number
---@param stack beat.components.SettingsStack
local function header(app, ctx, state, width, stack)
	local theme, chosen = app.services.appearance.theme, app.services.settings.values.settingsLayout
	for _, option in ipairs(OPTIONS) do option.selected = option.message.value == chosen end
	local control, controlWidth = settingsList.segmented(app, { options = OPTIONS })
	local titleHeight, controlHeight = math.floor(theme:type("xxl") * 1.25), theme:px(settingsList.SEGMENTED_HEIGHT)
	local isBeside = width - controlWidth >= theme:px(180)
	if not isBeside and controlWidth > width then control, controlWidth = settingsList.segmented(app, { options = OPTIONS, width = width }) end
	local title = text("Settings"):style(theme:s():w(isBeside and width - controlWidth or width):h(titleHeight):text(theme:type("xxl")):weight("bold"):fg(theme:color("text")))
	if isBeside then
		local height = math.max(titleHeight, controlHeight)
		stack:add(div():style(sty():row():w(width):h(height):align("center")):children(title, control), height)
	else
		stack:add(title, titleHeight)
		stack:add(control, controlHeight)
	end
	if chosen == "list" then return end
	local tall = theme:px(ctx.mobile and 46 or 38)
	stack:add(searchField.view(ctx, {
		name = layouts.FIELD, value = state.query or "", width = width, height = tall, placeholder = "Search the settings", oninput = typed, clearMessage = { type = "settingsSearch", value = "" }
	}), tall)
end

--- Everything under everything.
---@param app beat.App
---@param groups beat.pages.SettingsGroup[]
---@param column number
---@param stack beat.components.SettingsStack
local function list(app, groups, column, stack)
	for _, group in ipairs(groups) do stack:add(settingsList.group(app, { title = group.title, rows = group.rows, width = column })) end
end

---@param app beat.App
---@param ctx beat.ui.Context
---@param state beat.pages.SettingsState
---@param groups beat.pages.SettingsGroup[]
---@param column number
---@param content number
---@param stack beat.components.SettingsStack
local function sections(app, ctx, state, groups, column, content, stack)
	local theme = app.services.appearance.theme
	local isBeside = not ctx.mobile and content >= theme:px(640)
	local shown = nil ---@type beat.pages.SettingsGroup?
	for _, group in ipairs(groups) do
		if group.id == state.section then shown = group end
	end
	if not isBeside and shown == nil then
		-- A phone has the sections first, each with what it is set to.
		local rows = {} ---@type beat.components.SettingsItem[]
		for at, group in ipairs(groups) do
			rows[at] = settingsList.rowAt(app, { element = nil --[[@as wonderland.Element]], height = 0 }, column, group.title, group.summary or "", ui.icon(ctx, { name = "chevronRight", size = theme:px(18), colour = theme:color("muted") }),
				theme:px(18), theme:px(18), { type = "settingsSection", id = group.id })
		end
		stack:add(settingsList.group(app, { rows = rows, width = column }))
		return
	end
	shown = shown or assert(groups[1])
	local part = stackOf(theme, column, theme:px(14))
	if not isBeside then
		local tall = theme:px(40)
		part:add(div():style(sty():row():w(column):h(tall):gap(theme:px(8)):align("center")):onClick({ type = "settingsSection" }):children(
			ui.icon(ctx, { name = "chevronLeft", size = theme:px(20), colour = theme:color("muted") }), line(theme, "All settings", column - theme:px(28), theme:type("base"), "semibold", "muted")
		), tall)
	end
	part:add(heading(ctx, theme, shown, column))
	part:add(settingsList.group(app, { rows = shown.rows, width = column }))
	if not isBeside then
		stack:add(part:view())
		return
	end

	local navWidth, tall = theme:px(NAV_WIDTH), theme:px(NAV_ROW)
	local nav = stackOf(theme, navWidth, theme:px(2))
	for _, group in ipairs(groups) do
		local isOn = group == shown
		---@param fill string?
		local function look(fill)
			local style = sty():row():w(navWidth):h(tall):gap(theme:px(12)):pad(0, theme:px(12), 0, theme:px(12)):align("center"):radius(theme:radius("sm", "rows"))
			return fill ~= nil and style:bg(fill) or style
		end
		nav:add(div():style(look(isOn and theme:color("accent", 0.14) or nil)):hover(look(isOn and theme:color("accent", 0.2) or theme:color("hover"))):onClick({ type = "settingsSection", id = group.id }):children(
			ui.icon(ctx, { name = group.icon, size = theme:px(18), colour = theme:color(isOn and "accent" or "muted") }),
			line(theme, group.title, navWidth - theme:px(56), theme:type("base"), isOn and "bold" or "medium", isOn and "text" or "muted")
		), tall)
	end
	local one, oneHeight = nav:view()
	local other, otherHeight = part:view()
	local height = math.max(oneHeight, otherHeight)
	stack:add(div():style(sty():row():w(content):h(height):gap(theme:px(28))):children(one, other), height)
end

--- All of them at once, each in the column that is the shortest so far.
---@param app beat.App
---@param ctx beat.ui.Context
---@param groups beat.pages.SettingsGroup[]
---@param column number
---@param content number
---@param stack beat.components.SettingsStack
local function board(app, ctx, groups, column, content, stack)
	local theme = app.services.appearance.theme
	local columns = {} ---@type beat.components.SettingsStack[]
	for at = 1, boardColumns(theme, content) do columns[at] = stackOf(theme, column, theme:px(24)) end
	for _, group in ipairs(groups) do
		local shortest = assert(columns[1])
		for _, one in ipairs(columns) do
			if one.height < shortest.height then shortest = one end
		end
		local card = stackOf(theme, column, theme:px(8))
		card:add(heading(ctx, theme, group, column))
		card:add(settingsList.group(app, { rows = group.rows, width = column }))
		shortest:add(card:view())
	end
	local height, parts = 0, {} ---@type number, wonderland.Element[]
	for at, one in ipairs(columns) do
		parts[at] = (one:view())
		height = math.max(height, one.height)
	end
	stack:add(div():style(sty():row():w(content):h(height):gap(theme:px(20))):children(parts), height)
end

--- A line for each, with what it is set to, which opens to what is in it.
---@param app beat.App
---@param ctx beat.ui.Context
---@param state beat.pages.SettingsState
---@param groups beat.pages.SettingsGroup[]
---@param column number
---@param stack beat.components.SettingsStack
local function folded(app, ctx, state, groups, column, stack)
	local theme = app.services.appearance.theme
	local tall, pad = theme:px(FOLD_ROW), theme:px(16)
	local rest = stackOf(theme, column, theme:px(8))
	for _, group in ipairs(groups) do
		local opened = isOpen(state, group.id)
		---@param name string
		local function look(name)
			return theme:fill(sty():row():w(column):h(tall):gap(theme:px(14)):pad(0, pad, 0, pad):align("center"):radius(theme:radius("md", "cards")), name):border(theme:stroke("cards"), theme:color(opened and "accent" or "border"))
		end
		local words = column - (pad + theme:stroke("cards")) * 2 - theme:px(18) * 2 - theme:px(14) * 3
		local nameWidth = math.floor(words * (ctx.mobile and 0.36 or 0.3))
		rest:add(div():style(look("surface")):hover(look("hover")):onClick({ type = "settingsFold", id = group.id }):children(
			ui.icon(ctx, { name = group.icon, size = theme:px(18), colour = theme:color("accent") }),
			line(theme, group.title, nameWidth, theme:type("base"), "bold", "text"),
			line(theme, group.summary or "", words - nameWidth, theme:type("sm"), "medium", "muted"),
			ui.icon(ctx, { name = opened and "chevronUp" or "chevronDown", size = theme:px(18), colour = theme:color("muted") })
		), tall)
		if opened then rest:add(settingsList.group(app, { rows = group.rows, width = column })) end
	end
	stack:add(rest:view())
end

--- The page, in the layout that is chosen.
---@param app beat.App
---@param ctx beat.ui.Context
---@param state beat.pages.SettingsState
---@param groups beat.pages.SettingsGroup[]
---@param column number # How wide the rows were made
---@param content number
---@return wonderland.Element
---@return number height
function layouts.draw(app, ctx, state, groups, column, content)
	local theme, layout = app.services.appearance.theme, app.services.settings.values.settingsLayout
	local isWide = layout == "board" or layout == "sections"
	local width = isWide and (layout == "sections" and column < content and not ctx.mobile and content >= theme:px(640) and column + theme:px(NAV_WIDTH + 28) or content) or column
	local stack = stackOf(theme, width, theme:px(layout == "list" and 28 or 20))
	header(app, ctx, state, width, stack)
	if layout ~= "list" and state.query ~= nil then
		local found = layouts.matching(groups, state.query)
		if #found == 0 then
			local size = theme:type("base")
			stack:add(line(theme, "Nothing like that", width, size, "medium", "muted"), math.floor(size * 1.3))
		end
		list(app, found, column, stack)
	elseif layout == "sections" then
		sections(app, ctx, state, groups, column, width, stack)
	elseif layout == "board" then
		board(app, ctx, groups, column, width, stack)
	elseif layout == "folded" then
		folded(app, ctx, state, groups, column, stack)
	else
		list(app, groups, column, stack)
	end
	local element, height = stack:view()
	if ctx.mobile then return element, height end
	local around = styles.of(theme, "settingsAround", height) --[[@as { style: wonderland.StyleBuilder? }]]
	around.style = around.style or sty():row():wrel(1.0):h(height):justify("center")
	return div():style(assert(around.style)):children(element), height
end

return layouts
