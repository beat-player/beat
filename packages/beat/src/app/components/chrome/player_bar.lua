-- The bar along the bottom that follows the queue: the desktop one with transport, progress and
-- volume, and the phone's one row that opens the individual track view.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local iconGlyph = require("beat-ui.icon").glyph
local albumCard = require("beat.app.components.album_card")
local cover = require("beat.app.components.cover")
local progress = require("beat.app.components.progress")
local spectrumBackground = require("beat.app.components.spectrum_background")
local tapButton = require("beat.app.components.tap_button")
local volume = require("beat.app.components.volume")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local spinner = require("beat.app.components.spinner")

local playerBar = {}

-- The bar's pointer handler, one per app: moving off a playlist row in the rail drops the tooltip
-- the rail showed. It reads the sidebar's state when it is called, and the handler is made once
-- rather than on every frame the bar is drawn.
---@type table<beat.App, fun(): table?>
local hoverClearHandlers = setmetatable({}, { __mode = "k" })

--- The handler itself, made where it is asked for: a function that makes a closure is one the
--- compiler has to close an upvalue on, so the frame that only looks the handler up does not make
--- it.
---@param app beat.App
---@return fun(): table?
local function makeHoverClear(app)
	return function()
		if app.services.sidebar.hover ~= nil then return { type = "hoverPlaylist", id = nil } end
		return nil
	end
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

	local glyphSize = math.max(16, math.floor(size * 0.8 + 0.5))
	local badgeSize = math.max(theme:px(13), math.floor(size * 0.5 + 0.5))
	kept = {
		size = size,
		background = background,
		content = sty():size(size, size),
		glyph = sty():size(glyphSize, glyphSize):offset((size - glyphSize) / 2, (size - glyphSize) / 2),
		badge = sty()
			:size(badgeSize, badgeSize):radius(theme:radius("full")):bg(background):align("center"):justify("center")
			:offset(size - badgeSize, size - badgeSize),
		badgeGlyph = math.max(8, math.floor(badgeSize * 0.72 + 0.5))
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
---@type beat.components.VolumeProps?
local volumeProps

--- The styles the desktop bar is built from, which depend on the theme and on the window's width
--- and on nothing else: they are kept on the theme for the width they were built for rather than
--- made again every frame the bar is in, which is every frame.
---@class beat.components.chrome.PlayerBarStyles
---@field width number
---@field progressWidth number
---@field volumeTrackWidth number
---@field empty wonderland.StyleBuilder
---@field controls wonderland.StyleBuilder
---@field play wonderland.StyleBuilder
---@field cards wonderland.StyleBuilder
---@field left wonderland.StyleBuilder
---@field info wonderland.StyleBuilder
---@field title wonderland.StyleBuilder
---@field artist wonderland.StyleBuilder
---@field right wonderland.StyleBuilder
---@field clocks wonderland.StyleBuilder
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

	local wide = width > 1180
	local progressWidth = wide ? (theme:px(240)) : (theme:px(160))
	local sideWidth = math.max(theme:px(280), progressWidth + theme:px(44))
	local empty = cache.playerBarEmpty
	if not isStyleBuilder(empty) then empty = sty():h(0) end

	styles = {
		width = width,
		progressWidth = progressWidth,
		volumeTrackWidth = progressWidth - theme:px(34) * 2 - theme:px(8) * 2,
		empty = empty,
		controls = sty():row():align("center"):justify("center"):gap(theme:px(10)),
		play = sty()
			:size(theme:px(38), theme:px(38)):radius(theme:radius("full")):bg(theme:color("accent")):align("center")
			:justify("center"),
		cards = sty():row():w(wide and theme:px(300) or theme:px(220)):h("auto"):align("center"):justify("center"),
		left = sty():row():w(sideWidth):h("auto"):gap(theme:px(14)):align("center"),
		info = sty():w(210):h("auto"):column():justify("center"):gap(2),
		title = theme:s():w(210):text(theme:type("base")):weight("semibold"):fg(theme:color("text")):ellipsis(),
		artist = theme:s():w(210):text(theme:type("sm")):fg(theme:color("muted")):ellipsis(),
		right = sty():row():w(sideWidth):h("auto"):gap(theme:px(14)):align("center"):justify("end"),
		clocks = sty():column():w(progressWidth):h("auto"):justify("center"):align("end"):gap(theme:px(6)),
		bar = sty():row():wrel(1.0):h(theme:px(88)):bg(theme:color("surface")),
		row = sty()
			:row():wrel(1.0):hrel(1.0):pad(0, theme:px(16), 0, theme:px(16)):gap(theme:px(14)):align("center")
			:justify("space-between")
	}
	cache.playerBarEmpty = styles.empty
	cache.playerBar = styles

	return styles
end

---@param app beat.App
---@param props beat.components.chrome.PlayerBarProps
---@return wonderland.Element
function playerBar.view(app, props)
	local width = props.width
	local ctx = props.ui
	local theme = app.services.appearance.theme
	local styles = barStyles(theme, width)
	local track = app.services.playback:current()
	local player = app.services.playback.player
	if track == nil then return div():style(styles.empty) end

	local album = albumOf(app, track)
	coverProps.album, coverProps.size, coverProps.radius = album, theme:px(56), theme:radius("sm")
	local art = cover.view(app, coverProps --[[@as beat.components.CoverProps]])
	if album.id ~= 0 then
		art:onClick({ type = "navigate", page = { kind = "album", id = album.id } })
		-- The album's own menu message, kept with the album: a right-click opens it at the pointer,
		-- and the bar's view makes no closure for it on any frame.
		art:onContextMenu(albumCard.actions(album).menu)
	end

	local isPlaying = player:isPlaying()
	local loading = player:isLoading()
	local playMark = loading
			and spinner.view(app, theme:px(20), theme.accentInk)
		or iconGlyph(ctx, isPlaying ? "pause" : "play", theme:px(20), theme.accentInk)
	local queue = player.queue
	local shuffleMode = queue ~= nil and queue.shuffleMode or "off"
	local shuffleSize = theme:px(28)
	local shuffleButton
	local badge = SHUFFLE_BADGES[shuffleMode]
	if badge ~= nil then
		local mark = shuffleMarkStyles(theme, shuffleSize, theme:color("surface"))
		shuffleButton = ui.iconButton(ctx, {
			size = shuffleSize,
			content = div():style(mark.content):children({
				div():style(mark.glyph):children(
					iconGlyph(ctx, "shuffle", math.max(16, math.floor(shuffleSize * 0.8 + 0.5)), theme:color("text"))
				),
				div():style(mark.badge):children(iconGlyph(ctx, badge, mark.badgeGlyph, theme:color("accent")))
			}),
			onClick = SHUFFLE
		})
	else
		shuffleButton = ui.iconButton(ctx, {
			name = "shuffle",
			size = shuffleSize,
			onClick = SHUFFLE,
			active = shuffleMode ~= "off"
		})
	end
	shuffleButton:onContextMenu(SHUFFLE_MENU)

	local nextButton = ui.iconButton(ctx, { name = "next", size = theme:px(28), onClick = NEXT })
	nextButton:onContextMenu(SKIP_MENU)

	local controls = div():style(styles.controls):children({
		shuffleButton,
		ui.iconButton(ctx, { name = "previous", size = theme:px(28), onClick = PREVIOUS }),
		div():style(styles.play):onClick(TOGGLE_PLAY):children(playMark),
		nextButton,
		ui.iconButton(ctx, {
			name = player.queue?.repeatMode == "one" ? "repeatOne" : "repeat",
			size = theme:px(28),
			onClick = REPEAT,
			active = player.queue and player.queue.repeatMode ~= "off"
		})
	})

	local cards = div():style(styles.cards):children(controls)
	local progressWidth = styles.progressWidth

	local left = div():style(styles.left):children({
		art,
		div():style(styles.info):onClick(album.id ~= 0 ? { type = "navigate", page = { kind = "album", id = album.id } } : nil):children({
			text(track.title):style(styles.title),
			text(track.artist):style(styles.artist)
		})
	})
	local currentProgress = progressProps
	if currentProgress == nil then
		currentProgress = { track = track, player = player, width = progressWidth }
		progressProps = currentProgress
	else
		currentProgress.track, currentProgress.player, currentProgress.width = track, player, progressWidth
	end
	local currentVolume = volumeProps
	if currentVolume == nil then
		currentVolume = { width = progressWidth, trackWidth = styles.volumeTrackWidth, ui = ctx }
		volumeProps = currentVolume
	else
		currentVolume.width, currentVolume.trackWidth, currentVolume.ui = progressWidth, styles.volumeTrackWidth, ctx
	end
	local right = div():style(styles.right):children({
		div():style(styles.clocks):children({
			progress.view(app, currentProgress),
			volume.view(app, currentVolume)
		}),
		ui.iconButton(ctx, { name = "chevronUp", size = theme:px(30), onClick = OPEN_NOW_PLAYING })
	})

	return div():style(styles.bar):onMouseMove(hoverClearFor(app)):children(
		spectrumBackground.view(app),
		div():style(styles.row):children(left, cards, right)
	)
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

	local pad = theme:space(12)
	local artSize = theme:px(42)
	local playSize = theme:px(40)
	local nextSize = theme:px(32)
	-- A thumb needs more than a glyph: each control answers over a larger transparent box, and the
	-- text gets only what the boxes leave. The 56 box still fits the bar's 64.
	local playHit = math.max(playSize, theme:px(48))
	local nextHit = math.max(nextSize, theme:px(56))
	local gap = theme:space(10)
	local textWidth = math.max(theme:px(70), width - pad * 2 - artSize - playHit - nextHit - gap * 3)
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
		bar = sty():row():wrel(1.0):h(theme:px(64)):bg(theme:color("surface")),
		row = sty():row():wrel(1.0):hrel(1.0):pad(0, pad, 0, pad):gap(gap):align("center"),
		info = sty():column():w(textWidth):hrel(1.0):justify("center"):gap(1),
		title = theme:s():w(textWidth):text(theme:type("sm")):weight("semibold"):fg(theme:color("text")):ellipsis(),
		artist = theme:s():w(textWidth):text(theme:type("xs")):fg(theme:color("muted")):ellipsis(),
		play = sty()
			:size(playSize, playSize):radius(theme:radius("full")):bg(theme:color("accent")):align("center"):justify("center"),
		-- The transparent box the play control's circle is centred in, so the circle stays 40 and
		-- the target under it is 48.
		playHit = sty():size(playHit, playHit):align("center"):justify("center"),
		-- The two colours of the strip of playhead at the bottom, and the height of it.
		lineHeight = math.max(2, theme:px(2)),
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
	local position = playback.player:position()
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
			and spinner.view(app, theme:px(19), theme.accentInk)
		or iconGlyph(ctx, playing ? "pause" : "play", theme:px(19), theme.accentInk)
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
	coverProps.album, coverProps.size, coverProps.radius = album, styles.artSize, theme:radius("sm")
	local nextProps = nextControlProps
	if nextProps == nil then
		nextProps = { name = "next", size = styles.nextSize, hit = styles.nextHit, onClick = NEXT }
		nextControlProps = nextProps
	else
		nextProps.name, nextProps.size, nextProps.hit, nextProps.onClick = "next", styles.nextSize, styles.nextHit, NEXT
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

---@param app beat.App
---@param props beat.components.chrome.PlayerBarProps
---@return wonderland.Element
function playerBar.mobile(app, props)
	local width = props.width
	local ctx = props.ui
	local theme = app.services.appearance.theme
	local styles = mobileStyles(theme, width)
	local track = app.services.playback:current()
	local playing = app.services.playback.player:isPlaying()
	local loading = app.services.playback.player:isLoading()
	if track == nil then return div():style(styles.empty) end

	local album = albumOf(app, track)

	local row = mobileRow(app, ctx, theme, styles, track, album, playing, loading)

	-- The meter is the desktop bar's own, put behind the row: it reads the levels when the frame
	-- is drawn, so the app's repaints move it while the music plays and leave it still once it stops.
	-- The bar answers a press itself, but a press in one of the controls meets that control first:
	-- the enlarged boxes take their presses without the track view opening under them.
	return div():style(styles.bar):onClick(OPEN_NOW_PLAYING):children(spectrumBackground.view(app), row)
end

return playerBar
