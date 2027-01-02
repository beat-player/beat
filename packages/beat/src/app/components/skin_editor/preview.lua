-- The app as it looks, small, for the middle of the skin editor. It is the app itself, laid out for a window of the same
-- shape in a theme whose sizes are all that much smaller, so what is seen there is what there will be.
local Theme = require("beat.app.services.appearance.theme")
local metrics = require("beat.app.components.helpers.metrics")
local places = require("beat.app.components.chrome.bar_places")
local pageLayout = require("beat.app.components.page_layout")
local widgets = require("beat.app.services.appearance.widgets")
local Smart = require("beat.app.services.collections.smart")

local preview = {}

---@class beat.components.SkinPreview
---@field page beat.PageInstance # What the app is on in it
---@field window wonderland.RenderWindow? # As the app is told of it
---@field of beat.Theme? # What the small one was made from, and how much smaller
---@field theme beat.Theme?
---@field factor number?
---@field shown beat.SkinLayouts? # What it was last drawn with
---@field context table? # The app's own, for this window
---@field offsets table<string, number> # Where things are scrolled to in it
---@field limits table<string, number>
---@field key string? # What its page is scrolled by
---@field player beat.OverlayInstance? # What the full player keeps in it

--- A part of the window that has widgets, in the small window.
---@class beat.components.SkinArea
---@field name beat.WidgetArea
---@field x number
---@field y number
---@field width number
---@field height number

-- What is playing there when nothing is and there is nothing to play.
---@type beat.Track
local SAMPLE = {
	id = -2, title = "Song title", artist = "Artist", album = "Album", path = "", albumId = -1, duration = 215, artistId = -1, albumArtist = "Artist", disc = 1, format = "",
	sampleRate = 0, channels = 0, modified = 0, size = 0, hasPicture = false
}

-- The sidebar there is as wide as it is to be: it is never folded in, and does not slide.
local STILL = { width = function(_, target) return math.floor(target + 0.5) end }

---@param app beat.App
---@return beat.components.SkinPreview
function preview.new(app)
	return { page = app.navigator:pageFor({ kind = "home" }), offsets = {}, limits = {} }
end

--- The pages a skin can say something of: beat's own, the full player, and those of plugins that can be gone to.
---@param app beat.App
---@return { label: string, kind: string }[]
function preview.pages(app)
	local list = { { label = "Home", kind = "home" }, { label = "Library", kind = "library" }, { label = "Playlists", kind = "playlists" } } ---@type { label: string, kind: string }[]
	local library = app.services.library.current
	if library?.albums?.[1] ~= nil then list[#list + 1] = { label = "Album", kind = "album" } end
	if library?.artists?.[1] ~= nil then list[#list + 1] = { label = "Artist", kind = "artist" } end
	list[#list + 1] = { label = "Playlist", kind = "playlist" }
	list[#list + 1] = { label = "Search", kind = "search" }
	list[#list + 1] = { label = "Player", kind = "player" }
	for _, entry in ipairs(app.registry:nav()) do
		local kind = entry.page.kind
		local isNew = widgets.canArrange(kind)
		for _, known in ipairs(list) do isNew = isNew and known.kind ~= kind end
		if isNew then list[#list + 1] = { label = entry.title, kind = kind } end
	end
	return list
end

---@param app beat.App
---@param state beat.components.SkinPreview
---@param kind string
function preview.show(app, state, kind)
	if state.page.kind == kind then return end
	if kind == "player" then
		state.page = { kind = kind, state = {} }
		return
	end
	-- One of an album or an artist is of the first there is.
	local library = app.services.library.current
	local id = kind == "album" and library?.albums?.[1]?.id or kind == "artist" and library?.artists?.[1]?.id or kind == "playlist" and (app.services.collections.taxonomy.playlists[1] or assert(Smart.all()[1])).id or nil
	local route = { kind = kind, id = id } ---@type unknown
	state.page = app.navigator:pageFor(route --[[@as beat.Route]])
end

--- Scrolls the page in it.
---@param app beat.App
---@param state beat.components.SkinPreview
---@param by number
function preview.scroll(app, state, by)
	local key = state.key
	if key == nil then return end
	state.offsets[key] = math.max(0, math.min(state.limits[key] or 0, (state.offsets[key] or 0) + by * app.services.appearance.theme:px(60)))
end

---@param app beat.App
---@param width number
---@param height number
---@param layouts beat.SkinLayouts
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@return beat.components.SkinArea[] areas
---@return beat.BarSpot[] spots # Everything in all of them, from the window's own corner
local function placesOf(app, width, height, layouts, page, window)
	local sidebar, topbar = require("beat.app.components.chrome.sidebar"), require("beat.app.components.chrome.topbar")
	local theme = app.services.appearance.theme
	local side = metrics.sidebarWidth(app, width)
	local bottom = metrics.bottomHeight(app, width)
	local pageHeight = height - bottom
	local areas = {} ---@type beat.components.SkinArea[]
	local spots = {} ---@type beat.BarSpot[]
	---@param name beat.WidgetArea
	---@param x number
	---@param y number
	---@param own number
	---@param placed beat.BarPlaces
	local function part(name, x, y, own, placed)
		areas[#areas + 1] = { name = name, x = x, y = y, width = own, height = placed.height }
		for _, spot in ipairs(placed.spots) do
			spot.area, spot.x, spot.y = name, spot.x + x, spot.y + y
			spots[#spots + 1] = spot
		end
	end
	local area = "page:" .. page.kind
	local layout = layouts[area] --[[@as beat.PlayerBarLayout?]]
	---@param x number
	---@param y number
	---@param own number
	---@param tall number
	---@param placed beat.BarPlaces
	---@param scrolled number
	local function onPage(x, y, own, tall, placed, scrolled)
		areas[#areas + 1] = { name = area, x = x, y = y, width = own, height = tall }
		for _, spot in ipairs(placed.spots) do
			-- Only what of it is in sight, and not where it is kept: the page is still drawn from that.
			local top, low = math.max(y, spot.y + y - scrolled), math.min(y + tall, spot.y + y - scrolled + spot.height)
			if low > top then
				spots[#spots + 1] = { widget = spot.widget, parent = spot.parent, items = spot.items, isStack = spot.isStack, area = area, x = spot.x + x, y = top, width = spot.width, height = low - top }
			end
		end
	end
	if page.kind == "player" then
		local placed, x, y = require("beat.app.overlays.now_playing").places(app, window, assert(layout), true)
		onPage(x, y, placed.width, placed.places.height, placed.places, 0)
		assert(areas[1]).y, assert(areas[1]).height = 0, height
		return areas, spots
	end
	local over = metrics.overSides(app, width)
	part("sidebarLayout", 0, over, side, sidebar.places(app, side, pageHeight - over, assert(layouts.sidebarLayout)))
	local aside = metrics.asideWidth(app, width)
	if aside > 0 then part("asideLayout", width - aside, over, aside, require("beat.app.components.chrome.aside").places(theme, aside, pageHeight - over, assert(layouts.asideLayout))) end
	local topX, topWidth = metrics.topbarPlace(app, width)
	part("topbarLayout", topX, layouts.topbarLayout?.isBelow and pageHeight - metrics.topbarHeight(app, width) or metrics.topbarInset(app, width), topWidth, topbar.places(app, topWidth, width, assert(layouts.topbarLayout), true))
	if bottom > 0 then
		local placed = places.of(theme, width, layouts.playerBar)
		part("playerBar", 0, height - placed.height, width, placed)
	end
	local surface = app.registry:page(page.kind)
	if layout ~= nil and pageLayout.of(app, surface, page, window) ~= nil then
		local own = metrics.contentWidth(app, width)
		local placed = pageLayout.place(app, area, surface, page, window, own, layout, true)
		local top = metrics.overPage(app, width) + metrics.frame(app, width) + metrics.head(app, width)
		local low = metrics.topbarHeight(app, width) - metrics.overPage(app, width)
		local head = surface.header ~= nil and metrics.headerBox(app, select(2, surface.header(app, page, window)) or 0) or theme:space(20)
		local scrolled = math.min(app.services.scroll:offset(app.navigator:key()), app.services.scroll.limits[app.navigator:key()] or 0)
		-- What is over the page scrolls away with it.
		local lead = surface.header ~= nil and head or 0
		onPage(side + metrics.pad(app, width), top + lead, own, height - bottom - top - lead - low - metrics.frame(app, width), placed.places, scrolled - (head - lead))
	end
	return areas, spots
end

---@param app beat.App
---@param state beat.components.SkinPreview
---@param window wonderland.RenderWindow
---@param width number
---@param height number
---@param factor number
---@param layouts beat.SkinLayouts
---@param tried beat.SkinLayouts? # What it is drawn with instead, while something is held over a place
---@return wonderland.Element
---@return beat.components.SkinArea[] areas
---@return beat.BarSpot[] spots
---@return beat.BarSpot[] drawn # Where everything is as it is drawn
function preview.view(app, state, window, width, height, factor, layouts, tried)
	local appearance, scroll = app.services.appearance, app.services.scroll
	local theme = appearance.theme
	local small = state.theme
	if small == nil or state.of ~= theme or state.factor ~= factor or state.shown ~= (tried or layouts) then
		small = Theme.scaled(theme, factor)
		state.theme, state.of, state.factor, state.shown = small, theme, factor, tried or layouts
	end
	-- One theme can still be turning into another.
	small.mix, small.fromColors = theme.mix, theme.fromColors
	-- The one thing that is changed on a theme rather than on the next.
	small.sidebar = theme.sidebar
	local shown = tried or layouts
	small.topbarLayout, small.sidebarLayout, small.playerBar, small.asideLayout = shown.topbarLayout, shown.sidebarLayout, shown.playerBar, shown.asideLayout
	local kind = state.page.kind
	small.pages = { [kind] = shown["page:" .. kind] }
	local own = state.window
	if own == nil or own.width ~= width or own.height ~= height then
		own = setmetatable({ width = width, height = height }, { __index = window }) --[[@as wonderland.RenderWindow]]
		state.window = own
	end

	-- Everything a view reads of where it is comes from these, so for as long as it is built they are the small one's.
	local context, page, overlays, leaving = app.uiContext, app.navigator.page, app.overlays, app.leaving
	local offsets, limits = scroll.offsets, scroll.limits
	local sidebarService, values = app.services.sidebar, app.services.settings.values
	local isFolded = values.sidebarCollapsed
	app.services.sidebar, values.sidebarCollapsed = STILL --[[@as beat.SidebarService]], false
	appearance.theme, app.uiContext, app.navigator.page = small, state.context, state.page
	app.overlays, app.leaving, scroll.offsets, scroll.limits = {}, {}, state.offsets, state.limits
	-- With nothing playing there is something to look at all the same.
	local playback = app.services.playback --[[@as table<string, unknown>]]
	local kept = rawget(playback, "current")
	if app.services.playback:current() == nil then
		local sample = app.services.library.current?.tracks?.[1] or SAMPLE
		playback.current = function() return sample end
	end
	local areas, spots, drawn ---@type beat.components.SkinArea[], beat.BarSpot[], beat.BarSpot[]
	local ok, made = pcall(function()
		state.key = kind ~= "player" and app.navigator:key() or nil
		areas, spots = placesOf(app, width, height, layouts, state.page, own)
		drawn = spots
		if tried ~= nil then
			local _, there = placesOf(app, width, height, tried, state.page, own)
			drawn = there
		end
		if kind == "player" then
			state.player = state.player or { name = "now_playing", state = {} }
			return require("beat.app.overlays.now_playing").view(app, state.player --[[@as beat.OverlayInstance<beat.NowPlayingState>]], own, true)
		end
		return require("beat.app.shell").view(app, own, true)
	end)
	-- Its own again, which is the service's.
	playback.current = kept
	state.context = app.uiContext
	appearance.theme, app.uiContext, app.navigator.page = theme, context, page
	app.overlays, app.leaving, scroll.offsets, scroll.limits = overlays, leaving, offsets, limits
	app.services.sidebar, values.sidebarCollapsed = sidebarService, isFolded
	if not ok then error(made, 0) end
	return made --[[@as wonderland.Element]], areas, spots, drawn
end

return preview
