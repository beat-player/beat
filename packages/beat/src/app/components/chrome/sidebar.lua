-- The rail down the left edge: where the app navigates from, the playlists played last, and the
-- name a row gives back while the pointer is on it.
local pointerOff = require("beat.app.components.helpers.pointer_off")
local wonderland = require("wonderland")
local ui = require("beat-ui")
local ripple = require("beat-ui.ripple")
local iconGlyph = require("beat-ui.icon").glyph
local cache = require("beat-ui.cache")
local logo = require("beat.app.components.logo")
local format = require("beat.app.components.helpers.format")
local metrics = require("beat.app.components.helpers.metrics")
local measure = require("beat.app.components.helpers.measure")
local PlaylistArt = require("beat.app.components.playlist_art")
local playerBar = require("beat.app.components.chrome.player_bar")
local places = require("beat.app.components.chrome.bar_places")
local widgets = require("beat.app.services.appearance.widgets")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local memo = wonderland.memo

-- How wide it is when it is only icons, and where a drag makes it that: halfway to the least it is otherwise.
local FOLDED, FOLD_AT = 76, 138

local sidebar = {}

-- The rail's own destinations and what a click on them says: the same tables on every frame.
local ROUTE_HOME = { kind = "home" }
local ROUTE_LIBRARY = { kind = "library" }
local ROUTE_PLAYLISTS = { kind = "playlists" }
local GO_HOME = { type = "navigate", page = ROUTE_HOME }
local GO_LIBRARY = { type = "navigate", page = ROUTE_LIBRARY }
local GO_PLAYLISTS = { type = "navigate", page = ROUTE_PLAYLISTS }
local TOGGLE_SIDEBAR = { type = "toggleSidebar" }
local NEW_PLAYLIST = { type = "open", overlay = "playlist_dialog" }

-- What a click on a playlist row says, by its id: the recent list is the same rows for as long as
-- the playlist is, and the id is what the message names.
---@type table<number, { type: string, page: { kind: string, id: number } }>
local playlistMessages = {}

---@param playlist beat.Playlist
---@return { type: string, page: { kind: string, id: number } }
local function playlistMessage(playlist)
	local message = playlistMessages[playlist.id]
	if message == nil then
		message = { type = "navigate", page = { kind = "playlist", id = playlist.id } }
		playlistMessages[playlist.id] = message
	end
	return message
end

-- The right-click menu of a playlist row, by the playlist's id: it names the playlist, and the
-- menu opens where the pointer pressed.
---@type table<number, beat.OpenMessage>
local playlistMenus = {}

---@param playlist beat.Playlist
---@return beat.OpenMessage
local function playlistMenu(playlist)
	local message = playlistMenus[playlist.id]
	if message == nil then
		message = { type = "open", overlay = "menu", menu = "playlist", id = playlist.id }
		playlistMenus[playlist.id] = message
	end
	return message
end

-- What a click on a plugin's destination says, by the registration that made it.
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

-- One row of the rail: where it goes, what it says, and the element props it keeps between frames.
---@class beat.components.chrome.NavItem
---@field route beat.PageKey # Only the kind and the id are read; the message carries the full route
---@field icon string
---@field label string
---@field message beat.Message?
---@field iconProps beat.ui.IconProps?
---@field rowChildren wonderland.Element[]?
---@field rowProps beat.ui.ListRowProps?

-- The rail's own destinations: the same three records on every frame. A plugin's destination is
-- made once per registration, since only the page it opens comes from the plugin.
---@type beat.components.chrome.NavItem[]
local BUILTIN_NAV = {
	{ kind = "home", icon = "home", label = "Home", route = ROUTE_HOME, message = GO_HOME },
	{ kind = "library", icon = "library", label = "Library", route = ROUTE_LIBRARY, message = GO_LIBRARY },
	{ kind = "playlists", icon = "playlists", label = "Playlists", route = ROUTE_PLAYLISTS, message = GO_PLAYLISTS }
}

---@type table<beat.NavEntry, beat.components.chrome.NavItem>
local pluginNav = setmetatable({}, { __mode = "k" })

---@type beat.Playlist[]
local NONE = {}

-- How many playlists the rail shows under its header.
local RECENT_PLAYLISTS = 3

---@class beat.components.chrome.SidebarCreateStyles
---@field base wonderland.StyleBuilder
---@field hover wonderland.StyleBuilder
---@field iconBox wonderland.StyleBuilder
---@field label wonderland.StyleBuilder

---@class beat.components.chrome.SidebarHeaderStyles
---@field row wonderland.StyleBuilder
---@field text wonderland.StyleBuilder

-- How much room a label needs before it is drawn -- the leading mark, the gap beside it and the
-- label's own ink -- and the room it gains before it is fully visible. Between the two it fades,
-- so a label does not pop on at a threshold.
local LABEL_FADE = 24
local ALPHA_STEPS = 8
-- One that is longer than this is, in a wide font, is cut off rather than left out.
local LONG = 90

---@param room number # The content box the label shares with its leading mark
---@param needed number # The leading mark, its gap and the label's ink
---@return number # 0 while the label does not fit, then eighths up to 1
local function labelAlpha(room, needed)
	if room < needed then return 0 end
	local alpha = (room - needed) / LABEL_FADE
	if alpha > 1 then alpha = 1 end
	return math.floor(alpha * ALPHA_STEPS + 0.5) / ALPHA_STEPS
end

-- What the rail's boxes are built from: the theme and a handful of numbers. Each is a module-level
-- function so a frame asks the cache for the record it needs and builds nothing.
--
-- A label is given the width its ink needs, or the room it has when that is less, and ellipsizes
-- there: a row's contents then end inside the row's own hover box whatever the rail's width is,
-- rather than being laid out wider than the box they are drawn over.
---@param ctx beat.ui.Context
---@param fg string
---@param alpha number
---@param width number
---@return wonderland.StyleBuilder
local function navLabelStyle(ctx, fg, alpha, width)
	return ctx:s():w(width):text(ctx:type("base")):weight("semibold"):fg(ctx:color(fg, alpha)):ellipsis()
end

---@param ctx beat.ui.Context
---@param alpha number
---@param width number
---@return wonderland.StyleBuilder
local function brandTextStyle(ctx, alpha, width)
	return ctx:s("heading"):w(width):text(ctx:type("xl")):weight("bold"):fg(ctx:color("text", alpha)):ellipsis()
end

---@param ctx beat.ui.Context
---@param pad number
---@return wonderland.StyleBuilder
local function brandBoxStyle(ctx, pad)
	return sty():row():wrel(1.0):h(ctx:px(52)):gap(ctx:px(10)):align("center"):pad(0, pad, 0, pad)
end

---@param ctx beat.ui.Context
---@param alpha number
---@param width number
---@return wonderland.StyleBuilder
local function countTextStyle(ctx, alpha, width)
	return ctx:s():w(width):text(ctx:type("xs")):weight("semibold"):fg(ctx:color("muted", alpha)):ellipsis()
end

---@param ctx beat.ui.Context
---@param alpha number
---@param width number
---@return wonderland.StyleBuilder
local function playlistNameStyle(ctx, alpha, width)
	return ctx:s():w(width):text(ctx:type("sm")):weight("semibold"):fg(ctx:color("text", alpha)):ellipsis()
end

--- The box a playlist's name and its count are stacked in, beside its artwork.
---@param ctx beat.ui.Context
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function playlistTextStyle(ctx, width, height)
	return sty():column():w(width):h(height):justify("center"):gap(ctx:px(1))
end

---@param ctx beat.ui.Context
---@param rowHeight number
---@param artSize number
---@param alpha number
---@param pad number
---@param labelWidth number
---@return beat.components.chrome.SidebarCreateStyles
local function createStyles(ctx, rowHeight, artSize, alpha, pad, labelWidth)
	local radius = ctx:radius("sm", "rows")
	local base = sty()
		:row():wrel(1.0):h(rowHeight):gap(ctx:px(10)):align("center"):radius(radius):bg(ctx:color("accent", 0.13))
	local hover = sty()
		:row():wrel(1.0):h(rowHeight):gap(ctx:px(10)):align("center"):radius(radius):bg(ctx:color("accent", 0.22))
	base:pad(0, pad, 0, pad)
	hover:pad(0, pad, 0, pad)
	-- Where buttons are keys this is one.
	local isKey = ctx:edge("buttons") ~= nil
	if isKey then
		-- A gradient is tinted by the color under it, which is to be none.
		ctx:fill(base:bg("#ffffff"), "button")
		ctx:fill(hover:bg("#ffffff"), "buttonHover")
	end
	return {
		base = base,
		hover = hover,
		iconBox = sty():size(artSize, artSize):radius(radius):bg(isKey and "#00000000" or ctx:color("accent", 0.18)):align("center"):justify("center"),
		label = ctx:s():w(labelWidth):text(ctx:type("sm")):weight("semibold"):fg(ctx:color(isKey and "buttonText" or "accent", alpha)):ellipsis()
	}
end

-- The same faces without a width, for asking the font manager how much a label's ink takes. The
-- text plugin measures the run it would draw, and the answer is cached by the style's slot, so a
-- frame asks again for a table lookup rather than a measurement.
---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function navMeasureStyle(ctx)
	return ctx:s():text(ctx:type("base")):weight("semibold")
end

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function brandMeasureStyle(ctx)
	return ctx:s("heading"):text(ctx:type("xl")):weight("bold")
end

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function countMeasureStyle(ctx)
	return ctx:s():text(ctx:type("xs")):weight("semibold")
end

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function createMeasureStyle(ctx)
	return ctx:s():text(ctx:type("sm")):weight("semibold")
end

--- How much room a label's ink takes: the font manager's answer once a window has one, and the
--- codepoint estimate before that.
---@param app beat.App
---@param value string
---@param style wonderland.StyleBuilder
---@param size number
---@param latin number
---@return number
local function inkWidth(app, value, style, size, latin)
	-- A box a fraction of a pixel short of its text ends it in an ellipsis.
	return math.ceil(measure.width(app, value, style) or measure.estimate(value, size, latin)) + 1
end

--- How far the rail is from its narrow form: 0 while it is collapsed, 1 at the width the settings
--- ask for. It is read from the width itself, so a row's inset follows the same eased steps as the
--- rail and an icon travels from the rail's middle to its left edge as the rail opens.
---@param side number
---@param collapsedWidth number
---@param expandedWidth number
---@return number
local function openShare(side, collapsedWidth, expandedWidth)
	local span = expandedWidth - collapsedWidth
	if span <= 0 then return 1 end
	local open = (side - collapsedWidth) / span
	if open < 0 then
		return 0
	elseif open > 1 then
		return 1
	end
	return open
end

--- A row's horizontal inset: the inset that centres its content in the narrow rail, the expanded
--- row's own inset, and the width's progress between the two. Whole pixels, because a style's
--- padding is an integer and a half one would only move the content half a pixel off centre.
---@param side number
---@param railPad number
---@param content number
---@param expanded number
---@param open number
---@return number
local function rowInset(side, railPad, content, expanded, open)
	local centred = math.floor((side - railPad * 2 - content) / 2)
	if centred < 0 then centred = 0 end
	return math.floor(centred + (expanded - centred) * open + 0.5)
end

---@param ctx beat.ui.Context
---@param side number
---@return wonderland.StyleBuilder
local function railStyle(ctx, side)
	return ctx:fill(sty():w(side):hrel(1.0):column():pad(0, ctx:px(16), 0, ctx:px(16)):gap(ctx:px(4)), "sidebar", true)
end

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function separatorStyle(ctx)
	return sty():h(1):bg(ctx:color("border"))
end

---@param ctx beat.ui.Context
---@param navHeight number
---@return wonderland.StyleBuilder
local function navAreaStyle(ctx, navHeight)
	return sty():column():h(navHeight):gap(ctx:px(2)):pad(ctx:px(10), 0, 0, 0)
end

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function spacerStyle(ctx)
	return sty():h(ctx:px(16))
end

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function headBoxStyle(ctx)
	return sty():column():h(ctx:px(28))
end

---@param ctx beat.ui.Context
---@param alpha number
---@return beat.components.chrome.SidebarHeaderStyles
local function headerStyles(ctx, alpha)
	return {
		row = sty():row():wrel(1.0):h(ctx:px(24)):align("center"):justify("space-between"),
		text = ctx:s():text(ctx:type("sm")):weight("semibold"):fg(ctx:color("text", alpha))
	}
end

---@param ctx beat.ui.Context
---@param listHeight number
---@param rowGap number
---@return wonderland.StyleBuilder
local function listBoxStyle(ctx, listHeight, rowGap)
	return sty():column():h(listHeight):gap(rowGap)
end

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function tooltipMeasureStyle(ctx)
	return ctx:s():text(ctx:type("sm")):weight("semibold")
end

---@param ctx beat.ui.Context
---@param boxWidth number
---@return wonderland.StyleBuilder
local function tooltipBoxStyle(ctx, boxWidth)
	return sty()
		:w(boxWidth):h(ctx:px(30)):row():align("center"):pad(0, ctx:px(8), 0, ctx:px(8)):radius(ctx:radius("sm", "menus"))
		:bg(ctx:color("elevated")):border(ctx:stroke("menus"), ctx:color("border")):shadow(0, ctx:px(4), ctx:px(14), "#00000099")
end

---@param ctx beat.ui.Context
---@param nameWidth number
---@return wonderland.StyleBuilder
local function tooltipNameStyle(ctx, nameWidth)
	return ctx:s():w(nameWidth):text(ctx:type("sm")):weight("semibold"):fg(ctx:color("text"))
end

--- The tooltip's arrow, pointing up at the row, filled with the panel's own colour.
---@param colour string
---@return fun(canvas: wonderland.Canvas)
local function tooltipArrowDraw(colour)
	return function(canvas) canvas:polygon({ 0, 0, canvas.width, 0, canvas.width / 2, canvas.height }, colour) end
end

---@class beat.components.chrome.SidebarArrowStyles
---@field style wonderland.StyleBuilder
---@field draw fun(canvas: wonderland.Canvas)

---@param ctx beat.ui.Context
---@return beat.components.chrome.SidebarArrowStyles
local function tooltipArrowStyles(ctx)
	return { style = sty():w(ctx:px(14)):h(ctx:px(7)), draw = tooltipArrowDraw(ctx:color("elevated")) }
end

---@param ctx beat.ui.Context
---@param wrapperX number
---@param wrapperY number
---@param artWidth number
---@param totalHeight number
---@return wonderland.StyleBuilder
local function tooltipWrapperStyle(ctx, wrapperX, wrapperY, artWidth, totalHeight)
	return sty():w(artWidth):h(totalHeight):offset(wrapperX, wrapperY):z(80):column():align("center")
end

--- The rail's width for this frame: the width the settings and the window ask for, eased while
--- the rail opens or closes. The grip's own dragging is not eased -- see the service -- and the
--- reduce-motion setting settles every transition at once.
---@param app beat.App
---@param windowWidth number
---@param now number?
---@return number
function sidebar.width(app, windowWidth, now)
	local target = metrics.sidebarWidth(app, windowWidth)
	return app.services.sidebar:width(target, metrics.isFolded(app, windowWidth), now or wonderland.time.now())
end

---@class beat.components.chrome.SidebarProps
---@field width number # The window's width
---@field height number # The room the rail has
---@field ui beat.ui.Context
---@field side number? # The rail's width this frame, when the shell has already asked

-- The rail's hit test and its resize grip are messages about where things are, which changes with
-- the window and the playlists, not with the frame. Wonderland is handed the same function every
-- frame and it reads the geometry the frame that drew the rail left here.
---@class beat.components.chrome.SidebarGeometry
---@field listTop number
---@field rowStep number
---@field rowHeight number
---@field artSize number
---@field artX number
---@field playlists beat.Playlist[]?
---@field nav beat.components.chrome.NavItem[]? # The rail's rows, until the registry's list changes
---@field navSource beat.NavEntry[]? # The registry's cached list the rows were built from
---@field recent beat.Playlist[]? # The playlists under the header, until the taxonomy changes
---@field recentTaxonomy beat.Taxonomy? # The taxonomy that list was asked of
---@field unnamed boolean[] # Which rows do not show the whole of their playlist's name, and so have a tooltip
---@field recentCount number? # How many it was asked for
---@field recentRevision number? # The taxonomy revision they were asked at
---@field hover (fun(x: number?, relY: number): beat.Message?)?
---@field resize (fun(size: number): beat.Message?)?

---@type table<beat.App, beat.components.chrome.SidebarGeometry>
local geometry = setmetatable({}, { __mode = "k" })

-- What one playlist's row in the rail is built from: the artwork's props, the children it hands
-- the row and the row's own props. The rail is built on every frame it draws, and only the
-- artwork, the count and the row's fill change, so the tables are written again rather than made.
---@class beat.components.chrome.PlaylistRow
---@field art beat.components.PlaylistArtProps? # Written before the row is built, then reused
---@field children wonderland.Element[]
---@field row beat.ui.ListRowProps? # The row's props, written again rather than made

---@type table<beat.Playlist, beat.components.chrome.PlaylistRow>
local playlistRows = setmetatable({}, { __mode = "k" })

---@param app beat.App
---@return beat.components.chrome.SidebarGeometry
local function stateOf(app)
	local state = geometry[app]
	if state == nil then
		state = { listTop = 0, rowStep = 1, rowHeight = 0, artSize = 0, artX = 0, unnamed = {} }
		geometry[app] = state
	end
	return state
end

--- The rail's rows: the built-in destinations then the plugin ones. The registry hands back its
--- cached list, so comparing that record says a registration was made or a plugin switched off;
--- between those, the same array is drawn and a frame builds no row.
---@param app beat.App
---@param state beat.components.chrome.SidebarGeometry
---@return beat.components.chrome.NavItem[]
local function navOf(app, state)
	local source = app.registry:nav()
	if state.navSource == source and state.nav ~= nil then return state.nav end

	local nav = {}
	for at = 1, #BUILTIN_NAV do nav[at] = BUILTIN_NAV[at] end
	for at = 1, #source do
		local entry = source[at]
		local item = pluginNav[entry]
		if item == nil then
			item = { route = entry.page, icon = entry.icon, label = entry.title, message = navMessage(entry) }
			pluginNav[entry] = item
		end
		nav[#nav + 1] = item
	end
	state.nav, state.navSource = nav, source
	return nav
end

--- The playlists the rail lists, kept until the taxonomy changes: the service's recent order is
--- sorted once per revision, but the list it hands back is a new array on every call, and a frame
--- asks once.
---@param app beat.App
---@param state beat.components.chrome.SidebarGeometry
---@param count number? # Default as many as there are without a skin
---@return beat.Playlist[]
local function recentPlaylists(app, state, count)
	count = count or RECENT_PLAYLISTS
	local taxonomy = app.services.collections.taxonomy
	if
		state.recent ~= nil
		and state.recentTaxonomy == taxonomy
		and state.recentRevision == taxonomy.revision
		and state.recentCount == count
	then
		return state.recent
	end

	local list = app.services.collections:recentPlaylists(count)
	state.recent, state.recentTaxonomy, state.recentRevision, state.recentCount = list, taxonomy, taxonomy.revision, count
	return list
end

---@param widget beat.Widget
---@return boolean
local function isPlaylists(widget) return widget.widget == "playlists" end

---@param app beat.App
---@param relY number
---@return beat.Message?
local function hoverMessage(app, relY)
	local state = stateOf(app)
	local listTop, rowStep, rowHeight = state.listTop, state.rowStep, state.rowHeight
	---@type beat.Playlist[]
	local playlists = state.playlists or {}
	local offset = relY - listTop
	---@type beat.SidebarHover?
	local hovered = nil
	if offset >= 0 then
		local index = math.floor(offset / rowStep) + 1
		local within = offset - (index - 1) * rowStep
		if index <= #playlists and within < rowHeight and state.unnamed[index] then
			local rowTop = listTop + (index - 1) * rowStep
			hovered = {
				id = playlists[index].id,
				y = rowTop + rowHeight / 2,
				-- The arrow meets the artwork's top edge, not the taller hover row around it.
				top = rowTop + (rowHeight - state.artSize) / 2,
				x = state.artX,
				height = state.artSize
			}
		end
	end

	-- A message is a frame: moving inside one row, or over anything that has no shortcut, asks for
	-- nothing when the tooltip is already in the state that movement means.
	local old = app.services.sidebar.hover
	if hovered == nil then return pointerOff(app) end
	if old ~= nil and old.id == hovered.id and old.y == hovered.y and old.top == hovered.top and old.x == hovered.x then
		return nil
	end
	---@type beat.HoverPlaylistMessage
	local message = {
		type = "hoverPlaylist",
		id = hovered.id,
		y = hovered.y,
		top = hovered.top,
		x = hovered.x,
		height = hovered.height
	}
	return message
end

--- The pointer handler of one app. Made here so the frame that draws the rail defines no function.
---@param app beat.App
---@return fun(x: number?, relY: number): beat.Message?
local function hoverHandler(app)
	return |_, relY| -> hoverMessage(app, tonumber(relY) or 0)
end

--- The resize handler of one app: it reads the theme's scale as it is when the grip is dragged.
---@param app beat.App
---@return fun(size: number): beat.Message?
local function resizeHandler(app)
	return function(size)
		local width, window = size / app.services.appearance.theme.scale, app.window
		local isIn = width < FOLD_AT
		-- It is narrow already, and maybe only because the window is.
		if isIn and window ~= nil and metrics.isFolded(app, window.width) then return nil end
		return { type = "sidebarWidth", width = width, isFolded = isIn }
	end
end

--- The two callbacks the rail hands wonderland, made once per app: one reads the frame's geometry,
--- the other the theme's scale as it is when the grip is dragged.
---@param app beat.App
---@return beat.components.chrome.SidebarGeometry
local function handlersOf(app)
	local state = stateOf(app)
	if state.hover == nil then
		state.hover, state.resize = hoverHandler(app), resizeHandler(app)
	end
	return state
end

local function ignoreMouseMove()
	return nil
end

-- The keys the rail's rows keep their press marks by: a row is named by what it opens rather than
-- by the place it has in the rail, so the mark of a tap stays on it while the page it opened slides
-- in. Made once per destination, so a frame of the rail allocates no key string.
---@type table<string, string>
local navKeys = {}
---@type table<number, string>
local playlistKeys = {}

---@param kind string
---@return string
local function navKey(kind)
	local key = navKeys[kind]
	if key == nil then
		key = "sidebar.nav." .. kind
		navKeys[kind] = key
	end
	return key
end

---@param id number
---@return string
local function playlistKey(id)
	local key = playlistKeys[id]
	if key == nil then
		key = "sidebar.playlist." .. id
		playlistKeys[id] = key
	end
	return key
end

-- The inputs of the rail the memo builder is making, written before it is called: the rail is
-- built on every frame of a scroll, and a builder function that read locals would be a closure
-- the trace compiler closes each time.
---@class beat.components.chrome.SidebarVersion
---@field rippleGeneration number
---@field app beat.App
---@field theme beat.Theme
---@field mix number
---@field assets wonderland.Assets?
---@field layout unknown
---@field width number
---@field height number
---@field side number
---@field pageKind string
---@field pageId number?
---@field navSource beat.NavEntry[]
---@field taxonomy beat.Taxonomy
---@field revision number
---@field library beat.Library?
---@field libraryVersion number?
---@field settingWidth number?
---@field collapsed boolean?
---@field settingsRevision number
---@field playlists beat.Playlist[]
---@field playlistCount number
---@field cellCount number
---@field ids number[]
---@field names string[]
---@field tracks beat.Track[][]
---@field cells unknown[]

---@class beat.components.chrome.SidebarBuild
---@field width number # The window's
---@field app beat.App
---@field ctx beat.ui.Context
---@field theme beat.Theme
---@field types beat.Theme.Types
---@field current beat.PageKey
---@field nav beat.components.chrome.NavItem[]
---@field side number
---@field open number
---@field height number
---@field playlists beat.Playlist[]
---@field playlistCount number # As many of them as are shown
---@field rowHeight number # A playlist's
---@field hasCreate boolean
---@field railPad number
---@field rowPad number
---@field inner number
---@field navIcon number
---@field navGap number
---@field navPad number
---@field navRoom number
---@field navRowHeight number
---@field navHeight number
local viewBuild = {} --[[@as beat.components.chrome.SidebarBuild]]

---@type beat.components.chrome.SidebarVersion?
local sidebarVersion
---@type beat.Track[][]
local playlistTracksScratch = {}
---@type unknown[]
local playlistCellsScratch = {}

--- The pages the app has, one under the other.
---@param nav beat.components.chrome.NavItem[]
---@param navHeight number
---@return wonderland.Element
local function buildNav(nav, navHeight)
	local app, ctx, theme, types = viewBuild.app, viewBuild.ctx, viewBuild.theme, viewBuild.types
	local current = viewBuild.current
	local open = viewBuild.open
	local navIcon, navGap, navPad, navRoom = viewBuild.navIcon, viewBuild.navGap, viewBuild.navPad, viewBuild.navRoom
	local baseInk = types.base
	local smallLatin = 0.52
	local navMeasure = cache.of(ctx, navMeasureStyle, "sidebarNavMeasure") --[[@as wonderland.StyleBuilder]]
	local navRowHeight = viewBuild.navRowHeight
	local navChildren = {}
	local navCount = #nav
	for at = 1, navCount do
		local item = nav[at]
		local route = item.route
		local active = current.kind == route.kind and (route.id == nil or current.id == route.id)
		local token = active and "text" or "muted"

		-- The glyph's props and the row's are kept with the item: the rail is built on every frame
		-- it is drawn, and only the colour, the geometry and the label's place in the row change.
		local iconProps = item.iconProps
		if iconProps == nil then
			iconProps = { name = item.icon, size = navIcon, colour = theme:color(token) }
			item.iconProps = iconProps
		end
		-- On a gradient the accent may be one of its own colors, so the icon is as the label is.
		iconProps.size, iconProps.colour = navIcon, active and theme.gradients?.current == nil ? (theme:color("accent")) : (theme:color(token))

		local rowChildren = item.rowChildren
		if rowChildren == nil then
			rowChildren = {}
			item.rowChildren = rowChildren
		end
		rowChildren[1] = ui.icon(ctx, iconProps)
		local used = 1
		local ink = inkWidth(app, item.label, navMeasure, baseInk, smallLatin)
		local room = navRoom - navIcon - navGap
		local alpha = labelAlpha(navRoom, navIcon + navGap + math.min(ink, theme:px(LONG)))
		if alpha > 0 then
			local labelStyle = cache.of(ctx, navLabelStyle, "sidebarNavLabel", token, alpha, math.min(room, ink)) --[[@as wonderland.StyleBuilder]]
			used = 2
			rowChildren[2] = text(item.label):style(labelStyle)
		end
		for index = used + 1, #rowChildren do rowChildren[index] = nil end

		local rowProps = item.rowProps
		if rowProps == nil then
			rowProps = { height = navRowHeight }
			item.rowProps = rowProps
		end
		rowProps.height, rowProps.gap, rowProps.padding = navRowHeight, navGap, navPad
		-- The narrow rail has no label and the glyph is centred in it; the wide one lays the
		-- row out from its left inset.
		rowProps.justify, rowProps.active, rowProps.key = open <= 0 and "center" or nil, active, navKey(route.kind)
		rowProps.onClick, rowProps.children = item.message, rowChildren
		navChildren[#navChildren + 1] = ui.listRow(ctx, rowProps)
	end

	local navArea = cache.of(ctx, navAreaStyle, "sidebarNavArea", navHeight) --[[@as wonderland.StyleBuilder]]
	return div():style(navArea):children(navChildren)
end

--- The app's name, which folds the sidebar in and out.
---@return wonderland.Element
local function buildBrand()
	local app, ctx, theme, types = viewBuild.app, viewBuild.ctx, viewBuild.theme, viewBuild.types
	local side, railPad, inner, open = viewBuild.side, viewBuild.railPad, viewBuild.inner, viewBuild.open
	local smallLatin = 0.52
	local brandMark = theme:px(22)
	local brandGap = theme:px(10)
	local brandPad = rowInset(side, railPad, brandMark, 0, open)
	local brandRoom = inner - brandPad * 2
	local brandChildren = { logo.view(app, { size = brandMark, colour = theme:color("accent") }) }
	local brandMeasure = cache.of(ctx, brandMeasureStyle, "sidebarBrandMeasure") --[[@as wonderland.StyleBuilder]]
	local brandInk = inkWidth(app, "beat", brandMeasure, types.xl, smallLatin)
	local brandAlpha = labelAlpha(brandRoom, brandMark + brandGap + brandInk)
	if brandAlpha > 0 then
		local width = math.min(brandRoom - brandMark - brandGap, brandInk)
		local brandText = cache.of(ctx, brandTextStyle, "sidebarBrandText", brandAlpha, width) --[[@as wonderland.StyleBuilder]]
		brandChildren[#brandChildren + 1] = text("beat"):style(brandText)
	end
	local brandStyle = cache.of(ctx, brandBoxStyle, "sidebarBrand", brandPad) --[[@as wonderland.StyleBuilder]]
	return ui.ripple(
		div():style(brandStyle):onClick(TOGGLE_SIDEBAR):children(brandChildren),
		"sidebar.brand",
		theme:color("text")
	)
end

--- What is over the playlists, and them with the button for a new one.
---@return wonderland.Element head
---@return wonderland.Element list
local function buildPlaylists()
	local app, ctx, theme, types = viewBuild.app, viewBuild.ctx, viewBuild.theme, viewBuild.types
	local current = viewBuild.current
	local state = stateOf(app)
	local side, open = viewBuild.side, viewBuild.open
	local collapsedWidth = theme:px(FOLDED)
	local railPad, rowPad, inner = viewBuild.railPad, viewBuild.rowPad, viewBuild.inner
	local smallInk = types.sm
	local smallLatin = 0.52
	local rowGap = theme:px(3)
	local playlists = viewBuild.playlists
	local rowHeight = viewBuild.rowHeight
	local expandedArt = math.min(theme:px(40), rowHeight - theme:px(8))
	local collapsedArt = math.min(expandedArt, collapsedWidth - railPad * 2 - theme:px(12))
	local artSize = math.floor(collapsedArt + (expandedArt - collapsedArt) * open + 0.5)
	local playGap = theme:px(10)
	local playPad = rowInset(side, railPad, artSize, rowPad, open)
	local playRoom = inner - playPad * 2
	local rows = {}
	local countMeasure = cache.of(ctx, countMeasureStyle, "sidebarCountMeasure") --[[@as wonderland.StyleBuilder]]

	local createMeasure = cache.of(ctx, createMeasureStyle, "sidebarCreateMeasure") --[[@as wonderland.StyleBuilder]]
	local unnamed = state.unnamed

	for at = 1, viewBuild.playlistCount do
		local playlist = assert(playlists[at])
		local kept = playlistRows[playlist]
		if kept == nil then
			kept = { children = {} }
			playlistRows[playlist] = kept
		end
		local tracks = PlaylistArt.tracks(app, playlist)
		local active = current.kind == "playlist" and current.id == playlist.id
		local artProps = kept.art
		if artProps == nil then
			artProps = { tracks = tracks, size = artSize, name = playlist.name, ui = ctx }
			kept.art = artProps
		end
		artProps.tracks, artProps.size, artProps.name, artProps.ui = tracks, artSize, playlist.name, ctx
		local rowChildren = kept.children
		rowChildren[1] = PlaylistArt.view(app, artProps)
		local used = 1
		-- The two lines come and go together, once there is room for the count and a name as long: a
		-- longer name is cut to the row, and the tooltip has the whole of it.
		local count = format.count(#tracks, "track")
		local countInk = inkWidth(app, count, countMeasure, types.xs, smallLatin)
		local nameInk = inkWidth(app, playlist.name, createMeasure, smallInk, smallLatin)
		local textRoom = playRoom - artSize - playGap
		local alpha = labelAlpha(playRoom, artSize + playGap + countInk)
		if alpha > 0 then
			local nameStyle = cache.of(ctx, playlistNameStyle, "sidebarPlaylistName", alpha, textRoom) --[[@as wonderland.StyleBuilder]]
			local countStyle = cache.of(ctx, countTextStyle, "sidebarCount", alpha, textRoom) --[[@as wonderland.StyleBuilder]]
			local textStyle = cache.of(ctx, playlistTextStyle, "sidebarPlaylistText", textRoom, rowHeight) --[[@as wonderland.StyleBuilder]]
			used = 2
			rowChildren[2] = div():style(textStyle):children(text(playlist.name):style(nameStyle), text(count):style(countStyle))
		end
		unnamed[at] = alpha <= 0 or nameInk > textRoom
		for index = used + 1, #rowChildren do rowChildren[index] = nil end

		local rowProps = kept.row
		if rowProps == nil then
			rowProps = { height = rowHeight }
			kept.row = rowProps
		end
		rowProps.height, rowProps.gap = rowHeight, playGap
		-- The same inset as the navigation and create rows: the artwork lines up with
		-- their icons instead of sitting flush against the rail's own padding.
		rowProps.padding, rowProps.active = playPad, active
		rowProps.key, rowProps.onClick, rowProps.children = playlistKey(playlist.id), playlistMessage(playlist), rowChildren
		local row = ui.listRow(ctx, rowProps)
		-- A tag's automatic playlist is removed with its tag rather than from its row.
		if playlist.autoTagId == nil then row:onContextMenu(playlistMenu(playlist)) end
		rows[#rows + 1] = row
	end

	if viewBuild.hasCreate then
		-- The create row's geometry is the playlist rows' height and artwork, so the two read as one
		-- list: one record of builders per size and label opacity the rail comes to.
		local createInk = inkWidth(app, "New playlist", createMeasure, types.sm, smallLatin)
		local createAlpha = labelAlpha(playRoom, artSize + playGap + math.min(createInk, theme:px(LONG)))
		local createWidth = math.min(playRoom - artSize - playGap, createInk)
		local createSet = cache.of(
			ctx,
			createStyles,
			"sidebarCreate",
			rowHeight,
			artSize,
			createAlpha,
			playPad,
			math.max(0, createWidth)
		) --[[@as beat.components.chrome.SidebarCreateStyles]]

		local createChildren = {
			div()
				:style(createSet.iconBox)
				:children(iconGlyph(ctx, "add", theme:px(18), theme:color(theme:edge("buttons") ~= nil and "buttonText" or "accent")))
		}
		if createAlpha > 0 then createChildren[#createChildren + 1] = text("New playlist"):style(createSet.label) end
		local create = ui.ripple(
			div():style(createSet.base):hover(createSet.hover):onClick(NEW_PLAYLIST):children(createChildren),
			"sidebar.create",
			theme:color("text"),
			theme:edge("buttons")
		)
		rows[#rows + 1] = create
	end

	local listHeight = #rows * rowHeight + math.max(0, #rows - 1) * rowGap

	local head = cache.of(ctx, headBoxStyle, "sidebarHead") --[[@as wonderland.StyleBuilder]]
	-- The heading's run: the rail's own inset on both sides, then the ink.
	local headerAlpha = labelAlpha(inner, measure.estimate("Playlists", smallInk, smallLatin))
	local headers = cache.of(ctx, headerStyles, "sidebarHeader", headerAlpha) --[[@as beat.components.chrome.SidebarHeaderStyles]]
	local header = div():style(headers.row)
	if headerAlpha > 0 then header:children({ text("Playlists"):style(headers.text) }) end
	local listBox = cache.of(ctx, listBoxStyle, "sidebarList", listHeight, rowGap) --[[@as wonderland.StyleBuilder]]
	return div():style(head):children({ header }), div():style(listBox):children(rows)
end

---@return wonderland.Element
local function buildSidebar()
	local app, ctx, theme = viewBuild.app, viewBuild.ctx, viewBuild.theme
	local handlerState = handlersOf(app)
	-- The rail and the dividers are one size per theme: the width the rail is the only thing that
	-- changes with the window.
	local rail = cache.of(ctx, railStyle, "sidebarRoot", viewBuild.side) --[[@as wonderland.StyleBuilder]]
	local separator = cache.of(ctx, separatorStyle, "sidebarSeparator") --[[@as wonderland.StyleBuilder]]
	local spacer = cache.of(ctx, spacerStyle, "sidebarSpacer") --[[@as wonderland.StyleBuilder]]
	local brand = buildBrand()
	local nav = buildNav(viewBuild.nav, viewBuild.navHeight)
	local head, list = buildPlaylists()
	return ui.edge(div():style(rail), ctx:edge("sidebar"))
		:resize(
			{ edge = "right", min = theme:px(FOLDED), max = theme:px(360), grab = theme:px(5), onchange = handlerState.resize }
		):onMouseMove(handlerState.hover)
		:children({ brand, div():style(separator), nav, div():style(separator), div():style(spacer), head, list })
end

-- Where a skin has put things of its own in the sidebar.

---@type beat.components.chrome.NavItem
local SETTINGS_ITEM = { route = { kind = "settings" }, icon = "settings", label = "Settings", message = { type = "navigate", page = { kind = "settings" } } }

---@type table<beat.Widget, { source: beat.components.chrome.NavItem[], pages: string[]?, list: beat.components.chrome.NavItem[] }>
local chosenPages = setmetatable({}, { __mode = "k" })

--- What each page is known by in a skin.
---@param item beat.components.chrome.NavItem
---@return string
local function pageName(item) return item.route.kind end

--- The pages a widget has links to: every one there is, unless it says which.
---@param app beat.App
---@param widget beat.Widget
---@return beat.components.chrome.NavItem[]
local function pagesOf(app, widget)
	local nav = navOf(app, stateOf(app))
	if widget.pages == nil then return nav end
	local kept = chosenPages[widget]
	if kept ~= nil and kept.source == nav and kept.pages == widget.pages then return kept.list end
	local list = {} ---@type beat.components.chrome.NavItem[]
	for _, name in ipairs(widget.pages) do
		if name == "settings" then list[#list + 1] = SETTINGS_ITEM end
		for _, item in ipairs(nav) do
			if pageName(item) == name then list[#list + 1] = item end
		end
	end
	chosenPages[widget] = { source = nav, pages = widget.pages, list = list }
	return list
end

--- Every page a link can go to, by what a skin calls it, and what the app does.
---@param app beat.App
---@return { name: string, label: string }[]
function sidebar.pages(app)
	local list = {} ---@type { name: string, label: string }[]
	for at, item in ipairs(navOf(app, stateOf(app))) do list[at] = { name = pageName(item), label = item.label } end
	list[#list + 1] = { name = "settings", label = "Settings" }
	return list
end

--- Where a skin has everything in the sidebar.
---@param app beat.App
---@param side number
---@param height number
---@param layout beat.PlayerBarLayout
---@return beat.BarPlaces
function sidebar.places(app, side, height, layout)
	local wanted = widgets.first(layout, isPlaylists)
	local count = wanted ~= nil and #recentPlaylists(app, stateOf(app), wanted.count) or 0
	return places.column(app.services.appearance.theme, side, height, layout, { links = |widget| -> #pagesOf(app, widget), playlists = count })
end

--- The same, kept for as long as it is right.
---@param app beat.App
---@param side number
---@param height number
---@param layout beat.PlayerBarLayout
---@return beat.BarPlaces
local function keptPlaces(app, side, height, layout)
	local cached = app.services.appearance.theme:cache()
	local nav, revision = navOf(app, stateOf(app)), app.services.collections.taxonomy.revision
	local kept = cached.sidebarPlaces --[[@as { side: number, height: number, nav: unknown, revision: number, placed: beat.BarPlaces, hasSettings: boolean }?]]
	if kept == nil or kept.side ~= side or kept.height ~= height or kept.nav ~= nav or kept.revision ~= revision then
		kept = { side = side, height = height, nav = nav, revision = revision, placed = sidebar.places(app, side, height, layout), hasSettings = false }
		kept.hasSettings = widgets.canReachSettings(kept.placed.list, side, height)
		cached.sidebarPlaces = kept
	end
	return kept.placed
end

--- Whether the settings can be gone to from here, as it was last drawn.
---@param app beat.App
---@return boolean
function sidebar.hasSettings(app)
	local theme = app.services.appearance.theme
	return theme.sidebarLayout ~= nil and (theme:cache().sidebarPlaces --[[@as { hasSettings: boolean }?]])?.hasSettings == true
end

---@param ctx beat.ui.Context
---@param side number
---@return wonderland.StyleBuilder
local function ownRailStyle(ctx, side) return ctx:fill(sty():w(side):hrel(1.0), "sidebar", true) end

---@param ctx beat.ui.Context
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function pieceStyle(ctx, width, height) return sty():column():w(width):h(height):gap(ctx:px(4)) end

---@param ctx beat.ui.Context
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function dividerStyle(ctx, width, height) return sty():w(width):h(height):bg(ctx:color("border")) end

playerBar.draws("divider", function(_, ctx, place) return div():style(cache.of(ctx, dividerStyle, "widgetDivider", place.width, place.height) --[[@as wonderland.StyleBuilder]]) end)

playerBar.draws("logo", function(app, ctx, place, key)
	local version = sidebarVersion
	if place.isColumn and version ~= nil then
		return div():style(cache.of(ctx, pieceStyle, "widgetPiece", place.width, place.height) --[[@as wonderland.StyleBuilder]]):children(memo(key, version, buildBrand))
	end
	local theme = app.services.appearance.theme
	local size, gap = theme:px(22), theme:px(10)
	local parts = { logo.view(app, { size = size, colour = theme:color("accent") }) }
	-- All of the name or none of it.
	local ink = inkWidth(app, "beat", cache.of(ctx, brandMeasureStyle, "sidebarBrandMeasure") --[[@as wonderland.StyleBuilder]], theme:type("xl"), 0.52)
	if place.width >= size + gap + ink then parts[2] = text("beat"):style(cache.of(ctx, brandTextStyle, "sidebarBrandText", 1, place.width - size - gap) --[[@as wonderland.StyleBuilder]]) end
	return div():style(sty():row():w(place.width):h(place.height):gap(gap):align("center")):onClick(GO_HOME):children(parts)
end)

-- Between links without boxes, as wide as their names are.
local PLAIN_GAP, PLAIN_ICON = 28, 16

---@param app beat.App
---@param theme beat.Theme
---@param widget beat.Widget
---@return number[]
---@return number
local function plainWidths(app, theme, widget)
	local widths, sum = {}, 0 ---@type number[], number
	for at, item in ipairs(pagesOf(app, widget)) do
		local said = widget.capitals and item.label:upper() or item.label
		-- As wide as it is in bold, so that nothing moves when it is the one that is open.
		local ink = math.ceil(measure.width(app, said, theme:s():text(theme:type("base")):weight("bold")) or measure.estimate(said, theme:type("base"), widget.capitals and 0.68 or 0.56))
		widths[at] = (widget.labels ~= false and ink or 0) + (widget.icons ~= false and theme:px(PLAIN_ICON + 6) or 0) + theme:px(widget.gap or PLAIN_GAP)
		if type(widget.width) == "number" then widths[at] = theme:px(widget.width --[[@as number]]) end
		sum = sum + widths[at]
	end
	return widths, sum
end

places.linkWidths = plainWidths

playerBar.draws("links", function(app, ctx, place, key)
	local version = sidebarVersion
	local list = pagesOf(app, place.widget)
	if place.isColumn and version ~= nil then
		return div():style(cache.of(ctx, pieceStyle, "widgetPiece", place.width, place.height) --[[@as wonderland.StyleBuilder]]):children(memo(key, version, function() return buildNav(list, place.height) end))
	end
	-- Beside each other, as tabs are.
	local theme, current = app.services.appearance.theme, app.navigator.page
	local gap, iconSize = theme:px(2), theme:px(18)
	if place.widget.isPlain then
		local rows, widget = {}, place.widget ---@type wonderland.Element[], beat.Widget
		local widths = plainWidths(app, theme, widget)
		for at, item in ipairs(list) do
			local isOn = current.kind == item.route.kind and (item.route.id == nil or current.id == item.route.id)
			local children = {} ---@type wonderland.Element[]
			if widget.icons ~= false then children[1] = ui.icon(ctx, { name = item.icon, size = theme:px(PLAIN_ICON), colour = theme:color(isOn and "text" or "muted") }) end
			if widget.labels ~= false then
				children[#children + 1] = text(widget.capitals and item.label:upper() or item.label):style(
					theme:s():text(theme:type("base")):weight(isOn and "bold" or "regular"):fg(theme:color("text", isOn and 1 or 0.86)))
			end
			rows[at] = div():style(sty():row():w(assert(widths[at])):h(place.height):gap(theme:px(6)):align("center"):justify("center")):hover(sty():row():w(assert(widths[at])):h(place.height):gap(theme:px(6)):align("center"):justify("center"):bg(theme:color("text", 0.06)))
				:onClick(item.message):children(children)
		end
		return div():style(sty():row():w(place.width):h(place.height)):children(rows)
	end
	-- There are as many as there is room made for: a plugin's page is in it when the skin says so.
	local count = math.min(#list, place.widget.pages ~= nil and #place.widget.pages or 3)
	local width = math.floor((place.width - gap * (count - 1)) / math.max(1, count))
	local rows = {} ---@type wonderland.Element[]
	for at = 1, count do
		local item = assert(list[at])
		local isOn = current.kind == item.route.kind and (item.route.id == nil or current.id == item.route.id)
		local children = { ui.icon(ctx, { name = item.icon, size = iconSize, colour = theme:color(isOn and theme.gradients.current == nil and "accent" or isOn and "text" or "muted") }) }
		local hasLabel = place.widget.labels ~= false
		if hasLabel then
			children[2] = text(place.widget.capitals and item.label:upper() or item.label):style(theme:s():w(width - iconSize - theme:px(26)):text(theme:type("sm")):weight("semibold"):fg(theme:color(isOn and "text" or "muted")):ellipsis())
		end
		rows[at] = ui.listRow(ctx, {
			height = place.height, width = width, gap = theme:px(6), padding = hasLabel and theme:px(10) or 0, justify = not hasLabel and "center" or nil,
			active = isOn, key = key .. "." .. at, onClick = item.message, children = children
		})
	end
	return div():style(sty():row():w(place.width):h(place.height):gap(gap)):children(rows)
end)

playerBar.draws("playlists", function(_, ctx, place, key)
	local version = sidebarVersion
	if version == nil then return nil end
	return memo(key, version, function()
		local head, list = buildPlaylists()
		local box = div():style(cache.of(ctx, pieceStyle, "widgetPiece", place.width, place.height) --[[@as wonderland.StyleBuilder]])
		if place.widget.heading ~= false then box:children(head) end
		return box:children(list)
	end)
end)

--- The sidebar with what a skin puts in it.
---@param placed beat.BarPlaces
---@return wonderland.Element
local function laidOut(placed)
	local app, ctx, theme = viewBuild.app, viewBuild.ctx, viewBuild.theme
	local handlerState = handlersOf(app)
	local box = cache.of(ctx, ownRailStyle, "sidebarOwnRoot", viewBuild.side) --[[@as wonderland.StyleBuilder]]
	local rail = ui.edge(div():style(box), ctx:edge("sidebar")):onMouseMove(handlerState.hover)
	if not metrics.isFixed(theme, viewBuild.width) then rail:resize({ edge = "right", min = theme:px(FOLDED), max = theme:px(360), grab = theme:px(5), onchange = handlerState.resize }) end
	playerBar.widgets(app, ctx, "sidebarLayout", placed, viewBuild.side, rail)
	return rail
end

---@param app beat.App
---@param props beat.components.chrome.SidebarProps
---@return wonderland.Element
function sidebar.view(app, props)
	local width, height = props.width, props.height
	local ctx = props.ui
	local theme = app.services.appearance.theme
	local types = theme.types
	-- The rail is sized once for both this view and the shell's content box: the caller passes the
	-- width it already asked for so the two cannot land on either side of an animation step.
	local side = props.side or sidebar.width(app, width)
	local current = app.navigator.page
	local state = stateOf(app)
	local settings = app.services.settings
	local values = settings.values
	local library = app.services.library.current
	local taxonomy = app.services.collections.taxonomy

	-- The rail's rows: the app's own three and the plugin destinations, rebuilt only when the
	-- registry's list changes rather than on every frame it draws them.
	local nav = navOf(app, state)
	local navSource = assert(state.navSource)

	-- The rail's own inset and the width it has to draw in. `open` is how far it is from the narrow
	-- form, read from the width the animation is already at, so every row's inset moves with the
	-- same eased steps as the rail itself.
	local layout = theme.sidebarLayout
	local placed = layout ~= nil and keptPlaces(app, side, height, layout) or nil
	local listPlace ---@type beat.BarPlace?
	for _, place in ipairs(placed ~= nil and placed.list or {}) do
		if place.widget.widget == "playlists" then listPlace = place end
	end
	local railPad = theme:px(layout?.padding or 16)
	local rowPad = theme:px(10)
	local collapsedWidth = theme:px(FOLDED)
	local expandedWidth = theme:px(theme.sidebar)
	if expandedWidth <= collapsedWidth then expandedWidth = collapsedWidth + 1 end
	local open = openShare(side, collapsedWidth, expandedWidth)
	local inner = side - railPad * 2

	local navIcon = theme:px(19)
	local navGap = theme:px(12)
	local navPad = rowInset(side, railPad, navIcon, rowPad, open)
	local navRoom = inner - navPad * 2
	local navRowHeight = theme:space(42)
	local navHeight = navRowHeight * #nav + math.max(0, #nav - 1) * theme:px(2) + theme:px(20)

	local rowGap = theme:px(3)
	local sectionGap = theme:px(4)
	local playlists = placed == nil and recentPlaylists(app, state) or listPlace ~= nil and recentPlaylists(app, state, listPlace.widget.count) or NONE
	local hasCreate = listPlace == nil or listPlace.widget.create ~= false and (listPlace.rows or 0) > 0
	local playlistCount = #playlists
	-- A sidebar that is low has fewer than there are.
	if listPlace ~= nil then playlistCount = math.max(0, math.min(playlistCount, (listPlace.rows or 0) - (hasCreate and 1 or 0))) end
	local rowCount = playlistCount + 1
	local headerHeight = theme:px(24)
	-- The sidebar gaps and the header are style values, so the hover hit test can be the rows'
	-- own geometry without asking the layout that has not run yet. The header keeps its room even
	-- while its label is hidden, so a label fading in does not move the rows under it.
	local sectionTop = theme:px(52) + theme:px(1) + theme:px(16) + theme:px(1) + navHeight + theme:px(4) * 5
	local sectionInset = headerHeight + sectionGap
	local available = height - sectionTop - sectionInset
	local baseRowHeight = theme:space(52)
	local rowHeight = math.min(
		baseRowHeight,
		math.max(theme:px(36), math.floor((available - (rowCount - 1) * rowGap) / rowCount))
	)
	if listPlace ~= nil then rowHeight = assert(listPlace.rowHeight) end
	-- The expanded rail's artwork, and the smaller square the narrow rail has room for: its hover box
	-- is 44 px wide there, so the art keeps the same 6 px of background around it that a navigation
	-- row's glyph has. Between the two forms it grows with the rail's own eased progress, a whole
	-- pixel at a time, so a frame asks for one of a handful of artwork sizes.
	local expandedArt = math.min(theme:px(40), rowHeight - theme:px(8))
	local collapsedArt = math.min(expandedArt, collapsedWidth - railPad * 2 - theme:px(12))
	local artSize = math.floor(collapsedArt + (expandedArt - collapsedArt) * open + 0.5)
	local playGap = theme:px(10)
	local playPad = rowInset(side, railPad, artSize, rowPad, open)
	local playRoom = inner - playPad * 2
	local rowStep = rowHeight + rowGap
	local listTop = sectionTop + sectionInset
	if listPlace ~= nil then listTop = listPlace.y + (listPlace.widget.heading ~= false and theme:px(32) or 0) end

	-- The playlist mosaics' covers are asked for here, outside the memo, every frame: the cover
	-- service marks what was asked for as on screen and releases the rest on sweep. The albums
	-- and assets each cell is built from are part of the version, so a finished decode or a
	-- changed playlist redraws the rail.
	local cellCount = 0
	local covers = app.services.covers
	for at = 1, playlistCount do
		local playlist = assert(playlists[at])
		local tracks = PlaylistArt.tracks(app, playlist)
		playlistTracksScratch[at] = tracks
		local picked = PlaylistArt.mosaicTracks(tracks)
		local count = #picked
		if count <= 1 then
			local track = picked[1]
			local album = track ~= nil and library ~= nil ? (library:album(track.albumId)) : nil
			local asset = album ~= nil ? (covers:request(album, artSize)) : nil
			local base = cellCount * 3
			playlistCellsScratch[base + 1] = album
			playlistCellsScratch[base + 2] = album ~= nil and album.title or nil
			playlistCellsScratch[base + 3] = asset
			cellCount += 1
		else
			local gap = math.max(1, math.floor(artSize * 0.02))
			local cellSize = math.floor((artSize - gap) / 2)
			for slot = 1, 4 do
				local track = picked[slot]
				local album = track ~= nil and library ~= nil ? (library:album(track.albumId)) : nil
				local asset = album ~= nil ? (covers:request(album, cellSize)) : nil
				local base = cellCount * 3
				playlistCellsScratch[base + 1] = album
				playlistCellsScratch[base + 2] = album ~= nil and album.title or nil
				playlistCellsScratch[base + 3] = asset
				cellCount += 1
			end
		end
	end

	local handlerState = handlersOf(app)
	handlerState.listTop, handlerState.rowStep, handlerState.rowHeight = listTop, rowStep, rowHeight
	handlerState.playlists, handlerState.artSize = playlists, artSize
	for at = playlistCount + 1, #handlerState.unnamed do handlerState.unnamed[at] = nil end
	handlerState.artX = railPad + playPad + artSize / 2

	local version = sidebarVersion
	local mix = theme.mix
	local libraryVersion = library ~= nil and library.version or nil
	local rippleGeneration = ripple.generation
	local same = version ~= nil
		and version.rippleGeneration == rippleGeneration
		and version.app == app
		and version.theme == theme
		and version.mix == mix
		and version.assets == app.assets
		and version.layout == app.layoutPlugin
		and version.width == width
		and version.height == height
		and version.side == side
		and version.pageKind == current.kind
		and version.pageId == current.id
		and version.navSource == navSource
		and version.taxonomy == taxonomy
		and version.revision == taxonomy.revision
		and version.library == library
		and version.libraryVersion == libraryVersion
		and version.settingWidth == theme.sidebar
		and version.collapsed == values.sidebarCollapsed
		and version.settingsRevision == settings.revision
		and version.playlists == playlists
		and version.playlistCount == playlistCount
		and version.cellCount == cellCount
	if same then
		local ids, names, tracks, cells = version.ids, version.names, version.tracks, version.cells
		for at = 1, playlistCount do
			local playlist = assert(playlists[at])
			if ids[at] ~= playlist.id or names[at] ~= playlist.name or tracks[at] ~= playlistTracksScratch[at] then
				same = false
				break
			end
		end
		if same then
			local cellsLength = cellCount * 3
			for at = 1, cellsLength do
				if cells[at] ~= playlistCellsScratch[at] then
					same = false
					break
				end
			end
		end
	end
	if not same then
		local ids, names, tracks, cells = {}, {}, {}, {}
		for at = 1, playlistCount do
			local playlist = assert(playlists[at])
			ids[at], names[at], tracks[at] = playlist.id, playlist.name, playlistTracksScratch[at]
		end
		local cellsLength = cellCount * 3
		for at = 1, cellsLength do cells[at] = playlistCellsScratch[at] end
		version = {
			rippleGeneration = rippleGeneration,
			app = app,
			theme = theme,
			mix = mix,
			assets = app.assets,
			layout = app.layoutPlugin,
			width = width,
			height = height,
			side = side,
			pageKind = current.kind,
			pageId = current.id,
			navSource = navSource,
			taxonomy = taxonomy,
			revision = taxonomy.revision,
			library = library,
			libraryVersion = libraryVersion,
			settingWidth = theme.sidebar,
			collapsed = values.sidebarCollapsed,
			settingsRevision = settings.revision,
			playlists = playlists,
			playlistCount = playlistCount,
			cellCount = cellCount,
			ids = ids,
			names = names,
			tracks = tracks,
			cells = cells
		}
		sidebarVersion = version
	end

	viewBuild.app, viewBuild.ctx, viewBuild.theme, viewBuild.types = app, ctx, theme, types
	viewBuild.current, viewBuild.nav = current, nav
	viewBuild.side, viewBuild.open, viewBuild.height, viewBuild.width = side, open, height, width
	viewBuild.railPad, viewBuild.rowPad, viewBuild.inner = railPad, rowPad, inner
	viewBuild.navIcon, viewBuild.navGap, viewBuild.navPad, viewBuild.navRoom = navIcon, navGap, navPad, navRoom
	viewBuild.navRowHeight, viewBuild.navHeight = navRowHeight, navHeight

	viewBuild.playlists, viewBuild.playlistCount, viewBuild.rowHeight, viewBuild.hasCreate = playlists, playlistCount, rowHeight, hasCreate

	if placed ~= nil then return laidOut(placed) end
	return memo("sidebar", version, buildSidebar)
end

--- The name of a sidebar playlist whose row has no room for it. It is drawn over the page rather
--- than inside the narrow sidebar, and clamped so the last row's label stays on screen.
---@class beat.components.chrome.SidebarTooltipProps
---@field width number # The window's width
---@field height number # The window's height
---@field ui beat.ui.Context

---@param app beat.App
---@param props beat.components.chrome.SidebarTooltipProps
---@return wonderland.Element?
function sidebar.tooltip(app, props)
	local width = props.width
	local hover = app.services.sidebar.hover
	if hover == nil or app.services.collections.taxonomy == nil then return nil end
	local playlist = app.services.collections.taxonomy:playlist(hover.id)
	if playlist == nil then return nil end

	local theme = app.services.appearance.theme
	local ctx = props.ui
	local pad = theme:px(8)
	local nameStyle = cache.of(ctx, tooltipMeasureStyle, "sidebarTooltipMeasure") --[[@as wonderland.StyleBuilder]]
	local measured = measure.width(app, playlist.name, nameStyle)
	local fallback = measure.estimate(playlist.name, theme:type("sm"), 0.45)
	local border = theme:px(1)
	local nameWidth = math.min(theme:px(180), math.max(theme:px(8), math.ceil(measured or fallback)))
	local boxWidth = nameWidth + pad * 2 + border * 2
	local arrowHeight = theme:px(7)
	local totalHeight = theme:px(30) + arrowHeight
	local artWidth = hover.height or theme:px(40)
	local centre = hover.x or (metrics.sidebarWidth(app, width) / 2)
	local wrapperX = centre - artWidth / 2
	local rowTop = hover.top or (hover.y - (hover.height or theme:px(52)) / 2)
	local wrapperY = math.max(theme:px(8), metrics.overSides(app, width) + rowTop - totalHeight)

	-- The box is as wide as the run Wonderland measured, so emoji and other wide glyphs keep
	-- their own padding rather than being sized by a byte count.
	local box = cache.of(ctx, tooltipBoxStyle, "sidebarTooltipBox", boxWidth) --[[@as wonderland.StyleBuilder]]
	local nameTextStyle = cache.of(ctx, tooltipNameStyle, "sidebarTooltipName", nameWidth) --[[@as wonderland.StyleBuilder]]
	local arrowStyles = cache.of(ctx, tooltipArrowStyles, "sidebarTooltipArrow") --[[@as beat.components.chrome.SidebarArrowStyles]]
	local arrow = div():style(arrowStyles.style):canvas(arrowStyles.draw)
	local wrapperStyle = cache.of(
		ctx,
		tooltipWrapperStyle,
		"sidebarTooltipWrapper",
		wrapperX,
		wrapperY,
		artWidth,
		totalHeight
	)
	--[[@as wonderland.StyleBuilder]]

	return div()
		:style(wrapperStyle):onMouseMove(ignoreMouseMove)
		:children({ div():style(box):children({ text(playlist.name):style(nameTextStyle) }), arrow })
end

return sidebar
