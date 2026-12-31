-- The app as it looks, small, for the middle of the skin editor. It is the app itself, laid out for a window of the same
-- shape in a theme whose sizes are all that much smaller, so what is seen there is what there will be.
local Theme = require("beat.app.services.appearance.theme")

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
---@param state beat.components.SkinPreview
---@param window wonderland.RenderWindow
---@param width number
---@param height number
---@param factor number
---@return wonderland.Element
---@return beat.Theme # The one it is drawn in
function preview.view(app, state, window, width, height, factor)
	local appearance, scroll = app.services.appearance, app.services.scroll
	local theme = appearance.theme
	local small = state.theme
	if small == nil or state.of ~= theme or state.factor ~= factor then
		small = Theme.scaled(theme, factor)
		state.theme, state.of, state.factor = small, theme, factor
	end
	-- One theme can still be turning into another.
	small.mix, small.fromColors = theme.mix, theme.fromColors
	local own = state.window
	if own == nil or own.width ~= width or own.height ~= height then
		own = setmetatable({ width = width, height = height }, { __index = window }) --[[@as wonderland.RenderWindow]]
		state.window = own
	end

	-- Everything a view reads of where it is comes from these, so for as long as it is built they are the small one's.
	local context, page, overlays, leaving = app.uiContext, app.navigator.page, app.overlays, app.leaving
	local offsets, limits = scroll.offsets, scroll.limits
	appearance.theme, app.uiContext, app.navigator.page = small, state.context, state.page
	app.overlays, app.leaving, scroll.offsets, scroll.limits = {}, {}, state.offsets, state.limits
	local ok, made = pcall(require("beat.app.shell").view, app, own)
	state.context = app.uiContext
	appearance.theme, app.uiContext, app.navigator.page = theme, context, page
	app.overlays, app.leaving, scroll.offsets, scroll.limits = overlays, leaving, offsets, limits
	if not ok then error(made, 0) end
	return made --[[@as wonderland.Element]], small
end

return preview
