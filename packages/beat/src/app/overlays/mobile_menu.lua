-- The phone's own menu: the places the top bar no longer has room for in its corner, and the
-- plugin destinations the bottom bar does not hold. It pops up out of the More tab, pointing at
-- it, over the mini player rather than above it.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local metrics = require("beat.app.components.helpers.metrics")
local popup = require("beat.app.components.popup")
local mobileNav = require("beat.app.components.chrome.mobile_nav")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

-- Every row leads with the same glyph column, so the labels line up, in the muted colour of the
-- menu's secondary marks.
local ICON_SIZE = 18
local ICON_GAP = 10

---@type table<beat.Theme, wonderland.StyleBuilder>
local iconBoxes = setmetatable({}, { __mode = "k" })

---@param theme beat.Theme
---@return wonderland.StyleBuilder
local function iconBox(theme)
	local box = iconBoxes[theme]
	if box == nil then
		local size = theme:px(ICON_SIZE)
		box = sty():size(size, size):row():align("center"):justify("center")
		iconBoxes[theme] = box
	end
	return box
end

---@param ctx beat.ui.Context
---@param theme beat.Theme
---@param name string?
---@return wonderland.Element
local function iconColumn(ctx, theme, name)
	if name == nil then return div():style(iconBox(theme)) end
	return div():style(iconBox(theme)):children(ui.icon(ctx, {
		name = name,
		size = theme:px(ICON_SIZE),
		colour = theme:color("muted")
	}))
end

-- The point under the open menu, and the one polygon that draws it: one menu is on the screen at
-- a time, so its numbers live here and the draw is made once rather than on every frame.
---@class beat.MobileMenuArrowState
---@field pointX number
---@field point number
---@field colour string

---@type beat.MobileMenuArrowState
local arrowState = { pointX = 0, point = 0, colour = "" }

---@param canvas wonderland.Canvas
local function drawArrow(canvas)
	local point = arrowState.point
	canvas:polygon(
		{ arrowState.pointX - point, -1, arrowState.pointX + point, -1, arrowState.pointX, point },
		arrowState.colour
	)
end

---@class beat.MobileMenuOverlay: beat.OverlaySurface
local mobileMenu = { light = true, leaves = true }

-- The tab bar's own height, which the menu sits on; see `beat.components.chrome.mobileNav`.
local NAV_HEIGHT = 58

local SCROLL = "mobileMenu"
---@param by number?
---@param to number?
---@return beat.ScrollMessage
local function onScroll(by, to) return { type = "scroll", key = SCROLL, by = by, to = to } end

-- What a tap on a plugin's destination says, by the registration that made it: the menu is built
-- again on every frame while it is open, and the registration is the same record throughout.
---@type table<beat.NavEntry, beat.NavigateMessage>
local navMessages = setmetatable({}, { __mode = "k" })

---@param entry beat.NavEntry
---@return beat.NavigateMessage
local function navMessage(entry)
	local message = navMessages[entry]
	if message == nil then
		message = { type = "navigate", page = entry.page }
		navMessages[entry] = message
	end
	return message
end

function mobileMenu.new()
	return {}
end

---@param app beat.App
---@param overlay beat.OverlayInstance
---@param message beat.AnyMessage
function mobileMenu.update(app, overlay, message)
	-- The More tab closes what it opened rather than opening a second one.
	if message.type == "open" and message.overlay == "mobile_menu" then
		app:close(overlay)
		return true
	end
	return false
end

---@param app beat.App
---@param ctx beat.ui.Context
---@param width number
---@param icon string?
---@param label string
---@param action beat.Message
---@return wonderland.Element
local function entry(app, ctx, width, icon, label, action)
	local theme = app.services.appearance.theme
	local row = sty()
		:row():w(width):h(theme:px(44)):pad(0, theme:px(14), 0, theme:px(14)):gap(theme:px(ICON_GAP)):align("center")
		:radius(theme:radius("sm", "rows"))
	return div()
		:style(row)
		:hover(
			sty()
				:row():w(width):h(theme:px(44)):pad(0, theme:px(14), 0, theme:px(14)):gap(theme:px(ICON_GAP)):align("center")
				:radius(theme:radius("sm", "rows")):bg(theme:color("hover"))
		):onClick(action)
		:children({
			iconColumn(ctx, theme, icon),
			text(label):style(theme:s():wrel(1.0):text(theme:type("sm")):weight("medium"):fg(theme:color("text")))
		})
end

---@param app beat.App
---@param _overlay beat.OverlayInstance
---@param window wonderland.RenderWindow
---@return wonderland.Element
function mobileMenu.view(app, _overlay, window)
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local padding = theme:px(8)
	local width = math.min(theme:px(224), window.width - theme:px(24))
	local rowWidth = width - padding * 2
	local rows = {
		-- The phone has no top bar, so this is the settings button rather than a duplicate of one.
		entry(app, ctx, rowWidth, "settings", "Settings", { type = "navigate", page = { kind = "settings" } })
	}
	-- The equalizer has its own button in the now-playing screen, so it is not repeated here.
	-- The task list lived in the top bar a phone no longer has. It is here only while there is
	-- something to see, which is the same rule the bar's button followed.
	if #app.services.tasks:tasks() > 0 then
		rows[#rows + 1] = entry(app, ctx, rowWidth, "queue", "Tasks", { type = "open", overlay = "tasks" })
	end
	for _, destination in ipairs(app.registry:nav()) do
		rows[#rows + 1] = entry(app, ctx, rowWidth, destination.icon, destination.title, navMessage(destination))
	end
	local height = padding * 2 + theme:px(44) * #rows + theme:px(2) * (#rows - 1)
	local isTooTall = height > window.height - theme:px(24)
	if isTooTall then height = window.height - theme:px(24) end

	-- The menu stands on the tab bar, its point over the middle of the More tab, and as far right
	-- as the window lets it go while still covering that tab.
	local _, inset = metrics.insets()
	local navTop = window.height - theme:px(NAV_HEIGHT) - inset
	local tabCentre = mobileNav.moreCentre(app, ctx, window.width)
	local edge = theme:px(8)
	local x = math.max(edge, math.min(window.width - width - edge, tabCentre - width + theme:px(40)))
	local point = theme:px(8)
	local total = height + point
	local y = navTop - total - theme:px(2)
	-- On its side the tabs are on the left, and the menu is beside the last of them.
	local isLandscape = metrics.landscape(app, window.width)
	if isLandscape then
		total = height
		x = metrics.sidebarWidth(app, window.width) + theme:px(2)
		y = math.max(edge, math.min(window.height - inset - height - edge, mobileNav.railMore(ctx, window.height) - height / 2))
	end

	local panel = ui.edge(div(), theme:edge("menus"))
		:style(
			theme:fill(sty()
				:w(width):h(height):column():pad(padding - theme:stroke("menus")):gap(theme:px(2)):radius(theme:radius("md", "menus"))
				, "menu"):border(theme:stroke("menus"), theme:color("border"))
				:shadow(0, theme:px(12), theme:px(30), "#00000080")
		):onClick({ type = "keep" })
		:children(isTooTall and div():style(sty():column():w(rowWidth):hrel(1.0):gap(theme:px(2))):scroll(app.services.scroll:offset(SCROLL)):onScroll(onScroll):children(rows) or rows)
	if isTooTall then app.services.scroll:setLimit(SCROLL, padding * 2 + theme:px(44) * #rows + theme:px(2) * (#rows - 1) - height) end

	-- The point under the panel, over the tab: what says which control the menu belongs to.
	local pointX = tabCentre - x
	local colour = theme:color("menu")
	arrowState.pointX, arrowState.point, arrowState.colour = pointX, point, colour
	local arrow = div():style(sty():w(width):h(point)):canvas(drawArrow)

	return div()
		:style(sty():fill():offset(0, 0):z(130))
		:children(
			{
				popup.view(
					app,
					{
						panel = isLandscape and panel or div():style(sty():column():w(width):h(total)):children({ panel, arrow }),
						x = x,
						y = y,
						width = width,
						height = total,
						grows = isLandscape and "down" or "up"
					}
				)
			}
		)
end

return mobileMenu
