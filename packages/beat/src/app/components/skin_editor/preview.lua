-- The app as it looks, small, for the middle of the skin editor. It is the app itself, laid out for a window of the same
-- shape in a theme whose sizes are all that much smaller, so what is seen there is what there will be.
local Theme = require("beat.app.services.appearance.theme")
local metrics = require("beat.app.components.helpers.metrics")
local places = require("beat.app.components.chrome.bar_places")

local preview = {}

---@class beat.components.SkinPreview
---@field page beat.PageInstance # What the app is on in it
---@field window wonderland.RenderWindow? # As the app is told of it
---@field of beat.Theme? # What the small one was made from, and how much smaller
---@field theme beat.Theme?
---@field factor number?
---@field context table? # The app's own, for this window
---@field offsets table<string, number> # Where things are scrolled to in it
---@field limits table<string, number>

--- A part of the window that has widgets, in the small window.
---@class beat.components.SkinArea
---@field name beat.WidgetArea
---@field x number
---@field y number
---@field width number
---@field height number

-- The sidebar there is as wide as it is to be: it is never folded in, and does not slide.
local STILL = { width = function(_, target) return math.floor(target + 0.5) end }

---@param app beat.App
---@return beat.components.SkinPreview
function preview.new(app)
	return { page = app.navigator:pageFor({ kind = "home" }), offsets = {}, limits = {} }
end

---@param app beat.App
---@param state beat.components.SkinPreview
---@param kind string
function preview.show(app, state, kind)
	if state.page.kind ~= kind then state.page = app.navigator:pageFor({ kind = kind } --[[@as beat.Route]]) end
end

---@param app beat.App
---@param width number
---@param height number
---@param layouts beat.SkinLayouts
---@return beat.components.SkinArea[] areas
---@return beat.BarSpot[] spots # Everything in all of them, from the window's own corner
local function placesOf(app, width, height, layouts)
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
	part("sidebarLayout", 0, 0, side, sidebar.places(app, side, pageHeight, assert(layouts.sidebarLayout)))
	part("topbarLayout", side, metrics.topbarInset(app, width), width - side, topbar.places(app, width - side, width, assert(layouts.topbarLayout), true))
	if bottom > 0 then
		local placed = places.of(theme, width, layouts.playerBar)
		part("playerBar", 0, height - placed.height, width, placed)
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
---@return wonderland.Element
---@return beat.components.SkinArea[] areas
---@return beat.BarSpot[] spots
function preview.view(app, state, window, width, height, factor, layouts)
	local appearance, scroll = app.services.appearance, app.services.scroll
	local theme = appearance.theme
	local small = state.theme
	if small == nil or state.of ~= theme or state.factor ~= factor then
		small = Theme.scaled(theme, factor)
		state.theme, state.of, state.factor = small, theme, factor
	end
	-- One theme can still be turning into another.
	small.mix, small.fromColors = theme.mix, theme.fromColors
	small.topbarLayout, small.sidebarLayout, small.playerBar = layouts.topbarLayout, layouts.sidebarLayout, layouts.playerBar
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
	local areas, spots ---@type beat.components.SkinArea[], beat.BarSpot[]
	local ok, made = pcall(function()
		areas, spots = placesOf(app, width, height, layouts)
		return require("beat.app.shell").view(app, own, true)
	end)
	state.context = app.uiContext
	appearance.theme, app.uiContext, app.navigator.page = theme, context, page
	app.overlays, app.leaving, scroll.offsets, scroll.limits = overlays, leaving, offsets, limits
	app.services.sidebar, values.sidebarCollapsed = sidebarService, isFolded
	if not ok then error(made, 0) end
	return made --[[@as wonderland.Element]], areas, spots
end

return preview
