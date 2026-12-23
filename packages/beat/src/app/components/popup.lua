-- A panel that unfolds when it opens and folds away when it closes. A menu grows out of the edge
-- nearest the control that opened it -- up out of a tab, down out of a button -- so it reads as
-- coming from it, a sheet rises from the edge it stands on, and a dialog opens from its middle.
local wonderland = require("wonderland")

local div, sty = wonderland.div, wonderland.sty

local popup = {}

local DURATION = 0.18

---@alias beat.components.PopupGrows "up"|"down"|"middle"

--- Starts the reveal of a panel that is not an overlay of its own: an overlay's is started by
--- `App:open`. The clock is brought to the present first: it only moves when the ticker runs, which
--- is every half second while nothing animates, and an animation timed from a stale clock would be
--- over before its first frame. The ticker is woken so the frames between are drawn.
---@param app beat.App
---@param key string
function popup.open(app, key)
	local motion = app.services.motion
	motion.clock:set(key, 0)
	motion:reveal(key, 1, DURATION, motion.ease.outCubic)
	app:wake()
end

--- How far out the overlay being drawn is, 0 to 1, and whether it is on its way out.
---@param app beat.App
---@param key string? # For a panel that is not the overlay itself
---@return number
---@return boolean leaving
function popup.progress(app, key)
	local overlay = app.drawing
	key = key or overlay?.key
	if key == nil then return 1, false end
	return math.max(0, math.min(1, app.services.motion.clock:get(key, 1))), overlay?.leaving == true
end

-- The windows a panel is seen through part way out, by width and by how much of it shows: whole
-- pixels, so a panel has as many as it is tall and every opening uses the same ones.
---@type table<number, table<number, wonderland.StyleBuilder>>
local windows = {}
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function windowStyle(width, height)
	local byHeight = windows[width]
	if byHeight == nil then
		byHeight = {}
		windows[width] = byHeight
	end
	local style = byHeight[height]
	if style == nil then
		style = sty():column():w(width):h(height)
		byHeight[height] = style
	end
	return style
end

---@type table<number, table<number, wonderland.StyleBuilder>>
local covers = {}

--- What lies over a panel that is leaving: a second press where a button was is not that button
--- pressed again.
---@param width number
---@param height number
---@return wonderland.Element
function popup.shield(width, height)
	local byHeight = covers[width]
	if byHeight == nil then
		byHeight = {}
		covers[width] = byHeight
	end
	local style = byHeight[height]
	if style == nil then
		style = sty():w(width):h(height):offset(0, 0):z(200)
		byHeight[height] = style
	end
	return div():style(style):blockPointer():onClick({ type = "keep" })
end

--- The part of a panel that shows now. The box is as tall as that part, so whoever places it says
--- which edge stays put.
---@param app beat.App
---@param panel wonderland.Element
---@param width number
---@param height number
---@param grows beat.components.PopupGrows
---@param key string? # The motion key, for a panel that is not the overlay being drawn
---@return wonderland.Element
---@return number shown
function popup.fold(app, panel, width, height, grows, key)
	local t, leaving = popup.progress(app, key)
	local shown = math.max(1, math.floor(height * t + 0.5))
	if shown >= height and not leaving then return panel, height end

	-- The panel slides through a window held against the control's edge, so its far edge leads. It
	-- is moved as content is scrolled, which costs no style for each place it is at.
	local hidden = height - shown
	local offset = grows == "down" and hidden or grows == "middle" and math.floor(hidden / 2) or 0
	local window = div():style(windowStyle(width, shown)):scroll(offset):children(panel)
	if leaving then window:children(popup.shield(width, height)) end
	return window, shown
end

---@class beat.components.PopupProps
---@field key string? # The motion key `popup.open` started, for a panel that is not an overlay
---@field panel wonderland.Element # The menu, drawn at `width` by `height`
---@field x number # Where its left edge goes, in the box it is offset from
---@field y number # And its top, once it is fully out
---@field width number
---@field height number
---@field grows "up"|"down" # Which way it comes out of the control: up from a control under it, down from one over it

---@param app beat.App
---@param props beat.components.PopupProps
---@return wonderland.Element
function popup.view(app, props)
	local width, height = props.width, props.height
	local fold, shown = popup.fold(app, props.panel, width, height, props.grows, props.key)
	local top = props.grows == "up" and (props.y + height - shown) or props.y
	return div():style(sty():w(width):h(shown):offset(props.x, top):z(130)):children(fold)
end

return popup
