-- The bar along the bottom that follows the queue: the desktop one with transport, progress and
-- volume, and the phone's one row that opens the individual track view.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local ripple = require("beat-ui.ripple")
local picture = require("beat-ui.picture")
local iconGlyph = require("beat-ui.icon").glyph
local albumCard = require("beat.app.components.album_card")
local cover = require("beat.app.components.cover")
local progress = require("beat.app.components.progress")
local spectrumBackground = require("beat.app.components.spectrum_background")
local slider = require("beat.app.components.slider")
local metrics = require("beat.app.components.helpers.metrics")
local places = require("beat.app.components.chrome.bar_places")
local widgets = require("beat.app.services.appearance.widgets")
local Backdrop = require("beat.app.services.appearance.backdrop")
local format = require("beat.app.components.helpers.format")
local longText = require("beat.app.services.long_text")
local measure = require("beat.app.components.helpers.measure")
local about = require("beat.app.components.helpers.about")
local tapButton = require("beat.app.components.tap_button")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local memo = wonderland.memo

local spinner = require("beat.app.components.spinner")
local sides = require("beat.app.services.appearance.sides")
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
---@type beat.AnyMessage
local TOGGLE_PLAY = { type = "togglePlay" }
---@type beat.AnyMessage
local PREVIOUS = { type = "previous" }
---@type beat.NextMessage
local NEXT = { type = "next" }
---@type beat.AnyMessage
local SHUFFLE = { type = "shuffle" }
local SHUFFLE_MENU = { type = "open", overlay = "menu", menu = "shuffle" }
---@type beat.OpenMessage
local SKIP_MENU = { type = "open", overlay = "menu", menu = "skip" }
---@type beat.AnyMessage
local REPEAT = { type = "repeat" }
---@type beat.AnyMessage
local OPEN_NOW_PLAYING = { type = "open", overlay = "now_playing" }
local TOGGLE_BAR_VOLUME = { type = "toggleBarVolume" }
local MUTE = { type = "mute" }

-- How far the bar's volume slider is out, 0 to 1, on the motion clock the motion service eases
-- when the volume icon is pressed.
local BAR_VOLUME_KEY = "playerBarVolume"
-- The slider is drawn at this many widths while it slides out: each is a style of its own, and a
-- dozen kept on the theme is what the sidebar's rail does for the same reason.
local BAR_VOLUME_STEPS = 12

-- The desktop bar's sizes that no widget says, in unscaled pixels.
local PLAY_GLYPH_SCALE = 0.53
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
---@type beat.components.SliderProps?
local sliderProps

--- What the desktop bar is built from, which depends on the theme and on the window's width and on nothing else: it is
--- kept on the theme for the width it was made for rather than made again every frame the bar is in, which is every
--- frame.
---@class beat.components.chrome.PlayerBarStyles
---@field width number
---@field placed beat.BarPlaces
---@field places beat.BarPlace[]
---@field boxes wonderland.StyleBuilder[] # Where each of those is
---@field inks table<number, wonderland.StyleBuilder> # And how the texts among them are written
---@field shortInks table<number, wonderland.StyleBuilder> # The same for one that fits and is not at the left
---@field panels table<string, { frame: wonderland.StyleBuilder, content: wonderland.StyleBuilder }> # The volume slider sliding out
---@field pictures table<string, wonderland.StyleBuilder>
---@field keys string[] # What each place is kept by from one frame to the next
---@field words table<number, string[]> # What a text says, in pieces: every other one is a field of the track
---@field clocks table<number, true?> # The texts that are another one every second
---@field digits table<number, beat.components.chrome.DrawnDigits> # The texts in a skin's own numbers
---@field live number[] # The places that follow the track while it plays, which are drawn over the rest
---@field play table<number, wonderland.StyleBuilder>
---@field buttonKeys table<number, string[]>
---@field progress table<number, beat.components.ProgressProps>
---@field coverSize number # The largest one's, which the cover is asked for at
---@field hasMeter boolean # Whether the visualizer is anywhere in it
---@field empty wonderland.StyleBuilder
---@field bar wonderland.StyleBuilder
---@field layer wonderland.StyleBuilder # As large as the bar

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

--- A color a widget names: one of the theme's, or its own.
---@param theme beat.Theme
---@param name string
---@return string
local function colourOf(theme, name)
	if name:sub(1, 1) == "#" then return name end
	return theme:color(theme.colors[name] ~= nil and name or name == "displayText" and "accent" or "text")
end

--- How a text is written.
---@param theme beat.Theme
---@param widget beat.Widget
---@param room number? # Where it is cut off
---@return wonderland.StyleBuilder
local function inkOf(theme, widget, room)
	local size = type(widget.size) == "string" and widget.size --[[@as string]] or "base"
	local made = theme:s(widget.font):text(theme:type(size)):fg(colourOf(theme, widget.color or "text"))
	if room ~= nil then made:w(room):ellipsis() end
	if widget.weight ~= nil then made:weight(widget.weight --[[@as "regular"|"medium"|"semibold"|"bold"]]) end
	return made
end

--- What a text says in pieces, words and the names of fields by turns, and whether one of those moves with the clock.
---@param template string
---@return string[]
---@return true?
local function split(template)
	local pieces, isClock, from = {}, nil, 1 ---@type string[], true?, number
	while true do
		local first, last, field = template:find("{(.-)}", from)
		if first == nil or last == nil then break end
		pieces[#pieces + 1] = template:sub(from, first - 1)
		pieces[#pieces + 1] = field --[[@as string]]
		-- Those about the library change by themselves too.
		if field == "position" or field == "duration" or about.FIELDS[field] then isClock = true end
		from = last + 1
	end
	pieces[#pieces + 1] = template:sub(from)
	return pieces, isClock
end

---@param theme beat.Theme
---@param width number
---@param name beat.WidgetArea? # Default the player bar
---@param placed beat.BarPlaces? # Where the widgets of another part of the window are
---@return beat.components.chrome.PlayerBarStyles
local function barStyles(theme, width, name, placed)
	local cache = theme:cache()
	name = name or "playerBar"
	local styles = cache[name]
	if isPlayerBarStyles(styles) and styles.width == width and (placed == nil or styles.placed == placed) then return styles end

	placed = placed or places.of(theme, width)
	local empty = cache.playerBarEmpty
	if not isStyleBuilder(empty) then empty = sty():h(0) end
	styles = {
		width = width,
		placed = placed,
		places = placed.list,
		boxes = {},
		inks = {},
		shortInks = {},
		panels = {},
		pictures = {},
		keys = {},
		words = {},
		clocks = {},
		digits = {},
		live = {},
		play = {},
		buttonKeys = {},
		progress = {},
		coverSize = 0,
		hasMeter = false,
		empty = empty,
		bar = theme:fill(sty():row():wrel(1.0):h(placed.height), "bar", true),
		layer = sty():w(width):h(placed.height):offset(0, 0)
	}
	for _, widget in ipairs(name == "playerBar" and widgets.barOf(theme.playerBar).behind or {}) do
		if widget.widget == "visualizer" then styles.hasMeter = true end
	end
	for at, place in ipairs(placed.list) do
		local widget = place.widget
		if widget.widget == "visualizer" then styles.hasMeter = true end
		local box = sty():w(place.width):h(place.height):offset(place.x, place.y):row():align("center")
		styles.keys[at] = name .. ".place" .. at
		if widget.widget == "controls" then
			box:gap(theme:px(widget.gap or 10)):justify("center")
			local own = theme:px(widget.playSize or 38)
			styles.play[at] = theme:fill(sty():size(own, own):radius(theme:radius("circle", "play")), "play"):align("center"):justify("center")
			local keys = {} ---@type string[]
			for index, button in ipairs(places.buttonsOf(widget)) do keys[index] = name .. "." .. button .. at .. ":" .. index end
			styles.buttonKeys[at] = keys
		elseif widget.widget == "volume" then
			box:gap(theme:px(VOLUME_GAP))
		elseif widget.widget == "cover" then
			styles.coverSize = math.max(styles.coverSize, place.width)
		elseif widget.widget == "text" then
			styles.inks[at] = inkOf(theme, widget, place.width)
			styles.words[at], styles.clocks[at] = split(widgets.template(widget))
			-- Text begins at the left of its box, so one that is to be elsewhere has a box as wide as it is.
			if widget.align == "center" or widget.align == "end" then
				box:justify(widget.align --[[@as "center"|"end"]])
				styles.shortInks[at] = inkOf(theme, widget, nil)
			end
		end
		if widget.widget == "row" or widget.widget == "stack" then
			box:radius(theme:radius("sm", "fields"))
			if widget.fill ~= nil then theme:fill(box, theme.colors[widget.fill] ~= nil and widget.fill or "field") end
		end
		if widget.widget == "progress" or styles.clocks[at] then styles.live[#styles.live + 1] = at end
		styles.boxes[at] = box
	end
	cache.playerBarEmpty = empty
	cache[name] = styles
	return styles
end

--- A part of the window that has widgets, and what those were last built for and from.
---@class beat.components.chrome.WidgetArea
---@field name beat.WidgetArea
---@field build beat.components.chrome.PlayerBarDesktopBuild
---@field base table?
---@field controls table?
---@field track table?
---@field volume table?
---@field open table?
---@field meter table?

---@param name beat.WidgetArea
---@return beat.components.chrome.WidgetArea
local function newArea(name) return { name = name, build = {} --[[@as beat.components.chrome.PlayerBarDesktopBuild]] } end

---@type table<beat.WidgetArea, beat.components.chrome.WidgetArea>
local areas = { playerBar = newArea("playerBar"), topbarLayout = newArea("topbarLayout"), sidebarLayout = newArea("sidebarLayout") }

---@param name beat.WidgetArea
---@return beat.components.chrome.WidgetArea
local function areaOf(name)
	local known = areas[name]
	if known == nil then
		known = newArea(name)
		areas[name] = known
	end
	return known
end

-- The one that is being built. A memo's builder is run where it is asked for, so there is only ever one.
local area = areaOf("playerBar")

--- What draws the widgets that are not about what is playing, by their kind: the top bar and the sidebar bring their own.
---@alias beat.components.chrome.WidgetDraw fun(app: beat.App, ctx: beat.ui.Context, place: beat.BarPlace, key: string): wonderland.Element?
---@type table<string, beat.components.chrome.WidgetDraw?>
local others = {}

---@param kind string
---@param draw beat.components.chrome.WidgetDraw
function playerBar.draws(kind, draw) others[kind] = draw end

---@param kind string
---@return beat.components.chrome.WidgetDraw?
local function addedDraw(kind) return widgets.definitionOf(kind)?.draw end

--- What a button shows that has no icon, by its name.
---@alias beat.components.chrome.ButtonMark fun(app: beat.App, ctx: beat.ui.Context, size: number): wonderland.Element
---@type table<string, beat.components.chrome.ButtonMark?>
local marks = {}

---@param name string
---@param draw beat.components.chrome.ButtonMark
function playerBar.marks(name, draw) marks[name] = draw end

---@param name string
---@return beat.components.chrome.ButtonMark?
function playerBar.markOf(name) return marks[name] end

-- Nothing is playing: what the parts that are there all the same are drawn for.
---@type beat.Track
local NO_TRACK = {
	id = -1, title = "", artist = "", album = "", path = "", albumId = -1, duration = 0, artistId = -1, albumArtist = "", disc = 1, format = "", sampleRate = 0, channels = 0,
	modified = 0, size = 0, hasPicture = false
}

--- The pill the volume slider sits in at one step of sliding out: a window as wide as how far it has come, held
--- against the icon, with the full-width content sliding through it so the icon stays put and the slider is uncovered
--- from there. It comes out to the left, or to the right where there is no room for that.
---@param theme beat.Theme
---@param styles beat.components.chrome.PlayerBarStyles
---@param place beat.BarPlace
---@param step number
---@return { frame: wonderland.StyleBuilder, content: wonderland.StyleBuilder }
local function volumePanel(theme, styles, place, step)
	local key = place.x .. ":" .. place.y .. ":" .. step
	local panel = styles.panels[key]
	if panel ~= nil then return panel end

	local size, inset, pad = place.height, theme:px(VOLUME_INSET), theme:px(VOLUME_PAD)
	local full, height = theme:px(VOLUME_PANEL_WIDTH), size + inset * 2
	local isRight = place.x + size + inset < full
	local shown = math.floor(height + (full - height) * step / BAR_VOLUME_STEPS + 0.5)
	panel = {
		frame = theme:fill(sty()
			:w(shown):h(height):offset(isRight and -inset or size + inset - shown, -inset):z(VOLUME_PANEL_Z):radius(theme:radius("full", "controls"))
			, "menu"):border(theme:px(VOLUME_BORDER), theme:color("border")),
		content = sty()
			:w(full):h(height):offset(isRight and 0 or shown - full, 0):row():align("center"):gap(theme:px(VOLUME_GAP))
			:pad(0, isRight and pad or inset, 0, isRight and inset or pad)
	}
	styles.panels[key] = panel
	return panel
end

---@param app beat.App
---@param theme beat.Theme
---@param width number
---@return wonderland.Element
local function volumeSlider(app, theme, width)
	local values = app.services.settings.values
	local current = sliderProps
	if current == nil then
		current = { width = 0, value = 0, min = 0, max = 1, onchange = volumeChanged, trackColour = "", fillColour = "", drawn = "volume" }
		sliderProps = current
	end
	-- Every volume control shows the one setting, as `beat.components.volume` names it.
	current.width, current.value, current.instance = width, values.isMuted and 0 or values.volume, app.services.settings
	current.trackColour, current.fillColour = theme:color("text", 0.12), theme:color("muted")
	current.thumbColour, current.thumbSize = theme:color("text"), theme:px(VOLUME_THUMB_SIZE)
	return slider.view(app, current)
end

--- The bar's volume: an icon that slides a slider out over what is beside it when it is pressed, and folds it back
--- when it is pressed again. A right-click mutes, which the icon did before it opened the slider. Where the slider is
--- always there, a press mutes.
---@param app beat.App
---@param ctx beat.ui.Context
---@param theme beat.Theme
---@param styles beat.components.chrome.PlayerBarStyles
---@param at number # Which of the bar's places it is
---@return wonderland.Element
local function volumeControl(app, ctx, theme, styles, at)
	local place = assert(styles.places[at])
	local isOpen = place.widget.slider == "open" or area.name ~= "playerBar"
	local icon = ui.iconButton(ctx, {
		name = app.services.settings.values.isMuted and "mute" or "volume",
		size = place.height,
		onClick = isOpen and MUTE or TOGGLE_BAR_VOLUME,
		key = area.name .. ".volume" .. at
	})
	icon:onContextMenu(MUTE)
	local box = div():style(assert(styles.boxes[at]))
	if isOpen and place.widget.icon == false then return box:children(volumeSlider(app, theme, place.width)) end
	if isOpen then return box:children(icon, volumeSlider(app, theme, place.width - place.height - theme:px(VOLUME_GAP))) end

	local out = app.services.motion.clock:get(BAR_VOLUME_KEY, 0)
	local step = math.floor(math.max(0, math.min(1, out)) * BAR_VOLUME_STEPS + 0.5)
	if step == 0 then return box:children(icon) end
	local panel = volumePanel(theme, styles, place, step)
	local width = theme:px(VOLUME_PANEL_WIDTH) - theme:px(VOLUME_PAD) - theme:px(VOLUME_GAP) - place.height - theme:px(VOLUME_INSET)
	local opened = volumeSlider(app, theme, width)
	local isRight = place.x + place.height + theme:px(VOLUME_INSET) < theme:px(VOLUME_PANEL_WIDTH)
	return box:children(
		div():style(panel.frame):clip():children(
			div():style(panel.content):children(isRight and icon or opened, isRight and opened or icon)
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
---@field track beat.Track
---@field album beat.Album
---@field playing boolean
---@field loading boolean
---@field shuffleMode string
---@field repeatMode string
local desktopBuild = area.build

-- What the pieces of the bar were last built for. Each of them is kept by itself, so a press on one of the controls
-- builds those again and nothing else: the bar is under the pointer when it changes, where a late frame is felt.
-- They are kept with the part of the window they are in.

--- The shuffle button, which says which kind of shuffle is on.
---@param theme beat.Theme
---@param ctx beat.ui.Context
---@param size number
---@param key string
---@param isRaised boolean
---@param width number?
---@return wonderland.Element
local function shuffleControl(theme, ctx, size, key, isRaised, width)
	local mode = desktopBuild.shuffleMode
	local badge = SHUFFLE_BADGES[mode]
	if badge == nil then return ui.iconButton(ctx, { name = "shuffle", size = size, onClick = SHUFFLE, active = mode ~= "off", key = key, raised = isRaised, width = width }) end
	local mark = shuffleMarkStyles(theme, size, theme:color("bar"))
	local glyph = math.max(SHUFFLE_GLYPH_MIN, math.floor(size * SHUFFLE_GLYPH_SCALE + 0.5))
	return ui.iconButton(ctx, {
		size = size,
		content = div():style(mark.content):children({
			div():style(mark.glyph):children(iconGlyph(ctx, "shuffle", glyph, theme:color("text"))),
			div():style(mark.badge):children(iconGlyph(ctx, badge, mark.badgeGlyph, theme:color("accent")))
		}),
		onClick = SHUFFLE,
		raised = isRaised,
		width = width,
		key = key
	})
end

-- What each button sends.
---@type table<string, beat.AnyMessage>
local CLICKS = {
	shuffle = SHUFFLE, previous = PREVIOUS, play = TOGGLE_PLAY, next = NEXT, ["repeat"] = REPEAT,
	pause = { type = "pause" }, stop = { type = "stop" }, player = OPEN_NOW_PLAYING, library = { type = "navigate", page = { kind = "library" } },
	queue = { type = "toggleQueue" }, more = { type = "toggleMore" }, equalizer = { type = "toggleEqualizer" },
	close = { type = "windowAction", action = "close" }, minimize = { type = "windowAction", action = "minimize" }, maximize = { type = "windowAction", action = "maximize" },
	folder = { type = "chooseFolder" }, clear = { type = "queueClear" }, search = { type = "openSearch" }, settings = { type = "navigate", page = { kind = "settings" } },
	equalizerPower = { type = "equalizerPower" }, lyrics = { type = "open", overlay = "lyrics" },
	home = { type = "navigate", page = { kind = "home" } }, playlists = { type = "navigate", page = { kind = "playlists" } }
}
-- What those show that are not called what their icon is.
-- These have no icon: the full player draws them, which is read when it is first needed.
local DRAWN = { more = true, equalizer = true, equalizerPower = true } ---@type table<string, true?>
local ICONS = { equalizerPower = "equalizer", stop = "close", player = "chevronUp", minimize = "chevronDown", maximize = "chevronUp", folder = "add", clear = "delete", lyrics = "microphone" } ---@type table<string, string?>

---@param styles beat.components.chrome.PlayerBarStyles
---@param asset wonderland.Asset
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function faceStyle(styles, asset, width, height)
	local key = ("face:%s:%d:%d"):format(tostring(asset.texture), width, height)
	local style = styles.pictures[key]
	if style == nil then
		style = sty():size(width, height):image(asset.texture, asset.uv)
		styles.pictures[key] = style
	end
	return style
end

--- A button the skin drew itself, once its picture is there.
---@param app beat.App
---@param styles beat.components.chrome.PlayerBarStyles
---@param widget beat.Widget
---@param name string
---@param width number
---@param height number
---@return wonderland.Element?
local function drawnFace(app, styles, widget, name, width, height)
	local drawn = widget.pictures
	if drawn == nil then return nil end
	local shown = name == "play" and desktopBuild.playing and drawn.pause ~= nil and "pause" or name
	local isOn = name == "shuffle" and desktopBuild.shuffleMode ~= "off" or name == "repeat" and desktopBuild.repeatMode ~= "off" or name == "equalizerPower" and app.services.equalizer:isOn()
	if isOn and drawn[name .. "On"] ~= nil then shown = name .. "On" end
	local file = drawn[shown]
	local asset = file ~= nil and app.services.backdrop:picture(file) or nil
	if asset == nil then return nil end
	local made = div():style(faceStyle(styles, asset, width, height))
	local held = drawn[shown .. "Pressed"]
	local pressed = held ~= nil and app.services.backdrop:picture(held) or nil
	if pressed ~= nil then made:active(faceStyle(styles, pressed, width, height)) end
	return made
end

---@param theme beat.Theme
---@param width number
---@param height number
---@param alpha number
---@return wonderland.StyleBuilder
local function hiddenStyle(theme, width, height, alpha)
	return sty():size(width, height):bg(alpha > 0 and theme:color("text", alpha) or "#00000000")
end

---@param at number
---@return wonderland.Element
local function controls(at)
	local app, ctx, theme, styles = desktopBuild.app, desktopBuild.ctx, desktopBuild.theme, desktopBuild.styles
	local widget = assert(styles.places[at]).widget
	local size = theme:px(widget.size --[[@as number?]] or 28)
	local made = {} ---@type wonderland.Element[]
	local keys = widget.keys == true
	local keyWidth = widget.keyWidth ~= nil and theme:px(widget.keyWidth) or nil
	for index, name in ipairs(places.buttonsOf(widget)) do
		local key = assert(assert(styles.buttonKeys[at])[index])
		local own = name == "play" and theme:px(widget.playSize or 38) or size
		local face = drawnFace(app, styles, widget, name, keyWidth or own, own)
		local button ---@type wonderland.Element
		if widget.isHidden then
			-- The skin has it in a picture, which is lit a little under the pointer.
			button = div():style(hiddenStyle(theme, keyWidth or own, own, 0)):hover(hiddenStyle(theme, keyWidth or own, own, 0.16)):active(hiddenStyle(theme, keyWidth or own, own, 0.3)):onClick(CLICKS[name])
		elseif face ~= nil then
			button = face:onClick(CLICKS[name])
		elseif name == "play" and not keys and not widget.isPlain then
			local glyph = math.floor(own * PLAY_GLYPH_SCALE + 0.5)
			local mark = desktopBuild.loading and spinner.view(app, glyph, theme.playInk)
				or iconGlyph(ctx, desktopBuild.playing and "pause" or "play", glyph, theme.playInk)
			button = div():style(assert(styles.play[at])):onClick(TOGGLE_PLAY):children(mark)
			local look = theme:edge("play")
			if look ~= nil then ui.ripple(button, key, theme.playInk, look) end
		elseif name == "shuffle" then
			button = shuffleControl(theme, ctx, size, key, keys, keyWidth)
		else
			local isOn = name == "repeat" and desktopBuild.repeatMode ~= "off" or name == "equalizerPower" and app.services.equalizer:isOn()
			local icon = name == "play" and (desktopBuild.playing and "pause" or "play")
				or name == "repeat" and desktopBuild.repeatMode == "one" and "repeatOne" or ICONS[name] or name
			if DRAWN[name] and marks[name] == nil then require("beat.app.overlays.now_playing") end
			local mark = marks[name]
			button = ui.iconButton(ctx, {
				name = icon,
				content = mark ~= nil and mark(app, ctx, own) or nil,
				size = own,
				width = keyWidth,
				raised = keys,
				onClick = CLICKS[name],
				active = isOn or keys and name ~= "repeat",
				key = key
			})
		end
		if name == "shuffle" then button:onContextMenu(SHUFFLE_MENU) elseif name == "next" then button:onContextMenu(SKIP_MENU) end
		made[index] = button
	end
	return div():style(assert(styles.boxes[at])):children(made)
end

--- A picture a skin brought, whole and in the middle of its place, or over all of it.
---@param styles beat.components.chrome.PlayerBarStyles
---@param asset wonderland.Asset
---@param x number
---@param y number
---@param width number
---@param height number
---@param isFilled boolean
---@return wonderland.Element
local function skinPicture(styles, asset, x, y, width, height, isFilled)
	local key = ("%s:%d:%d:%d:%d"):format(tostring(asset.texture), x, y, width, height)
	local style = styles.pictures[key]
	if style == nil then
		if isFilled then
			style = sty():w(width):h(height):offset(x, y):image(asset.texture, Backdrop.part(asset.width, asset.height, width, height))
		else
			local share = math.min(width / asset.width, height / asset.height)
			local wide, tall = math.floor(asset.width * share + 0.5), math.floor(asset.height * share + 0.5)
			style = sty():w(wide):h(tall):offset(x + math.floor((width - wide) / 2), y + math.floor((height - tall) / 2)):image(asset.texture, asset.uv)
		end
		styles.pictures[key] = style
	end
	return div():style(style)
end

--- Whether a text says something of the song, which there is nothing of while none is on.
---@param pieces string[]
---@return boolean
local function isAboutSong(pieces)
	for at = 2, #pieces, 2 do
		if not about.FIELDS[pieces[at]] then return true end
	end
	return false
end

--- What a field of a text is for the track that is playing.
---@param field string
---@param app beat.App
---@param track beat.Track
---@return string
local function fieldOf(field, app, track)
	if about.FIELDS[field] then return about.say(app, field) end
	if field == "title" then return track.title end
	if field == "artist" then return track.artist end
	if field == "album" then return track.album end
	if field == "side" then return (sides.of(app.services.library.current, track)) end
	if field == "year" then return track.year ~= nil and tostring(track.year) or "" end
	if field == "format" then return (track.format or ""):upper() end
	if field == "khz" then return track.sampleRate > 0 and tostring(math.floor(track.sampleRate / 1000 + 0.5)) or "" end
	local player = app.services.playback.player
	local isUnknown = player:isLoading() and not player:hasHeard()
	if field == "position" then return format.clock(isUnknown and 0 or player:position()) end
	return format.clock(isUnknown and 0 or track.duration > 0 and track.duration or player:duration())
end

---@param pieces string[]
---@param app beat.App
---@param track beat.Track
---@return string
local function filled(pieces, app, track)
	local said = pieces[1] or ""
	for at = 2, #pieces, 2 do said = said .. fieldOf(assert(pieces[at]), app, track) .. (pieces[at + 1] or "") end
	return said
end

-- What there is of a skin's own numbers, one beside the other in its picture.
local DIGITS = "0123456789:-"

--- A text in the numbers a skin drew, kept with its place: what it says changes every second and how it is drawn doesn't.
---@class beat.components.chrome.DrawnDigits
---@field said string
---@field look beat.ui.Picture
---@field gap number # Between two numbers, and not beside what is between those
---@field isEnd boolean # Up to the right of its place
---@field offset number? # How far along it is, where it doesn't fit and moves
---@field draw fun(canvas: wonderland.Canvas)

---@param look beat.ui.Picture
---@param gap number
---@param isEnd boolean
---@return beat.components.chrome.DrawnDigits
local function drawnDigits(look, gap, isEnd)
	local made = { said = "", look = look, gap = gap, isEnd = isEnd, draw = function(_canvas) end } ---@type beat.components.chrome.DrawnDigits
	made.draw = function(canvas)
		local own = look.width / #DIGITS
		local wide, tall = math.floor(own * look.scale + 0.5), math.floor(look.height * look.scale + 0.5)
		local said = made.said
		---@param at number
		local function after(at) return made.gap > 0 and said:find("^%d%d", at) ~= nil and made.gap or 0 end
		local x, y = 0, math.floor((canvas.height - tall) / 2)
		if made.isEnd then
			x = canvas.width
			for at = 1, #said do x = x - after(at) - (DIGITS:find(said:sub(at, at), 1, true) ~= nil and wide or math.floor(wide / 2)) end
		end
		for at = 1, #said do
			local index = DIGITS:find(said:sub(at, at), 1, true)
			if index ~= nil and x >= 0 and x + wide <= canvas.width then picture.part(canvas, look, (index - 1) * own, 0, index * own, look.height, x, y, wide, tall) end
			x = x + (index ~= nil and wide or math.floor(wide / 2)) + after(at)
		end
	end
	return made
end

-- What letters a skin's picture of them has, in its three lines.
local LETTERS = { 'ABCDEFGHIJKLMNOPQRSTUVWXYZ"@', "0123456789\1.:()-'!_+\\/[]^&%,=$#", "\2\3\4?*" }
local COLUMNS = 31
---@type table<number, number>
local LETTER_AT = {}
for line, letters in ipairs(LETTERS) do
	for at = 1, #letters do LETTER_AT[assert(letters:byte(at))] = (line - 1) * COLUMNS + at - 1 end
end
for byte = 97, 122 do LETTER_AT[byte] = LETTER_AT[byte - 32] end

--- Whether a skin has all of the letters of a text. Few have more than those of English.
---@param said string
---@return boolean
local function hasLetters(said)
	for at = 1, #said do
		local byte = assert(said:byte(at))
		if byte ~= 32 and LETTER_AT[byte] == nil then return false end
	end
	return true
end

--- A text in the letters a skin drew.
---@param look beat.ui.Picture
---@param isEnd boolean
---@return beat.components.chrome.DrawnDigits
local function drawnLetters(look, isEnd)
	local made = { said = "", look = look, gap = 0, isEnd = isEnd, draw = function(_canvas) end } ---@type beat.components.chrome.DrawnDigits
	made.draw = function(canvas)
		local own, high = look.width / COLUMNS, look.height / 3
		local wide, tall = math.floor(own * look.scale + 0.5), math.floor(high * look.scale + 0.5)
		local said, offset = made.said, made.offset
		local y = math.floor((canvas.height - tall) / 2)
		local first, last, x = 1, math.min(#said, math.floor(canvas.width / wide)), 0
		if offset ~= nil then
			first = math.floor(offset / wide) + 1
			last, x = math.min(#said, math.ceil((offset + canvas.width) / wide)), (first - 1) * wide - offset
		elseif made.isEnd then
			x = canvas.width - last * wide
		end
		for at = first, last do
			local index = LETTER_AT[assert(said:byte(at))]
			if index ~= nil then
				local column, line = index % COLUMNS, math.floor(index / COLUMNS)
				-- Of one that moves in or out at a side, only what is inside is drawn.
				local left, right = math.max(0, -x), math.max(0, x + wide - canvas.width)
				picture.part(canvas, look, (column + left / wide) * own, line * high, (column + 1 - right / wide) * own, (line + 1) * high, x + left, y, wide - left - right, tall)
			end
			x = x + wide
		end
	end
	return made
end

---@param at number
---@return wonderland.Element
local function words(at)
	local app, styles, track, album = desktopBuild.app, desktopBuild.styles, desktopBuild.track, desktopBuild.album
	local place = assert(styles.places[at])
	-- There is no room for it over a sidebar that is folded in.
	if place.widget.width == "sidebar" and place.width < desktopBuild.theme:px(100) then return div():style(assert(styles.boxes[at])) end
	local said, ink = filled(assert(styles.words[at]), app, track), assert(styles.inks[at])
	local numbers = place.widget.digits and desktopBuild.theme:image("digits") or nil
	if numbers ~= nil then
		local kept = styles.digits[at]
		if kept == nil then
			kept = drawnDigits(numbers, desktopBuild.theme:px(place.widget.gap or 0), place.widget.align == "end")
			styles.digits[at] = kept
		end
		kept.said = said
		return div():style(assert(styles.boxes[at])):canvas(kept.draw)
	end
	local letters = place.widget.letters and desktopBuild.theme:image("letters") or nil
	if letters ~= nil and hasLetters(said) then
		local kept = styles.digits[at]
		if kept == nil then
			kept = drawnLetters(letters, place.widget.align == "end")
			styles.digits[at] = kept
		end
		kept.said = said
		local offset = longText.offset(app, said, #said * math.floor(letters.width / COLUMNS * letters.scale + 0.5) - place.width)
		-- In whole pixels of the letters, which are large ones in a skin of twice the size.
		kept.offset = offset ~= nil and math.floor(offset / letters.scale) * letters.scale or nil
		return div():style(assert(styles.boxes[at])):canvas(kept.draw)
	end
	local short = styles.shortInks[at]
	if short ~= nil then
		local size = desktopBuild.theme:type(type(place.widget.size) == "string" and place.widget.size --[[@as string]] or "base")
		if (measure.width(app, said, short) or measure.estimate(said, size, 0.52)) < place.width then ink = short end
	end
	local line = ink == short and text(said):style(ink) or longText.view(app, said, ink, place.width)
	local made = div():style(assert(styles.boxes[at])):children(line)
	if album.id ~= 0 and isAboutSong(assert(styles.words[at])) then made:onClick(albumCard.actions(album).open) end
	return made
end

--- One thing in the bar that stays as it is while a track plays.
---@param at number
---@return wonderland.Element
local function buildPlace(at)
	local app, ctx, theme, styles = desktopBuild.app, desktopBuild.ctx, desktopBuild.theme, desktopBuild.styles
	local place = assert(styles.places[at])
	local widget = place.widget
	local kind = widget.widget
	if kind == "controls" then return controls(at) end
	if kind == "text" then return words(at) end
	if kind == "volume" then return volumeControl(app, ctx, theme, styles, at) end
	if kind == "free" then
		local asset = widget.file ~= nil and app.services.backdrop:picture(widget.file) or nil
		if asset == nil then return div():style(assert(styles.boxes[at])) end
		return div():style(sty():w(place.width):h(place.height):offset(place.x, place.y):image(asset.texture, asset.uv))
	end
	if kind == "picture" then
		local asset = app.services.backdrop:picture(assert(widget.file))
		if asset ~= nil then return skinPicture(styles, asset, place.x, place.y, place.width, place.height, false) end
		return div():style(assert(styles.boxes[at]))
	end
	local box = div():style(assert(styles.boxes[at]))
	if kind == "cover" then
		local album = desktopBuild.album
		coverProps.album, coverProps.size, coverProps.radius = album, place.width, theme:radius(place.width > theme:px(120) and "lg" or "sm", "covers")
		local art = cover.view(app, coverProps --[[@as beat.components.CoverProps]])
		if album.id ~= 0 then
			art:onClick(albumCard.actions(album).open)
			-- The album's own menu message, kept with the album: a right-click opens it at the pointer.
			art:onContextMenu(albumCard.actions(album).menu)
		end
		return box:children(art)
	elseif kind == "open" then
		return box:children(ui.iconButton(ctx, { name = "chevronUp", size = place.width, onClick = OPEN_NOW_PLAYING, key = area.name .. ".nowPlaying" .. at }))
	elseif kind == "visualizer" then
		return box:children(widget.colors ~= nil and spectrumBackground.blocks(app, widget.colors) or spectrumBackground.view(app, widget.script ~= nil and widget --[[@as beat.components.SpectrumBackgroundProps]] or nil))
	end
	-- A row or a stack with a face of its own, under what is in it.
	if widget.fill == "display" and theme:image("display") ~= nil then return ui.edge(box, theme:edge("display")) end
	return ui.edge(box, widget.edge ~= nil and theme:edge("panels", widget.edge --[[@as "raised"|"sunken"]]) or nil)
end

-- The same for each place, made once: a function made in the view is one the compiler gives up on.
---@type (fun(): wonderland.Element)[]
local builders = {}

---@param at number
---@return fun(): wonderland.Element
local function builderFor(at)
	local made = builders[at]
	if made == nil then
		made = function() return buildPlace(at) end
		builders[at] = made
	end
	return made
end

---@return wonderland.Element
local function buildBehind()
	local app, theme, styles = desktopBuild.app, desktopBuild.theme, desktopBuild.styles
	local made = {} ---@type wonderland.Element[]
	for _, widget in ipairs(widgets.barOf(theme.playerBar).behind or {}) do
		if widget.widget == "visualizer" then
			made[#made + 1] = spectrumBackground.view(app, widget.script ~= nil and widget --[[@as beat.components.SpectrumBackgroundProps]] or nil)
		elseif widget.widget == "picture" then
			local asset = app.services.backdrop:picture(assert(widget.file))
			if asset ~= nil then made[#made + 1] = skinPicture(styles, asset, 0, 0, styles.width, metrics.playerBarHeight(theme), true) end
		end
	end
	return div():style(styles.layer):children(made)
end

--- The pictures of the bar that have been read, which is what says it has to be built again when one arrives.
---@param app beat.App
---@param theme beat.Theme
---@param styles beat.components.chrome.PlayerBarStyles
---@return number
local function picturesReady(app, theme, styles)
	local ready = 0
	for _, place in ipairs(styles.places) do
		for _, file in pairs(place.widget.pictures or {}) do
			if app.services.backdrop:picture(file) ~= nil then ready = ready + 1 end
		end
	end
	for _, place in ipairs(styles.places) do
		if (place.widget.widget == "picture" or place.widget.widget == "free" and place.widget.file ~= nil) and app.services.backdrop:picture(assert(place.widget.file)) ~= nil then ready = ready + 1 end
	end
	local behind = {} ---@type beat.Widget[]
	if area.name == "playerBar" then behind = widgets.barOf(theme.playerBar).behind or behind end
	for _, widget in ipairs(behind) do
		if widget.widget == "picture" and app.services.backdrop:picture(assert(widget.file)) ~= nil then ready = ready + 1 end
	end
	return ready
end

--- Draws the widgets of a part of the window into it.
---@param app beat.App
---@param ctx beat.ui.Context
---@param name beat.WidgetArea
---@param styles beat.components.chrome.PlayerBarStyles
---@param bar wonderland.Element
local function drawPlaces(app, ctx, name, styles, bar)
	area = areaOf(name)
	desktopBuild = area.build
	local theme = app.services.appearance.theme
	local playback = app.services.playback
	local player = playback.player
	local track = playback:current() or NO_TRACK
	local isIdle = track == NO_TRACK
	local album = albumOf(app, track)
	local isPlaying = player:isPlaying()
	local loading = player:isLoading()
	local queue = player.queue
	local shuffleMode = queue ~= nil and queue.shuffleMode or "off"
	local repeatMode = queue ~= nil and queue.repeatMode or "off"
	local values = app.services.settings.values
	local isMuted, volume = values.isMuted, values.volume
	local isEqualized = values.equalizerOff ~= true
	local out = app.services.motion.clock:get(BAR_VOLUME_KEY, 0)
	local volumeStep = math.floor(math.max(0, math.min(1, out)) * BAR_VOLUME_STEPS + 0.5)
	local spectrum = playback.spectrum
	local visualiser = spectrumBackground.enabled(app)
	local pictures = picturesReady(app, theme, styles)

	-- The cover is still asked for every frame, outside the memo, so its texture stays marked on
	-- screen for the cover sweep; the asset is part of the version.
	local coverAsset = styles.coverSize > 0 and not isIdle and app.services.covers:request(album, styles.coverSize) or nil

	-- The styles are others for another theme, a step of a crossfade or another width.
	local base = area.base
	if base == nil or base.app ~= app or base.styles ~= styles or base.assets ~= app.assets or base.pictures ~= pictures then
		base = { app = app, styles = styles, assets = app.assets, pictures = pictures }
		area.base = base
	end

	local rippleGeneration = ripple.generation
	local controlsDraw = area.controls
	if
		controlsDraw == nil
		or controlsDraw.base ~= base
		or controlsDraw.rippleGeneration ~= rippleGeneration
		or controlsDraw.playing ~= isPlaying
		or controlsDraw.loading ~= loading
		or controlsDraw.shuffleMode ~= shuffleMode
		or controlsDraw.repeatMode ~= repeatMode
		or controlsDraw.isEqualized ~= isEqualized
	then
		controlsDraw = {
			base = base,
			rippleGeneration = rippleGeneration,
			playing = isPlaying,
			loading = loading,
			shuffleMode = shuffleMode,
			repeatMode = repeatMode,
			isEqualized = isEqualized
		}
		area.controls = controlsDraw
	end

	local trackDraw = area.track
	if
		trackDraw == nil
		or trackDraw.base ~= base
		or trackDraw.trackId ~= track.id
		or trackDraw.title ~= track.title
		or trackDraw.artist ~= track.artist
		or trackDraw.album ~= track.album
		or trackDraw.albumId ~= track.albumId
		or trackDraw.albumIdValue ~= album.id
		or trackDraw.albumTitle ~= album.title
		or trackDraw.coverAsset ~= coverAsset
		or trackDraw.moves ~= app.services.longText.moves
	then
		trackDraw = {
			base = base,
			trackId = track.id,
			title = track.title,
			artist = track.artist,
			album = track.album,
			albumId = track.albumId,
			albumIdValue = album.id,
			albumTitle = album.title,
			coverAsset = coverAsset,
			moves = app.services.longText.moves
		}
		area.track = trackDraw
	end

	local volumeDraw = area.volume
	if
		volumeDraw == nil
		or volumeDraw.base ~= base
		or volumeDraw.rippleGeneration ~= rippleGeneration
		or volumeDraw.muted ~= isMuted
		or volumeDraw.volume ~= volume
		or volumeDraw.volumeStep ~= volumeStep
	then
		volumeDraw = { base = base, rippleGeneration = rippleGeneration, muted = isMuted, volume = volume, volumeStep = volumeStep }
		area.volume = volumeDraw
	end

	local openDraw = area.open
	if openDraw == nil or openDraw.base ~= base or openDraw.rippleGeneration ~= rippleGeneration then
		openDraw = { base = base, rippleGeneration = rippleGeneration }
		area.open = openDraw
	end

	local meterDraw = area.meter
	if meterDraw == nil or meterDraw.base ~= base or meterDraw.spectrum ~= spectrum or meterDraw.visualiser ~= visualiser then
		meterDraw = { base = base, spectrum = spectrum, visualiser = visualiser }
		area.meter = meterDraw
	end

	desktopBuild.app, desktopBuild.ctx, desktopBuild.theme, desktopBuild.styles = app, ctx, theme, styles
	desktopBuild.track, desktopBuild.album = track, album
	desktopBuild.playing, desktopBuild.loading = isPlaying, loading
	desktopBuild.shuffleMode, desktopBuild.repeatMode = shuffleMode, repeatMode

	if name == "playerBar" then bar:children(memo("playerBar.behind", meterDraw, buildBehind)) end
	for at, place in ipairs(styles.places) do
		local kind = place.widget.widget
		if kind == "rating" and others[kind] == nil then require("beat.app.overlays.now_playing") end
		local other = others[kind] or addedDraw(kind)
		if other ~= nil then
			local made = other(app, ctx, place, assert(styles.keys[at]))
			if made ~= nil then bar:children(div():style(assert(styles.boxes[at])):children(made)) end
		elseif isIdle and (kind == "cover" or kind == "text" and isAboutSong(assert(styles.words[at]))) then
			-- There is nothing to say.
		elseif kind ~= "progress" and not styles.clocks[at] then
			local version = kind == "controls" and controlsDraw
				or (kind == "text" or kind == "cover") and trackDraw
				or kind == "volume" and volumeDraw
				or kind == "open" and openDraw
				or kind == "visualizer" and meterDraw
				or base
			bar:children(memo(assert(styles.keys[at]), version, builderFor(at)))
		end
	end
	-- What follows the track while it plays is over the rest, and made again every frame.
	for _, at in ipairs(styles.live) do
		if isIdle then
			-- What is about the library is said all the same, and where the song would be is a line.
			if styles.clocks[at] and not isAboutSong(assert(styles.words[at])) then
				bar:children(words(at))
			elseif not styles.clocks[at] and name == "playerBar" then
				local place = assert(styles.places[at])
				local thick = theme:px(place.widget.thickness or 3)
				bar:children(div():style(assert(styles.boxes[at])):canvas(function(canvas) canvas:rect(0, math.floor((canvas.height - thick) / 2), canvas.width, thick, theme:color("text", 0.16), 0) end))
			end
		elseif styles.clocks[at] then
			if isAboutSong(assert(styles.words[at])) then playback:markClock() end
			bar:children(words(at))
		else
			local current = styles.progress[at]
			if current == nil then
				local place = assert(styles.places[at])
				local widget = place.widget
				current = {
					track = track,
					player = player,
					width = place.width,
					bare = not widget.clocks,
					colour = widget.color ~= nil and colourOf(theme, widget.color) or nil,
					thickness = widget.thickness ~= nil and theme:px(widget.thickness) or nil,
					hasThumb = widget.thumb
				}
				styles.progress[at] = current
			else
				current.track, current.player = track, player
			end
			bar:children(div():style(assert(styles.boxes[at])):children(progress.view(app, current)))
		end
	end
	-- The memo may have restored the strip without running its builder; the mark still has to say
	-- the frame draws the meter.
	if styles.hasMeter then spectrumBackground.claim(app) end
end

---@param app beat.App
---@param props beat.components.chrome.PlayerBarProps
---@return wonderland.Element
local function view(app, props)
	local theme = app.services.appearance.theme
	local styles = barStyles(theme, props.width)
	if not metrics.showsBar(app) then return div():style(styles.empty) end
	local bar = ui.edge(div():style(styles.bar), theme:edge("bar")):onMouseMove(hoverClearFor(app))
	drawPlaces(app, props.ui, "playerBar", styles, bar)
	return bar
end

---@type beat.components.chrome.PlayerBarProps
local inkProps = {} --[[@as unknown]]

--- Draws the bar in the colors of its words, where a skin has some for them.
---@param draw fun(app: beat.App, props: beat.components.chrome.PlayerBarProps): wonderland.Element
---@param app beat.App
---@param props beat.components.chrome.PlayerBarProps
---@return wonderland.Element
local function inInk(draw, app, props)
	local appearance = app.services.appearance
	local theme, around = appearance.theme, app.uiContext
	local own = theme:inBar()
	if own == theme or around == nil then return draw(app, props) end
	-- All that is drawn in the bar asks the app what it looks like, and while it does that is the bar's own look.
	local kept = own:cache() --[[@as table<string, unknown>]]
	appearance.theme, app.uiContext = own, kept.context --[[@as unknown]]
	inkProps.width, inkProps.ui = props.width, app:ui(around.window)
	kept.context = app.uiContext
	local ok, made = xpcall(draw, debug.traceback, app, inkProps)
	appearance.theme, app.uiContext = theme, around
	if not ok then error(made, 0) end
	return made --[[@as wonderland.Element]]
end

---@param app beat.App
---@param props beat.components.chrome.PlayerBarProps
---@return wonderland.Element
function playerBar.view(app, props) return inInk(view, app, props) end

--- Draws the widgets a skin has in the top bar or the sidebar.
---@param app beat.App
---@param ctx beat.ui.Context
---@param name beat.WidgetArea
---@param placed beat.BarPlaces # The same table for as long as they are where they are
---@param width number
---@param into wonderland.Element
function playerBar.widgets(app, ctx, name, placed, width, into)
	drawPlaces(app, ctx, name, barStyles(app.services.appearance.theme, width, name, placed), into)
end

--- Where one of the buttons of a place is, for what opens from it.
---@param theme beat.Theme
---@param place beat.BarPlace
---@param name string
---@return number? x
function playerBar.buttonAt(theme, place, name)
	local widget = place.widget
	local gap, size = theme:px(widget.gap or 10), theme:px(widget.size --[[@as number?]] or 28)
	local x, found = 0, nil ---@type number, number?
	for index, button in ipairs(places.buttonsOf(widget)) do
		if index > 1 then x = x + gap end
		if button == name then found = x end
		x = x + (widget.keyWidth ~= nil and theme:px(widget.keyWidth) or button == "play" and theme:px(widget.playSize or 38) or size)
	end
	-- They are in the middle of it.
	return found ~= nil and place.x + math.floor((place.width - x) / 2) + found or nil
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
	for _, place in ipairs(barStyles(theme, width).places) do
		if place.widget.widget == "cover" then return place.x, place.y, place.width end
	end
	-- A bar without one: out of its middle.
	local size = theme:px(40)
	return (width - size) / 2, (metrics.playerBarHeight(theme) - size) / 2, size
end

--- The phone bar's styles, kept for the same reason the desktop bar's are.
---@class beat.components.chrome.PlayerBarMobileStyles
---@field width number
---@field textWidth number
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
		textWidth = textWidth,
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
		div():style(styles.info):children(longText.view(app, track.title, styles.title, styles.textWidth), longText.view(app, track.artist, styles.artist, styles.textWidth)),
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
local function mobileView(app, props)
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
		or version.moves ~= app.services.longText.moves
	then
		version = {
			moves = app.services.longText.moves,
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

---@param app beat.App
---@param props beat.components.chrome.PlayerBarProps
---@return wonderland.Element
function playerBar.mobile(app, props) return inInk(mobileView, app, props) end

playerBar.CLICKS = CLICKS

return playerBar
