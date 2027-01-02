-- What a skin has instead of the desktop's title bar: where the window is held to move it, and its edges to make it larger.
local wonderland = require("wonderland")
local cache = require("beat-ui.cache")
local playerBar = require("beat.app.components.chrome.player_bar")
local windowFrame = require("beat.app.services.system.window_frame")

local div, sty = wonderland.div, wonderland.sty

local windowParts = {}

---@param edge string?
---@return fun(): beat.AnyMessage
local function holding(edge)
	local message = { type = "windowAction", action = "drag", edge = edge } --[[@as beat.AnyMessage]]
	return function() return message end
end

local MOVE = holding(nil)
local EDGES = { top = holding("top"), right = holding("right"), bottom = holding("bottom"), left = holding("left"), corner = holding("corner") }
-- How far in from its edge the window is taken hold of.
local THICK, CORNER = 4, 16

playerBar.draws("drag", function(_, _, place)
	return div():style(sty():w(place.width):h(place.height)):onMouseDown(place.widget.edge ~= nil and EDGES.corner or MOVE)
end)

--- What is on a button of the window: thin lines on whole pixels, as desktops draw them.
---@param draw fun(canvas: wonderland.Canvas, side: number, thick: number, ink: string)
---@return beat.components.chrome.ButtonMark
local function windowMark(draw)
	return function(app, _, size)
		local theme = app.services.appearance.theme
		local side, thick, ink = math.floor(size * 0.42 + 0.5), math.max(1, theme:px(1)), theme:color("text")
		return div():style(sty():size(side, side)):canvas(function(canvas) draw(canvas, side, thick, ink) end)
	end
end
playerBar.marks("minimize", windowMark(function(canvas, side, thick, ink) canvas:rect(0, math.floor(side / 2), side, thick, ink) end))
playerBar.marks("close", windowMark(function(canvas, side, thick, ink)
	canvas:line(0, 0, side, side, thick * 1.25, ink)
	canvas:line(0, side, side, 0, thick * 1.25, ink)
end))
playerBar.marks("maximize", windowMark(function(canvas, side, thick, ink)
	canvas:rect(0, 0, side, thick, ink)
	canvas:rect(0, side - thick, side, thick, ink)
	canvas:rect(0, thick, thick, side - thick * 2, ink)
	canvas:rect(side - thick, thick, thick, side - thick * 2, ink)
end))

---@param ctx beat.ui.Context
---@param width number
---@param height number
---@param x number
---@param y number
---@param z number
---@return wonderland.StyleBuilder
local function placed(ctx, width, height, x, y, z) return sty():w(width):h(height):offset(x, y):z(z) end

--- The title over the page. What closes the window is at its end, where every skin has it.
---@param app beat.App
---@param ctx beat.ui.Context
---@param width number
---@param height number
---@return wonderland.Element
function windowParts.title(app, ctx, width, height)
	local size = math.floor(height * 0.55)
	return div():style(cache.of(ctx, placed, "windowTitle", width, height, 0, -height, 2) --[[@as wonderland.StyleBuilder]]):onMouseDown(MOVE):children(
		div():style(cache.of(ctx, placed, "windowTitleClose", size, size, width - size - 2, 2, 3) --[[@as wonderland.StyleBuilder]]):onClick(playerBar.CLICKS.close)
	)
end

---@param app beat.App
---@param ctx beat.ui.Context
---@param width number
---@param height number
---@param root wonderland.Element
function windowParts.edges(app, ctx, width, height, root)
	if not windowFrame.isHidden then return end
	local thick, corner = ctx:px(THICK), ctx:px(CORNER)
	---@param name string
	---@param wide number
	---@param tall number
	---@param x number
	---@param y number
	local function edge(name, wide, tall, x, y)
		root:children(div():style(cache.of(ctx, placed, "windowEdge" .. name, wide, tall, x, y, 74) --[[@as wonderland.StyleBuilder]]):onMouseDown(assert(EDGES[name])))
	end
	edge("top", width, thick, 0, 0)
	edge("bottom", width, thick, 0, height - thick)
	edge("left", thick, height, 0, 0)
	edge("right", thick, height, width - thick, 0)
	edge("corner", corner, corner, width - corner, height - corner)
end

--- Has the desktop's title bar there or not.
---@param app beat.App
---@param window wonderland.RenderWindow
---@param isOwn boolean # The skin has one
function windowParts.take(app, window, isOwn)
	-- What is over all of the window has none of the skin's.
	local isCovered = false
	for _, overlay in ipairs(app.overlays) do isCovered = isCovered or app.registry:overlay(overlay.name).fullscreen == true end
	windowFrame.hide(window, isOwn and not isCovered)
end

return windowParts
