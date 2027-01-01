-- The phone's bottom tabs. Search lives here as a destination as well as in the top bar, so a
-- thumb can reach every primary page without the desktop rail. Plugins do not add tabs here: their
-- destinations are listed in the More menu, which keeps the bar at the app's own five tabs.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local ripple = require("beat-ui.ripple")
local cache = require("beat-ui.cache")
local metrics = require("beat.app.components.helpers.metrics")
local measure = require("beat.app.components.helpers.measure")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local memo = wonderland.memo

local mobileNav = {}

-- The tabs the app navigates to, and what a tap says: the same tables on every frame.
local HOME = { kind = "home" }
local LIBRARY = { kind = "library" }
local SEARCH = { kind = "search" }
local PLAYLISTS = { kind = "playlists" }
local GO_HOME = { type = "navigate", page = HOME }
local GO_LIBRARY = { type = "navigate", page = LIBRARY }
local GO_SEARCH = { type = "navigate", page = SEARCH }
local GO_PLAYLISTS = { type = "navigate", page = PLAYLISTS }
local OPEN_MORE = { type = "open", overlay = "mobile_menu" }
local FOCUS_SEARCH = { type = "focusPageSearch" }

--- A destination as the bar walks it: the app's own five, by their kind.
---@class beat.components.chrome.MobileNavItem
---@field kind string
---@field icon string
---@field label string
---@field message beat.Message
---@field key string

-- What the three dots are drawn from, written when the bar is built and read when the mark is
-- drawn: there is one More tab, and a closure made in the view is one the trace compiler gives up
-- on. The faces are the only two colours it takes.
---@class beat.components.chrome.MoreState
---@field size number
---@field colour string
---@field accent string
---@field muted string

---@type beat.components.chrome.MoreState
local moreState = { size = 0, colour = "", accent = "", muted = "" }

---@param canvas wonderland.Canvas
local function drawMore(canvas)
	local size, colour = moreState.size, moreState.colour
	local radius = math.max(1.2, math.floor(size * 0.08))
	local y = math.floor(canvas.height / 2 - radius)
	local step = size * 0.26
	local middle = math.floor(canvas.width / 2 - radius)
	local back, ahead = math.floor(middle - step), math.floor(middle + step)
	canvas:rect(back, y, radius * 2, radius * 2, colour, radius)
	canvas:rect(middle, y, radius * 2, radius * 2, colour, radius)
	canvas:rect(ahead, y, radius * 2, radius * 2, colour, radius)
end

-- The mark's box at one size, kept for the bars built every frame.
---@type table<number, wonderland.StyleBuilder>
local moreBoxes = {}

---@param size number
---@return wonderland.StyleBuilder
local function moreBox(size)
	local box = moreBoxes[size]
	if box == nil then
		box = sty():size(size, size)
		moreBoxes[size] = box
	end
	return box
end

-- What a tab's glyph is asked for, written again for each tab: the icon reads it and keeps
-- nothing, and the bar is built on every frame.
---@type beat.ui.IconProps?
local iconProps

-- The five destinations the app always has, in the order they appear. They are plain records, so
-- the bar walks them rather than making a list of them again per frame.
---@type beat.components.chrome.MobileNavItem[]
local OWN_ITEMS = {
	{ kind = "home", icon = "home", label = "Home", message = GO_HOME, key = "mobileNav.home" },
	{ kind = "library", icon = "library", label = "Library", message = GO_LIBRARY, key = "mobileNav.library" },
	{ kind = "playlists", icon = "playlists", label = "Playlists", message = GO_PLAYLISTS, key = "mobileNav.playlists" },
	{ kind = "search", icon = "search", label = "Search", message = GO_SEARCH, key = "mobileNav.search" },
	{ kind = "more", icon = "more", label = "More", message = OPEN_MORE, key = "mobileNav.more" }
}

-- The bar is icons, and the tab that is showing is a pill opened far enough to read its name. In
-- unscaled pixels: the pill's height, the icon in it, the room either side of what is in it and
-- between them, the widest a closed tab's cell is, and the bar's own margin.
local PILL_HEIGHT = 42
local ICON_SIZE = 21
local PILL_PAD = 14
local PILL_GAP = 8
local CELL_WIDTH = 56
local BAR_PAD = 8

-- How long a pill takes to open, and how many widths it is drawn at on the way: each is a style kept
-- for as long as the theme is, so there are a few of them rather than one a frame.
local OPEN_TIME = 0.24
local OPEN_STEPS = 24
local OPEN_KEY = "mobileNav"

---@class beat.components.chrome.MobileTabStyles
---@field cell wonderland.StyleBuilder # What a thumb presses, as tall as the bar
---@field pill wonderland.StyleBuilder
---@field hover wonderland.StyleBuilder

--- How wide a pill is, and the cell it is in, when it is opened this far.
---@param ctx beat.ui.Context
---@param width number # The bar's width
---@param labelWidth number
---@param opened number # From nought to OPEN_STEPS
---@return number pill
---@return number cell
local function tabWidths(ctx, width, labelWidth, opened)
	local closed = ctx:px(ICON_SIZE) + ctx:px(PILL_PAD) * 2
	local full = closed + ctx:px(PILL_GAP) + labelWidth
	local pill = math.floor(closed + (full - closed) * opened / OPEN_STEPS + 0.5)
	-- What four closed tabs have on a narrow phone, beside the one that is open.
	local least = math.floor((width - ctx:px(BAR_PAD) * 2 - full) / 4)
	return pill, math.max(pill, math.min(ctx:px(CELL_WIDTH), least))
end

---@param ctx beat.ui.Context
---@param pill number # How wide it is
---@param fill string
---@return wonderland.StyleBuilder
local function pillStyle(ctx, pill, fill)
	return sty()
		:row():w(pill):h(ctx:px(PILL_HEIGHT)):gap(ctx:px(PILL_GAP)):pad(0, 0, 0, ctx:px(PILL_PAD)):align("center")
		:radius(ctx:radius("full")):bg(fill)
end

---@param ctx beat.ui.Context
---@param width number
---@param labelWidth number
---@param opened number
---@return beat.components.chrome.MobileTabStyles
local function tabStyles(ctx, width, labelWidth, opened)
	local pill, cell = tabWidths(ctx, width, labelWidth, opened)
	local share = opened / OPEN_STEPS

	return {
		cell = sty():row():w(cell):hrel(1.0):align("center"):justify("center"),
		pill = pillStyle(ctx, pill, ctx:color("accent", 0.16 * share)),
		hover = pillStyle(ctx, pill, opened > 0 and ctx:color("accent", 0.16 * share + 0.06) or ctx:color("hover"))
	}
end

---@param ctx beat.ui.Context
---@param colour string
---@return wonderland.StyleBuilder
local function tabLabelStyle(ctx, colour)
	return ctx:s():text(ctx:type("sm")):weight("semibold"):fg(colour)
end

-- The name each tab opens to, as wide as it is drawn, kept until the words are drawn at another size.
---@type { style: wonderland.StyleBuilder?, measured: boolean, widths: number[] }
local labels = { style = nil, measured = false, widths = {} }

-- How far each tab is open and where it is going: `from` is where it was when the tab showing last
-- changed, so a tab pressed while another is still opening goes on from the width it has.
---@type { app: beat.App?, active: number, from: number[], opened: number[], serial: number }
local opening = { app = nil, active = -1, from = {}, opened = {}, serial = 0 }

---@param ctx beat.ui.Context
---@param height number
---@param inset number # The navigation bar's height, which the tabs sit above
---@return wonderland.StyleBuilder
local function tabBarStyle(ctx, height, inset)
	return sty():row():wrel(1.0):h(height + inset):pad(0, ctx:px(BAR_PAD), inset, ctx:px(BAR_PAD)):justify("space-between")
		:bg(ctx:color("bar"))
end

---@class beat.components.chrome.MobileNavProps
---@field width number # The window's width
---@field ui beat.ui.Context

--- Which tab is showing, by its place in the bar, or nought on a page that has none. The menu over
--- the page is what is showing while it is open.
---@param app beat.App
---@return number
local function activeTab(app)
	if app:overlay("mobile_menu") ~= nil then return #OWN_ITEMS end
	local kind = app.navigator.page.kind
	if kind == "searchAll" then kind = "search" elseif kind == "playlist" then kind = "playlists" end
	for at = 1, #OWN_ITEMS do
		if OWN_ITEMS[at].kind == kind then return at end
	end
	return 0
end

--- Moves the pills on to where the clock has them, starting them where another tab is showing.
---@param app beat.App
---@param active number
local function advanceTabs(app, active)
	local clock = app.services.motion.clock
	local from, opened = opening.from, opening.opened
	if opening.app ~= app then
		opening.app, opening.active = app, active
		clock:set(OPEN_KEY, 1)
		for at = 1, #OWN_ITEMS do from[at] = at == active and OPEN_STEPS or 0 end
	elseif opening.active ~= active then
		opening.active = active
		opening.serial += 1
		for at = 1, #OWN_ITEMS do from[at] = opened[at] end
		-- The clock only moves with the ticker, which sleeps while nothing does: see `popup.open`.
		clock:update(wonderland.time.now())
		clock:set(OPEN_KEY, 0)
		clock:animate(OPEN_KEY, 1, OPEN_TIME, app.services.motion.ease.outCubic)
		app:wake()
	end

	local share = math.floor(clock:get(OPEN_KEY, 1) * OPEN_STEPS + 0.5) / OPEN_STEPS
	for at = 1, #OWN_ITEMS do
		local to = at == active and OPEN_STEPS or 0
		local start = assert(from[at])
		opened[at] = math.floor(start + (to - start) * share + 0.5)
	end
end

--- How wide each tab's name is drawn.
---@param app beat.App
---@param ctx beat.ui.Context
---@return number[]
local function labelWidths(app, ctx)
	local style = cache.of(ctx, tabLabelStyle, "mobileNavLabel", ctx:color("text")) --[[@as wonderland.StyleBuilder]]
	local measured = app.layoutPlugin ~= nil
	if labels.style ~= style or labels.measured ~= measured then
		labels.style, labels.measured = style, measured
		for at = 1, #OWN_ITEMS do
			local label = OWN_ITEMS[at].label
			labels.widths[at] = math.ceil(measure.width(app, label, style) or measure.estimate(label, ctx:type("sm"), 0.55)) + 1
		end
	end
	return labels.widths
end

--- Where the middle of the More tab is while its menu is open, which is what the menu points at.
---@param app beat.App
---@param ctx beat.ui.Context
---@param width number
---@return number
function mobileNav.moreCentre(app, ctx, width)
	local _, cell = tabWidths(ctx, width, assert(labelWidths(app, ctx)[#OWN_ITEMS]), OPEN_STEPS)
	return width - ctx:px(BAR_PAD) - math.floor(cell / 2)
end

--- One tab of the bar: its icon, and its name where it is open.
---@param app beat.App
---@param ctx beat.ui.Context
---@param theme beat.Theme
---@param width number
---@param at number
---@return wonderland.Element
local function tabElement(app, ctx, theme, width, at)
	local item = assert(OWN_ITEMS[at])
	local opened = assert(opening.opened[at])
	local colour = at == opening.active and theme:color("accent") or theme:color("muted")
	local set = cache.of(ctx, tabStyles, "mobileNav", width, assert(labels.widths[at]), opened) --[[@as beat.components.chrome.MobileTabStyles]]
	local size = theme:px(ICON_SIZE)
	local mark
	if item.kind == "more" then
		moreState.size, moreState.colour = size, colour
		mark = div():style(moreBox(size)):canvas(drawMore)
	else
		local glyph = iconProps
		if glyph == nil then
			glyph = { name = item.icon, size = size, colour = colour }
			iconProps = glyph
		else
			glyph.name, glyph.size, glyph.colour = item.icon, size, colour
		end
		mark = ui.icon(ctx, glyph)
	end
	-- Search already showing asks for its field rather than for the page again.
	local action = item.kind == "search" and app.navigator.page.kind == "search" and FOCUS_SEARCH or item.message
	local pill = div():style(set.pill):hover(set.hover):clip():onClick(action):children(mark)
	if opened > 0 then
		pill:children(text(item.label):style(cache.of(ctx, tabLabelStyle, "mobileNavLabel", colour) --[[@as wonderland.StyleBuilder]]))
	end
	-- The press is drawn on the pill, and the whole height of the bar around it answers the thumb.
	return div():style(set.cell):onClick(action):children(ui.ripple(pill, item.key, colour))
end

--- The bar's tabs, added to it one at a time. The loop is its own function so the trace that
--- builds the bar does not start in it and leave it, which kept the nav's view interpreted.
---@param app beat.App
---@param ctx beat.ui.Context
---@param theme beat.Theme
---@param width number
---@param bar wonderland.Element
local function addTabs(app, ctx, theme, width, bar)
	for at = 1, #OWN_ITEMS do
		bar:children(tabElement(app, ctx, theme, width, at))
	end
end

---@param ctx beat.ui.Context
---@param width number
---@param height number
---@param left number # What the camera covers
---@param top number
---@param bottom number
---@return wonderland.StyleBuilder
local function railStyle(ctx, width, height, left, top, bottom)
	return sty():column():size(width, height):offset(0, 0):z(70):pad(top + ctx:px(6), 0, bottom + ctx:px(6), left):justify("space-between"):align("center"):bg(ctx:color("bar"))
end

---@param ctx beat.ui.Context
---@param width number
---@param height number
---@return { cell: wonderland.StyleBuilder, pill: wonderland.StyleBuilder, hover: wonderland.StyleBuilder, active: wonderland.StyleBuilder, activeHover: wonderland.StyleBuilder }
local function railTabStyles(ctx, width, height)
	---@param fill string
	local function pill(fill)
		return sty():row():size(width - ctx:px(12), math.min(height - ctx:px(4), ctx:px(PILL_HEIGHT))):align("center"):justify("center"):radius(ctx:radius("full")):bg(fill)
	end
	return {
		cell = sty():row():size(width, height):align("center"):justify("center"), pill = pill(ctx:color("accent", 0)), hover = pill(ctx:color("hover")),
		active = pill(ctx:color("accent", 0.16)), activeHover = pill(ctx:color("accent", 0.22))
	}
end

--- The same tabs beside the page, for a phone on its side: icons only, as tall as the window.
---@param app beat.App
---@param ctx beat.ui.Context
---@param width number
---@param height number
---@return wonderland.Element
function mobileNav.rail(app, ctx, width, height)
	local theme = app.services.appearance.theme
	local left = metrics.sides()
	local top, bottom = metrics.insets()
	local rail = div():style(cache.of(ctx, railStyle, "mobileNavRail", width, height, left, top, bottom) --[[@as wonderland.StyleBuilder]]):blockPointer()
	local cell = math.floor((height - top - bottom - ctx:px(12)) / #OWN_ITEMS)
	local set = cache.of(ctx, railTabStyles, "mobileNavRailTab", width - left, cell)
	local active, size = activeTab(app), theme:px(ICON_SIZE)
	for at, item in ipairs(OWN_ITEMS) do
		local isActive = at == active
		local colour = theme:color(isActive and "accent" or "muted")
		local mark
		if item.kind == "more" then
			moreState.size, moreState.colour = size, colour
			mark = div():style(moreBox(size)):canvas(drawMore)
		else
			mark = ui.icon(ctx, { name = item.icon, size = size, colour = colour })
		end
		local action = item.kind == "search" and app.navigator.page.kind == "search" and FOCUS_SEARCH or item.message
		rail:children(div():style(set.cell):onClick(action):children(
			ui.ripple(div():style(isActive and set.active or set.pill):hover(isActive and set.activeHover or set.hover):clip():onClick(action):children(mark), item.key, colour)
		))
	end
	return rail
end

--- Where the middle of its More tab is, from the top.
---@param ctx beat.ui.Context
---@param height number
---@return number
function mobileNav.railMore(ctx, height)
	local top, bottom = metrics.insets()
	local pad = ctx:px(6)
	return height - bottom - pad - math.floor((height - top - bottom - pad * 2) / #OWN_ITEMS / 2)
end

---@class beat.components.chrome.MobileNavBuild
---@field app beat.App
---@field ctx beat.ui.Context
---@field theme beat.Theme
---@field width number
local viewBuild = {} --[[@as beat.components.chrome.MobileNavBuild]]

---@type table?
local navVersion

---@return wonderland.Element
local function buildMobileNav()
	local app, ctx, theme = viewBuild.app, viewBuild.ctx, viewBuild.theme
	local height = theme:px(58)
	local _, inset = metrics.insets()
	local barStyle = cache.of(ctx, tabBarStyle, "mobileNavBar", height, inset) --[[@as wonderland.StyleBuilder]]

	local bar = div():style(barStyle)
	addTabs(app, ctx, theme, viewBuild.width, bar)
	return bar
end

---@param app beat.App
---@param props beat.components.chrome.MobileNavProps
---@return wonderland.Element
function mobileNav.view(app, props)
	local width = props.width
	local ctx = props.ui
	local theme = app.services.appearance.theme
	local _, inset = metrics.insets()
	local page = app.navigator.page
	local active = activeTab(app)
	labelWidths(app, ctx)
	advanceTabs(app, active)
	-- Every pill is moving on the one clock, so how far the tab showing has come says where all of
	-- them are; on a page with none it is how far the others have closed.
	local share = math.floor(app.services.motion.clock:get(OPEN_KEY, 1) * OPEN_STEPS + 0.5)
	local version = navVersion
	local mix = theme.mix
	local rippleGeneration = ripple.generation
	if
		version == nil
		or version.rippleGeneration ~= rippleGeneration
		or version.app ~= app
		or version.theme ~= theme
		or version.mix ~= mix
		or version.assets ~= app.assets
		or version.width ~= width
		or version.pageKind ~= page.kind
		or version.pageId ~= page.id
		or version.active ~= active
		or version.serial ~= opening.serial
		or version.share ~= share
		or version.measured ~= labels.measured
		or version.inset ~= inset
	then
		version = {
			rippleGeneration = rippleGeneration,
			app = app,
			theme = theme,
			mix = mix,
			assets = app.assets,
			width = width,
			pageKind = page.kind,
			pageId = page.id,
			active = active,
			serial = opening.serial,
			share = share,
			measured = labels.measured,
			inset = inset
		}
		navVersion = version
	end

	viewBuild.app, viewBuild.ctx, viewBuild.theme = app, ctx, theme
	viewBuild.width = width
	return memo("mobileNav", version, buildMobileNav)
end

return mobileNav
