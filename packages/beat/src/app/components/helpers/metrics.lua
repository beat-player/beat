-- The sizes the screen is cut into: the phone breakpoint, the gutters, the shell's bars and the
-- room a page has between them. Pure functions of the app's theme, settings and the window.
--
-- A frame asks for the same width a dozen times -- the shell, the top bar, the page, each component
-- that sizes itself from the content box -- and the answer only changes when the window, the theme
-- or the rail's own settings do. What is worked out is kept against those, so the arithmetic is
-- done once per window rather than once per question.
local scrollBar = require("beat.app.components.helpers.scroll_bar")
local platform = require("beat.platform")
local widgets = require("beat.app.services.appearance.widgets")

local metrics = {}

--- How tall the desktop's player bar is: the bar is drawn at it and a page ends above it.
---@param theme beat.Theme | beat.ui.Theme
---@return number
function metrics.playerBarHeight(theme)
	local bar = (theme --[[@as beat.Theme]]).playerBar
	local own = not bar?.isHidden and bar?.height or nil
	return own ~= nil and theme:px(own) or math.max(theme:px(74), theme:space(96))
end

--- How tall a track in a list is. A finger needs its room whatever the theme says.
---@param theme beat.Theme
---@param mobile boolean?
---@return number
function metrics.trackRowHeight(theme, mobile)
	if mobile then return theme:space(64) end
	return theme.compactLists and metrics.compactRowHeight(theme) or theme:space(48)
end

--- And of anything in a list with one line for each.
---@param theme beat.Theme
---@return number
function metrics.compactRowHeight(theme) return math.max(theme:type("base") + theme:px(7), theme:space(30)) end

--- A length in the theme's own units: what a window `px` wide is at the listener's scale and the
--- screen's density. Breakpoints are written in these, so a phone at 2.6 pixels a point is a
--- phone and not a 1080-wide desktop.
---@param app beat.App
---@param px number
---@return number
function metrics.units(app, px)
	return px / app.services.appearance.theme.scale
end

--- The pixels the system bars cover: the status bar above, the navigation bar below. Nothing is
--- drawn under them but the background.
---@return number top
---@return number bottom
function metrics.insets()
	local screen = platform.screen()
	return screen.top, screen.bottom
end

--- What a sheet on the bottom edge has to clear: the navigation bar, or the on-screen keyboard over it.
---@return number
function metrics.bottomCover()
	return math.max(platform.screen().bottom, platform.keyboard)
end

-- The widest the column of tabs beside a page is, on a phone that is held sideways, without the camera's part of it.
local RAIL = 64
-- How wide what is on the right is that doesn't say, and the least the page is beside it.
local ASIDE, LEAST_PAGE = 280, 560
-- A window lower than this is a phone on its side: with bars over and under it a page would be half of it.
local SHORT = 480

--- What the system covers at the sides, which a phone has on its side: the camera and the buttons.
---@return number left
---@return number right
function metrics.sides()
	local screen = platform.screen()
	return screen.left or 0, screen.right or 0
end

---@class beat.components.metrics.Sizes
---@field window number?
---@field height number?
---@field landscape boolean # A phone on its side, with its tabs beside the page
---@field right number # What the system covers on the right of that
---@field left number
---@field theme beat.Theme
---@field collapsed boolean?
---@field settingWidth number
---@field mobile boolean
---@field pad number
---@field sidebar number
---@field aside number
---@field isPlaying boolean
---@field content number
---@field topbar number # The top bar with the status bar above it
---@field topbarInset number # How much of `topbar` is the status bar

--- Whether something this wide is as narrow as a phone.
---@param theme beat.Theme
---@param width number
---@return boolean
function metrics.isNarrow(theme, width) return width < theme:px(760) end

--- Whether a skin's sidebar is as wide as it says: one that would leave less than a third of the window isn't.
---@param theme beat.Theme
---@param width number
---@return boolean
function metrics.isFixed(theme, width) return theme.sidebarLayout?.isFixed == true and theme:px(theme.sidebar) <= width * 0.65 end

--- Whether there is a player bar: not where a skin has the player in its sidebar and that has room for it.
---@param app beat.App
---@param width number
---@return boolean
function metrics.hasBar(app, width)
	local theme = app.services.appearance.theme
	return not theme.playerBar?.isHidden or not widgets.playsOnTop(theme.topbarLayout) and not metrics.isFixed(theme, width) and metrics.isFolded(app, width)
end

--- Whether there is something for a bar to be there for: a song, unless a skin has it there always.
---@param app beat.App
---@return boolean
function metrics.showsBar(app) return app.services.playback:current() ~= nil or app.services.appearance.theme.playerBar?.isAlways == true and app.services.library.current ~= nil end

--- Whether the sidebar is only its icons.
---@param app beat.App
---@param width number
---@return boolean
function metrics.isFolded(app, width)
	local theme = app.services.appearance.theme
	return not metrics.isFixed(theme, width) and (app.services.settings.values.sidebarCollapsed or width < theme:px(1040))
end

---@type table<beat.App, beat.components.metrics.Sizes>
local sizes = setmetatable({}, { __mode = "k" })

--- What the app's settings and the window come to, worked out when one of them changes: the same
--- width is asked for a dozen times a frame.
---@param app beat.App
---@param width number?
---@return beat.components.metrics.Sizes
local function sizesFor(app, width)
	local values = app.services.settings.values
	local theme = app.services.appearance.theme
	local memo = sizes[app]
	local window, screen = app.window, platform.screen()
	local height = window ~= nil and window.width == width and window.height or nil
	local left, right = screen.left or 0, screen.right or 0
	local isPlaying = theme.asideLayout ~= nil and (theme.asideLayout.isAlways or app.services.playback:current() ~= nil)
	if memo == nil or memo.window ~= width or memo.height ~= height or memo.left ~= left or memo.right ~= right or memo.theme ~= theme or memo.collapsed ~= values.sidebarCollapsed or memo.settingWidth ~= theme.sidebar or memo.isPlaying ~= isPlaying then
		local landscape = width ~= nil and height ~= nil and not theme.isDesktop and width > height and height < theme:px(SHORT)
		local mobile = landscape or width ~= nil and not theme.isDesktop and metrics.isNarrow(theme, width)
		local sidebar = 0
		if landscape then
			sidebar = left + theme:px(RAIL)
		elseif width ~= nil and not mobile then
			if metrics.isFolded(app, width) then
				sidebar = theme:px(76)
			else
				sidebar = theme:px(theme.sidebar)
			end
		end
		-- What is on the right is there while something plays, and where that leaves the page enough.
		local aside = isPlaying and width ~= nil and not mobile and widgets.hasAside(theme.asideLayout) and theme:px(theme.asideLayout?.width or ASIDE) or 0
		if width ~= nil and aside > 0 and width - sidebar - aside < theme:px(LEAST_PAGE) then aside = 0 end
		-- Inside of a frame a skin has around the page, however thick that is.
		local own = theme.parts.panels?.pad
		local pad = mobile and theme:space(16) or own ~= nil and theme:px(own) or math.max(theme:space(32), theme:px(theme.parts.panels?.gap or 0) + theme:space(16))
		memo = {
			window = width,
			height = height,
			landscape = landscape,
			left = left,
			right = right,
			theme = theme,
			collapsed = values.sidebarCollapsed,
			settingWidth = theme.sidebar,
			mobile = mobile,
			pad = pad,
			sidebar = sidebar,
			aside = aside,
			isPlaying = isPlaying,
			-- Wonderland takes a scrolling box's bar out of its content, adding the bar's width to
			-- the right padding, so the page body (`shell.lua`, a bar of px(8) unless a skin has a wider one) leaves a page that
			-- much less than its two paddings do. A column as wide as this ends at the edge text may
			-- be drawn to; one 8 px wider had its right-aligned labels cut on a phone.
			content = width ~= nil and (width - sidebar - aside - pad * 2 - scrollBar.width(theme, 8) - (landscape and right or 0)) or 0,
			-- A phone has no top bar: its page begins under the status bar. A desktop keeps the
			-- bar that holds the search field and settings.
			topbar = mobile and (metrics.insets()) or (theme:px(theme.topbarLayout?.height or 64) + (metrics.insets())),
			topbarInset = (metrics.insets())
		}
		sizes[app] = memo
	end

	return memo --[[@as beat.components.metrics.Sizes]]
end

--- The phone breakpoint. The 960×640 desktop still uses the icon rail; a phone gets the bottom
--- navigation and a full-width page.
---@param app beat.App
---@param width number
---@return boolean
function metrics.mobile(app, width)
	return sizesFor(app, width).mobile
end

--- Whether this is a phone on its side: one with its tabs beside the page rather than under it.
---@param app beat.App
---@param width number
---@return boolean
function metrics.landscape(app, width) return sizesFor(app, width).landscape end

---@param app beat.App
---@param width number?
---@return number
function metrics.pad(app, width)
	return sizesFor(app, width).pad
end

---@param app beat.App
---@param width number
---@return number
function metrics.sidebarWidth(app, width)
	return sizesFor(app, width).sidebar
end

--- How wide what a skin has on the right of the page is, or nought where there is none.
---@param app beat.App
---@param width number
---@return number
function metrics.asideWidth(app, width) return sizesFor(app, width).aside end

--- How much of the top bar is over the sidebar: nothing of one that is beside it or under the page.
---@param app beat.App
---@param width number
---@return number
function metrics.overSides(app, width)
	local top = app.services.appearance.theme.topbarLayout
	return top?.isWide and not top?.isBelow and not sizesFor(app, width).mobile and metrics.topbarHeight(app, width) or 0
end

--- Where the top bar is from the left, and how wide.
---@param app beat.App
---@param width number
---@param side number? # The sidebar's, while that is on its way
---@return number x
---@return number width
function metrics.topbarPlace(app, width, side)
	if app.services.appearance.theme.topbarLayout?.isWide then return 0, width end
	side = side or metrics.sidebarWidth(app, width)
	return side, width - side - metrics.asideWidth(app, width)
end

--- The room a page has inside the body: the shell, both paddings and the body's scroll bar.
---@param app beat.App
---@param width number
---@return number
function metrics.contentWidth(app, width)
	return sizesFor(app, width).content
end

---@param app beat.App
---@param width number
---@return number
function metrics.topbarHeight(app, width)
	return sizesFor(app, width).topbar
end

--- How much of the top bar's height is the status bar, which its controls sit below.
---@param app beat.App
---@param width number
---@return number
function metrics.topbarInset(app, width)
	return sizesFor(app, width).topbarInset
end

---@param app beat.App
---@param width number
---@return number
function metrics.bottomHeight(app, width)
	local theme = app.services.appearance.theme
	local _, inset = metrics.insets()
	if sizesFor(app, width).mobile then
		local player = (app.services.playback:current()) ~= nil ? (theme:px(64)) : 0
		-- On its side the tabs are beside the page, and the bar that is swiped home from is under the player.
		if sizesFor(app, width).landscape then return player + inset end
		return player + theme:px(58) + inset
	end
	return (metrics.showsBar(app) and metrics.hasBar(app, width) ? metrics.playerBarHeight(theme) : 0) + inset
end

---@param app beat.App
---@param width number
---@param height number
---@return number
function metrics.viewportHeight(app, width, height)
	return height - metrics.topbarHeight(app, width) - metrics.bottomHeight(app, width) - metrics.frame(app, width) * 2 - metrics.head(app, width)
end

--- How thick the frame is that a skin puts around the page, which the page is inside of.
---@param app beat.App
---@param width number
---@return number
function metrics.frame(app, width)
	local theme = app.services.appearance.theme
	return sizesFor(app, width).mobile and 0 or theme:px(theme.parts.panels?.gap or 0)
end

--- How much thicker that is over the page, where a skin has a title.
---@param app beat.App
---@param width number
---@return number
function metrics.head(app, width)
	local theme = app.services.appearance.theme
	return sizesFor(app, width).mobile and 0 or theme:px(theme.parts.panels?.head or 0)
end

--- How much of the top bar is over the page: nothing of one that is under it.
---@param app beat.App
---@param width number
---@return number
function metrics.overPage(app, width)
	return not sizesFor(app, width).mobile and app.services.appearance.theme.topbarLayout?.isBelow and metrics.insets() or metrics.topbarHeight(app, width)
end

--- The margin under a page's content: what lets the last of it come to rest above the player bar
--- rather than against it.
---@param theme beat.Theme | beat.ui.Theme
---@return number
function metrics.pageEnd(theme) return theme:space(32) end

--- How tall the page that said so last is, for whoever has other things around it.
---@type number?
metrics.pageHeight = nil

--- How far a page can scroll: its content, the shell's top padding above it and the margin under
--- it, less the room the window gives it between the bars.
---@param app beat.App
---@param window { width: number, height: number }
---@param contentHeight number
---@return number
function metrics.pageScrollLimit(app, window, contentHeight)
	metrics.pageHeight = contentHeight
	local theme = app.services.appearance.theme
	local room = theme:space(20) + metrics.pageEnd(theme)
	return math.max(0, contentHeight + room - metrics.viewportHeight(app, window.width, window.height))
end

--- The room a page's pinned header takes from the top of its body (see `beat.PageSurface.header`):
--- the header, the page's top margin above it and a gap under it. A page that pins one scrolls in
--- what is left, so its scroll limit is measured against the viewport less this.
---@param app beat.App
---@param height number # The header's own height
---@return number
function metrics.headerBox(app, height)
	local theme = app.services.appearance.theme
	return theme:space(20) + height + theme:space(12)
end

--- The same 1–5 column ladder for every album shelf. It is driven by the content box, because
--- the sidebar and the mobile bottom bars are not part of the width a grid can use, and read in
--- the theme's units, so a dense phone screen gets a phone's two columns.
---@param app beat.App
---@param content number
---@return number
function metrics.gridColumns(app, content)
	local units = metrics.units(app, content)
	if units >= 900 then return 5 end
	if units >= 640 then return 4 end
	if units >= 420 then return 3 end
	if units >= 260 then return 2 end
	return 1
end

--- A floating panel that a phone can still hold: never wider than the window less its gutter.
--- The context's `panelWidth` is the beat-ui copy of this, and views use that.

return metrics
