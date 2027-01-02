-- The playing track as the whole screen: the cover, the controls and the panels that open from
-- them. It is opened over the page rather than replacing it, so what is left of the app stays
-- underneath while a transition runs.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local albumCard = require("beat.app.components.album_card")
local cover = require("beat.app.components.cover")
local progress = require("beat.app.components.progress")
local spectrumBackground = require("beat.app.components.spectrum_background")
local spinner = require("beat.app.components.spinner")
local styles = require("beat.app.components.helpers.styles")
local metrics = require("beat.app.components.helpers.metrics")
local longText = require("beat.app.services.long_text")
local measure = require("beat.app.components.helpers.measure")
local popup = require("beat.app.components.popup")
local playerBar = require("beat.app.components.chrome.player_bar")
local tapButton = require("beat.app.components.tap_button")
local names = require("beat.music.names")
local pageLayout = require("beat.app.components.page_layout")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local time = wonderland.time

-- The shuffle button's mode menu and the skip button's group menu, and the mark that says an
-- album or artist shuffle is on.
---@type beat.OpenMessage
local SHUFFLE_MENU = { type = "open", overlay = "menu", menu = "shuffle" }
---@type beat.OpenMessage
local SKIP_MENU = { type = "open", overlay = "menu", menu = "skip" }
---@type beat.ShuffleMessage
local SHUFFLE = { type = "shuffle" }

-- The screen's own controls: fixed messages, made once rather than once per frame the screen is
-- built again while the playhead moves.
---@type beat.ExpandNowPlayingMessage
local EXPAND = { type = "expandNowPlaying", open = false }
---@type beat.ToggleQueueMessage
local TOGGLE_QUEUE = { type = "toggleQueue" }
---@type beat.ToggleMoreMessage
local TOGGLE_MORE = { type = "toggleMore" }
---@type beat.OpenMessage
local OPEN_LYRICS = { type = "open", overlay = "lyrics" }
---@type beat.ToggleEqualizerMessage
local TOGGLE_EQUALIZER = { type = "toggleEqualizer" }
---@type beat.TogglePlayMessage
local TOGGLE_PLAY = { type = "togglePlay" }
---@type beat.RepeatMessage
local REPEAT = { type = "repeat" }
---@type beat.NextMessage
local NEXT = { type = "next" }
---@type beat.PreviousMessage
local PREVIOUS = { type = "previous" }
---@type beat.ToggleVolumeMessage
local TOGGLE_VOLUME = { type = "toggleVolume" }

-- The meter behind the screen, the same on every build.
local SPECTRUM = { intensity = 0.7, reach = 0.8, bold = true }

-- What the tap buttons, the glyphs, the cover and the progress bar are asked for, written again
-- for each one: each reads its props and keeps nothing, and the screen is built again every
-- second a track plays.
---@type beat.components.TapButtonProps
local tapProps = { name = "", size = 0, hit = 0, onClick = NEXT }
---@type beat.ui.IconProps
local iconProps = { name = "", size = 0, colour = "" }
---@type beat.components.CoverProps
local coverProps = { album = nil --[[@as beat.Album]], size = 0, radius = 0, glow = true }
---@type beat.components.ProgressProps
local progressProps = { track = nil --[[@as beat.Track]], player = nil --[[@as beat.Player]], width = 0, mobile = false }

---@param ctx beat.ui.Context
---@param name string
---@param size number
---@param hit number
---@param onClick beat.Message
---@param active boolean?
---@return wonderland.Element
local function tap(ctx, name, size, hit, onClick, active)
	tapProps.name, tapProps.size, tapProps.hit, tapProps.onClick, tapProps.active = name, size, hit, onClick, active
	return tapButton.view(ctx, tapProps)
end

---@param ctx beat.ui.Context
---@param name string
---@param size number
---@param colour string
---@return wonderland.Element
local function glyph(ctx, name, size, colour)
	iconProps.name, iconProps.size, iconProps.colour = name, size, colour
	return ui.icon(ctx, iconProps)
end

-- The glyph on the shuffle button's corner badge: the kind of shuffle that is on. A plain track
-- shuffle has no badge, so the button looks as it always has.
local SHUFFLE_BADGES = { albums = "disc", artists = "person" }

--- The three dots at one size and colour. It is made where the button's record is made rather
--- than in the view, so the frame that draws the tool row makes no closure.
---@param size number
---@param colour string
---@return fun(canvas: wonderland.Canvas)
local function moreDraw(size, colour)
	return function(canvas)
		local radius = math.max(1.2, math.floor(size * 0.064))
		local y = math.floor(canvas.height / 2 - radius)
		for at = 0, 2 do
			local x = math.floor(canvas.width / 2 + (at - 1) * size * 0.21 - radius)
			canvas:rect(x, y, radius * 2, radius * 2, colour, radius)
		end
	end
end

-- The equalizer's mark is four bars of fixed levels. They are a constant of the drawing rather
-- than a table made for every frame.
local EQUALIZER_LEVELS = { 0.36, 0.7, 0.48, 0.58 }

--- The equalizer's mark at one size and colour, made where the button's record is made.
---@param inner number
---@param colour string
---@return fun(canvas: wonderland.Canvas)
local function equalizerDraw(inner, colour)
	return function(canvas)
		local barWidth = math.max(2, math.floor(inner * 0.1))
		local gap = math.max(2, math.floor((canvas.width - barWidth * #EQUALIZER_LEVELS) / (#EQUALIZER_LEVELS + 1)))
		for at, level in ipairs(EQUALIZER_LEVELS) do
			local height = math.max(2, math.floor(canvas.height * level))
			local x = math.floor(gap + (at - 1) * (barWidth + gap))
			canvas:rect(x, canvas.height - height, barWidth, height, colour, barWidth / 2)
		end
	end
end

--- The volume control is a button. Its bubble is a sibling of the transport group rather than a
--- child of the button: a positioned panel inside a size-locked button shifted the row's paint
--- order on short windows, clipping the play control.
---@param app beat.App
---@param ctx beat.ui.Context
---@param size number
---@param hit number
local function volumeButton(app, ctx, size, hit)
	local muted = app.services.settings.values.isMuted
	return tap(ctx, muted ? "mute" : "volume", size, hit, TOGGLE_VOLUME, app:overlay("volume") ~= nil)
end

--- Three dots, drawn rather than taken from the icon face: the face has no ellipsis, and a
--- text fallback would sit on the wrong baseline next to the other controls.
---@param app beat.App
---@param ctx beat.ui.Context
---@param size number
---@param hit number
---@param onClick beat.Message
---@param active boolean?
local function moreButton(app, ctx, size, hit, onClick, active)
	local theme = app.services.appearance.theme
	local colour = active ? (theme:color("text")) : (theme:color("muted"))

	-- The dots depend on the size and the colour, and both are the same on every frame the button
	-- is drawn: the draw is kept with the theme, one for each pair.
	local byColour = styles.of(theme, "nowPlayingMore", size) --[[@as table<string, fun(canvas: wonderland.Canvas)>]]
	local draw = byColour[colour]
	if draw == nil then
		draw = moreDraw(size, colour)
		byColour[colour] = draw
	end

	return ui.iconButton(ctx, {
		size = hit,
		onClick = onClick,
		content = div():style(sty():size(size, size)):canvas(draw)
	})
end

--- The boxes of the grouped shuffle's mark at one size.
---@class beat.NowPlayingShuffleMark
---@field content wonderland.StyleBuilder
---@field glyph wonderland.StyleBuilder
---@field badge wonderland.StyleBuilder
---@field badgeGlyph number

--- The shuffle control. A plain on/off shuffle is the tap button every other tool is; a grouped
--- shuffle adds the mode's small glyph on a filled circle at the button's corner, so the icon says
--- which kind of shuffle is running.
---@param app beat.App
---@param ctx beat.ui.Context
---@param size number
---@param hit number
---@param mode beat.ShuffleMode
---@return wonderland.Element
local function shuffleButton(app, ctx, size, hit, mode)
	local badge = SHUFFLE_BADGES[mode]
	if badge == nil then
		return tap(ctx, "shuffle", size, hit, SHUFFLE, mode ~= "off")
	end

	local theme = app.services.appearance.theme
	local glyphSize = math.max(18, math.floor(size * 0.8 + 0.5))
	local badgeSize = math.max(theme:px(13), math.floor(size * 0.5 + 0.5))
	local byKey = styles.of(theme, "nowPlayingShuffleMark", hit) --[[@as table<string, beat.NowPlayingShuffleMark>]]
	local key = glyphSize .. ":" .. badgeSize
	local set = byKey[key]
	if set == nil then
		set = {
			content = sty():size(hit, hit),
			glyph = sty():size(glyphSize, glyphSize):offset((hit - glyphSize) / 2, (hit - glyphSize) / 2),
			badge = theme:fill(sty()
				:size(badgeSize, badgeSize):radius(theme:radius("circle")), "bg"):align("center")
				:justify("center"):offset(hit - badgeSize, hit - badgeSize),
			badgeGlyph = math.max(8, math.floor(badgeSize * 0.72 + 0.5))
		}
		byKey[key] = set
	end
	return ui.iconButton(ctx, {
		size = hit,
		onClick = SHUFFLE,
		content = div():style(set.content):children({
			div():style(set.glyph):children(ui.icon(ctx, {
				name = "shuffle",
				size = glyphSize,
				colour = theme:color("text")
			})),
			div():style(set.badge):children(ui.icon(ctx, {
				name = badge,
				size = set.badgeGlyph,
				colour = theme:color("accent")
			}))
		})
	})
end

--- The equalizer has no behaviour yet, so this is only its mark: four static bars, quieter than
--- the playing indicator because nothing here is measuring audio.
---@param app beat.App
---@param ctx beat.ui.Context
---@param size number
---@param hit number
---@param onClick beat.Message
---@param active boolean?
local function equalizerButton(app, ctx, size, hit, onClick, active)
	local theme = app.services.appearance.theme
	local colour = active ? (theme:color("text")) : (theme:color("muted"))
	local inner = math.max(12, math.floor(size * 0.72 + 0.5))

	local byColour = styles.of(theme, "nowPlayingEqualizer", inner) --[[@as table<string, fun(canvas: wonderland.Canvas)>]]
	local draw = byColour[colour]
	if draw == nil then
		draw = equalizerDraw(inner, colour)
		byColour[colour] = draw
	end

	return ui.iconButton(ctx, {
		size = hit,
		onClick = onClick,
		content = div():style(sty():size(inner, inner)):canvas(draw)
	})
end

-- The rating a track's stars send, one handler per track rather than one per frame the screen is
-- drawn. The screen is built again whenever the playhead moves.
---@type table<beat.Track, fun(stars: number): table>
local rateHandlers = setmetatable({}, { __mode = "k" })

---@param track beat.Track
---@return fun(stars: number): table
local function rateFor(track)
	local handler = rateHandlers[track]
	if handler == nil then
		local id = track.id
		handler = |stars| -> { type = "rateTrack", id = id, stars = stars }
		rateHandlers[track] = handler
	end
	return handler
end

---@class beat.ToolRoom
---@field below number # How far the window goes under the now-playing tool row
---@field above number # And over it
---@field top number # Where the tool row's top is from the top of the box a panel is offset from
---@field rowHeight number # The tool row's own height, which the panel clears to sit beside it

--- Places a panel opened from the now-playing tool row: under the row where it fits or where
--- there is more room below than above, over it otherwise. It pops out of the row the way it
--- opens (see `beat.components.popup`).
---@param app beat.App
---@param panel wonderland.Element
---@param x number # From the row's left edge
---@param width number
---@param height number
---@param room beat.ToolRoom
---@return wonderland.Element
local function toolPanel(app, panel, x, width, height, room)
	local theme = app.services.appearance.theme
	local gap = theme:px(6)
	local below = height + gap <= room.below or room.below >= room.above
	local y = room.top + (below and (room.rowHeight + gap) or -(height + gap))
	-- Where neither side has room, as on a phone on its side, it is over the row rather than cut off.
	if below then y = math.max(room.top - room.above, math.min(y, room.top + room.rowHeight + room.below - height)) end
	if not below then y = math.max(room.top - room.above, y) end
	return popup.view(app, { panel = panel, x = x, y = y, width = width, height = height, grows = below and "down" or "up" })
end

--- Draws a panel at the button that opened it. The anchor -- where the controls row is, and how
--- much room there is on either side of it -- is this screen's to work out: the panel only knows
--- how big it is.
---@param app beat.App
---@param name string
---@param anchor table<string, unknown>
---@param window wonderland.RenderWindow
local function anchored(app, name, anchor, window)
	local overlay = app:overlay(name)
	for at = 1, #app.leaving do
		if app.leaving[at].name == name then overlay = app.leaving[at] end
	end
	if overlay == nil then return nil end
	overlay.state.anchor = anchor
	return app:drawOverlay(overlay, window)
end

---@class beat.NowPlayingState: beat.OverlayState
---@field anchor table?
---@field room table? # Where the tool row is and how much room is around it, written each frame
---@field drag beat.NowPlayingDrag? # A finger on the upper part of a phone's screen
---@field onDrag (fun(x: number, y: number, width: number, height: number): beat.Message?)?
---@field coverPlace { x: number, y: number, size: number }? # Where the cover was last put
---@field coverAlbum beat.Album?
---@field volumeAnchor table? # The panel anchors kept for each popup, written rather than replaced
---@field queueAnchor table?
---@field menuAnchor table?

--- The styles of the screen that depend on the theme alone: the tool row and the marks in it are
--- the same for every track and every window size, and this screen is built again whenever what is
--- playing changes, so they are kept on the theme rather than made again with it.
---@class beat.NowPlayingStyles
---@field toolSize number
---@field toolHit number
---@field toolGap number
---@field toolGroupWidth number
---@field toolRowHeight number
---@field header wonderland.StyleBuilder
---@field toolGroup wonderland.StyleBuilder
---@field toolGroupEnd wonderland.StyleBuilder
---@field toolRow wonderland.StyleBuilder
---@field screen wonderland.StyleBuilder

---@param value unknown
---@return value is beat.NowPlayingStyles
local function isNowPlayingStyles(value)
	return type(value) == "table"
end

---@param theme beat.Theme
---@param mobile boolean
---@return beat.NowPlayingStyles
local function screenStyles(theme, mobile)
	local cache = theme:cache()
	local styles = mobile and cache.nowPlayingMobile or cache.nowPlaying
	if isNowPlayingStyles(styles) then return styles end

	local toolSize = theme:px(28)
	local toolGap = theme:px(4)
	-- On a phone the tool marks stay the size they are, but the row and each box grow to a thumb:
	-- a 28 px glyph is a fine mark and a poor target.
	local toolHit = mobile and theme:px(48) or toolSize
	local toolGroupWidth = toolHit * 3 + toolGap * 2
	local rowHeight = mobile and theme:px(48) or theme:px(34)
	styles = {
		toolSize = toolSize,
		toolHit = toolHit,
		toolGap = toolGap,
		toolGroupWidth = toolGroupWidth,
		toolRowHeight = rowHeight,
		header = sty():row():wrel(1.0):h(mobile and theme:px(48) or theme:px(36)):justify("end"):align("center")
			:offset(0, 0):z(110),
		toolGroup = sty():row():w(toolGroupWidth):h(rowHeight):gap(toolGap):align("center"),
		toolGroupEnd = sty():row():w(toolGroupWidth):h(rowHeight):gap(toolGap):align("center"):justify("end"),
		toolRow = sty():row():wrel(1.0):h(rowHeight):align("center"):justify("space-between"),
		screen = theme:fill(sty()
			:fill():offset(0, 0):z(100):column(), "bg"):fg(theme:color("text")):font(theme.fontFamily)
	}
	if mobile then cache.nowPlayingMobile = styles else cache.nowPlaying = styles end

	return styles
end

-- Where the album and artist lines lead. The message for an album or an artist is the same for the
-- life of the thing it names, and the screen is built again whenever the playhead moves.
---@type table<beat.Album, table>
local albumNavigations = setmetatable({}, { __mode = "k" })
---@type table<number, table>
local artistNavigations = {}

---@param album beat.Album
---@return table
local function navigateAlbum(album)
	local message = albumNavigations[album]
	if message == nil then
		message = { type = "navigate", page = { kind = "album", id = album.id } }
		albumNavigations[album] = message
	end
	return message
end

---@param artistId number
---@return table
local function navigateArtist(artistId)
	local message = artistNavigations[artistId]
	if message == nil then
		message = { type = "navigate", page = { kind = "artist", id = artistId } }
		artistNavigations[artistId] = message
	end
	return message
end

--- The title block's styles for one width and phone/desktop type. The album and artist boxes are
--- cut to their measured text, so those measurements are part of the record: a new track or album
--- rebuilds it once, and the frames of one track reuse it.
---@class beat.NowPlayingSection
---@field width number
---@field albumWidth number
---@field artistWidth number
---@field mobile boolean
---@field albumItem beat.Album?
---@field artistName string?
---@field subtitleType number
---@field lineHeight number
---@field sepWidth number
---@field subtitle wonderland.StyleBuilder
---@field title wonderland.StyleBuilder
---@field album wonderland.StyleBuilder
---@field albumHover wonderland.StyleBuilder
---@field sep wonderland.StyleBuilder
---@field artist wonderland.StyleBuilder
---@field artistHover wonderland.StyleBuilder
---@field line wonderland.StyleBuilder

---@param theme beat.Theme
---@param app beat.App
---@param mobile boolean
---@param width number
---@param album beat.Album
---@param artist string
---@param subtitleType number
---@return beat.NowPlayingSection
local function sectionStyles(theme, app, mobile, width, album, artist, subtitleType)
	local byMobile = styles.of(theme, "nowPlayingSection", width)
	local key = mobile and 1 or 0
	local record = byMobile[key] --[[@as beat.NowPlayingSection?]]
	if
		record ~= nil
		and record.albumItem == album
		and record.artistName == artist
		and record.subtitleType == subtitleType
	then
		return record
	end

	local subtitle = record ~= nil and record.subtitleType == subtitleType and record.subtitle
		or theme:s():text(subtitleType):weight("medium")
	local lineHeight = math.floor(subtitleType * 1.3)
	local sepWidth = math.ceil(measure.width(app, "  ·  ", subtitle) or theme:px(24))
	local albumWidth = math.ceil(measure.width(app, album.title, subtitle) or width) + 1
	local artistWidth = math.ceil(measure.width(app, artist, subtitle) or width) + 1
	local room = width - sepWidth
	if albumWidth + artistWidth > room then
		artistWidth = math.min(artistWidth, math.floor(room * 0.4))
		albumWidth = math.max(math.floor(room * 0.6), room - artistWidth)
		artistWidth = room - albumWidth
	end

	record = {
		width = width,
		albumWidth = albumWidth,
		artistWidth = artistWidth,
		mobile = mobile,
		albumItem = album,
		artistName = artist,
		subtitleType = subtitleType,
		lineHeight = lineHeight,
		sepWidth = sepWidth,
		subtitle = subtitle,
		title = theme:s("heading"):w(width):text(theme:type(mobile and "xxl" or "hero")):weight("bold"):fg(theme:color("text")):ellipsis(),
		album = theme:s():w(albumWidth):text(subtitleType):weight("medium"):fg(theme:color("muted")):ellipsis(),
		albumHover = theme:s():w(albumWidth):text(subtitleType):weight("medium"):fg(theme:color("text")):ellipsis(),
		sep = theme:s():w(sepWidth):text(subtitleType):weight("medium"):fg(theme:color("muted")),
		artist = theme:s():w(artistWidth):text(subtitleType):weight("medium"):fg(theme:color("muted")):ellipsis(),
		artistHover = theme:s():w(artistWidth):text(subtitleType):weight("medium"):fg(theme:color("text")):ellipsis(),
		line = sty():row():w(width):h(lineHeight):align("center")
	}
	byMobile[key] = record
	return record
end

--- The stage's boxes for one width and phone/desktop layout. The record keeps the numbers its
--- builders were made from, so a resize or a different track rebuilds it once and every frame in
--- between hands the same builders over again.
---@class beat.NowPlayingStage
---@field width number
---@field stacked boolean
---@field availableHeight number
---@field mainPad number
---@field gap number
---@field stageGap number
---@field coverSize number
---@field textHeight number
---@field stageHeight number
---@field controlHeight number
---@field playSize number
---@field skipHit number
---@field controlGap number
---@field margin number
---@field topInset number
---@field cover wonderland.StyleBuilder
---@field coverRoom wonderland.StyleBuilder # The room it takes, while it is drawn on its way there
---@field spacer wonderland.StyleBuilder
---@field playGroup wonderland.StyleBuilder
---@field playCircle wonderland.StyleBuilder
---@field controls wonderland.StyleBuilder
---@field main wonderland.StyleBuilder
---@field textColumn wonderland.StyleBuilder

---@param value unknown
---@return value is beat.NowPlayingStage
local function isStage(value)
	return type(value) == "table"
end

---@param theme beat.Theme
---@param mobile boolean
---@param width number
---@param stacked boolean
---@param availableHeight number
---@param mainPad number
---@param gap number
---@param stageGap number
---@param coverSize number
---@param textHeight number
---@param stageHeight number
---@param controlHeight number
---@param playSize number
---@param skipHit number
---@param controlGap number
---@param margin number
---@param topInset number
---@return beat.NowPlayingStage
local function stageRecord(
	theme,
	mobile,
	width,
	stacked,
	availableHeight,
	mainPad,
	gap,
	stageGap,
	coverSize,
	textHeight,
	stageHeight,
	controlHeight,
	playSize,
	skipHit,
	controlGap,
	margin,
	topInset
)
	local byMobile = styles.of(theme, "nowPlayingStage", width)
	local key = mobile and 1 or 0
	local record = byMobile[key]
	if
		isStage(record)
		and record.stacked == stacked
		and record.availableHeight == availableHeight
		and record.mainPad == mainPad
		and record.gap == gap
		and record.stageGap == stageGap
		and record.coverSize == coverSize
		and record.textHeight == textHeight
		and record.stageHeight == stageHeight
		and record.controlHeight == controlHeight
		and record.playSize == playSize
		and record.skipHit == skipHit
		and record.controlGap == controlGap
		and record.margin == margin
		and record.topInset == topInset
	then
		return record
	end

	local radius = theme:radius("circle", "play")
	record = {
		width = width,
		stacked = stacked,
		availableHeight = availableHeight,
		mainPad = mainPad,
		gap = gap,
		stageGap = stageGap,
		coverSize = coverSize,
		textHeight = textHeight,
		stageHeight = stageHeight,
		controlHeight = controlHeight,
		playSize = playSize,
		skipHit = skipHit,
		controlGap = controlGap,
		margin = margin,
		topInset = topInset,
		cover = sty():size(coverSize, coverSize):shadow(0, 8, 14, "#00000038"),
		coverRoom = sty():size(coverSize, coverSize),
		spacer = sty():w("auto"):h(controlHeight),
		playGroup = sty()
			:row():w(skipHit * 2 + playSize + controlGap * 2):h(controlHeight)
			:gap(controlGap):align("center"):justify("center"),
		playCircle = theme:fill(sty():size(playSize, playSize):radius(radius), "play"):align("center")
			:justify("center"),
		controls = sty():row():wrel(1.0):h(controlHeight):align("center"),
		main = stacked
				and sty()
					:h(availableHeight):column():align("center"):justify("center"):gap(stageGap)
					:pad(mainPad, 0, mainPad, 0)
			or sty()
				:h(availableHeight):row():align("center"):justify("center"):gap(gap)
				:pad(mainPad, 0, mainPad, 0),
		textColumn = stacked
				and sty():column():h(textHeight):gap(stageGap):w(width)
			or sty():column():h(stageHeight):justify("center"):gap(stageGap):w(width)
	}
	byMobile[key] = record
	return record
end

--- The padded content around the stage, for the margin and the status bar it has to clear.
---@param theme beat.Theme
---@param top number
---@param side number
---@param left number # What the system covers at the sides
---@param right number
---@return wonderland.StyleBuilder
local function contentStyle(theme, top, side, left, right)
	local bySide = styles.of(theme, "nowPlayingContent", top)
	local key = side + left * 4096 + right * 16777216
	local style = bySide[key]
	if style == nil then
		style = sty():fill():column():pad(top, side + right, side, side + left):gap(theme:space(16))
		bySide[key] = style
	end
	return style
end

---@class beat.NowPlayingOverlay: beat.OverlaySurface
---@field toolPanel fun(app: beat.App, panel: wonderland.Element, x: number, width: number, height: number, room: beat.ToolRoom): wonderland.Element
local nowPlaying = { fullscreen = true, leaves = true, opens = 0.32, closes = 0.22, ease = "outQuint" }

nowPlaying.toolPanel = toolPanel

function nowPlaying.new()
	---@type beat.NowPlayingState
	return {}
end

-- How many sizes the cover has on its way between the bar and its place: each is a style that is kept.
local COVER_STEPS = 128

--- The way the cover travels, for one place in the bar and one on the screen.
---@class beat.NowPlayingTravel
---@field fromX number
---@field fromY number
---@field fromSize number
---@field toX number
---@field toY number
---@field boxes table<number, wonderland.StyleBuilder>
---@field images table<wonderland.Asset, wonderland.StyleBuilder>
---@field empty wonderland.StyleBuilder

--- The cover between the bar and its place. The picture fills a box that grows, so it has one style
--- however large it is drawn.
---@param app beat.App
---@param album beat.Album
---@param width number # The window's
---@param mobile boolean
---@param size number # The cover's in its place
---@param toX number
---@param toY number
---@param t number
---@return wonderland.Element
local function travellingCover(app, album, width, mobile, size, toX, toY, t)
	local theme = app.services.appearance.theme
	local fromX, fromY, fromSize = playerBar.artPlace(theme, width, mobile)
	local bySize = styles.of(theme, "nowPlayingTravel", size)
	local travel = bySize[mobile and 1 or 0] --[[@as beat.NowPlayingTravel?]]
	if travel == nil or travel.fromX ~= fromX or travel.fromY ~= fromY or travel.fromSize ~= fromSize
		or travel.toX ~= toX or travel.toY ~= toY then
		travel = {
			fromX = fromX, fromY = fromY, fromSize = fromSize, toX = toX, toY = toY,
			boxes = {},
			images = setmetatable({}, { __mode = "k" }) --[[@as table<wonderland.Asset, wonderland.StyleBuilder>]],
			empty = sty():fill():radius(theme:radius("lg", "covers")):bg(theme:color("elevated"))
		}
		bySize[mobile and 1 or 0] = travel
	end
	local step = math.floor(t * COVER_STEPS + 0.5)
	local box = travel.boxes[step]
	if box == nil then
		local at = step / COVER_STEPS
		local side = math.floor(fromSize + (size - fromSize) * at + 0.5)
		box = sty():size(side, side)
			:offset(math.floor(fromX + (toX - fromX) * at + 0.5), math.floor(fromY + (toY - fromY) * at + 0.5)):z(105)
		travel.boxes[step] = box
	end
	local asset = app.services.covers:request(album, size)
	local image = travel.empty
	if asset ~= nil then
		---@type wonderland.StyleBuilder?
		local kept = travel.images[asset]
		if kept == nil then
			kept = sty():fill():radius(theme:radius("lg", "covers")):image(asset.texture, asset.uv)
			travel.images[asset] = kept
		end
		image = kept
	end
	return div():style(box):children(div():style(image))
end

-- How far a finger has to go before it is dragging the screen, in the theme's units; how much of the
-- way down it has to be let go of to close it; how fast it can be flicked down to close it from
-- anywhere, in units a second; and how long a finger that has not moved is a hold.
local DRAG_SLOP = 8
local DRAG_SHARE = 0.25
local DRAG_FLICK = 700
local DRAG_HOLD = 0.35

--- A finger on the upper part of the screen, from when it went down.
---@class beat.NowPlayingDrag
---@field x number
---@field y number
---@field at number
---@field travel number # How far the screen goes, from open to closed
---@field moving boolean
---@field lastY number
---@field lastAt number
---@field speed number # Down the screen, in pixels a second

--- Follows a finger that dragged the screen down from its cover or the room above it. The box says only
--- where the finger is and not when it is let go of, so the release is asked for on every tick.
---@param app beat.App
---@param overlay beat.OverlayInstance<beat.NowPlayingState>
---@return fun(x: number, y: number, width: number, height: number): beat.Message?
local function dragFor(app, overlay)
	local state = overlay.state
	local motion = app.services.motion
	local key = overlay.key or ""

	---@param drag beat.NowPlayingDrag
	local function release(drag)
		state.drag = nil
		local theme = app.services.appearance.theme
		local still = time.now() - drag.lastAt
		local speed = still < 0.1 and drag.speed or 0
		if drag.moving then
			local gone = (drag.lastY - drag.y) / drag.travel
			if gone > DRAG_SHARE or speed > theme:px(DRAG_FLICK) then
				app:close(overlay)
			else
				motion:reveal(key, 1, 0.2, motion.ease.outCubic)
				app:refresh()
			end
			return
		end
		-- One that went nowhere is a press on what is under it, which is the cover or nothing.
		local place, album = state.coverPlace, state.coverAlbum
		if place == nil or album == nil then return end
		if drag.x < place.x or drag.x > place.x + place.size or drag.y < place.y or drag.y > place.y + place.size then return end
		app:act(still >= DRAG_HOLD and albumCard.actions(album).menu or navigateAlbum(album))
	end

	---@param now number
	---@return boolean
	local function held(now)
		local drag = state.drag
		if drag == nil then return false end
		local pointer = app.layoutPlugin ~= nil and app.window ~= nil and app.layoutPlugin:pointer(app.window) or nil
		if pointer == nil or pointer.pressed == false then
			release(drag)
			return false
		end
		return true
	end

	return function(x, y, _width, height)
		local now = time.now()
		local drag = state.drag
		if drag == nil then
			state.drag = {
				x = x, y = y, at = now, travel = height - metrics.bottomHeight(app, assert(app.window).width),
				moving = false, lastY = y, lastAt = now, speed = 0
			}
			app.held = held
			app:wake()
			return nil
		end
		local theme = app.services.appearance.theme
		if now > drag.lastAt then drag.speed = (y - drag.lastY) / (now - drag.lastAt) end
		if not drag.moving and y - drag.y < theme:px(DRAG_SLOP) then return nil end
		drag.moving, drag.lastY, drag.lastAt = true, y, now
		if not motion.clock.reduce then
			motion.clock:set(key, 1 - math.max(0, math.min(1, (y - drag.y) / drag.travel)))
			app:refresh()
		end
		return nil
	end
end

--- The box a finger drags the screen by, and what it is cut to.
---@param theme beat.Theme
---@param width number
---@param height number
---@param bottom number
---@return { cut: wonderland.StyleBuilder, box: wonderland.StyleBuilder }
local function dragStyles(theme, width, height, bottom)
	local byBottom = styles.of(theme, "nowPlayingDrag", bottom)
	local kept = byBottom[height] --[[@as { cut: wonderland.StyleBuilder, box: wonderland.StyleBuilder, width: number }?]]
	if kept == nil or kept.width ~= width then
		kept = { width = width, cut = sty():w(width):h(bottom):offset(0, 0):z(106), box = sty():w(width):h(height) }
		byBottom[height] = kept
	end
	return kept
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.NowPlayingState>
---@param message beat.AnyMessage
function nowPlaying.update(app, overlay, message)
	if message.type == "expandNowPlaying" then
		-- The screen's own chevron. It closes this screen and every panel opened from it, not just
		-- whichever panel happens to be on top.
		if message.open ~= true then app:close(overlay) end
	elseif message.type == "toggleVolume" then
		app:open("volume")
	elseif message.type == "toggleQueue" then
		app:open("queue")
	elseif message.type == "toggleMore" then
		app:open("more")
	elseif message.type == "toggleEqualizer" then
		app:open("equalizer")
	else
		return false
	end
	return true
end

-- The player as a page a skin arranges: it has no parts of its own, as all of it is widgets the bars have too.
---@type beat.PageSurface
nowPlaying.page = {
	view = || -> div(),
	layout = {
		align = "center",
		items = {
			{
				widget = "row", gap = 32, items = {
					{ widget = "cover", size = 330 },
					{
						widget = "stack", gap = 12, width = 560, items = {
							{ widget = "text", show = "title", size = "hero", weight = "bold" },
							{ widget = "text", show = "{album}  ·  {artist}", size = "lg", color = "muted" },
							{
								widget = "row", items = {
									{ widget = "controls", buttons = { "queue", "more" }, gap = 4 }, { widget = "spacer" }, { widget = "rating" }, { widget = "spacer" },
									{ widget = "controls", buttons = { "shuffle", "repeat" }, gap = 4 }
								}
							},
							{ widget = "progress", clocks = true },
							{
								widget = "row", items = {
									{ widget = "volume", slider = "open", size = 28, width = 90 }, { widget = "spacer" },
									{ widget = "controls", buttons = { "previous", "play", "next" }, size = 30, playSize = 54 }, { widget = "spacer" },
									{ widget = "controls", buttons = { "equalizer" } }
								}
							}
						}
					}
				}
			}
		}
	}
}

---@type beat.PageInstance
local PLAYER = { kind = "player", state = {} }

--- Where everything a skin has in the player is, and where that is in the window.
---@param app beat.App
---@param window wonderland.RenderWindow
---@param layout beat.PlayerBarLayout
---@param isArranged boolean
---@return beat.components.PagePlaced
---@return number x
---@return number y
function nowPlaying.places(app, window, layout, isArranged)
	local theme = app.services.appearance.theme
	local margin, head = theme:space(28), theme:px(40)
	local placed = pageLayout.place(app, "page:player", nowPlaying.page, PLAYER, window, window.width - margin * 2, layout, isArranged)
	-- In the middle, or from under the arrow down where it is as tall as the window.
	return placed, margin, math.max(head, math.floor((window.height - placed.places.height) / 2))
end

playerBar.marks("more", function(app, _, size) return div():style(sty():size(size, size)):canvas(moreDraw(size, app.services.appearance.theme:color("muted"))) end)
---@param app beat.App
---@param size number
---@param token string
---@return wonderland.Element
local function equalizerMark(app, size, token)
	local inner = math.max(12, math.floor(size * 0.72 + 0.5))
	return div():style(sty():size(inner, inner)):canvas(equalizerDraw(inner, app.services.appearance.theme:color(token)))
end
playerBar.marks("equalizer", |app, _, size| -> equalizerMark(app, size, "muted"))
playerBar.marks("equalizerPower", |app, _, size| -> equalizerMark(app, size, app.services.equalizer:isOn() and "accent" or "muted"))
playerBar.draws("rating", function(app, ctx, place)
	local track = app.services.playback:current()
	if track == nil or not app.registry:hasPlugin("ratings") then return nil end
	return ui.rating(ctx, { value = app.services.collections.taxonomy:rating(names.trackKey(track)), onRate = rateFor(track), size = place.height, gap = app.services.appearance.theme:px(2) })
end)

--- The player with what a skin has in it.
---@param app beat.App
---@param overlay beat.OverlayInstance<beat.NowPlayingState>
---@param window wonderland.RenderWindow
---@param layout beat.PlayerBarLayout
---@param isArranged boolean
---@return wonderland.Element
local function laidOut(app, overlay, window, layout, isArranged)
	local theme, ctx = app.services.appearance.theme, app:ui(window)
	local screen = screenStyles(theme, false)
	local placed, left, top = nowPlaying.places(app, window, layout, isArranged)
	local root = div():style(screen.screen)
	if layout.visualizer ~= false then root:children(spectrumBackground.view(app, SPECTRUM)) end
	local content = div():style(sty():w(placed.width):h(placed.places.height):offset(left, top))
	playerBar.widgets(app, ctx, "page:player", placed.places, placed.width, content)
	root:children(content)
	-- What a button opens is beside it, where there is most room.
	local wide, edge = theme:px(380), theme:px(12)
	for _, place in ipairs(placed.places.list) do
		if place.widget.widget == "controls" then
			for _, name in ipairs({ "queue", "more" }) do
				local at = playerBar.buttonAt(theme, place, name)
				if at ~= nil then
					local y = top + place.y
					local x = math.max(edge, math.min(window.width - wide - edge, left + at))
					local room = { below = window.height - edge - y - place.height, above = y - edge, top = 0, rowHeight = place.height }
					local panel = anchored(app, name, name == "queue" and { room = room, toolWidth = wide } or { room = room, rowWidth = wide, x = 0 }, window)
					if panel ~= nil then root:children(div():style(sty():w(wide):h(place.height):offset(x, y):z(120)):children(panel)) end
				end
			end
		end
	end
	local margin = theme:space(28)
	return root:children(div():style(sty():row():w(window.width - margin):h(theme:px(40)):offset(0, 0):z(110):justify("end"):align("center")):children(
		tap(ctx, "chevronDown", theme:px(34), theme:px(34), EXPAND)
	))
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.NowPlayingState>
---@param window wonderland.RenderWindow
---@param isArranged boolean? # It is in the middle of the skin editor
---@return wonderland.Element
function nowPlaying.view(app, overlay, window, isArranged)
	local own = app.services.appearance.theme.pages?.player
	-- A phone's is made for a thumb.
	if own ~= nil and not metrics.mobile(app, window.width) then return laidOut(app, overlay, window, own, isArranged == true) end
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local state = overlay.state
	local mobile = metrics.mobile(app, window.width)
	local stacked = mobile and window.height >= theme:px(560)
	-- On its side the cover is as tall as the phone, and everything else is beside it.
	local isLandscape = metrics.landscape(app, window.width)
	local leftInset, rightInset = metrics.sides()
	local track = app.services.playback:current()
	---@type beat.Album?
	local album
	local library = app.services.library
	if track ~= nil and library.current ~= nil then album = library.current:album(track.albumId) end
	local margin = mobile ? (theme:space(16)) : math.max(
		((theme:space(10))),
		math.min(((theme:space(28))), math.floor(window.width * 0.03), math.floor(window.height * 0.03))
	)
	local availableWidth = window.width - margin * 2 - leftInset - rightInset
	-- A full-screen overlay starts at the window's edge, but Android draws the status bar over it:
	-- the header has to clear the same inset the shell's pages sit under.
	local topInset = metrics.insets()
	local availableHeight = window.height - margin * 2 - topInset
	local mainPad = math.min(theme:space(32), isLandscape and 0 or math.max(theme:px(12), math.floor(availableHeight * 0.06)))
	local gap = theme:space(32)
	local desiredProgress = window.width >= 1240 ? (theme:px(600)) : (theme:px(380))
	local compact = availableHeight < theme:px(430)
	local stageGap = compact ? (theme:px(6)) : (theme:px(10))

	local screen = screenStyles(theme, mobile)
	local header = div():style(screen.header):children(
		tap(ctx, "chevronDown", theme:px(34), mobile and theme:px(48) or theme:px(34), EXPAND)
	)
	-- The FFT belongs to the window, not to the padded content: the content's gutter only
	-- positions the controls, while the background bars run to every edge.
	local root = div():style(screen.screen):children(spectrumBackground.view(app, SPECTRUM))
	local content = div():style(contentStyle(theme, margin + topInset, margin, leftInset, rightInset))

	if track ~= nil and album ~= nil then
		local coverSize
		local progressWidth
		local stackGap = theme:space(24)
		if stacked then
			-- The cover is the page's one picture, and a little larger than the album page's: what is
			-- left of the window's height after it is what the title block and the controls share.
			coverSize = math.min(theme:px(340), availableWidth, math.floor(availableHeight * 0.46))
			progressWidth = math.max(theme:px(160), availableWidth - mainPad * 2)
		else
			coverSize = math.min(theme:px(390), math.floor(availableWidth * 0.27), math.floor(availableHeight * 0.43))
			if isLandscape then coverSize = math.min(availableHeight, math.floor(availableWidth * 0.42)) end
			local maxText = availableWidth - coverSize - gap
			if maxText < theme:px(180) then
				coverSize = math.max(theme:px(64), availableWidth - gap - theme:px(180))
				maxText = availableWidth - coverSize - gap
			end
			progressWidth = isLandscape and maxText or math.max(theme:px(160), math.min(desiredProgress, maxText))
		end
		local stageHeight = isLandscape and availableHeight or math.min(theme:px(340), math.max(theme:px(220), availableHeight - screen.toolRowHeight - mainPad * 2))

		local transport = math.max(0.7, math.min(1, progressWidth / theme:px(240)))
		local controlGap = theme:px(10 * transport)
		-- The album and artist are secondary: body type on a phone, where the larger desktop line
		-- would compete with the title, and the size it always was on a desktop.
		local subtitleType = theme:type(mobile ? "md" : "lg")
		local section = sectionStyles(theme, app, mobile, progressWidth, album, track.artist, subtitleType)

		local controlHeight = theme:px(54 * transport)
		local skipSize = theme:px(30 * transport)
		local skipHit = mobile and theme:px(56) or skipSize
		local sideHit = mobile and theme:px(48) or theme:px(28 * transport)
		local playSize = theme:px(54 * transport)
		if mobile then controlHeight = math.max(controlHeight, skipHit) end
		local titleSize = (theme:type(mobile ? "xxl" : "hero"))
		local progressHeight = progress.height(theme, mobile)
		local textHeight = titleSize + subtitleType + screen.toolRowHeight + progressHeight + controlHeight + stageGap * 4

		local stage = stageRecord(
			theme,
			mobile,
			progressWidth,
			stacked,
			availableHeight,
			mainPad,
			gap,
			stageGap,
			coverSize,
			textHeight,
			stageHeight,
			controlHeight,
			playSize,
			skipHit,
			controlGap,
			margin,
			topInset
		)

		coverProps.album, coverProps.size, coverProps.radius = album, coverSize, theme:radius("lg", "covers")
		local coverX, coverY = window.width - coverSize, 0
		if stacked then
			coverX = coverX / 2
			coverY = margin + topInset + mainPad + (availableHeight - mainPad * 2 - coverSize - stageGap - textHeight) / 2
		else
			coverX = (coverX - gap - progressWidth + leftInset - rightInset) / 2
			coverY = margin + topInset + (availableHeight - coverSize) / 2
		end
		local t = popup.progress(app)
		local coverFrame
		if t < 1 then
			-- On its way the cover is drawn over the screen, and its place is held open.
			coverFrame = div():style(stage.coverRoom)
			root:children(travellingCover(app, album, window.width, mobile, coverSize, coverX, coverY, t))
		else
			coverFrame = div():style(stage.cover):onClick(navigateAlbum(album)):onContextMenu(albumCard.actions(album).menu):children(
				cover.view(app, coverProps)
			)
		end
		if stacked and overlay.key ~= nil then
			local place = state.coverPlace
			if place == nil then
				place = { x = 0, y = 0, size = 0 }
				state.coverPlace = place
			end
			place.x, place.y, place.size = coverX, coverY, coverSize
			state.coverAlbum = album
			local onDrag = state.onDrag
			if onDrag == nil then
				onDrag = dragFor(app, overlay)
				state.onDrag = onDrag
			end
			-- The box is as tall as the window, so a finger is followed all the way down it, and is
			-- cut off under the cover, so the controls below keep their own touches.
			root:children(div():style(dragStyles(theme, window.width, window.height, math.floor(coverY + coverSize)).cut):scroll(0):children(
				div():style(dragStyles(theme, window.width, window.height, math.floor(coverY + coverSize)).box):onDrag(onDrag)
			))
		end
		local textColumn = div():style(stage.textColumn):children(
			longText.view(app, track.title, section.title, section.width),
			div():style(section.line):children(
				longText.view(app, album.title, section.album, section.albumWidth, section.albumHover)
					:onClick(navigateAlbum(album)),
				text("  ·  ")
					:style(section.sep),
				longText.view(app, track.artist, section.artist, section.artistWidth, section.artistHover)
					:onClick(navigateArtist(track.artistId))
			)
		)
		local queue = app.services.playback.player.queue
		local repeatIcon = queue?.repeatMode == "one" ? "repeatOne" : "repeat"
		local repeatActive = queue ~= nil and queue.repeatMode ~= "off"
		local toolSize = screen.toolSize
		local toolHit = screen.toolHit
		local toolGap = screen.toolGap
		local toolGroupWidth = screen.toolGroupWidth
		local toolRow = div():style(screen.toolRow):children(
			div():style(screen.toolGroup):children(
				tap(ctx, "queue", toolSize, toolHit, TOGGLE_QUEUE, app:overlay("queue") ~= nil),
				moreButton(app, ctx, toolSize, toolHit, TOGGLE_MORE, app:overlay("more") ~= nil),
				app.services.lyrics ~= nil and tap(ctx, "microphone", toolSize, toolHit, OPEN_LYRICS) or div()
			)
		)
		-- The rating sits between the two groups where the row has room for it; a narrow stage
		-- still has it at the top of the three dots' menu.
		local starSize = theme:px(16)
		local starGap = theme:px(2)
		if app.registry:hasPlugin("ratings") and progressWidth - toolGroupWidth * 2 >= starSize * 5 + starGap * 4 + theme:px(24) then
			toolRow:children(ui.rating(ctx, {
				value = app.services.collections.taxonomy:rating(names.trackKey(track)),
				onRate = rateFor(track),
				size = starSize,
				gap = starGap
			}))
		end
		local shuffleMode = queue ~= nil and queue.shuffleMode or "off"
		local shuffle = shuffleButton(app, ctx, toolSize, toolHit, shuffleMode)
		shuffle:onContextMenu(SHUFFLE_MENU)
		toolRow:children(div():style(screen.toolGroupEnd):children(shuffle, tap(ctx, repeatIcon, toolSize, toolHit, REPEAT, repeatActive)))
		progressProps.track, progressProps.player = track, app.services.playback.player
		progressProps.width, progressProps.mobile = progressWidth, mobile
		textColumn:children(toolRow, progress.view(app, progressProps))

		-- The transport is centred by a spacer either side rather than by spreading the row: the
		-- panels below are boxes offset from the row, and a spread row still counts them among the
		-- boxes it spreads, which moved the transport towards them. The spacers share what the
		-- other boxes leave, so the transport says how wide it is.
		local playing = app.services.playback.player:isPlaying()
		local playMark = app.services.playback.player:isLoading()
				and spinner.view(app, theme:px(24 * transport), theme.playInk)
			or glyph(ctx, playing ? "pause" : "play", theme:px(24 * transport), theme.playInk)
		local previousButton = tap(ctx, "previous", skipSize, skipHit, PREVIOUS)
		local nextButton = tap(ctx, "next", skipSize, skipHit, NEXT)
		nextButton:onContextMenu(SKIP_MENU)
		local controls = div():style(stage.controls):children(
			volumeButton(app, ctx, theme:px(28 * transport), sideHit),
			div():style(stage.spacer),
			div():style(stage.playGroup):children(
				previousButton,
				div():style(stage.playCircle):onClick(TOGGLE_PLAY):children(playMark),
				nextButton
			),
			div():style(stage.spacer),
			equalizerButton(app, ctx, theme:px(28 * transport), sideHit, TOGGLE_EQUALIZER, app:overlay("equalizer") ~= nil)
		)

		-- The panels opened from the tool row are placed from the row's place and the room around
		-- it. Their anchor records live on this screen's state rather than being made per frame;
		-- each popup keeps the one named for it, and its numbers are written in place.
		local panelHeight = theme:px(44)
		local volumeAnchor = state.volumeAnchor
		if volumeAnchor == nil then
			volumeAnchor = { x = 0 }
			state.volumeAnchor = volumeAnchor
		end
		volumeAnchor.width = theme:px(190)
		volumeAnchor.height = panelHeight
		volumeAnchor.y = compact and (-panelHeight - theme:px(8)) or (controlHeight + theme:px(8))
		local volumePanel = anchored(app, "volume", volumeAnchor, window)
		if volumePanel ~= nil then controls:children(volumePanel) end

		local lead = stacked and (coverSize + stackGap) or 0
		local rowTop = margin + mainPad + (availableHeight - mainPad * 2 - lead - textHeight) / 2 + lead + titleSize + subtitleType + stageGap * 2
		local edge = theme:px(12)
		local room = state.room
		if room == nil then
			room = {}
			state.room = room
		end
		room.below = window.height - edge - rowTop - screen.toolRowHeight
		room.above = rowTop - edge
		room.top = -(screen.toolRowHeight + progressHeight + stageGap * 2)
		room.rowHeight = screen.toolRowHeight
		local queueAnchor = state.queueAnchor
		if queueAnchor == nil then
			queueAnchor = { room = room }
			state.queueAnchor = queueAnchor
		end
		queueAnchor.toolWidth = progressWidth
		queueAnchor.room = room
		local queuePanel = anchored(app, "queue", queueAnchor, window)
		if queuePanel ~= nil then controls:children(queuePanel) end
		local menuAnchor = state.menuAnchor
		if menuAnchor == nil then
			menuAnchor = { room = room }
			state.menuAnchor = menuAnchor
		end
		menuAnchor.rowWidth = progressWidth
		menuAnchor.room = room
		menuAnchor.x = toolHit + toolGap
		local menu = anchored(app, "more", menuAnchor, window)
		if menu ~= nil then controls:children(menu) end
		textColumn:children(controls)

		content:children(div():style(stage.main):children(coverFrame, textColumn))
	end
	content:children(header)

	return root:children(content)
end

return nowPlaying
