-- The screen around a page: the sidebar, the top bar, the player bar, the scan cards and the
-- toasts, with the page in the middle and the open overlays over all of it. A full-screen overlay
-- is the whole screen instead. Views are functions of state and window; they return elements and
-- messages, and never change the app themselves.
local pointerOff = require("beat.app.components.helpers.pointer_off")
local wonderland = require("wonderland")
local scrollBar = require("beat.app.components.helpers.scroll_bar")
local ui = require("beat-ui")
local cache = require("beat-ui.cache")
local onboarding = require("beat.app.components.onboarding")
local metrics = require("beat.app.components.helpers.metrics")
local sidebar = require("beat.app.components.chrome.sidebar")
local topbar = require("beat.app.components.chrome.topbar")
local windowParts = require("beat.app.components.chrome.window_parts")
require("beat.app.components.fader")
local pageLayout = require("beat.app.components.page_layout")
require("beat.app.components.chrome.menu_bar")
require("beat.app.components.chrome.tree")
require("beat.app.components.chrome.side_lists")
require("beat.app.components.chrome.letters")
local aside = require("beat.app.components.chrome.aside")
local edge = require("beat-ui.edge")
local picture = require("beat-ui.picture")
local Backdrop = require("beat.app.services.appearance.backdrop")
local playerBar = require("beat.app.components.chrome.player_bar")
local spectrumBackground = require("beat.app.components.spectrum_background")
local mobileNav = require("beat.app.components.chrome.mobile_nav")
local scanStatus = require("beat.app.components.chrome.scan_status")
local toasts = require("beat.app.components.chrome.toasts")
local popup = require("beat.app.components.popup")
local stage = require("beat.app.stage")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local shell = {}

---@type beat.NavigateMessage
local OPEN_SETTINGS = { type = "navigate", page = { kind = "settings" } }

-- A page slide has the same handful of positions every time. They are made once per scale and
-- picked from, rather than made from the frame's exact progress: a style is interned by its
-- values, so asking for one per frame is asking the arena to grow with every transition.
---@type table<number, { forward: wonderland.StyleBuilder[], back: wonderland.StyleBuilder[] }>
local transitionCache = {}
local TRANSITION_STEPS = 16

---@type beat.DropHint
local DROP_HINT = { icon = "add", title = "Drop it here", copy = "A skin, or a folder of music" }

-- The performance overlay's surface is drawn without being opened, so it is handed the state it
-- would have had: one table for every frame, rather than one made to be thrown away.
---@type beat.OverlayInstance
local DEBUG_OVERLAY = { name = "debug", state = {} }

---@param theme beat.Theme
---@return { forward: wonderland.StyleBuilder[], back: wonderland.StyleBuilder[] }
local function transitionStyles(theme)
	local cached = transitionCache[theme.scale]
	if cached ~= nil then return cached end

	local forward, back = {}, {}
	for at = 0, TRANSITION_STEPS do
		local t = at / TRANSITION_STEPS
		local distance = (1 - t) * theme:px(28)
		local dim = 0.88 + 0.12 * t
		forward[at] = sty():fill():column():offset(distance, 0):bright(dim)
		back[at] = sty():fill():column():offset(-distance, 0):bright(dim)
	end

	cached = { forward = forward, back = back }
	transitionCache[theme.scale] = cached
	return cached
end

-- Where the layer of an open overlay is painted. Above every box the shell draws under it -- the
-- debug numbers, the toasts, the popup panels of a screen -- and far enough over anything a page
-- may name that the paint order inside the layer is what decides, not a page's own z.
local OVERLAY_LAYER_Z = 400

-- Where the layer under an anchored popup is painted: under its panel, which every panel popped
-- out of a control paints at 130 (see `beat.components.popup`), and over everything the screen it
-- pops out of draws -- no screen names a box of its own over 110.
local ANCHORED_LAYER_Z = 120

--- The layer under an open overlay: it takes the whole window, and it is what the pointer reaches.
--- Everything painted below it -- the page, the bars, the toasts -- is covered, so a hover under it
--- does not light a row up and a wheel over it does not scroll a list it hides. A press anywhere but
--- on the overlay's own panel is `dismiss`, which closes the top overlay; the overlay's view still
--- draws the dim, since a context menu does not dim the page and a dialog does.
---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function overlayLayerStyle(ctx)
	return sty():fill():offset(0, 0):z(OVERLAY_LAYER_Z)
end

-- The drop layer stays on the root's own paint layer, where it is drawn last: the page and the
-- bars are under it, while toasts and open overlays keep their own layers over it. The scrim is
-- the theme's background at near-dialog opacity so the page under it does not compete with the
-- card, and the accent border sits inset from the window edge around it.
---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function dropOverlayStyle(ctx)
	return sty():fill():offset(0, 0):pad(ctx:px(18)):bg(ctx:color("bg", 0.82))
end

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function dropFrameStyle(ctx)
	return sty()
		:fill():radius(ctx:radius("lg")):column():align("center"):justify("center")
		:border(ctx:px(2), ctx:color("accent", 0.75))
end

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function dropCardContentStyle(ctx)
	return sty():fill():column():align("center"):justify("center"):gap(ctx:px(12))
end

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function dropIconBadgeStyle(ctx)
	return sty()
		:size(ctx:px(84), ctx:px(84)):radius(ctx:radius("circle"))
		:column():align("center"):justify("center")
		:bg(ctx:color("accent", 0.14))
end

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function dropTitleStyle(ctx)
	return ctx:s("heading"):text(ctx:type("xl")):weight("bold"):fg(ctx:color("text"))
end

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function dropCopyStyle(ctx)
	return ctx:s():text(ctx:type("sm")):fg(ctx:color("muted"))
end

---@param ctx beat.ui.Context
---@param content wonderland.Element
---@return wonderland.Element
local function overlayLayer(ctx, content)
	local style = cache.of(ctx, overlayLayerStyle, "shellOverlayLayer") --[[@as wonderland.StyleBuilder]]
	return div():style(style):blockPointer():onClick({ type = "dismiss" }):children(content)
end

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function anchoredLayerStyle(ctx)
	return sty():fill():offset(0, 0):z(ANCHORED_LAYER_Z)
end

--- The cover under an anchored popup. The screen that opened the popup draws the panel itself --
--- above its own boxes and below the shell's layers -- so what is left for the shell is the layer
--- under it: the whole window, the pointer's, and a press anywhere but on the panel that closes
--- the overlay rather than reaching the page through it.
---@param ctx beat.ui.Context
---@return wonderland.Element
local function anchoredLayer(ctx)
	local style = cache.of(ctx, anchoredLayerStyle, "shellAnchoredLayer") --[[@as wonderland.StyleBuilder]]
	return div():style(style):blockPointer():onClick({ type = "dismiss" })
end

--- The open overlays from `from` up, bottom first, added to `parent`. A full-screen one is the
--- screen itself. An anchored one is drawn by the screen that opened it, at the button that opened
--- it, so only the layer under it is the shell's; the rest are wrapped in the layer that covers
--- what they are over. They go straight into `parent` rather than through a list the frame makes.
---@param app beat.App
---@param window wonderland.RenderWindow
---@param from number
---@param ctx beat.ui.Context
---@param parent wonderland.Element
local function addOverlays(app, window, from, ctx, parent)
	-- One folding away is under whatever is open, and takes no press but on what is left of its panel.
	for at = 1, #app.leaving do
		local overlay = app.leaving[at]
		local surface = app.registry:overlay(overlay.name)
		if not surface.fullscreen and not surface.anchored then
			local view = app:drawOverlay(overlay, window)
			if view ~= nil then
				local style = cache.of(ctx, overlayLayerStyle, "shellOverlayLayer") --[[@as wonderland.StyleBuilder]]
				parent:children(div():style(style):children(view))
			end
		end
	end
	for at = from, #app.overlays do
		local overlay = app.overlays[at]
		local surface = app.registry:overlay(overlay.name)
		if not surface.fullscreen and surface.view ~= nil then
			if surface.anchored then
				parent:children(anchoredLayer(ctx))
			else
				local view = app:drawOverlay(overlay, window)
				if view ~= nil then parent:children(overlayLayer(ctx, view)) end
			end
		end
	end
end

-- Where a screen on its way up is painted: over the page, the bars and the toasts, under a panel.
local SHEET_Z = 300

---@param ctx beat.ui.Context
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function sheetWindowStyle(ctx, width, height)
	return sty():column():w(width):h(height):offset(0, 0):z(SHEET_Z)
end

---@param ctx beat.ui.Context
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function sheetBoxStyle(ctx, width, height)
	return sty():w(width):h(height)
end

---@param ctx beat.ui.Context
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function sheetColumnStyle(ctx, width, height)
	return sty():column():w(width):h(height)
end

--- A full-screen overlay part way between the player bar and the whole window. It is the whole screen
--- at its own size, as tall as the window and starting at the bar, moved up as content is scrolled:
--- a place on the way costs no style. What it is seen through ends where the bar does and grows to
--- the window's own edge, which on a phone uncovers the tabs from under it.
---@param app beat.App
---@param overlay beat.OverlayInstance
---@param window wonderland.RenderWindow
---@param ctx beat.ui.Context
---@param t number
---@return wonderland.Element?
local function sheet(app, overlay, window, ctx, t)
	local screen = app:drawOverlay(overlay, window)
	if screen == nil then return nil end
	local width, height = window.width, window.height
	local top = height - metrics.bottomHeight(app, width)
	local bar = (ctx.mobile and app.services.playback:current() ~= nil or not ctx.mobile and metrics.showsBar(app)) and (ctx.mobile and ctx:px(64) or metrics.hasBar(app, width) and metrics.playerBarHeight(ctx.theme) or 0) or 0
	local bottom = math.floor(top + bar + (height - top - bar) * t + 0.5)
	local box = cache.of(ctx, sheetBoxStyle, "shellSheetBox", width, height) --[[@as wonderland.StyleBuilder]]
	local page = div():style(box):blockPointer():children(screen)
	if overlay.leaving then page:children(popup.shield(width, height)) end
	local room = cache.of(ctx, sheetBoxStyle, "shellSheetBox", width, top) --[[@as wonderland.StyleBuilder]]
	local column = cache.of(ctx, sheetColumnStyle, "shellSheetColumn", width, top + height) --[[@as wonderland.StyleBuilder]]
	local pane = cache.of(ctx, sheetWindowStyle, "shellSheetWindow", width, bottom) --[[@as wonderland.StyleBuilder]]
	return div():style(pane):scroll(math.floor(top * t + 0.5)):children(
		div():style(column):children(div():style(room), page)
	)
end

-- The messages the frame's own boxes send -- the page scroller, and the pointer moving off a
-- playlist row. They read the app, not the numbers of the frame that drew them, so they are made
-- once per app: wonderland is handed the same function on every repaint.
---@class beat.ShellHandlers
---@field scroll fun(by: number?, to: number?): beat.Message
---@field leavePlaylist fun(): { type: string }?

---@type table<beat.App, beat.ShellHandlers>
local handlers = setmetatable({}, { __mode = "k" })

--- The page scroller of one app: the key of the page it is showing, and how far it has moved.
---@param app beat.App
---@return fun(by: number?, to: number?): beat.Message
local function scrollHandler(app)
	return |by, to| -> { type = "scroll", key = app.navigator:key(), by = by, to = to }
end

--- The pointer leaving a playlist row of one app, or a theme: what it was showing for it goes away.
---@param app beat.App
---@return fun(): { type: string }?
local function leavePlaylistHandler(app)
	return function() return pointerOff(app) end
end

---@param app beat.App
---@return beat.ShellHandlers
local function handlersOf(app)
	local set = handlers[app]
	if set == nil then
		set = { scroll = scrollHandler(app), leavePlaylist = leavePlaylistHandler(app) }
		handlers[app] = set
	end
	return set --[[@as beat.ShellHandlers]]
end

--- The styles the shell's own boxes draw with. `cache.of` keeps one record per set of values: the
--- body's height and the page's padding, the rail's width, the top bar's height.
---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function fillStyle(ctx)
	return sty():fill()
end

--- Whether something lies under the window's own ground.
---@param ctx beat.ui.Context
---@return boolean
local function isOpen(ctx)
	local theme = ctx.theme --[[@as beat.Theme]]
	return theme.isOpen ~= nil and theme:isOpen()
end

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function rootStyle(ctx)
	local style = sty():fill():column():fg(ctx:color("text")):font(ctx.theme.fontFamily)
	-- Where the window is glass each part of it paints its own ground: one under them all is one that none
	-- of them can be seen through.
	if not isOpen(ctx) then ctx:fill(style, "bg") end
	return style
end

--- The same with the picture of the theme behind all of it.
---@param ctx beat.ui.Context
---@param picture Texture
---@param width number
---@param height number
---@param imageWidth number
---@param imageHeight number
---@return wonderland.StyleBuilder
local function pictureStyle(ctx, picture, width, height, imageWidth, imageHeight)
	return rootStyle(ctx):image(picture, Backdrop.part(imageWidth, imageHeight, width, height))
end

---@param ctx beat.ui.Context
---@param bodyHeight number
---@param pad number
---@param top number # Room above the first of the content: none under a pinned header, which has its own
---@param right number? # And what the system covers beside it
---@return wonderland.StyleBuilder
local function pageBodyStyle(ctx, bodyHeight, pad, top, right)
	return scrollBar.style(ctx.theme --[[@as beat.Theme]], sty()
		:column():wrel(1.0):h(bodyHeight):pad(top, pad + (right or 0), metrics.pageEnd(ctx.theme), pad):gap(ctx:space(18)), 8, 40)
end

--- The box a page's pinned header sits in: the page's own top margin above it and a gap below.
---@param ctx beat.ui.Context
---@param height number # The header's own height
---@param pad number
---@return wonderland.StyleBuilder
local function pageHeaderStyle(ctx, height, pad)
	return sty():column():wrel(1.0):h(ctx:space(20) + height + ctx:space(12)):pad(ctx:space(20), pad, ctx:space(12), pad)
end

---@param ctx beat.ui.Context
---@param bodyHeight number
---@return wonderland.StyleBuilder
local function clipStyle(ctx, bodyHeight)
	return sty():column():wrel(1.0):h(bodyHeight)
end

--- The page's own box, which leaves the frame its sides but the left one, where nothing of a page is: what scrolls
--- there has its bar along the right, from the top to the bottom.
---@param ctx beat.ui.Context
---@param bodyHeight number
---@param gap number
---@param head number # What is over the page besides
---@return wonderland.StyleBuilder
local function framedStyle(ctx, bodyHeight, gap, head)
	return clipStyle(ctx, bodyHeight):pad(gap + head, gap, gap, 0)
end

--- The frame a skin puts around the page.
---@param ctx beat.ui.Context
---@param gap number
---@param across number # How wide the page is with it, and how tall
---@param tall number
---@param head number
---@return { box: wonderland.StyleBuilder, draw: fun(canvas: wonderland.Canvas) }
local function pageFrame(ctx, gap, across, tall, head)
	local theme = ctx.theme --[[@as beat.Theme]]
	local colour = theme:color(theme.colors.frame ~= nil and "frame" or "sidebar")
	local look = theme:edge("panels", "sunken")
	local drawn, title = theme:image("page"), theme:image("pageTitle")
	return {
		-- From the corner of the page, which is inside of it.
		box = sty():w(across):h(tall):offset(0, -gap - head),
		draw = function(canvas)
			local width, height = canvas.width, canvas.height
			if drawn ~= nil then
				picture.nine(canvas, drawn, 0, 0, width, height)
				if title ~= nil then
					local wide = math.floor(title.width * title.scale + 0.5)
					if wide < width - gap * 2 then picture.part(canvas, title, 0, 0, title.width, title.height, math.floor((width - wide) / 2), 0, wide, math.floor(title.height * title.scale + 0.5)) end
				end
				return
			end
			canvas:rect(0, 0, width, gap, colour)
			canvas:rect(0, height - gap, width, gap, colour)
			canvas:rect(0, gap, gap, height - gap * 2, colour)
			canvas:rect(width - gap, gap, gap, height - gap * 2, colour)
			if look ~= nil then edge.box(canvas, look, gap - look.width, gap - look.width, width - (gap - look.width) * 2, height - (gap - look.width) * 2, 0, true) end
		end
	}
end

---@param ctx beat.ui.Context
---@param pageHeight number
---@param rightWidth number
---@param topInset number # The status bar, which a phone's page starts under
---@return wonderland.StyleBuilder
local function mainStyle(ctx, pageHeight, rightWidth, topInset)
	local style = sty():column():w(rightWidth):h(pageHeight)
	if isOpen(ctx) then ctx:fill(style, "bg", true) end
	if topInset > 0 then style:pad(topInset, 0, 0, 0) end
	return style
end

--- A layer as large as the window.
---@param ctx beat.ui.Context
---@param z number
---@return wonderland.StyleBuilder
local function coveringStyle(ctx, z)
	local style = sty():fill():offset(0, 0)
	return z > 0 and style:z(z) or style
end

-- Over everything there is, and under the ring that keys move.
local OVERLAY_Z = 880

--- What a skin draws over all of the window. The pointer goes through it.
---@param app beat.App
---@param screen wonderland.Element
---@param window wonderland.RenderWindow
---@return wonderland.Element
function shell.over(app, screen, window)
	local overlay = app.services.appearance.theme.overlay
	local drawer = overlay ~= nil and app.services.skinScripts:drawer(overlay, "overlay", 256) or nil
	if drawer == nil then return screen end
	local ctx = app:ui(window)
	return div():style(cache.of(ctx, fillStyle, "shellFill") --[[@as wonderland.StyleBuilder]]):children(
		screen, div():style(cache.of(ctx, coveringStyle, "shellOverlay", OVERLAY_Z) --[[@as wonderland.StyleBuilder]]):canvas(drawer)
	)
end

--- The player beside the tabs of a phone on its side.
---@param ctx beat.ui.Context
---@param width number
---@param rail number
---@param height number
---@return wonderland.StyleBuilder
local function railRowStyle(ctx, width, rail, height) return sty():row():w(width):h(height):pad(0, 0, 0, rail) end

---@param ctx beat.ui.Context
---@param pageHeight number
---@return wonderland.StyleBuilder
local function frameStyle(ctx, pageHeight)
	return sty():row():wrel(1.0):h(pageHeight)
end

-- What the chrome pieces are asked for, written again each frame: they read it and keep nothing,
-- and the screen is built on every frame it scrolls.
---@type table<string, unknown>
local chromeProps = {}
---@type table<string, unknown>
local toastProps = {}

---@param ctx beat.ui.Context
---@param width number
---@return wonderland.StyleBuilder
local function wayOutStyle(ctx, width)
	local size, edge = ctx:px(36), ctx:px(8)
	return sty():row():size(size, size):offset(width - size - edge, edge):z(75):align("center"):justify("center"):radius(size / 2):bg("#17181a"):border(ctx:px(1), "#ffffff40")
end

--- The way into the settings, for a skin that has it where nobody can press it. It is in colors of its own, as those of the
--- skin may be what is wrong.
---@param app beat.App
---@param ctx beat.ui.Context
---@param width number
---@return wonderland.Element
local function wayOut(app, ctx, width)
	return div():style(cache.of(ctx, wayOutStyle, "shellWayOut", width) --[[@as wonderland.StyleBuilder]]):onClick(OPEN_SETTINGS):children(
		ui.icon(ctx, { name = "settings", size = ctx:px(20), colour = "#f0f0f0" })
	)
end

-- Where the shadow of a bottom bar falls: the scan cards and the tooltip are placed above the
-- chrome rather than inside the page's scroll.
--- The root's layers, bottom first: the frame, then the phone's player bar and tabs (or the
-- desktop's tooltip), then the scan cards. Split out of `shell.view` so the trace that builds the
-- page does not also carry every bar, and the bars' own traces stay short.
---@param app beat.App
---@param mobile boolean
---@param bar number
---@param width number
---@param height number
---@param pageHeight number
---@param uiCtx beat.ui.Context
---@param frame wonderland.Element
---@param isArranged boolean? # In the skin editor, where nothing in it is pressed
---@param isStage boolean? # The skin draws all of it
---@return wonderland.Element
local function rootView(app, mobile, bar, width, height, pageHeight, uiCtx, frame, isArranged, isStage)
	-- The layers go straight into the root as they are made, rather than through a list the frame
	-- would make and throw away.
	local backdrop = app.services.backdrop
	local picture = isOpen(uiCtx) and app.services.appearance.theme.picture ~= nil and backdrop?.asset or nil
	local rootBox = picture ~= nil and cache.of(uiCtx, pictureStyle, "shellPicture", picture.texture, width, height, picture.width, picture.height)
		or cache.of(uiCtx, rootStyle, "shellRoot") --[[@as wonderland.StyleBuilder]]
	local root = div():style(rootBox)
	local theme = app.services.appearance.theme
	if theme.background ~= nil and not isStage then
		-- Drawn by the skin, and in time with the music where that is shown at all.
		local drawer = app.services.skinScripts:drawer(theme.background, "background", 512)
		if drawer ~= nil then
			spectrumBackground.claim(app)
			root:children(div():style(cache.of(uiCtx, coveringStyle, "shellBackground", 0) --[[@as wonderland.StyleBuilder]]):canvas(drawer))
		end
	end
	root:children(frame)
	if metrics.landscape(app, width) then
		local rail = metrics.sidebarWidth(app, width)
		if bar > 0 then
			chromeProps.width, chromeProps.ui = width - rail, uiCtx
			root:children(div():style(cache.of(uiCtx, railRowStyle, "shellRailRow", width, rail, uiCtx:px(64)) --[[@as wonderland.StyleBuilder]]):children(
				playerBar.mobile(app, chromeProps --[[@as beat.components.chrome.PlayerBarProps]])
			))
		end
		root:children(mobileNav.rail(app, uiCtx, rail, height))
	elseif mobile then
		if bar > 0 then
			chromeProps.width, chromeProps.ui = width, uiCtx
			root:children(playerBar.mobile(app, chromeProps --[[@as beat.components.chrome.PlayerBarProps]]))
		end
		chromeProps.width, chromeProps.ui = width, uiCtx
		root:children(mobileNav.view(app, chromeProps --[[@as beat.components.chrome.MobileNavProps]]))
	elseif bar > 0 and metrics.hasBar(app, width) then
		chromeProps.width, chromeProps.ui = width, uiCtx
		root:children(playerBar.view(app, chromeProps --[[@as beat.components.chrome.PlayerBarProps]]))
		local volumeLayer = playerBar.volumeLayer(app)
		if volumeLayer ~= nil then root:children(volumeLayer) end
	end
	chromeProps.width, chromeProps.ui = width, uiCtx
	local scanIsland = scanStatus.island(app, chromeProps --[[@as beat.components.chrome.ScanStatusProps]])
	if scanIsland ~= nil then root:children(scanIsland) end
	chromeProps.width, chromeProps.ui = width, uiCtx
	local scanSummary = scanStatus.summary(app, chromeProps --[[@as beat.components.chrome.ScanStatusProps]])
	if scanSummary ~= nil then root:children(scanSummary) end
	if not mobile then
		chromeProps.width, chromeProps.height, chromeProps.ui = width, height, uiCtx
		local tooltip = sidebar.tooltip(app, chromeProps --[[@as beat.components.chrome.SidebarTooltipProps]])
		if tooltip ~= nil then root:children(tooltip) end
	end
	if not mobile and not isArranged and not isStage and not topbar.hasSettings(app) and not sidebar.hasSettings(app) then root:children(wayOut(app, uiCtx, width)) end
	return root
end

---@param app beat.App
---@param window wonderland.RenderWindow
---@param isArranged boolean? # It is the one in the middle of the skin editor
---@return wonderland.Element
function shell.view(app, window, isArranged)
	local theme = app.services.appearance.theme
	local assets = app.assets
	if assets ~= nil then app.services.covers:use(assets) end
	app.services.covers:beginFrame()
	if app.services.skinScripts ~= nil then app.services.skinScripts:keepCovers() end
	-- A picture of the skin has covers of its own, which are read along with these.
	if app.services.skinPreviews.covers ~= nil then app.services.skinPreviews:hasCovers() end
	app.services.playback:beginView()

	local width = window.width
	local height = window.height
	-- Every path below that draws a toast layer reads this, so the window the screen was built
	-- for is set here rather than only on the onboarding path.
	toastProps.window = window
	local mobile = metrics.mobile(app, width)
	local uiCtx = app:ui(window)
	local bar = (app.services.playback:current() ~= nil or not mobile and metrics.showsBar(app)) ? (theme:px(mobile ? 64 : 88)) : 0
	local page = app.navigator.page
	local send = handlersOf(app)

	-- A full-screen overlay is the screen, not a panel over one: the page, the sidebar and the bar
	-- are not built at all, so nothing underneath can be clicked through and nothing around the
	-- edges is left showing. What was opened over it is drawn over it.
	-- One still on its way up, or going back down, is drawn over the page instead.
	---@type beat.OverlayInstance?
	local rising
	-- Where a skin draws the page itself, its player is a place in that.
	local staged = isArranged ~= true and stage.view(app, window) or nil
	local risen = 0
	for at = 1, #app.leaving do
		local overlay = app.leaving[at]
		if staged == nil and app.registry:overlay(overlay.name).fullscreen then rising = overlay end
	end
	for at = #app.overlays, 1, -1 do
		local overlay = app.overlays[at]
		local surface = app.registry:overlay(overlay.name)
		if surface.fullscreen and surface.view ~= nil and not (staged ~= nil and overlay.name == "now_playing") then
			if overlay.key ~= nil and app.services.motion.clock:get(overlay.key, 1) < 1 then
				rising = overlay
				break
			end
			app.services.covers:coverPage(true)
			-- The screen itself may be padded, but overlays are placed in window coordinates. A
			-- bare wrapper keeps their fill and offsets measured from the window.
			local screen = app:drawOverlay(overlay, window)
			if screen ~= nil then
				local fill = cache.of(uiCtx, fillStyle, "shellFill") --[[@as wonderland.StyleBuilder]]
				local frame = div():style(fill):children(screen)
				addOverlays(app, window, at + 1, uiCtx, frame)
				app.services.covers:sweep()
				return frame
			end
		end
	end

	app.services.covers:coverPage(false)
	if rising ~= nil then risen = math.max(0, math.min(1, app.services.motion.clock:get(assert(rising.key), 1))) end

	if app.services.scan:needsFolder() then
		-- The first launch is the welcome card and nothing else; it is the page, too, so its
		-- messages reach it. The folder browser draws inside the same card.
		if page.kind ~= "folders" then page = app.navigator:replace({ kind = "folders" }) end
		local card = onboarding.view(app, page, window, app.registry:page("folders").view)
		local toastLayer = toasts.view(app, toastProps --[[@as { window: wonderland.RenderWindow }]])
		if toastLayer == nil then return card end
		local layer = div():style(fillStyle(uiCtx)):children(card)
		return layer:children(toastLayer)
	end

	if staged ~= nil then
		windowParts.take(app, window, false)
		local root = rootView(app, false, 0, width, height, height, uiCtx, staged, isArranged, true)
		if not stage.hasSettings(app, window) then root:children(wayOut(app, uiCtx, width)) end
		local toastLayer = toasts.view(app, toastProps --[[@as { window: wonderland.RenderWindow }]])
		if toastLayer ~= nil then root:children(toastLayer) end
		addOverlays(app, window, 1, uiCtx, root)
		app.services.covers:sweep()
		return root
	end

	local surface = app.registry:page(page.kind)
	local pageScroll, pageKey = app.services.scroll, app.navigator:key()
	pageScroll:forgetLimit(pageKey)
	local layout = pageLayout.of(app, surface, page, window)
	local content = layout ~= nil and pageLayout.view(app, surface, page, window, layout, isArranged == true) or surface.view(app, page, window)
	-- One of beat's own that did not say how far it scrolls has nothing below what is shown.
	if pageScroll:limit(pageKey) == nil and app.registry:isBuiltInPage(page.kind) then pageScroll:setLimit(pageKey, 0) end
	local header, headerHeight = nil, 0
	if surface.header ~= nil then header, headerHeight = surface.header(app, page, window) end

	local bottomHeight = metrics.bottomHeight(app, width)
	local pageHeight = height - bottomHeight
	local topbarHeight = metrics.topbarHeight(app, width)
	local bodyHeight = pageHeight - topbarHeight
	local gap = metrics.frame(app, width)
	local head = metrics.head(app, width)
	local pageRoom = bodyHeight - gap * 2 - head
	local pad = metrics.pad(app, width)
	local scroll = pageScroll:offset(pageKey)
	local isLandscape = metrics.landscape(app, width)

	local motion = app.services.motion
	---@type wonderland.StyleBuilder?
	local transitionStyle
	local t = motion:slideProgress(wonderland.time.now())
	local slide = motion.pageSlide
	if t ~= nil and slide ~= nil and not motion.clock.reduce then
		local transitionSet = transitionStyles(theme)
		local direction = (slide.direction or 1) < 0 and transitionSet.back or transitionSet.forward
		transitionStyle = direction[math.floor(t * 16 + 0.5)]
	end

	-- The body's box is the window's height less the bars and the page's padding: every frame of a
	-- resize or a page that scrolls asks for the same one again. A page with a pinned header gives
	-- that header the top of the box, and only what is under it scrolls.
	local headerBox = header ~= nil and metrics.headerBox(app, headerHeight) or 0
	local bodyStyle = cache.of(uiCtx, pageBodyStyle, "shellPageBody", pageRoom - headerBox, pad, header ~= nil and 0 or theme:space(20), isLandscape and select(2, metrics.sides()) or 0) --[[@as wonderland.StyleBuilder]]

	local pageBody = scrollBar.draw(theme, div():style(bodyStyle):scroll(scroll):onScroll(send.scroll)):children(content)
	if header ~= nil then
		local headerStyle = cache.of(uiCtx, pageHeaderStyle, "shellPageHeader", headerHeight, pad) --[[@as wonderland.StyleBuilder]]
		local column = cache.of(uiCtx, clipStyle, "shellPageColumn", pageRoom) --[[@as wonderland.StyleBuilder]]
		local pinned = div():style(column):children(div():style(headerStyle):children(header))
		pageBody = pinned:children(pageBody)
	end

	-- The page is moved by a wrapper whose styles are made once per scale, not by a style that
	-- names the frame's exact position: a style is interned by its values, and interning a new
	-- one every frame is what made repeated transitions slower and slower.
	local moving = pageBody
	if transitionStyle ~= nil then moving = div():style(transitionStyle):children(pageBody) end

	-- Clipped so a page arriving from the side cannot draw over the sidebar during its travel.
	local clip = cache.of(uiCtx, clipStyle, "shellPageClip", pageRoom) --[[@as wonderland.StyleBuilder]]
	local pageClip = div():style(clip):scroll(0):onScroll(send.scroll):children(moving)

	-- The rail is the one part of the content box that moves: its width eases while it opens or
	-- closes, and the page takes what is left, so both follow the same number every frame.
	local side = isLandscape and metrics.sidebarWidth(app, width) or mobile and 0 or sidebar.width(app, width)
	local asideWidth = metrics.asideWidth(app, width)
	local rightWidth = width - side - asideWidth
	-- One top bar is over the page, and another over all there is beside it too.
	local isWide = not mobile and theme.topbarLayout?.isWide == true
	local besideHeight = isWide and pageHeight - topbarHeight or pageHeight
	local topInset = mobile and metrics.topbarInset(app, width) or 0
	local mainBox = cache.of(uiCtx, mainStyle, "shellMain", besideHeight, rightWidth, topInset) --[[@as wonderland.StyleBuilder]]
	local main = div():style(mainBox)
	if not mobile then main:onMouseMove(send.leavePlaylist) end
	local inner = cache.of(uiCtx, framedStyle, "shellBody", bodyHeight, gap, head) --[[@as wonderland.StyleBuilder]]
	local body = div():style(inner):children(pageClip)
	if gap > 0 then
		local around = cache.of(uiCtx, pageFrame, "shellPageFrame", gap, rightWidth, bodyHeight, head) --[[@as { box: wonderland.StyleBuilder, draw: fun(canvas: wonderland.Canvas) }]]
		body:children(div():style(around.box):canvas(around.draw))
		if head > 0 and not theme.hasTitleBar then body:children(windowParts.title(app, uiCtx, rightWidth, gap + head)) end
	end
	-- A phone has no top bar: the page begins under the status bar, and the back gesture is the
	-- system's rather than a chevron's. A desktop keeps the bar with its search field and settings.
	local titles ---@type wonderland.Element?
	if mobile then
		main:children(body)
	else
		chromeProps.width, chromeProps.ui, chromeProps.side, chromeProps.isArranged = width, uiCtx, side, isArranged == true
		titles = topbar.view(app, chromeProps --[[@as beat.components.chrome.TopbarProps]])
		if isWide then main:children(body) elseif theme.topbarLayout?.isBelow then main:children(body, titles) else main:children(titles, body) end
	end

	local frameBox = cache.of(uiCtx, frameStyle, "shellFrame", besideHeight) --[[@as wonderland.StyleBuilder]]
	local frame = div():style(frameBox)
	if isLandscape then
		-- The tabs are drawn beside all of it, so they are as tall as the window.
		frame:children(div():style(cache.of(uiCtx, sheetBoxStyle, "shellRailRoom", side, pageHeight) --[[@as wonderland.StyleBuilder]]))
	elseif not mobile then
		chromeProps.width, chromeProps.height, chromeProps.ui, chromeProps.side = width, besideHeight, uiCtx, side
		frame:children(sidebar.view(app, chromeProps --[[@as beat.components.chrome.SidebarProps]]))
	end
	frame:children(main)
	if asideWidth > 0 then frame:children(aside.view(app, uiCtx, asideWidth, besideHeight)) end
	if isWide then
		local column = div():style(cache.of(uiCtx, clipStyle, "shellWide", pageHeight) --[[@as wonderland.StyleBuilder]])
		frame = theme.topbarLayout?.isBelow and column:children(frame, assert(titles)) or column:children(assert(titles), frame)
	end

	-- One of its own is drawn only here: before there is a folder, and in the editor, the desktop's is there.
	if isArranged ~= true then windowParts.take(app, window, not mobile and not theme.hasTitleBar) end
	local root = rootView(app, mobile, bar, width, height, pageHeight, uiCtx, frame, isArranged)

	-- The performance overlay is a plugin, so the shell draws nothing for it unless it is loaded:
	-- a switch in Settings takes it out of the app at the next start. It is added under the toasts
	-- and the panels, so the numbers never cover a message or a menu.
	if app.registry:hasPlugin("debug") then
		local surface = app.registry:overlay("debug")
		if surface.view ~= nil then
			local debugView = surface.view(app, DEBUG_OVERLAY, window)
			if debugView ~= nil then root:children(debugView) end
		end
	end

	local toastLayer = toasts.view(app, toastProps --[[@as { window: wonderland.RenderWindow }]])
	if toastLayer ~= nil then root:children(toastLayer) end

	-- What a file drag over the window is about to do: what the page showing does with it, or what
	-- can be dropped anywhere.
	local drop = app.fileDrag and (surface.dropHint ~= nil and surface.dropHint(app, page) or DROP_HINT) or nil
	if drop ~= nil then
		local dropBox = cache.of(uiCtx, dropOverlayStyle, "shellFileDropOverlay")
		local dropFrame = cache.of(uiCtx, dropFrameStyle, "shellFileDropFrame")
		local dropContent = cache.of(uiCtx, dropCardContentStyle, "shellFileDropCardContent")
		local dropIcon = cache.of(uiCtx, dropIconBadgeStyle, "shellFileDropIconBadge")
		local dropTitle = cache.of(uiCtx, dropTitleStyle, "shellFileDropTitle")
		local dropCopy = cache.of(uiCtx, dropCopyStyle, "shellFileDropCopy")
		local cardWidth = math.min(uiCtx:px(380), width - uiCtx:px(56))
		local card = ui.card(
			uiCtx,
			{
				width = cardWidth,
				height = uiCtx:px(240),
				padding = uiCtx:px(28),
				gap = 0,
				radius = "lg",
				children = {
					div()
						:style(dropContent)
						:children({
							div()
								:style(dropIcon)
								:children(ui.icon(uiCtx, { name = drop.icon, size = uiCtx:px(42), colour = uiCtx:color("accent") })),
							text(drop.title):style(dropTitle),
							text(drop.copy):style(dropCopy)
						})
				}
			}
		)
		root:children(
			div()
				:style(dropBox)
				:blockPointer()
				:children(div():style(dropFrame):children(card))
		)
	end

	if rising ~= nil then
		local layer = sheet(app, rising, window, uiCtx, risen)
		if layer ~= nil then root:children(layer) end
	end
	addOverlays(app, window, 1, uiCtx, root)

	-- Everything this view asked for is kept; covers a changing page no longer asks for are
	-- given back before the next frame, so a scan cannot accumulate one texture per album.
	app.services.covers:sweep()

	return root
end

return shell
