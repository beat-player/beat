-- How the settings are laid out: the sections on the left, beside the one that is open. A phone has the list of them
-- first. What a search finds takes the place of both.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local settingsList = require("beat.app.components.settings_list")
local styles = require("beat.app.components.helpers.styles")
local scrollBar = require("beat.app.components.helpers.scroll_bar")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local sections = {}

local STEP = 64

local NAV_WIDTH, NAV_ROW, NAV_GAP, NAV_SPACE = 216, 40, 28, 26
-- From this on both are beside each other.
local BESIDE = 640
-- The widest a section is, the same for all of them.
local WIDEST = 880

---@class beat.pages.SettingsSection
---@field id string
---@field title string
---@field icon string
---@field isPlugin boolean? # Of a plugin, so under the others with some room between

---@param theme beat.Theme
---@param content number
---@param isMobile boolean
---@return boolean
function sections.isBeside(theme, content, isMobile) return not isMobile and content >= theme:px(BESIDE) end

--- How wide what is in a section is.
---@param theme beat.Theme
---@param content number
---@param isMobile boolean
---@return number
function sections.column(theme, content, isMobile)
	local room = sections.isBeside(theme, content, isMobile) and content - theme:px(NAV_WIDTH + NAV_GAP) or content
	return math.min(theme:px(WIDEST), room)
end

-- What is under each other: an element, and how tall it is.
---@class beat.components.SettingsStack
---@field width number
---@field gap number
---@field height number
---@field element wonderland.Element[]
local Stack = {}
Stack.__index = Stack

---@param width number
---@param gap number
---@return beat.components.SettingsStack
function sections.stack(width, gap) return setmetatable({ width = width, gap = gap, height = 0, element = {} }, Stack) end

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
	return text(value):style(theme:s(size >= theme:type("xl") and "heading" or nil):w(width):text(size):weight(weight):fg(theme:color(color)):ellipsis())
end
sections.line = line

--- The name of a section with its picture in front.
---@param ctx beat.ui.Context
---@param theme beat.Theme
---@param section beat.pages.SettingsSection
---@param width number
---@return wonderland.Element
---@return number height
function sections.heading(ctx, theme, section, width)
	local height = theme:px(32)
	return div():style(sty():row():w(width):h(height):gap(theme:px(10)):align("center")):children(
		ui.icon(ctx, { name = section.icon, size = theme:px(20), colour = theme:color("accent") }), line(theme, section.title, width - theme:px(30), theme:type("xl"), "bold", "text")
	), height
end

--- The way back to all of them, on a phone.
---@param ctx beat.ui.Context
---@param theme beat.Theme
---@param width number
---@return wonderland.Element
---@return number height
function sections.back(ctx, theme, width)
	local tall = theme:px(40)
	return div():style(sty():row():w(width):h(tall):gap(theme:px(8)):align("center")):onClick({ type = "settingsSection" }):children(
		ui.icon(ctx, { name = "chevronLeft", size = theme:px(20), colour = theme:color("muted") }), line(theme, "All settings", width - theme:px(28), theme:type("base"), "semibold", "muted")
	), tall
end

---@param theme beat.Theme
---@param list beat.pages.SettingsSection[]
---@return number
function sections.navHeight(theme, list)
	local height, hasPlugin = #list * theme:px(NAV_ROW) + (#list - 1) * theme:px(2), false
	for _, section in ipairs(list) do hasPlugin = hasPlugin or section.isPlugin == true end
	return hasPlugin and height + theme:px(NAV_SPACE) or height
end

--- The sections to choose from, beside the one that is open.
---@param ctx beat.ui.Context
---@param theme beat.Theme
---@param list beat.pages.SettingsSection[]
---@param shown string?
---@return wonderland.Element
function sections.nav(ctx, theme, list, shown)
	local width, tall, gap = theme:px(NAV_WIDTH), theme:px(NAV_ROW), theme:px(2)
	local nav = div():style(sty():column():w(width):h(sections.navHeight(theme, list)):gap(gap))
	local isUnder = false
	for _, section in ipairs(list) do
		if section.isPlugin and not isUnder then
			isUnder = true
			nav:children(div():style(sty():row():w(width):h(theme:px(NAV_SPACE) - gap):pad(0, theme:px(12), 0, theme:px(12)):align("center")):children(
				div():style(sty():w(width - theme:px(24)):h(math.max(1, theme:px(1))):bg(theme:color("border")))
			))
		end
		local isOn = section.id == shown
		---@param fill string?
		local function look(fill)
			local style = sty():row():w(width):h(tall):gap(theme:px(12)):pad(0, theme:px(12), 0, theme:px(12)):align("center"):radius(theme:radius("sm", "rows"))
			return fill ~= nil and style:bg(fill) or style
		end
		nav:children(div():style(look(isOn and theme:color("accent", 0.14) or nil)):hover(look(isOn and theme:color("accent", 0.2) or theme:color("hover"))):onClick({ type = "settingsSection", id = section.id }):children(
			ui.icon(ctx, { name = section.icon, size = theme:px(18), colour = theme:color(isOn and "accent" or "muted") }),
			line(theme, section.title, width - theme:px(56), theme:type("base"), isOn and "bold" or "medium", isOn and "text" or "muted")
		))
	end
	return nav
end

--- Where a section is in the list of them.
---@param theme beat.Theme
---@param list beat.pages.SettingsSection[]
---@param id string?
---@return number? top
---@return number height
function sections.navPlace(theme, list, id)
	local top, isUnder, tall = 0, false, theme:px(NAV_ROW)
	for _, section in ipairs(list) do
		if section.isPlugin and not isUnder then isUnder, top = true, top + theme:px(NAV_SPACE) end
		if section.id == id then return top, tall end
		top = top + tall + theme:px(2)
	end
	return nil, tall
end

-- What the list is scrolled by, which is not the page.
sections.NAV_SCROLL = "settings.nav"

---@param by number?
---@param to number?
---@return beat.ScrollMessage
local function scrolled(by, to) return { type = "scroll", key = sections.NAV_SCROLL, by = by, to = to } end

--- The section beside the list of them, which stays where it is seen however far the section is scrolled. One that is
--- taller than there is room for is scrolled by itself.
---@param theme beat.Theme
---@param nav wonderland.Element
---@param navHeight number
---@param room number # How much of the window the list can have
---@param offset number # How far that is scrolled
---@param part wonderland.Element
---@param partHeight number
---@param shift number # How far down the list is moved
---@param width number
---@return wonderland.Element
---@return number height
function sections.beside(theme, nav, navHeight, room, offset, part, partHeight, shift, width)
	local seen, gap, wide = math.min(navHeight, room), theme:px(NAV_GAP), theme:px(NAV_WIDTH)
	local height = math.max(seen, partHeight)
	shift = math.floor(math.max(0, math.min(height - seen, shift)))
	if seen < navHeight then
		-- Its bar is in what is between the two. Without one it is no box that scrolls, and the wheel over it is the page's.
		local bar = scrollBar.width(theme, 6) + theme:px(4)
		gap, wide = math.max(0, gap - bar), wide + bar
		nav = scrollBar.draw(theme, div():style(scrollBar.style(theme, sty():column():w(wide):h(seen), 6, 28)):scroll(offset):onScroll(scrolled)):children(nav)
	end
	-- It is moved by steps and what is left of one, in two boxes, so that a scroll makes a few styles and not one for each
	-- pixel.
	---@param by number
	local function moved(by)
		local kept = styles.of(theme, seen < navHeight and "settingsNavMovedLong" or "settingsNavMoved", by) --[[@as { style: wonderland.StyleBuilder? }]]
		kept.style = kept.style or sty():column():w(wide):pad(by, 0, 0, 0)
		return div():style(assert(kept.style))
	end
	local rest = shift % STEP
	return div():style(sty():row():w(width):h(height):gap(gap)):children(moved(shift - rest):children(moved(rest):children(nav)), part), height
end

---@param theme beat.Theme
---@param column number
---@return number
function sections.besideWidth(theme, column) return column + theme:px(NAV_WIDTH + NAV_GAP) end

--- The list a phone begins with, each with what it is set to.
---@param app beat.App
---@param ctx beat.ui.Context
---@param list beat.pages.SettingsSection[]
---@param summaries table<string, string?>
---@param column number
---@param stack beat.components.SettingsStack
function sections.list(app, ctx, list, summaries, column, stack)
	local theme = app.services.appearance.theme
	local size = theme:px(18)
	for _, isPlugin in ipairs({ false, true }) do
		local rows = {} ---@type beat.components.SettingsItem[]
		for _, section in ipairs(list) do
			if (section.isPlugin == true) == isPlugin then
				rows[#rows + 1] = settingsList.row(app, {
					label = section.title, description = summaries[section.id], width = column, onClick = { type = "settingsSection", id = section.id },
					control = ui.icon(ctx, { name = "chevronRight", size = size, colour = theme:color("muted") }), controlWidth = size, controlHeight = size
				})
			end
		end
		if #rows > 0 then stack:add(settingsList.group(app, { title = isPlugin and "Plugins" or nil, rows = rows, width = column })) end
	end
end

--- Whether every word of a search is in what there is to find.
---@param query string
---@param all string
---@return boolean
function sections.isMatch(query, all)
	all = all:lower()
	for word in query:lower():gmatch("%S+") do
		if all:find(word, 1, true) == nil then return false end
	end
	return true
end

return sections
