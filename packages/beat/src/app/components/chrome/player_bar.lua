-- The bar along the bottom that follows the queue: the desktop one with transport, progress and
-- volume, and the phone's one row that opens the individual track view.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local ripple = require("beat-ui.ripple")
local iconGlyph = require("beat-ui.icon").glyph
local albumCard = require("beat.app.components.album_card")
local cover = require("beat.app.components.cover")
local progress = require("beat.app.components.progress")
local spectrumBackground = require("beat.app.components.spectrum_background")
local slider = require("beat.app.components.slider")
local metrics = require("beat.app.components.helpers.metrics")
local tapButton = require("beat.app.components.tap_button")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local memo = wonderland.memo

local spinner = require("beat.app.components.spinner")
local pointerOff = require("beat.app.components.helpers.pointer_off")

local playerBar = {}

-- The bar's pointer handler, one per app: moving onto the bar puts away what was shown for where the
-- pointer was. It is made once rather than on every frame the bar is drawn.
---@type table<beat.App, fun(): table?>
local hoverClearHandlers = setmetatable({}, { __mode = "k" })

--- The handler itself, made where it is asked for: a function that makes a closure is one the
--- compiler has to close an upvalue on, so the frame that only looks the handler up does not make
--- it.
---@param app beat.App
---@return fun(): table?
local function makeHoverClear(app)
	return function() return pointerOff(app) end
end

---@param app beat.App
---@return fun(): table?
local function hoverClearFor(app)
	local handler = hoverClearHandlers[app]
	if handler == nil then
		handler = makeHoverClear(app)
		hoverClearHandlers[app] = handler
	end
	return handler
end

-- What the bar's controls send, made once rather than once per frame: the bar is built on every
-- frame it is on, and a message names the action rather than the frame.
local TOGGLE_PLAY = { type = "togglePlay" }
local PREVIOUS = { type = "previous" }
---@type beat.NextMessage
local NEXT = { type = "next" }
local SHUFFLE = { type = "shuffle" }
local SHUFFLE_MENU = { type = "open", overlay = "menu", menu = "shuffle" }
---@type beat.OpenMessage
local SKIP_MENU = { type = "open", overlay = "menu", menu = "skip" }
local REPEAT = { type = "repeat" }
local OPEN_NOW_PLAYING = { type = "open", overlay = "now_playing" }
local TOGGLE_BAR_VOLUME = { type = "toggleBarVolume" }
local MUTE = { type = "mute" }

-- How far the bar's volume slider is out, 0 to 1, on the motion clock the motion service eases
-- when the volume icon is pressed.
local BAR_VOLUME_KEY = "playerBarVolume"
-- The slider is drawn at this many widths while it slides out: each is a style of its own, and a
-- dozen kept on the theme is what the sidebar's rail does for the same reason.
local BAR_VOLUME_STEPS = 12

-- The room on the left and right of the desktop bar, between the window's edges and the
-- transport and volume, in unscaled pixels.
local BAR_PADDING_X = 24
-- The space between the bottom of the cover and the seek bar under it, and how far the two of them
-- are lifted off the bar's centre line to make it, in unscaled pixels.
local SEEK_GAP = 13
local TRACK_LIFT = 8

-- The desktop bar's sizes, in unscaled pixels unless said otherwise.
-- Between the transport, the middle and the right side.
local BAR_GAP = 32
-- Between the transport's controls.
local CONTROL_GAP = 10
local CONTROL_SIZE = 28
local PLAY_SIZE = 38
local PLAY_GLYPH_SIZE = 20
-- The share of the window's width the middle takes, and the least it is squeezed to.
local PROGRESS_SHARE = 0.8
local PROGRESS_MIN_WIDTH = 120
local ART_SIZE = 40
local ART_GAP = 10
local INFO_MIN_WIDTH = 60
-- In scaled pixels: the cap is applied to the width as laid out.
local INFO_MAX_WIDTH = 210
local INFO_GAP = 2
local RIGHT_GAP = 8
local CHEVRON_SIZE = 30
local VOLUME_SIZE = 30
local VOLUME_INSET = 3
local VOLUME_PANEL_WIDTH = 190
local VOLUME_PAD = 12
local VOLUME_GAP = 8
local VOLUME_BORDER = 1
local VOLUME_PANEL_Z = 70
-- The cover under the slider while it is out: just under its pill, so a press anywhere else folds it.
local VOLUME_LAYER_Z = VOLUME_PANEL_Z - 1
local VOLUME_THUMB_SIZE = 12

-- The shuffle mark's glyph and badge, as shares of the button's size with a least size each;
-- the glyph's and the badge glyph's least sizes are in scaled pixels.
local SHUFFLE_GLYPH_SCALE = 0.8
local SHUFFLE_GLYPH_MIN = 16
local SHUFFLE_BADGE_SCALE = 0.5
local SHUFFLE_BADGE_MIN = 13
local SHUFFLE_BADGE_GLYPH_SCALE = 0.72
local SHUFFLE_BADGE_GLYPH_MIN = 8

-- The phone bar's sizes, in unscaled pixels; the padding and gap are theme spaces.
local MOBILE_BAR_HEIGHT = 64
local MOBILE_PAD = 12
local MOBILE_GAP = 10
local MOBILE_ART_SIZE = 42
local MOBILE_PLAY_SIZE = 40
local MOBILE_PLAY_HIT = 48
local MOBILE_PLAY_GLYPH_SIZE = 19
local MOBILE_NEXT_SIZE = 32
local MOBILE_NEXT_HIT = 56
local MOBILE_TEXT_MIN_WIDTH = 70
local MOBILE_INFO_GAP = 1
local MOBILE_LINE_HEIGHT = 2

-- What moving the bar's volume slider asks for, made once rather than on every frame.
---@param value number
---@return beat.Message
local function volumeChanged(value)
	return { type = "volume", value = value }
end

-- The glyph on the shuffle button's corner badge: the kind of shuffle that is on. A plain track
-- shuffle has no badge, so the button looks as it always has.
local SHUFFLE_BADGES = { albums = "disc", artists = "person" }

-- The shuffle button's mark when an album or artist shuffle is on: the usual glyph with the
-- mode's own glyph at its corner, so the button says which kind of shuffle is running without
-- opening its menu. A filled circle in the bar's own colour behind the glyph keeps it legible at
-- badge size. The boxes are the same for every frame at one size and are kept on the theme.
---@class beat.components.chrome.PlayerBarShuffleMark
---@field size number
---@field background string
---@field content wonderland.StyleBuilder
---@field glyph wonderland.StyleBuilder
---@field badge wonderland.StyleBuilder
---@field badgeGlyph number

---@param value unknown
---@return value is beat.components.chrome.PlayerBarShuffleMark
local function isShuffleMark(value)
	return type(value) == "table"
end

---@param theme beat.Theme
---@param size number
---@param background string # The colour behind the badge, the bar's own
---@return beat.components.chrome.PlayerBarShuffleMark
local function shuffleMarkStyles(theme, size, background)
	local cache = theme:cache()
	local kept = cache.playerBarShuffleMark
	if isShuffleMark(kept) and kept.size == size and kept.background == background then return kept end

	local glyphSize = math.max(SHUFFLE_GLYPH_MIN, math.floor(size * SHUFFLE_GLYPH_SCALE + 0.5))
	local badgeSize = math.max(theme:px(SHUFFLE_BADGE_MIN), math.floor(size * SHUFFLE_BADGE_SCALE + 0.5))
	kept = {
		size = size,
		background = background,
		content = sty():size(size, size),
		glyph = sty():size(glyphSize, glyphSize):offset((size - glyphSize) / 2, (size - glyphSize) / 2),
		badge = sty()
			:size(badgeSize, badgeSize):radius(theme:radius("circle")):bg(background):align("center"):justify("center")
			:offset(size - badgeSize, size - badgeSize),
		badgeGlyph = math.max(SHUFFLE_BADGE_GLYPH_MIN, math.floor(badgeSize * SHUFFLE_BADGE_GLYPH_SCALE + 0.5))
	}
	cache.playerBarShuffleMark = kept
	return kept
end

---@class beat.components.chrome.PlayerBarProps
---@field width number # The window's width
---@field ui beat.ui.Context

-- The album a bar draws when the track's own is not in the library. Its fields are written again
-- each frame rather than into a table a frame; a cover and a title only read them.
---@type beat.Album
local fallbackAlbum = {
	id = 0,
	key = "",
	title = "",
	artist = "",
	artistId = 0,
	tracks = {},
	modified = 0,
	trackCount = 0,
	duration = 0,
	coverPath = nil,
	coverTrack = nil
}

---@param app beat.App
---@param track beat.Track
---@return beat.Album
local function albumOf(app, track)
	local library = app.services.library.current
	local album = library ~= nil and library:album(track.albumId) or nil
	if album ~= nil then return album end

	fallbackAlbum.title = track.album
	fallbackAlbum.artist = track.artist
	fallbackAlbum.coverPath = track.coverPath
	fallbackAlbum.coverTrack = track
	return fallbackAlbum
end

-- The props the bar's cover, clocks and volume are built from, written again each frame: the
-- views read them and keep nothing, so one record each is enough.
---@type beat.components.CoverProps
local coverProps = { album = fallbackAlbum, size = 0 }
---@type beat.components.ProgressProps?
local progressProps
---@type beat.components.SliderProps?
local sliderProps

--- The styles the desktop bar is built from, which depend on the theme and on the window's width
--- and on nothing else: they are kept on the theme for the width they were built for rather than
--- made again every frame the bar is in, which is every frame.
---@class beat.components.chrome.PlayerBarStyles
---@field width number
---@field progressWidth number
---@field artSize number
---@field volumeSize number # The volume icon's hit area, and the slot it sits in on the right edge
---@field volumeSliderWidth number
---@field volumePanels { frame: wonderland.StyleBuilder, content: wonderland.StyleBuilder }[] # By step, built as the slider first reaches it
---@field volumePanelWidth number
---@field volumePanelHeight number
---@field volumeInset number
---@field empty wonderland.StyleBuilder
---@field controls wonderland.StyleBuilder
---@field play wonderland.StyleBuilder
---@field center wonderland.StyleBuilder
---@field track wonderland.StyleBuilder
---@field seek wonderland.StyleBuilder
---@field info wonderland.StyleBuilder
---@field title wonderland.StyleBuilder
---@field artist wonderland.StyleBuilder
---@field right wonderland.StyleBuilder
---@field volumeSlot wonderland.StyleBuilder
---@field bar wonderland.StyleBuilder
---@field row wonderland.StyleBuilder

---@param value unknown
---@return value is beat.components.chrome.PlayerBarStyles
local function isPlayerBarStyles(value)
	return type(value) == "table"
end

---@param value unknown
---@return value is wonderland.StyleBuilder
local function isStyleBuilder(value)
	return type(value) == "table"
end

---@param theme beat.Theme
---@param width number
---@return beat.components.chrome.PlayerBarStyles
local function barStyles(theme, width)
	local cache = theme:cache()
	local styles = cache.playerBar
	if isPlayerBarStyles(styles) and styles.width == width then return styles end

	-- The transport on the left, the track and its playhead in the middle across most of the bar,
	-- and the chevron and volume on the right. Each side is as wide as what is in it, and the row
	-- spreads what room is left evenly on both sides of the middle, so the middle is centred between
	-- the transport and the chevron rather than on the window with the empty room on one side.
	local margin = theme:px(BAR_PADDING_X)
	local gap = theme:px(BAR_GAP)
	local controlGap = theme:px(CONTROL_GAP)
	local controlsWidth = theme:px(CONTROL_SIZE) * 4 + theme:px(PLAY_SIZE) + controlGap * 4
	local rightWidth = theme:px(CHEVRON_SIZE) + theme:px(RIGHT_GAP) + theme:px(VOLUME_SIZE)
	local inner = width - margin * 2
	local progressWidth = math.max(
		theme:px(PROGRESS_MIN_WIDTH),
		math.min(math.floor(width * PROGRESS_SHARE), inner - controlsWidth - rightWidth - gap * 2)
	)

	local artSize = theme:px(ART_SIZE)
	local artGap = theme:px(ART_GAP)
	local infoWidth = math.max(theme:px(INFO_MIN_WIDTH), math.min(INFO_MAX_WIDTH, progressWidth - artSize - artGap))

	-- The volume slider slides out of the icon to the left, over the chevron and the end of the
	-- seek bar beside it: a pill a little taller than the icon, whose right end stays around the
	-- icon as it grows.
	local volumeSize = theme:px(VOLUME_SIZE)
	local volumeInset = theme:px(VOLUME_INSET)
	local volumePanelHeight = volumeSize + volumeInset * 2
	local volumePanelWidth = theme:px(VOLUME_PANEL_WIDTH)
	local volumePad = theme:px(VOLUME_PAD)
	local volumeGap = theme:px(VOLUME_GAP)
	local empty = cache.playerBarEmpty
	if not isStyleBuilder(empty) then empty = sty():h(0) end

	styles = {
		width = width,
		progressWidth = progressWidth,
		artSize = artSize,
		volumeSize = volumeSize,
		volumeSliderWidth = volumePanelWidth - volumePad - volumeGap - volumeSize - volumeInset,
		volumePanels = {},
		volumePanelWidth = volumePanelWidth,
		volumePanelHeight = volumePanelHeight,
		volumeInset = volumeInset,
		empty = empty,
		controls = sty():row():w(controlsWidth):h("auto"):align("center"):gap(controlGap),
		play = theme:fill(sty()
			:size(theme:px(PLAY_SIZE), theme:px(PLAY_SIZE)):radius(theme:radius("circle", "play")), "play"):align("center")
			:justify("center"),
		-- The cover sits just above the bar's centre line, which the transport is on; the seek bar
		-- hangs under it out of the flow, starting at the cover's left edge.
		center = sty():column():w(progressWidth):h(artSize + theme:px(TRACK_LIFT) * 2):align("start"):justify("start"),
		track = sty():row():w("auto"):h("auto"):gap(artGap):align("center"),
		seek = sty():w(progressWidth):h("auto"):offset(0, artSize + theme:px(SEEK_GAP)),
		info = sty():w(infoWidth):h("auto"):column():justify("center"):gap(INFO_GAP),
		title = theme:s():w(infoWidth):text(theme:type("base")):weight("semibold"):fg(theme:color("text")):ellipsis(),
		artist = theme:s():w(infoWidth):text(theme:type("sm")):fg(theme:color("muted")):ellipsis(),
		right = sty():row():w(rightWidth):h("auto"):gap(theme:px(RIGHT_GAP)):align("center"):justify("end"),
		volumeSlot = sty():size(volumeSize, volumeSize),
		bar = theme:fill(sty():row():wrel(1.0):h(metrics.playerBarHeight(theme)), "bar", true),
		row = sty()
			:row():wrel(1.0):hrel(1.0):pad(0, margin, 0, margin):gap(gap):align("center"):justify("space-between")
	}
	cache.playerBarEmpty = styles.empty
	cache.playerBar = styles

	return styles
end

--- The pill the volume slider sits in at one step of sliding out: a window as wide as how far it
--- has come, held against the icon's right edge, with the full-width content sliding through it
--- so the icon stays put and the slider is uncovered from the right.
---@param theme beat.Theme
---@param styles beat.components.chrome.PlayerBarStyles
---@param step number
---@return { frame: wonderland.StyleBuilder, content: wonderland.StyleBuilder }
local function volumePanel(theme, styles, step)
	local panel = styles.volumePanels[step]
	if panel ~= nil then return panel end

	local full, height, inset = styles.volumePanelWidth, styles.volumePanelHeight, styles.volumeInset
	local shown = math.floor(height + (full - height) * step / BAR_VOLUME_STEPS + 0.5)
	panel = {
		frame = theme:fill(sty()
			:w(shown):h(height):offset(styles.volumeSize + inset - shown, -inset):z(VOLUME_PANEL_Z):radius(theme:radius("full", "controls"))
			, "menu"):border(theme:px(VOLUME_BORDER), theme:color("border")),
		content = sty()
			:w(full):h(height):offset(shown - full, 0):row():align("center"):gap(theme:px(VOLUME_GAP))
			:pad(0, inset, 0, theme:px(VOLUME_PAD))
	}
	styles.volumePanels[step] = panel
	return panel
end

--- The bar's volume: an icon on the far right that slides a slider out to its left, over the
--- controls beside it, when it is pressed, and folds it back when it is pressed again. A
--- right-click mutes, which the icon did before it opened the slider.
---@param app beat.App
---@param ctx beat.ui.Context
---@param theme beat.Theme
---@param styles beat.components.chrome.PlayerBarStyles
---@return wonderland.Element
local function volumeControl(app, ctx, theme, styles)
	local values = app.services.settings.values
	local icon = ui.iconButton(ctx, {
		name = values.isMuted ? "mute" : "volume",
		size = styles.volumeSize,
		onClick = TOGGLE_BAR_VOLUME,
		key = "playerBar.volume"
	})
	icon:onContextMenu(MUTE)

	local out = app.services.motion.clock:get(BAR_VOLUME_KEY, 0)
	local step = math.floor(math.max(0, math.min(1, out)) * BAR_VOLUME_STEPS + 0.5)
	if step == 0 then return div():style(styles.volumeSlot):children(icon) end

	local panel = volumePanel(theme, styles, step)
	local value = values.isMuted ? 0 : values.volume
	local current = sliderProps
	if current == nil then
		current = {
			width = styles.volumeSliderWidth,
			value = value,
			min = 0,
			max = 1,
			onchange = volumeChanged,
			-- Every volume control shows the one setting, as `beat.components.volume` names it.
			instance = app.services.settings,
			trackColour = theme:color("text", 0.12),
			fillColour = theme:color("muted"),
			thumbColour = theme:color("text"),
			thumbSize = theme:px(VOLUME_THUMB_SIZE)
		}
		sliderProps = current
	else
		current.width, current.value, current.instance = styles.volumeSliderWidth, value, app.services.settings
		current.trackColour, current.fillColour = theme:color("text", 0.12), theme:color("muted")
		current.thumbColour, current.thumbSize = theme:color("text"), theme:px(VOLUME_THUMB_SIZE)
	end
	return div():style(styles.volumeSlot):children(
		div():style(panel.frame):clip():children(
			div():style(panel.content):children(slider.view(app, current), icon)
		)
	)
end

---@type wonderland.StyleBuilder?
local volumeLayerStyle = nil

--- The cover under the bar's volume slider while it is out: the whole window, the pointer's, and
--- a press anywhere but on the slider's pill folds it back rather than reaching what is under it,
--- as the layer under an anchored popup does. Nil while the slider is folded or folding.
---@param app beat.App
---@return wonderland.Element?
function playerBar.volumeLayer(app)
	if not app.services.motion:barVolumeOpen() then return nil end
	if volumeLayerStyle == nil then volumeLayerStyle = sty():fill():offset(0, 0):z(VOLUME_LAYER_Z) end
	return div():style(volumeLayerStyle):blockPointer():onClick(TOGGLE_BAR_VOLUME)
end

-- The inputs of the desktop bar's memoized pieces, written before each builder is called: the
-- bar sits on every frame, and closures made here would be upvalues the trace compiler closes
-- every time.
---@class beat.components.chrome.PlayerBarDesktopBuild
---@field app beat.App
---@field ctx beat.ui.Context
---@field theme beat.Theme
---@field styles beat.components.chrome.PlayerBarStyles
---@field width number
---@field track beat.Track?
---@field album beat.Album?
---@field player beat.Player
---@field playing boolean
---@field loading boolean
---@field shuffleMode string
---@field repeatMode string
---@field muted boolean
---@field volume number
---@field volumeStep number
local desktopBuild = {} --[[@as beat.components.chrome.PlayerBarDesktopBuild]]

---@type table?
local controlsVersion
---@type table?
local trackVersion
---@type table?
local rightVersion
---@type table?
local spectrumVersion

---@return wonderland.Element
local function buildControls()
	local app, ctx, theme, styles = desktopBuild.app, desktopBuild.ctx, desktopBuild.theme, desktopBuild.styles
	local isPlaying, loading = desktopBuild.playing, desktopBuild.loading
	local shuffleMode, repeatMode = desktopBuild.shuffleMode, desktopBuild.repeatMode
	local playMark = loading
			and spinner.view(app, theme:px(PLAY_GLYPH_SIZE), theme.playInk)
		or iconGlyph(ctx, isPlaying ? "pause" : "play", theme:px(PLAY_GLYPH_SIZE), theme.playInk)
	local shuffleSize = theme:px(CONTROL_SIZE)
	local shuffleButton
	local badge = SHUFFLE_BADGES[shuffleMode]
	if badge ~= nil then
		local mark = shuffleMarkStyles(theme, shuffleSize, theme:color("bar"))
		shuffleButton = ui.iconButton(ctx, {
			size = shuffleSize,
			content = div():style(mark.content):children({
				div():style(mark.glyph):children(
					iconGlyph(
						ctx,
						"shuffle",
						math.max(SHUFFLE_GLYPH_MIN, math.floor(shuffleSize * SHUFFLE_GLYPH_SCALE + 0.5)),
						theme:color("text")
					)
				),
				div():style(mark.badge):children(iconGlyph(ctx, badge, mark.badgeGlyph, theme:color("accent")))
			}),
			onClick = SHUFFLE,
			key = "playerBar.shuffle"
		})
	else
		shuffleButton = ui.iconButton(ctx, {
			name = "shuffle",
			size = shuffleSize,
			onClick = SHUFFLE,
			active = shuffleMode ~= "off",
			key = "playerBar.shuffle"
		})
	end
	shuffleButton:onContextMenu(SHUFFLE_MENU)

	local nextButton = ui.iconButton(ctx, {
		name = "next",
		size = theme:px(CONTROL_SIZE),
		onClick = NEXT,
		key = "playerBar.next"
	})
	nextButton:onContextMenu(SKIP_MENU)

	return div():style(styles.controls):children({
		shuffleButton,
		ui.iconButton(ctx, {
			name = "previous",
			size = theme:px(CONTROL_SIZE),
			onClick = PREVIOUS,
			key = "playerBar.previous"
		}),
		div():style(styles.play):onClick(TOGGLE_PLAY):children(playMark),
		nextButton,
		ui.iconButton(ctx, {
			name = repeatMode == "one" ? "repeatOne" : "repeat",
			size = theme:px(CONTROL_SIZE),
			onClick = REPEAT,
			active = repeatMode ~= "off",
			key = "playerBar.repeat"
		})
	})
end

---@return wonderland.Element
local function buildTrackBlock()
	local app, ctx, theme, styles = desktopBuild.app, desktopBuild.ctx, desktopBuild.theme, desktopBuild.styles
	local album, track = desktopBuild.album --[[@as beat.Album]], desktopBuild.track --[[@as beat.Track]]
	coverProps.album, coverProps.size, coverProps.radius = album, styles.artSize, theme:radius("sm", "covers")
	local art = cover.view(app, coverProps --[[@as beat.components.CoverProps]])
	local open = album.id ~= 0 and albumCard.actions(album).open or nil
	if open ~= nil then
		art:onClick(open)
		-- The album's own menu message, kept with the album: a right-click opens it at the pointer,
		-- and the bar's view makes no closure for it on any frame.
		art:onContextMenu(albumCard.actions(album).menu)
	end
	return div():style(styles.track):children({
		art,
		div():style(styles.info):onClick(open):children({
			text(track.title):style(styles.title),
			text(track.artist):style(styles.artist)
		})
	})
end

---@return wonderland.Element
local function buildRightBlock()
	local app, ctx, theme, styles = desktopBuild.app, desktopBuild.ctx, desktopBuild.theme, desktopBuild.styles
	return div():style(styles.right):children({
		ui.iconButton(ctx, {
			name = "chevronUp",
			size = theme:px(CHEVRON_SIZE),
			onClick = OPEN_NOW_PLAYING,
			key = "playerBar.nowPlaying"
		}),
		volumeControl(app, ctx, theme, styles)
	})
end

---@return wonderland.Element
local function buildSpectrum()
	return spectrumBackground.view(desktopBuild.app)
end

---@param app beat.App
---@param props beat.components.chrome.PlayerBarProps
---@return wonderland.Element
function playerBar.view(app, props)
	local width = props.width
	local ctx = props.ui
	local theme = app.services.appearance.theme
	local styles = barStyles(theme, width)
	local playback = app.services.playback
	local track = playback:current()
	local player = playback.player
	if track == nil then return div():style(styles.empty) end

	local album = albumOf(app, track)
	local isPlaying = player:isPlaying()
	local loading = player:isLoading()
	local queue = player.queue
	local shuffleMode = queue ~= nil and queue.shuffleMode or "off"
	local repeatMode = queue ~= nil and queue.repeatMode or "off"
	local values = app.services.settings.values
	local isMuted, volume = values.isMuted, values.volume
	local out = app.services.motion.clock:get(BAR_VOLUME_KEY, 0)
	local volumeStep = math.floor(math.max(0, math.min(1, out)) * BAR_VOLUME_STEPS + 0.5)
	local spectrum = playback.spectrum
	local mix = theme.mix

	-- The track block's cover is still asked for every frame, outside the memo, so its texture
	-- stays marked on screen for the cover sweep; the asset is part of the version.
	local coverAsset = app.services.covers:request(album, styles.artSize)

	local rippleGeneration = ripple.generation
	local controls = controlsVersion
	if
		controls == nil
		or controls.rippleGeneration ~= rippleGeneration
		or controls.app ~= app
		or controls.theme ~= theme
		or controls.mix ~= mix
		or controls.assets ~= app.assets
		or controls.width ~= width
		or controls.playing ~= isPlaying
		or controls.loading ~= loading
		or controls.shuffleMode ~= shuffleMode
		or controls.repeatMode ~= repeatMode
	then
		controls = {
			rippleGeneration = rippleGeneration,
			app = app,
			theme = theme,
			mix = mix,
			assets = app.assets,
			width = width,
			playing = isPlaying,
			loading = loading,
			shuffleMode = shuffleMode,
			repeatMode = repeatMode
		}
		controlsVersion = controls
	end

	local trackDraw = trackVersion
	if
		trackDraw == nil
		or trackDraw.app ~= app
		or trackDraw.theme ~= theme
		or trackDraw.mix ~= mix
		or trackDraw.assets ~= app.assets
		or trackDraw.width ~= width
		or trackDraw.trackId ~= track.id
		or trackDraw.title ~= track.title
		or trackDraw.artist ~= track.artist
		or trackDraw.albumId ~= track.albumId
		or trackDraw.albumIdValue ~= album.id
		or trackDraw.albumTitle ~= album.title
		or trackDraw.coverAsset ~= coverAsset
	then
		trackDraw = {
			app = app,
			theme = theme,
			mix = mix,
			assets = app.assets,
			width = width,
			trackId = track.id,
			title = track.title,
			artist = track.artist,
			albumId = track.albumId,
			albumIdValue = album.id,
			albumTitle = album.title,
			coverAsset = coverAsset
		}
		trackVersion = trackDraw
	end

	local settingsRevision = app.services.settings.revision
	local right = rightVersion
	if
		right == nil
		or right.rippleGeneration ~= rippleGeneration
		or right.app ~= app
		or right.theme ~= theme
		or right.mix ~= mix
		or right.assets ~= app.assets
		or right.width ~= width
		or right.muted ~= isMuted
		or right.volume ~= volume
		or right.volumeStep ~= volumeStep
		or right.settingsRevision ~= settingsRevision
	then
		right = {
			rippleGeneration = rippleGeneration,
			app = app,
			theme = theme,
			mix = mix,
			assets = app.assets,
			width = width,
			muted = isMuted,
			volume = volume,
			volumeStep = volumeStep,
			settingsRevision = settingsRevision
		}
		rightVersion = right
	end

	local visualiser = spectrumBackground.enabled(app)
	local spectrumDraw = spectrumVersion
	if
		spectrumDraw == nil
		or spectrumDraw.app ~= app
		or spectrumDraw.theme ~= theme
		or spectrumDraw.mix ~= mix
		or spectrumDraw.spectrum ~= spectrum
		or spectrumDraw.visualiser ~= visualiser
	then
		spectrumDraw = {
			app = app,
			theme = theme,
			mix = mix,
			spectrum = spectrum,
			visualiser = visualiser
		}
		spectrumVersion = spectrumDraw
	end

	desktopBuild.app, desktopBuild.ctx, desktopBuild.theme, desktopBuild.styles = app, ctx, theme, styles
	desktopBuild.width, desktopBuild.track, desktopBuild.album = width, track, album
	desktopBuild.player, desktopBuild.playing, desktopBuild.loading = player, isPlaying, loading
	desktopBuild.shuffleMode, desktopBuild.repeatMode = shuffleMode, repeatMode
	desktopBuild.muted, desktopBuild.volume, desktopBuild.volumeStep = isMuted, volume, volumeStep

	local controlsElement = memo("playerBar.controls", controls, buildControls)
	local trackElement = memo("playerBar.track", trackDraw, buildTrackBlock)
	local rightElement = memo("playerBar.right", right, buildRightBlock)
	local spectrumElement = memo("playerBar.spectrum", spectrumDraw, buildSpectrum)
	-- The memo may have restored the strip without running its builder; the mark still has to say
	-- the frame draws the meter.
	spectrumBackground.claim(app)

	local currentProgress = progressProps
	if currentProgress == nil then
		-- The clocks are left to the now-playing screen: the bar has the seek bar alone, end to end.
		currentProgress = { track = track, player = player, width = styles.progressWidth, bare = true }
		progressProps = currentProgress
	else
		currentProgress.track, currentProgress.player, currentProgress.width = track, player, styles.progressWidth
	end
	local center = div():style(styles.center):children({
		trackElement,
		div():style(styles.seek):children(progress.view(app, currentProgress))
	})

	return div():style(styles.bar):onMouseMove(hoverClearFor(app)):children(
		spectrumElement,
		div():style(styles.row):children(controlsElement, center, rightElement)
	)
end

--- Where the cover is in the bar, from the bar's own corner: where the full player's grows out of.
---@param theme beat.Theme
---@param width number # The window's
---@param mobile boolean
---@return number x
---@return number y
---@return number size
function playerBar.artPlace(theme, width, mobile)
	if mobile then
		local size = theme:px(MOBILE_ART_SIZE)
		return theme:space(MOBILE_PAD), (theme:px(MOBILE_BAR_HEIGHT) - size) / 2, size
	end
	local styles = barStyles(theme, width)
	local margin, size = theme:px(BAR_PADDING_X), styles.artSize
	local controls = theme:px(CONTROL_SIZE) * 4 + theme:px(PLAY_SIZE) + theme:px(CONTROL_GAP) * 4
	local right = theme:px(CHEVRON_SIZE) + theme:px(RIGHT_GAP) + theme:px(VOLUME_SIZE)
	local spare = width - margin * 2 - controls - right - styles.progressWidth
	return margin + controls + spare / 2, (metrics.playerBarHeight(theme) - size) / 2, size
end

--- The phone bar's styles, kept for the same reason the desktop bar's are.
---@class beat.components.chrome.PlayerBarMobileStyles
---@field width number
---@field artSize number
---@field nextSize number
---@field nextHit number
---@field empty wonderland.StyleBuilder
---@field bar wonderland.StyleBuilder
---@field row wonderland.StyleBuilder
---@field info wonderland.StyleBuilder
---@field title wonderland.StyleBuilder
---@field artist wonderland.StyleBuilder
---@field play wonderland.StyleBuilder
---@field playHit wonderland.StyleBuilder
---@field lineHeight number
---@field line string
---@field played string

---@param value unknown
---@return value is beat.components.chrome.PlayerBarMobileStyles
local function isPlayerBarMobileStyles(value)
	return type(value) == "table"
end

---@param theme beat.Theme
---@param width number
---@return beat.components.chrome.PlayerBarMobileStyles
local function mobileStyles(theme, width)
	local cache = theme:cache()
	local styles = cache.playerBarMobile
	if isPlayerBarMobileStyles(styles) and styles.width == width then return styles end

	local pad = theme:space(MOBILE_PAD)
	local artSize = theme:px(MOBILE_ART_SIZE)
	local playSize = theme:px(MOBILE_PLAY_SIZE)
	local nextSize = theme:px(MOBILE_NEXT_SIZE)
	-- A thumb needs more than a glyph: each control answers over a larger transparent box, and the
	-- text gets only what the boxes leave. The 56 box still fits the bar's 64.
	local playHit = math.max(playSize, theme:px(MOBILE_PLAY_HIT))
	local nextHit = math.max(nextSize, theme:px(MOBILE_NEXT_HIT))
	local gap = theme:space(MOBILE_GAP)
	local textWidth = math.max(theme:px(MOBILE_TEXT_MIN_WIDTH), width - pad * 2 - artSize - playHit - nextHit - gap * 3)
	local empty = cache.playerBarEmpty
	if not isStyleBuilder(empty) then empty = sty():h(0) end

	styles = {
		width = width,
		artSize = artSize,
		nextSize = nextSize,
		nextHit = nextHit,
		empty = empty,
		-- The bar's background is a box of its own so the meter, a layer behind the row, is not
		-- inset by the row's padding: the same shape as the desktop bar.
		bar = theme:fill(sty():row():wrel(1.0):h(theme:px(MOBILE_BAR_HEIGHT)), "bar", true),
		row = sty():row():wrel(1.0):hrel(1.0):pad(0, pad, 0, pad):gap(gap):align("center"),
		info = sty():column():w(textWidth):hrel(1.0):justify("center"):gap(MOBILE_INFO_GAP),
		title = theme:s():w(textWidth):text(theme:type("sm")):weight("semibold"):fg(theme:color("text")):ellipsis(),
		artist = theme:s():w(textWidth):text(theme:type("sm")):fg(theme:color("muted")):ellipsis(),
		play = theme:fill(sty()
			:size(playSize, playSize):radius(theme:radius("circle", "play")), "play"):align("center"):justify("center"),
		-- The transparent box the play control's circle is centred in, so the circle stays 40 and
		-- the target under it is 48.
		playHit = sty():size(playHit, playHit):align("center"):justify("center"),
		-- The two colours of the strip of playhead at the bottom, and the height of it.
		lineHeight = math.max(MOBILE_LINE_HEIGHT, theme:px(MOBILE_LINE_HEIGHT)),
		line = theme:color("text", 0.1),
		played = theme:color("accent")
	}
	cache.playerBarEmpty = styles.empty
	cache.playerBarMobile = styles

	return styles
end

--- The phone mini player: one row above the bottom tabs, over the same spectrum the desktop bar
--- draws. The whole row opens the individual track view; the play and next controls inside it
--- keep their own actions.
-- What the phone bar's playhead strip draws from, written when the bar is built and read when the
-- strip is drawn: the bar is rebuilt every frame, and a closure made in the view is one the trace
-- compiler gives up on.
---@class beat.components.chrome.PlayerBarProgressDraw
---@field playback beat.PlaybackService?
---@field track beat.Track?
---@field lineHeight number
---@field line string
---@field played string

---@type beat.components.chrome.PlayerBarProgressDraw
local progressDraw = { playback = nil, track = nil, lineHeight = 0, line = "", played = "" }

---@param canvas wonderland.Canvas
local function drawProgress(canvas)
	local playback = progressDraw.playback
	local track = progressDraw.track
	if playback == nil or track == nil then return end
	-- The place in the track is read when the strip is drawn, not when the view was built: a
	-- repaint moves it without the row being laid out again.
	local duration = track.duration > 0 and track.duration or playback.player:duration()
	local position = playback:shownPosition()
	local fraction = duration > 0 ? math.max(0, math.min(1, position / duration)) : 0
	local line = progressDraw.lineHeight

	canvas:rect(0, canvas.height - line, canvas.width, line, progressDraw.line)
	if fraction > 0 then
		canvas:rect(0, canvas.height - line, math.floor(canvas.width * fraction), line, progressDraw.played)
	end
end

-- The props the phone bar's next control is built from, written again each frame.
---@type beat.components.TapButtonProps?
local nextControlProps

--- The phone bar's play control: a circle in a larger transparent box, so the glyph can be small
--- and the thumb's target still its own.
---@param app beat.App
---@param ctx beat.ui.Context
---@param theme beat.Theme
---@param playing boolean
---@param loading boolean
---@param styles beat.components.chrome.PlayerBarMobileStyles
local function playControl(app, ctx, theme, playing, loading, styles)
	local mark = loading
			and spinner.view(app, theme:px(MOBILE_PLAY_GLYPH_SIZE), theme.playInk)
		or iconGlyph(ctx, playing ? "pause" : "play", theme:px(MOBILE_PLAY_GLYPH_SIZE), theme.playInk)
	return div():style(styles.playHit):onClick(TOGGLE_PLAY):children(
		div():style(styles.play):children(mark)
	)
end

--- The phone bar's one row: the track's cover and words, its play control and the next button.
---@param app beat.App
---@param ctx beat.ui.Context
---@param theme beat.Theme
---@param styles beat.components.chrome.PlayerBarMobileStyles
---@param track beat.Track
---@param album beat.Album
---@param playing boolean
---@param loading boolean
local function mobileRow(app, ctx, theme, styles, track, album, playing, loading)
	local playback = app.services.playback
	progressDraw.playback, progressDraw.track = playback, track
	progressDraw.lineHeight, progressDraw.line, progressDraw.played = styles.lineHeight, styles.line, styles.played
	coverProps.album, coverProps.size, coverProps.radius = album, styles.artSize, theme:radius("sm", "covers")
	local nextProps = nextControlProps
	if nextProps == nil then
		nextProps = {
			name = "next",
			size = styles.nextSize,
			hit = styles.nextHit,
			onClick = NEXT,
			key = "playerBar.mobile.next"
		}
		nextControlProps = nextProps
	else
		nextProps.name, nextProps.size, nextProps.hit, nextProps.onClick = "next", styles.nextSize, styles.nextHit, NEXT
		nextProps.key = "playerBar.mobile.next"
	end
	local nextButton = tapButton.view(ctx, nextProps)
	nextButton:onContextMenu(SKIP_MENU)
	return div():style(styles.row):canvas(drawProgress):children(
		cover.view(app, coverProps --[[@as beat.components.CoverProps]]),
		div():style(styles.info):children(text(track.title):style(styles.title), text(track.artist):style(styles.artist)),
		playControl(app, ctx, theme, playing, loading, styles),
		nextButton
	)
end

---@class beat.components.chrome.PlayerBarMobileBuild
---@field app beat.App
---@field ctx beat.ui.Context
---@field theme beat.Theme
---@field styles beat.components.chrome.PlayerBarMobileStyles
---@field track beat.Track
---@field album beat.Album
---@field playing boolean
---@field loading boolean
local mobileBuild = {} --[[@as beat.components.chrome.PlayerBarMobileBuild]]

---@type table?
local mobileVersion

---@return wonderland.Element
local function buildMobileBar()
	local s = mobileBuild
	local row = mobileRow(s.app, s.ctx, s.theme, s.styles, s.track, s.album, s.playing, s.loading)
	return div():style(s.styles.bar):onClick(OPEN_NOW_PLAYING):children(spectrumBackground.view(s.app), row)
end

---@param app beat.App
---@param props beat.components.chrome.PlayerBarProps
---@return wonderland.Element
function playerBar.mobile(app, props)
	local width = props.width
	local ctx = props.ui
	local theme = app.services.appearance.theme
	local styles = mobileStyles(theme, width)
	local playback = app.services.playback
	local track = playback:current()
	local playing = playback.player:isPlaying()
	local loading = playback.player:isLoading()
	if track == nil then return div():style(styles.empty) end

	local album = albumOf(app, track)
	local coverAsset = app.services.covers:request(album, styles.artSize)

	-- The progress strip's draw reads these when the frame is painted, so they are written every
	-- frame even when the memo restores the row around the canvas.
	progressDraw.playback, progressDraw.track = playback, track
	progressDraw.lineHeight, progressDraw.line, progressDraw.played = styles.lineHeight, styles.line, styles.played

	local version = mobileVersion
	local mix = theme.mix
	local spectrum = playback.spectrum
	local visualiser = spectrumBackground.enabled(app)
	local rippleGeneration = ripple.generation
	if
		version == nil
		or version.rippleGeneration ~= rippleGeneration
		or version.app ~= app
		or version.theme ~= theme
		or version.mix ~= mix
		or version.assets ~= app.assets
		or version.width ~= width
		or version.spectrum ~= spectrum
		or version.visualiser ~= visualiser
		or version.track ~= track
		or version.trackId ~= track.id
		or version.title ~= track.title
		or version.artist ~= track.artist
		or version.albumId ~= track.albumId
		or version.duration ~= track.duration
		or version.album ~= album
		or version.albumIdValue ~= album.id
		or version.albumTitle ~= album.title
		or version.albumArtist ~= album.artist
		or version.coverAsset ~= coverAsset
		or version.playing ~= playing
		or version.loading ~= loading
	then
		version = {
			rippleGeneration = rippleGeneration,
			app = app,
			theme = theme,
			mix = mix,
			assets = app.assets,
			width = width,
			spectrum = spectrum,
			visualiser = visualiser,
			track = track,
			trackId = track.id,
			title = track.title,
			artist = track.artist,
			albumId = track.albumId,
			duration = track.duration,
			album = album,
			albumIdValue = album.id,
			albumTitle = album.title,
			albumArtist = album.artist,
			coverAsset = coverAsset,
			playing = playing,
			loading = loading
		}
		mobileVersion = version
	end

	mobileBuild.app, mobileBuild.ctx, mobileBuild.theme, mobileBuild.styles = app, ctx, theme, styles
	mobileBuild.track, mobileBuild.album = track, album
	mobileBuild.playing, mobileBuild.loading = playing, loading

	local element = memo("playerBar.mobile", version, buildMobileBar)
	spectrumBackground.claim(app)
	return element
end

return playerBar
