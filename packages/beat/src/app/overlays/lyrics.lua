-- The lyrics on the whole window, to sing along: the song and what stops and starts it on the left, or around them on a phone.
-- It is made of the widgets a skin has, and a skin can say what is in it as it can of the full player.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local metrics = require("beat.app.components.helpers.metrics")
local styles = require("beat.app.components.helpers.styles")
local pageLayout = require("beat.app.components.page_layout")
local playerBar = require("beat.app.components.chrome.player_bar")
local spectrumBackground = require("beat.app.components.spectrum_background")
local sources = require("beat.app.services.lyrics.sources")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@class beat.LyricsState: beat.OverlayState
---@field layout beat.PlayerBarLayout?
---@field width number?
---@field height number?
---@field scale number?

---@class beat.LyricsOverlay: beat.OverlaySurface
local lyrics = { fullscreen = true, leaves = true, opens = 0.24, closes = 0.18 }

local HEAD, MARGIN = 44, 28
local CLOSE, ANOTHER = { type = "dismiss" }, { type = "lyrics:another", custom = true } --[[@as beat.AnyMessage]]
local SOONER, LATER = { type = "lyrics:shift", custom = true, by = -0.25 } --[[@as beat.AnyMessage]], { type = "lyrics:shift", custom = true, by = 0.25 } --[[@as beat.AnyMessage]]
local SPECTRUM = { intensity = 0.35, reach = 0.5, bold = true }

---@type beat.PageSurface
local PAGE = { view = || -> div() }
---@type beat.PageInstance
local HERE = { kind = "lyrics", state = {} }

function lyrics.new()
	---@type beat.LyricsState
	return {}
end

--- What is in it if the skin doesn't say, for a window of a size. Sizes are before the scale, as a skin's are.
---@param width number
---@param height number
---@param isNarrow boolean
---@return beat.PlayerBarLayout
local function layoutFor(width, height, isNarrow)
	if isNarrow then
		local isLow = height < 420
		local controls = { widget = "controls", size = 30, playSize = isLow and 40 or 54, gap = 14 } ---@type beat.Widget
		return {
			gap = isLow and 8 or 16, align = "center",
			items = {
				{ widget = "row", gap = 12, width = width, items = { { widget = "cover", size = 48 }, { widget = "stack", gap = 2, width = width - 60, items = {
					{ widget = "text", show = "title", weight = "bold", width = width - 60 }, { widget = "text", show = "artist", size = "sm", color = "muted", width = width - 60 }
				} } } },
				{ widget = "lyrics", size = isLow and 20 or 26, width = width, height = math.max(40, height - 48 - 24 - (isLow and 40 or 54) - (isLow and 8 or 16) * 3) } --[[@as beat.Widget]],
				{ widget = "progress", clocks = true, width = width },
				controls
			}
		}
	end
	local side = math.floor(math.max(220, math.min(360, width * 0.28, height - 190)))
	local gap = math.floor(math.min(72, width * 0.05))
	return {
		align = "center",
		items = {
			{ widget = "row", gap = gap, items = {
				{ widget = "stack", gap = 14, width = side, align = "center", items = {
					{ widget = "cover", size = side },
					{ widget = "stack", gap = 4, width = side, items = {
						{ widget = "text", show = "title", size = "xl", weight = "bold", width = side, align = "center" }, { widget = "text", show = "artist", color = "muted", width = side, align = "center" }
					} },
					{ widget = "progress", clocks = true, width = side },
					{ widget = "controls", size = 28, playSize = 46, gap = 12 }
				} },
				{ widget = "lyrics", size = math.floor(math.max(24, math.min(44, width * 0.032))), width = width - side - gap, height = height } --[[@as beat.Widget]]
			} }
		}
	}
end

---@param seconds number
---@return string
local function shiftText(seconds) return seconds == 0 and "0 s" or ("%+.2f s"):format(seconds) end

--- Who has them, whether they are too soon or too late, and the way out.
---@param app beat.App
---@param ctx beat.ui.Context
---@param width number
---@param left number
---@param isNarrow boolean
---@return wonderland.Element
local function head(app, ctx, width, left, isNarrow)
	local theme, entry = app.services.appearance.theme, assert(app.services.lyrics):current()
	local tall, size, gap = theme:px(HEAD), theme:px(32), theme:px(6)
	local about, offset = "", nil ---@type string, number?
	local found = entry ~= nil and entry.state == "found" and entry.lyrics or nil
	if entry ~= nil and found ~= nil then
		about = (sources.byId[entry.source or ""]?.name or "") .. (isNarrow and "" or found.hasWords and "  ·  word by word" or found.isSynced and "  ·  line by line" or "  ·  not timed")
		if found.isSynced then offset = entry.offset end
	end
	local hasOthers = entry ~= nil and entry.state ~= "looking"
	local shiftWidth, othersWidth, closeWidth = theme:px(58), theme:px(isNarrow and 76 or 100), theme:px(36)
	local taken = closeWidth + (hasOthers and othersWidth + gap or 0) + (offset ~= nil and size * 2 + shiftWidth + gap * 3 or 0)
	local function ink() return theme:s():text(theme:type("sm")):fg(theme:color("muted")) end
	local row = div():style(sty():row():w(width):h(tall):offset(left, metrics.insets()):z(110):gap(gap):align("center")):children(
		text(about):style(ink():w(math.max(1, width - taken - gap)):ellipsis())
	)
	if offset ~= nil then
		row:children(
			ui.iconButton(ctx, { name = "chevronLeft", size = size, onClick = SOONER, key = "lyrics.sooner" }),
			div():style(sty():row():w(shiftWidth):h(tall):align("center"):justify("center")):children(text(shiftText(offset)):style(ink())),
			ui.iconButton(ctx, { name = "chevronRight", size = size, onClick = LATER, key = "lyrics.later" })
		)
	end
	if hasOthers then row:children(ui.button(ctx, { label = isNarrow and "Others" or "Try others", onClick = ANOTHER, variant = "quiet", height = size, width = othersWidth, key = "lyrics.another" })) end
	return row:children(ui.iconButton(ctx, { name = "chevronDown", size = closeWidth, onClick = CLOSE, key = "lyrics.close" }))
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.LyricsState>
---@param window wonderland.RenderWindow
---@return wonderland.Element
function lyrics.view(app, overlay, window)
	local state, theme, ctx = overlay.state, app.services.appearance.theme, app:ui(window)
	local isNarrow = metrics.mobile(app, window.width)
	local leftInset, rightInset = metrics.sides()
	local margin, top = theme:px(isNarrow and 16 or MARGIN), metrics.insets() + theme:px(HEAD)
	local left = margin + leftInset
	local width = window.width - margin * 2 - leftInset - rightInset
	local height = window.height - top - margin - metrics.bottomCover()
	local scale = theme:px(1000) / 1000
	local layout = theme.pages?.lyrics
	if layout == nil or isNarrow then
		if state.layout == nil or state.width ~= width or state.height ~= height or state.scale ~= scale then
			state.layout, state.width, state.height, state.scale = layoutFor(math.floor(width / scale), math.floor(height / scale), isNarrow), width, height, scale
		end
		layout = assert(state.layout)
	end
	local placed = pageLayout.place(app, "page:lyrics", PAGE, HERE, window, width, layout, false)
	local kept = styles.of(theme, "lyricsScreen", 0) --[[@as { screen: wonderland.StyleBuilder? }]]
	if kept.screen == nil then kept.screen = theme:fill(sty():fill():offset(0, 0):z(100):column(), "bg"):fg(theme:color("text")):font(theme.fontFamily) end
	local root = div():style(assert(kept.screen))
	if layout.visualizer ~= false then root:children(spectrumBackground.view(app, SPECTRUM)) end
	local content = div():style(sty():w(placed.width):h(placed.places.height):offset(left, top + math.max(0, math.floor((height - placed.places.height) / 2))))
	playerBar.widgets(app, ctx, "page:lyrics", placed.places, placed.width, content)
	return root:children(content, head(app, ctx, width, left, isNarrow))
end

return lyrics
