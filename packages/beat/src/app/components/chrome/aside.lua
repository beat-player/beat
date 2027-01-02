-- What a skin has on the right of the page while something plays: what that is, and what comes after it.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local cache = require("beat-ui.cache")
local places = require("beat.app.components.chrome.bar_places")
local playerBar = require("beat.app.components.chrome.player_bar")

local div, sty = wonderland.div, wonderland.sty

local aside = {}

---@param theme beat.Theme
---@param width number
---@param height number
---@param layout beat.PlayerBarLayout
---@return beat.BarPlaces
function aside.places(theme, width, height, layout) return places.column(theme, width, height, layout, {}) end

---@param ctx beat.ui.Context
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function boxStyle(ctx, width, height) return ctx:fill(sty():w(width):h(height), "sidebar", true) end

---@param app beat.App
---@param ctx beat.ui.Context
---@param width number
---@param height number
---@return wonderland.Element
function aside.view(app, ctx, width, height)
	local theme = app.services.appearance.theme
	local cached = theme:cache()
	local kept = cached.asidePlaces --[[@as { width: number, height: number, placed: beat.BarPlaces }?]]
	if kept == nil or kept.width ~= width or kept.height ~= height then
		kept = { width = width, height = height, placed = aside.places(theme, width, height, assert(theme.asideLayout)) }
		cached.asidePlaces = kept
	end
	local box = ui.edge(div():style(cache.of(ctx, boxStyle, "asideBox", width, height) --[[@as wonderland.StyleBuilder]]), ctx:edge("sidebar"))
	playerBar.widgets(app, ctx, "asideLayout", kept.placed, width, box)
	return box
end

return aside
