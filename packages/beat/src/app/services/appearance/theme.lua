-- The colours, type and spacing a screen is built from. A theme is data; a component asks for a
-- token and a transparency, never for a fixed hex value.
--
-- Private to the appearance service: the palettes and the choices it lists. A view reads the live
-- theme from `app.services.appearance.theme` and asks the service for a name or an accent, so this
-- module is never required from outside `services/appearance/`.
local sty = require("wonderland").sty
local TEXT_FONT = require("beat-ui.font")
local coverPixels = require("beat.music.cover_pixels")
local edge = require("beat-ui.edge")
local tone = require("beat.app.services.appearance.tone")
local gradient = require("beat.app.services.appearance.gradient")

---@class beat.ThemeModule
---@field scaled fun(of: beat.Theme, factor: number): beat.Theme
---@field new fun(name: string?, accent: string?, scale: number?, look: beat.ThemeLook?): beat.Theme
---@field setFiles fun(files: beat.ThemeFile[])
---@field names fun(): string[]
---@field accents fun(): string[]
---@field accentColour fun(name: string, paletteName: string): string
---@field accentInk fun(name: string, paletteName: string): string
---@field pickedColour fun(name: string): string
---@field strip (fun(owner: beat.Theme, colours: beat.GradientColour[], alpha: number): wonderland.Asset?)? # Makes a gradient a picture
---@field readImage (fun(file: string, grown: number): wonderland.Asset?)? # One of the skin's own pictures, once it is read
---@field isImage fun(name: string): boolean
---@field readFont (fun(file: string, bold: string?): string?)? # Reads a font a skin brings, and answers what to call it
---@field hasPicture boolean? # Whether the picture of the theme is there to be seen through its parts
---@field missingFonts table<string, true?>
local theme = {}

-- Fonts that a theme asked for and this machine does not have.
theme.missingFonts = {}

-- It reads this module itself, so it is asked for when it is needed.
local function widgets() return require("beat.app.services.appearance.widgets") end

local THEMES = {
	night = {
		bg = "#0b0c10",
		sidebar = "#07080a",
		surface = "#14161b",
		elevated = "#1b1e24",
		hover = "#23272f",
		active = "#2a2f38",
		text = "#f4f6f9",
		muted = "#a8b0be",
		faint = "#868f9e",
		border = "#ffffff12",
		overlay = "#000000b8",
		scrim = "#000000a6",
		skeleton = "#ffffff0d",
		sheen = "#ffffff",
		danger = "#ff6b6b",
		success = "#7ee787",
		warning = "#ffc857"
	},
	day = {
		bg = "#f6f7f9",
		sidebar = "#ffffff",
		surface = "#ffffff",
		elevated = "#f0f1f4",
		hover = "#e7e9ee",
		active = "#dfe2e8",
		text = "#111318",
		muted = "#545c6b",
		faint = "#6d7686",
		border = "#00000014",
		overlay = "#00000040",
		scrim = "#ffffffa6",
		skeleton = "#0000000a",
		sheen = "#ffffff",
		danger = "#c92a2a",
		success = "#2b8a3e",
		warning = "#b26a00"
	}
}

-- Colors a theme need not say, and which of its others they are when it does not.
local FOLLOWS = { bar = "surface", menu = "elevated", button = "hover", buttonHover = "active", field = "bg", play = "accent", buttonText = "text", current = "elevated" }

-- Colors of what is not there unless a theme says one.
local OPTIONAL = { topbar = true, frame = true, display = true, displayText = true, barText = true, playing = true, stripe = true, menuHover = true, edgeLight = true, edgeDark = true }

--- Those of them this theme has.
---@param colours table<string, string>
---@return string[]
function theme.optional(colours)
	local list = {} ---@type string[]
	for token in pairs(OPTIONAL) do
		if colours[token] ~= nil then list[#list + 1] = token end
	end
	table.sort(list)
	return list
end

-- What is filled with a color rather than written or drawn in it, and so can have a gradient.
local FILLS = { bg = true, sidebar = true, bar = true, surface = true, elevated = true, menu = true, button = true, buttonHover = true, field = true, play = true, current = true, hover = true, topbar = true, display = true }

---@param token string
---@return boolean
function theme.isFill(token) return FILLS[token] == true end

--- Whether a theme can have a color by this name.
---@param token string
---@return boolean
function theme.isToken(token)
	return THEMES.night[token] ~= nil or FOLLOWS[token] ~= nil or OPTIONAL[token] == true
end

--- Whether this names a picture a theme may use: one that lies with the themes, since one from somewhere else has no
--- business with other files.
---@param value unknown
---@return boolean
function theme.isPicture(value)
	if type(value) ~= "string" or value:find("..", 1, true) then return false end
	-- By itself, or in one folder: `pictures`, or the one a skin brought.
	return value:match("^[^/\\:]+$") ~= nil or value:match("^[^/\\:]+/[^/\\:]+$") ~= nil
end

--- Whether this names a script a skin may bring, which lies with the pictures.
---@param value unknown
---@return boolean
function theme.isScript(value) return type(value) == "string" and theme.isPicture(value) and value:match("%.lua$") ~= nil end

---@class beat.SkinStage
---@field file string
---@field pages table<string, boolean>

-- The pages a skin can draw all of. The settings, skins and plugins stay beat's own, so there is always a way back.
theme.STAGES = { home = true, library = true, album = true, artist = true, playlists = true, playlist = true, search = true, player = true } ---@type table<unknown, boolean?>

--- And one that is a sound.
---@param value unknown
---@return boolean
function theme.isSound(value)
	if type(value) ~= "string" or not theme.isPicture(value) then return false end
	local kind = value:lower():match("%.(%w+)$")
	return kind == "wav" or kind == "ogg" or kind == "mp3" or kind == "flac" or kind == "opus"
end

--- And one that is a font's.
---@param value unknown
---@return boolean
function theme.isFont(value) return type(value) == "string" and theme.isPicture(value) and value:lower():match("%.[ot]tf$") ~= nil end

--- What is behind the window where that is the cover of what is playing.
theme.COVER = "cover"

-- What a skin can draw itself, and what it is where it doesn't: the part of the theme it is one of.
---@type table<string, string|true>
local IMAGES = {
	buttons = "buttons", primary = "buttons", play = "play", fields = "fields", rows = "rows", cards = "cards", menus = "menus", dialogs = "dialogs",
	sidebar = "panels", topbar = "panels", bar = "panels", page = true, pageTitle = true, letters = true, faderTrack = true, faderThumb = true, display = true, sliderTrack = true, sliderFill = true, sliderThumb = true, digits = true,
	volumeTrack = true, volumeThumb = true, scrollTrack = true, scrollThumb = true, scrollUp = true, scrollDown = true
}
-- The colors that are under one of those, which is then all there is to see.
local COVERED = {
	button = "buttons", buttonHover = "buttons", play = "play", field = "fields", current = "rows", surface = "cards", menu = "menus", elevated = "dialogs",
	sidebar = "sidebar", topbar = "topbar", bar = "bar", display = "display"
}

--- One of those pictures.
---@class beat.SkinImage
---@field file string
---@field slice number[]? # How much of it keeps its size: left, top, right and bottom, in its own pixels
---@field pressed string? # The file of it held
---@field scale number? # How large it is drawn
---@field pixels boolean? # Every pixel of it is a square, however large
---@field tile (boolean|"across")? # What is between its corners is repeated rather than stretched, or only sideways
---@field frames number? # How many there are under each other in it, one for each step of a slider

---@param name string
---@return boolean
function theme.isImage(name) return IMAGES[name] ~= nil end

--- The color another one is when a theme does not say it.
---@param token string
---@return string?
function theme.follows(token)
	return FOLLOWS[token]
end

--- Every color a theme can have, in order.
---@return string[]
function theme.tokens()
	local list = {}
	for token in pairs(THEMES.night) do list[#list + 1] = token end
	for token in pairs(FOLLOWS) do list[#list + 1] = token end
	table.sort(list)
	return list
end

-- What a color can be said in terms of: the cover's, and the accent of the themes that have none.
local ALBUM, SHARED_ACCENT = "#ffffff", "#c9f45b"

-- The themes a person wrote, by the name the settings keep them under: see `files.lua` beside this.
---@type table<string, beat.ThemeFile>
local FILES = {}

---@param name string?
---@return table<string, string> palette
---@return beat.ThemeFile? file # When it is one a person wrote
---@return string name # Of the palette, which is the night one where there is none by that name
local function paletteOf(name)
	local file = name ~= nil and FILES[name] or nil
	if file ~= nil then
		---@cast name string
		return file.palette, file, name
	end
	local palette = name ~= nil and THEMES[name] or nil
	if palette ~= nil then
		---@cast name string
		return palette, nil, name
	end
	return THEMES.night, nil, "night"
end

--- The palette a theme file starts from, copied: what it says nothing about is what that one says.
---@param base string?
---@return table<string, string>
---@return string base
function theme.basePalette(base)
	-- There was a black one, which skins of before may say. Night is what it was made from.
	if base == "amoled" then return THEMES.night, "amoled" end
	local palette, _, name = paletteOf(THEMES[base] ~= nil and base or nil)
	local copy = {}
	for token, value in pairs(palette) do copy[token] = value end
	return copy, name
end

-- The two that are a part of beat, in the order they are offered. Others it comes with are files: see `included.lua`.
local BUILT_IN = { "night", "day" }

---@return string[]
function theme.builtIn()
	return BUILT_IN
end

--- Whether beat comes with a theme by this name.
---@param name string
---@return boolean
function theme.has(name)
	return THEMES[name] ~= nil
end

---@param name string
---@return table<string, string>
function theme.paletteNamed(name)
	return (paletteOf(name))
end

--- Works out the colors of a theme that says them in terms of others.
---@param file beat.ThemeFile
local function paint(file)
	if next(file.tones) == nil and next(file.gradients) == nil then return end
	local accent = file.accent ~= nil and theme.pickedColour(file.accent) or SHARED_ACCENT
	-- A new table: what is drawn from a palette is kept by which one it is.
	local palette = {}
	for token, value in pairs(file.palette) do palette[token] = value end
	for token, made in pairs(file.tones) do palette[token] = tone.colour(made, ALBUM, accent) end
	for token, stops in pairs(file.gradients) do palette[token] = gradient.average(gradient.colours(stops, ALBUM, accent)) end
	file.palette = palette
end

---@param files beat.ThemeFile[]
function theme.setFiles(files)
	FILES = {}
	for _, file in ipairs(files) do
		FILES[file.id] = file
		paint(file)
	end
end

--- The colors the themes are said in terms of are others now.
---@param album string
---@param accent string # As it was picked: a preset, a color or a tone
function theme.setSources(album, accent)
	ALBUM = album
	SHARED_ACCENT = theme.pickedColour(accent)
	for _, file in pairs(FILES) do paint(file) end
end

local ACCENTS = {
	lime = { colour = "#c9f45b", ink = "#0a0c08" },
	mint = { colour = "#5eead4", ink = "#05201c" },
	violet = { colour = "#b69cff", ink = "#150b2e" },
	coral = { colour = "#ff7a66", ink = "#2a0a06" },
	blue = { colour = "#6ea8ff", ink = "#06162e" },
	amber = { colour = "#ffc857", ink = "#2a1c00" }
}

--- The colour and ink an accent name or `#rrggbb` value means. A custom colour gets ink that
--- contrasts with it, since it did not come with one of the presets' hand-picked inks.
---@param value string?
---@return { colour: string, ink: string }?
---@return boolean # Whether the value was a custom hex colour
local function accentDefinition(value)
	if type(value) ~= "string" then return nil, false end

	local custom = value:match("^#(%x%x%x%x%x%x)$")
	if custom ~= nil then
		local r = tonumber(custom:sub(1, 2), 16) or 0
		local g = tonumber(custom:sub(3, 4), 16) or 0
		local b = tonumber(custom:sub(5, 6), 16) or 0
		local luminance = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
		return { colour = "#" .. custom:lower(), ink = luminance > 0.62 ? "#0a0c08" : "#f7f7fa" }, true
	end

	---@type { colour: string, ink: string }?
	local preset = ACCENTS[value]
	if preset ~= nil then return preset, false end
	return nil, false
end

---@param value string
local function parse(value)
	local hex = value:match("^#(%x+)$")
	if hex == nil then return 1, 1, 1, 1 end

	local r = tonumber(hex:sub(1, 2), 16) or 0
	local g = tonumber(hex:sub(3, 4), 16) or 0
	local b = tonumber(hex:sub(5, 6), 16) or 0
	local a = #hex >= 8 and (tonumber(hex:sub(7, 8), 16) or 255) or 255

	return r, g, b, a
end

local function hex(r, g, b, a)
	return string.format(
		"#%02x%02x%02x%02x",
		math.floor(r + 0.5),
		math.floor(g + 0.5),
		math.floor(b + 0.5),
		math.floor(a + 0.5)
	)
end

--- How bright a colour is to the eye, from nought to one.
---@param r number
---@param g number
---@param b number
---@return number
local function luminance(r, g, b)
	local function linear(channel)
		local share = channel / 255
		return share <= 0.04045 and share / 12.92 or ((share + 0.055) / 1.055) ^ 2.4
	end
	return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
end

---@param first number
---@param second number
---@return number # From one, for the same brightness, to twenty-one
local function contrast(first, second)
	return (math.max(first, second) + 0.05) / (math.min(first, second) + 0.05)
end

-- The least an accent stands out from what it is drawn on. It is what the play button, the playhead
-- and a chosen tab are filled in, and what some words are written in.
local ACCENT_CONTRAST = 3
-- And the least words do on the page of a skin. Many are faint on purpose, so it is only what nobody could read.
local READABLE = 1.7

--- Whether a palette is one for a dark room, by the colour of its page.
---@param palette table<string, string>
---@return boolean
local function isDark(palette)
	local r, g, b = parse(assert(palette.bg))
	return luminance(r, g, b) < 0.2
end

--- An accent as a palette draws it. One too close to the palette's surfaces to be seen -- white on
--- the day theme, black on the night one -- is taken away from them until it can be, in its own hue;
--- one with no hue to keep is the colour the palette writes in.
---@param palette table<string, string>
---@param chosen { colour: string, ink: string }
---@return { colour: string, ink: string }
local function visibleAccent(palette, chosen)
	local sr, sg, sb = parse(assert(palette.surface))
	local r, g, b = parse(chosen.colour)
	local ground = luminance(sr, sg, sb)
	if contrast(luminance(r, g, b), ground) >= ACCENT_CONTRAST then return chosen end

	local toward = ground > 0.5 and 0 or 255
	if math.max(r, g, b) - math.min(r, g, b) < 24 then
		r, g, b = parse(assert(palette.text))
	else
		local from = { r, g, b }
		for step = 1, 40 do
			local share = step / 40
			r, g, b = from[1] + (toward - from[1]) * share, from[2] + (toward - from[2]) * share, from[3] + (toward - from[3]) * share
			if contrast(luminance(r, g, b), ground) >= ACCENT_CONTRAST then break end
		end
	end

	local bright = luminance(r, g, b)
	local dark, light = "#0a0c08", "#f7f7fa"
	local ink = contrast(bright, luminance(parse(dark))) >= contrast(bright, luminance(parse(light))) and dark or light
	return { colour = hex(r, g, b, 255):sub(1, 7), ink = ink }
end

-- How tall a line of each kind is, which is a fifth more than its letters. Every step is one an eye
-- can tell from the next, and what each is for:
--   xs    a count, a clock, a badge
--   sm    what is said about something: an artist, a description, a control's label
--   base  the thing itself: a title in a list, what is typed in a field
--   md    a lead line
--   lg    the heading of a section, a dialog or a menu
--   xl, xxl, hero  the title of a page
local TYPE = { xs = 16, sm = 17, base = 19, md = 21, lg = 25, xl = 30, xxl = 38, hero = 58 }

-- The largest size a theme works out ahead of time. Every fixed size a view asks for is well
-- under this; a size beyond it -- a width, a count -- is worked out on the spot.
local MAX_CACHED_PX = 1200

-- Below this, hinted grayscale text loses its counters and even spacing: a 90% UI scale would
-- otherwise bake the smallest token below the size its strokes stay apart at.
local MIN_PIXEL_HEIGHT = 15

local RADII = { sm = 6, md = 8, lg = 10, xl = 14, hero = 20, full = 999, circle = 999 }

-- What can have a style of its own in a theme, and what of it. Everything else follows the theme's corners and lines.
---@class beat.ThemePartKind
---@field key string
---@field lines boolean?
---@field edges boolean? # Whether it can stand out or be set in
---@field frame boolean? # Whether it is the panels of the window, which have a frame between them and no corners
---@field bar boolean? # Whether it is the scroll bars, which have a width and arrows, and no corners

---@type beat.ThemePartKind[]
local PARTS = {
	{ key = "buttons", lines = true, edges = true },
	{ key = "play", edges = true },
	{ key = "controls", lines = true, edges = true },
	{ key = "fields", lines = true, edges = true },
	{ key = "covers" },
	{ key = "rows", edges = true },
	{ key = "cards", lines = true, edges = true },
	{ key = "menus", lines = true, edges = true },
	{ key = "dialogs", lines = true, edges = true },
	{ key = "panels", edges = true, frame = true },
	{ key = "scrollbars", edges = true, bar = true }
}

--- The parts a theme can say something of, in the order they are shown.
---@return beat.ThemePartKind[]
function theme.parts() return PARTS end

-- How much of a corner each roundness has. Square takes the pills and the round buttons with it.
local ROUNDNESS = { square = 0, soft = 1, round = 2 }

--- What a theme says of one part. What it leaves out is the theme's own.
---@class beat.ThemePart
---@field corners number?
---@field border number?
---@field edge ("raised"|"sunken"|"flat")? # Lines of light and shadow around it, instead of its own
---@field head number? # How much thicker that is over the page
---@field pad number? # How much room is at the sides of a page
---@field gap number? # How thick the frame around the page is, before the scale
---@field width number? # Of a scroll bar, before the scale
---@field arrows boolean? # And whether it has one at each end

--- What of a theme is not a colour.
---@class beat.ThemeLook
---@field font string?
---@field fontSize number? # How big letters are, for a font that is wider or taller than most
---@field density number? # How much room there is in and between things
---@field picture string? # The file of the picture behind the window, in the themes folder
---@field pictureBlur number? # In percent
---@field roundness string?
---@field glass number? # How much of the desktop is seen through the window, in percent
---@field glassPage number? # And how much of that through the page
---@field glassTint number? # How soft the blur is, in percent
---@field border number?
---@field sidebarWidth number?
---@field coverPlay boolean?
---@field press ("ripple"|"glow"|"sink"|"none")?
---@field roundArtists boolean?
---@field trackArtists boolean?
---@field scrollText boolean?
---@field compactLists boolean?

---@class beat.ThemeCache: beat.ui.CacheSlot<unknown>
---@field images table<string, beat.ui.Picture?>?
---@field drawnEdges table<string, beat.ui.Edge?>?
---@field themeColors table<string, { full: string?, shades: table<number, string>? }>?
---@field grounds table<string, string>? # What the parts of a see-through window are painted
---@field playerBarShuffleMark beat.components.chrome.PlayerBarShuffleMark?
---@field playerBar beat.components.chrome.PlayerBarStyles?
---@field playerBarEmpty wonderland.StyleBuilder?
---@field playerBarMobile beat.components.chrome.PlayerBarMobileStyles?
---@field coverStyles table<number, table<number, beat.components.CoverStyles>>?
---@field playingBarsMarks table<boolean, beat.components.PlayingBarsMark>?
---@field progress beat.components.ProgressStyles?
---@field queueRows table<number, table<number, table<boolean, beat.components.QueueRowStyles>>>?
---@field queueHeading beat.components.QueueHeadingStyles?
---@field spectrumAccent beat.components.SpectrumChannels?
---@field spectrumBackground wonderland.StyleBuilder?
---@field spectrumMeters table<number, table<number, beat.components.SpectrumMeter>>?
---@field spectrumMetersBold table<number, table<number, beat.components.SpectrumMeter>>?
---@field spinnerMarks table<number, table<string, beat.components.SpinnerMark>>?
---@field trackRowDots table<number, table<string, beat.components.TrackRowDots>>?
---@field volume beat.components.VolumeStyles?
---@field nowPlaying beat.NowPlayingStyles?
---@field nowPlayingMobile beat.NowPlayingStyles?
---@field updateBar beat.UpdateBarDraw?
---@field settingsSegment table<number, table<beat.components.SettingsOption[], table<number, beat.components.SegmentedRecord>>>?

---@class beat.Theme.Types
---@field xs number
---@field sm number
---@field base number
---@field md number
---@field lg number
---@field xl number
---@field xxl number
---@field hero number

---@class beat.Theme
---@field name string
---@field accent string
---@field isDark boolean
---@field colors table<string, string>
---@field fromColors table<string, string>?
---@field mix number
---@field accentColour string
---@field accentInk string
---@field fontFamily string
---@field scale number
---@field pixels table<number, number> # Each fixed size scaled, worked out when the theme was made
---@field types beat.Theme.Types # And each type height
---@field letters number # What a type height is multiplied by
---@field corners number # What every corner is multiplied by
---@field border number # How thick a line is, before the scale
---@field density number # How much room there is in and between things
---@field spaces table<number, number> # Every size that follows it, worked out once
---@field gradients table<string, beat.GradientColour[]> # What is filled with more than one color
---@field picture string? # The file of the picture behind the window, in the themes folder
---@field pictureBlur number # From nought to one
---@field visualizer string? # The file of the script that draws it, in the themes folder
---@field background string? # And of the one that draws what is behind the window
---@field overlay string? # And over it
---@field font string # As the skin says it: a name, or the file of one it brings
---@field fontBold string?
---@field fonts table<string, string?> # The families of the skin's other fonts, by its names for them
---@field sounds table<string, { file: string, volume: number }>
---@field stage beat.SkinStage?
---@field ownFonts table<string, { file: string, bold: string? }>? # As its file has them
---@field coverOpacity number # From nought to one
---@field coverColors string[]? # What covers are drawn in, from dark to bright
---@field coverPixels number?
---@field coverLook string? # Both, as the covers take them
---@field playInk string # What is written on a play button
---@field parts table<string, beat.ThemePart?> # What a part has instead of the corners and lines of the rest
---@field sidebar number # How wide the sidebar is while it is open, before the scale
---@field press "ripple"|"glow"|"sink"|"none" # What a press looks like
---@field topbarLayout beat.PlayerBarLayout? # The same for the top bar
---@field sidebarLayout beat.PlayerBarLayout? # And the sidebar
---@field asideLayout beat.PlayerBarLayout? # And what is on the right of the page
---@field hasTitleBar boolean # The desktop's, unless a skin has one of its own
---@field pages table<string, beat.PlayerBarLayout?>? # And each page that is not as beat has it
---@field playerBar beat.PlayerBarLayout? # What is in the player bar, where it is not what beat puts there
---@field coverPlay boolean # Whether a cover has a play button on it
---@field glass number # How see-through the window is, from nought to one
---@field glassPage number # And how much of that the page is, which is darker for being read
---@field glassTint number # How much of the pane that softens the blur there is, from nought to one
---@field roundArtists boolean # Whether an artist's picture is a circle
---@field isDesktop boolean # It has no layout for a phone, so a narrow window keeps the one there is
---@field shrunk number? # How much smaller it is than the one it was made from
---@field root beat.Theme? # And which that is
---@field compactLists boolean # Whether a list has a line for each thing in it, and names over its columns
---@field images table<string, beat.SkinImage?> # What it draws itself
---@field image fun(self: beat.Theme, name: string, isPressed: boolean?): beat.ui.Picture?
---@field icons string? # The folder of its own icons, in the themes folder
---@field iconTint boolean # Whether those are drawn in the color of what is written beside them
---@field trackArtists boolean # Whether a list of tracks says who each one is by
---@field marks table<beat.MarkName, beat.SkinMark?> # What the skin has instead of what is drawn over covers
---@field pictures table<string, string?> # Those its scripts can draw
---@field scrollText boolean # Whether the name of what plays moves where it does not fit
---@field styleCache beat.ThemeCache? # What `cache` hands out, for the `mix` it was made at
---@field styleCacheMix number?
---@field color fun(self: beat.Theme, token: string, alpha: number?): string
---@field space fun(self: beat.Theme, value: number): number
---@field px fun(self: beat.Theme, value: number): number
---@field edge fun(self: beat.Theme, part: string, instead: ("raised"|"sunken")?): beat.ui.Edge?
---@field stroke fun(self: beat.Theme, part: string?): number
---@field type fun(self: beat.Theme, name: string): number
---@field radius fun(self: beat.Theme, name: string, part: string?): number
---@field artistRadius fun(self: beat.Theme, name: string): number
---@field ground fun(self: beat.Theme, token: string): string
---@field isOpen fun(self: beat.Theme): boolean
---@field fill fun(self: beat.Theme, style: wonderland.StyleBuilder, token: string, isGround: boolean?): wonderland.StyleBuilder
---@field s fun(self: beat.Theme): wonderland.StyleBuilder
---@field cache fun(self: beat.Theme): beat.ThemeCache
local Theme = {}
Theme.__index = Theme

---@param file beat.ThemeFile?
---@return string?
local function lookOf(file)
	local colors = file?.coverColors
	return colors ~= nil and coverPixels.look(colors, file?.coverPixels) or nil
end

---@param name string?
---@param accent string?
---@param scale number?
---@param look beat.ThemeLook?
---@return beat.Theme
function theme.new(name, accent, scale, look)
	local palette, file, paletteName = paletteOf(name)
	local chosen, custom = accentDefinition(accent)
	if chosen == nil then chosen = ACCENTS.lime end
	-- What the theme's own file says comes first, and the settings answer for the rest.
	local coverPlay, roundArtists = look?.coverPlay ~= false, look?.roundArtists ~= false
	if file?.playButtons ~= nil then coverPlay = file?.playButtons == true end
	if file?.roundArtists ~= nil then roundArtists = file?.roundArtists == true end
	local trackArtists = look?.trackArtists == true
	local scrollText = look?.scrollText == true
	if file?.scrollText ~= nil then scrollText = file?.scrollText == true end
	local compactLists = look?.compactLists == true
	if file?.compactLists ~= nil then compactLists = file?.compactLists == true end
	if file?.trackArtists ~= nil then trackArtists = file?.trackArtists == true end
	local drawn = visibleAccent(palette, chosen)
	local colours = {}
	for key, value in pairs(palette) do colours[key] = value end
	if file ~= nil then
		for token, made in pairs(file.tones) do colours[token] = tone.colour(made, ALBUM, drawn.colour) end
	end
	colours.accent = drawn.colour
	colours.accentInk = drawn.ink
	local gradients = {} ---@type table<string, beat.GradientColour[]>
	if file ~= nil then
		for token, stops in pairs(file.gradients) do
			local made = gradient.colours(stops, ALBUM, drawn.colour)
			gradients[token], colours[token] = made, gradient.average(made)
		end
	end
	for token, other in pairs(FOLLOWS) do
		if colours[token] == nil then
			colours[token] = colours[other]
			if FILLS[token] then gradients[token] = gradients[other] end
		end
	end
	-- Whatever a skin says, what is written can be read: without that there would be no way to choose another.
	if file ~= nil then
		local ground = luminance(parse(assert(colours.bg)))
		for _, token in ipairs({ "text", "muted" }) do
			if contrast(luminance(parse(assert(colours[token]))), ground) < READABLE then colours[token] = ground > 0.18 and "#101010" or "#f0f0f0" end
		end
	end
	-- What lies under the pointer keeps the look of what was there.
	if gradients.button ~= nil and gradients.buttonHover == nil then gradients.buttonHover = gradient.lighter(gradients.button, 0.14) end
	local playInk = drawn.ink
	if colours.play ~= drawn.colour then
		local r, g, b = parse(assert(colours.play))
		playInk = luminance(r, g, b) > 0.3 and "#0a0c08" or "#f7f7fa"
	end
	local font = file?.font or look?.font or TEXT_FONT
	local family = font
	if theme.isFont(font) then family = theme.readFont ~= nil and theme.readFont(font, file?.fontBold) or TEXT_FONT end

	-- And what it calls its others.
	local fonts = {} ---@type table<string, string?>
	for name, own in pairs(file?.fonts or {}) do
		local found = own.file ---@type string?
		if theme.isFont(own.file) then found = theme.readFont ~= nil and theme.readFont(own.file, own.bold) or nil end
		fonts[name] = found
	end

	-- The scaled pixel sizes and type heights of this theme, worked out once: a view asks for the
	-- same numbers on every frame, and a size that is a table read is small enough to sit in the
	-- loops that build a screen without the unroller running long.
	local ratio = scale or 1
	local pixels = {}
	for value = 0, MAX_CACHED_PX do pixels[value] = math.floor(value * ratio + 0.5) end
	local letters = ratio * (file?.fontSize or look?.fontSize or 1)
	local types = {
		xs = math.max(MIN_PIXEL_HEIGHT, math.floor(TYPE.xs * letters + 0.5)),
		sm = math.max(MIN_PIXEL_HEIGHT, math.floor(TYPE.sm * letters + 0.5)),
		base = math.max(MIN_PIXEL_HEIGHT, math.floor(TYPE.base * letters + 0.5)),
		md = math.max(MIN_PIXEL_HEIGHT, math.floor(TYPE.md * letters + 0.5)),
		lg = math.max(MIN_PIXEL_HEIGHT, math.floor(TYPE.lg * letters + 0.5)),
		xl = math.max(MIN_PIXEL_HEIGHT, math.floor(TYPE.xl * letters + 0.5)),
		xxl = math.max(MIN_PIXEL_HEIGHT, math.floor(TYPE.xxl * letters + 0.5)),
		hero = math.max(MIN_PIXEL_HEIGHT, math.floor(TYPE.hero * letters + 0.5))
	}

	return setmetatable({
		name = paletteName,
		accent = custom and chosen.colour or (ACCENTS[accent] ~= nil and accent or "lime"),
		isDark = isDark(palette),
		colors = colours,
		fromColors = nil,
		mix = 1,
		accentColour = drawn.colour,
		accentInk = drawn.ink,
		fontFamily = theme.missingFonts[family] and TEXT_FONT or family,
		font = font,
		fontBold = file?.fontBold,
		fonts = fonts,
		sounds = file?.sounds or {},
		stage = file?.stage,
		ownFonts = file?.fonts,
		coverOpacity = (file?.coverOpacity or 100) / 100,
		gradients = gradients,
		playInk = playInk,
		picture = file?.picture or look?.picture,
		pictureBlur = (file?.pictureBlur or look?.pictureBlur or 0) / 100,
		visualizer = file?.visualizer,
		background = file?.background,
		overlay = file?.overlay,
		coverColors = file?.coverColors,
		coverPixels = file?.coverPixels,
		coverLook = lookOf(file),
		corners = file?.corners or ROUNDNESS[look?.roundness or "soft"] or 1,
		border = file?.border or look?.border or 2,
		density = file?.density or look?.density or 1,
		spaces = {},
		parts = file?.parts or {},
		sidebar = file?.sidebar or look?.sidebarWidth or 264,
		glass = (file?.glass or look?.glass or 0) / 100,
		glassPage = (file?.glassPage or look?.glassPage or 60) / 100,
		glassTint = (file?.glassTint or look?.glassTint or 100) / 100,
		coverPlay = coverPlay and not (file?.marks?.play?.hidden),
		marks = file?.marks or {},
		pictures = file?.pictures or {},
		press = file?.press or look?.press or "ripple",
		playerBar = file?.playerBar,
		topbarLayout = file?.topbarLayout,
		sidebarLayout = file?.sidebarLayout,
		asideLayout = file?.asideLayout,
		pages = file?.pages,
		hasTitleBar = file?.titleBar ~= false or not widgets().canLoseFrame(file?.topbarLayout, file?.sidebarLayout),
		roundArtists = roundArtists,
		trackArtists = trackArtists,
		scrollText = scrollText,
		compactLists = compactLists,
		isDesktop = file?.mobile == false,
		icons = file?.icons,
		images = file?.images or {},
		iconTint = file?.iconTint ~= false,
		scale = ratio,
		pixels = pixels,
		types = types,
		letters = letters
	}, Theme)
end

--- The same theme with everything in it that much larger or smaller, letters and all.
---@param of beat.Theme
---@param factor number
---@return beat.Theme
function theme.scaled(of, factor)
	local made = {} ---@type table<string, unknown>
	for key, value in pairs(of --[[@as table<string, unknown>]]) do made[key] = value end
	local types = {} ---@type table<string, number>
	for name, size in pairs(of.types --[[@as table<string, number>]]) do types[name] = math.max(1, math.floor(size * factor + 0.5)) end
	made.scale, made.letters, made.types = of.scale * factor, of.letters * factor, types
	made.pixels, made.spaces, made.styleCache = {}, {}, nil
	made.shrunk, made.root = factor, of.root or of
	return setmetatable(made, Theme) --[[@as beat.Theme]]
end

--- What Windows lays over the blur behind a window, which is what makes one a pane to read on rather than a
--- colored light: how much of it, and how bright. The other systems' blur is the blur alone, so there it is
--- painted here and a theme is the same on all of them, unless it asks for the plain blur. Measured from
--- the one against the other.
local PANE = {
	dark = { amount = 0.31, grey = 22 },
	light = { amount = 0.46, grey = 237 }
}

--- What a part of the window's own ground is painted, see-through where the theme is glass and the
--- window can be. Everything that lies on it is painted as it always is.
---@param token string
---@return string
function Theme:ground(token)
	local through = self:through(token)
	if through == 0 then return self:color(token) end
	if self.picture ~= nil or self.background ~= nil or theme.hasPane or self.glassTint == 0 then return self:color(token, 1 - through) end

	local cache = self:cache()
	local grounds = cache.grounds
	if grounds == nil then
		grounds = {}
		cache.grounds = grounds
	end
	local ground = grounds[token]
	if ground == nil then
		-- The color over the pane over the blur, as the one color that comes to the same.
		local r, g, b = parse(self:color(token))
		local pane = self.isDark and PANE.dark or PANE.light
		local solid, tint = 1 - through, through * pane.amount * self.glassTint
		local alpha = solid + tint
		local function mix(channel) return math.floor((channel * solid + pane.grey * tint) / alpha + 0.5) end
		ground = ("#%02x%02x%02x%02x"):format(mix(r), mix(g), mix(b), math.floor(alpha * 255 + 0.5))
		grounds[token] = ground
	end
	return ground
end

--- How much is seen through a part of the window's own ground, from nought to one.
---@param token string
---@return number
function Theme:through(token)
	-- The page over a picture is as see-through as it says; over the desktop, never more than what is around it.
	if self.picture ~= nil and theme.hasPicture or self.background ~= nil then return token == "bg" and self.glassPage or self.glass end
	if self.picture ~= nil or self.glass == 0 or not theme.seesThrough then return 0 end
	-- A tenth of the color is there whatever is asked for: macOS does not blur behind what has next to none.
	return math.min(0.9, self.glass * (token == "bg" and self.glassPage or 1))
end

--- Whether something is seen through the window's own ground, so that each part of it has to paint its own.
---@return boolean
function Theme:isOpen() return self:through("bg") > 0 or self:through("sidebar") > 0 end

--- Fills a box with a color of the theme, which may be more than one.
---@param style wonderland.StyleBuilder
---@param token string
---@param isGround boolean? # A part of the window's own ground, which may be see-through
---@return wonderland.StyleBuilder style
function Theme:fill(style, token, isGround)
	local covered = COVERED[token]
	if covered ~= nil and self:image(covered) ~= nil then return style:bg("#00000000") end
	local colours, strip = self.gradients[token], theme.strip
	if colours ~= nil and strip ~= nil then
		local asset = strip(self, colours, isGround and 1 - self:through(token) or 1)
		if asset ~= nil then return style:image(asset.texture, asset.uv) end
	end
	return style:bg(isGround and self:ground(token) or self:color(token))
end

---@param token string
---@param alpha number?
---@return string
function Theme:color(token, alpha)
	local value = self.colors[token] or token
	if self.fromColors == nil and (alpha == nil or alpha >= 1) then return value end

	-- A screen asks for the same few dozen token-and-transparency pairs every frame, and each one
	-- is a hex parse and a format away. They are strings of this theme at this crossfade step, so
	-- the theme's cache is where they belong: a new theme, or a step of the fade, starts empty.
	local cache = self:cache()
	local tokens = cache.themeColors
	if tokens == nil then
		tokens = {}
		cache.themeColors = tokens
	end
	local entry = tokens[token]
	if entry == nil then
		entry = {}
		tokens[token] = entry
	end
	-- Two tables, one key shape each: a colour at full strength has a place of its own, and one
	-- with a transparency is looked up by that transparency. An integer beside the fractional keys
	-- is what the compiler stops at ("mixed sparse/dense table"), and this is asked on every colour
	-- of a frame.
	local faded = alpha ~= nil and alpha < 1
	-- A transparency is the key of the table, and the keys stay fractional: a whole-number
	-- transparency -- nought is the one the app asks for -- is put at half a step below itself, so
	-- the table is never one an integer index lands in beside the fractional ones. An integer
	-- beside them is what the compiler stops at ("mixed sparse/dense table"), and this is asked on
	-- every colour of a frame.
	local key = faded and (alpha == 0 and -0.5 or alpha) or nil
	local shades = entry.shades
	local mixed
	if faded then
		if shades == nil then
			shades = {}
			entry.shades = shades
		end
		local shadeKey = key
		if shadeKey ~= nil then mixed = shades[shadeKey] end
	else
		mixed = entry.full
	end
	if mixed ~= nil then
		return mixed --[[@as string]]
	end

	local r, g, b, a = parse(value)

	if self.fromColors ~= nil and self.mix < 1 then
		local from = self.fromColors[token] or token
		local fr, fg, fb, fa = parse(from)
		local t = math.max(0, math.min(1, self.mix))
		r = fr + (r - fr) * t
		g = fg + (g - fg) * t
		b = fb + (b - fb) * t
		a = fa + (a - fa) * t
	end

	if faded then
		mixed = hex(r, g, b, a * math.max(0, alpha))
		---@cast shades table<number, string>
		local shadeKey = key
		if shadeKey ~= nil then shades[shadeKey] = mixed end
	else
		mixed = hex(r, g, b, a)
		entry.full = mixed
	end
	return mixed --[[@as string]]
end

--- The room in or between things, and how tall a row is: a size that follows how dense the theme is.
---@param value number
---@return number
function Theme:space(value)
	local scaled = self.spaces[value]
	if scaled ~= nil then return scaled end
	local made = math.floor(value * self.scale * self.density + 0.5)
	self.spaces[value] = made
	return made
end

---@param value number
---@return number
function Theme:px(value)
	local scaled = self.pixels[value]
	if scaled ~= nil then return scaled end
	local made = math.floor(value * self.scale + 0.5)
	self.pixels[value] = made
	return made
end

--- How thick a line drawn around or between things is: as heavy as the strokes of the text beside it.
---@param part string? # What the line is a part of, which may have its own
---@return number
function Theme:stroke(part)
	local own = part ~= nil and self.parts[part] or nil
	if part ~= nil and self.images[part] ~= nil and self:image(part) ~= nil then return 0 end
	-- The light and the shadow are its lines.
	if own?.edge == "raised" or own?.edge == "sunken" then return 0 end
	return self:px(own?.border or self.border)
end

---@param colour string
---@return wonderland.Color
local function channels(colour)
	local r, g, b, a = parse(colour)
	return { r = r / 255, g = g / 255, b = b / 255, a = a / 255 }
end

--- A picture the skin draws something with, once it is there.
---@param name string
---@param isPressed boolean? # The one of it held
---@return beat.ui.Picture?
function Theme:image(name, isPressed)
	local said, read = self.images[name], theme.readImage
	if said == nil or read == nil then return nil end
	local file = isPressed and said.pressed or not isPressed and said.file or nil
	if file == nil then return nil end
	local cache = self:cache()
	local kept = cache.images
	if kept == nil then
		kept = {}
		cache.images = kept
	end
	local key = isPressed and name .. "Pressed" or name
	local look = kept[key]
	if look ~= nil then return look end

	local size = self.scale * (said.scale or 1)
	-- Whole pixels are made larger when they are read: stretching them would blur them. Between two sizes it is the
	-- larger, drawn smaller, so that it is still as large as what is put on it.
	local grown = said.pixels and math.max(1, math.ceil(size - 0.01)) or 1
	local asset = read(file, grown)
	if asset == nil then return nil end
	local least = math.floor(math.min(asset.width, asset.height) / grown / 3)
	local slice = said.slice or { least, least, least, least }
	look = {
		texture = asset.texture, uv = asset.uv,
		width = asset.width, height = asset.height,
		left = math.min((slice[1] or 0) * grown, asset.width), top = math.min((slice[2] or 0) * grown, asset.height),
		right = math.min((slice[3] or 0) * grown, asset.width), bottom = math.min((slice[4] or 0) * grown, asset.height),
		scale = size / grown, isHollow = name == "page", isTiled = said.tile, frames = said.frames
	}
	kept[key] = look
	return look
end

--- What a part is drawn with by the skin, as what is around it.
---@param part string
---@return beat.ui.Edge?
function Theme:drawn(part)
	local look = self:image(part)
	local isTinted = false
	-- The button a screen offers once is the others in the accent, unless it has one of its own.
	if look == nil and part == "primary" then look, isTinted = self:image("buttons"), true end
	if look == nil then return nil end
	local cache = self:cache()
	local edges = cache.drawnEdges
	if edges == nil then
		edges = {}
		cache.drawnEdges = edges
	end
	local known = edges[part]
	if known == nil then
		known = edge.new(channels("#ffffff"), channels("#000000"), false, 0)
		known.picture, known.pressed = look, self:image(isTinted and "buttons" or part, true)
		if isTinted then
			local accent = channels(self.accentColour)
			known.tint = { r = accent.r, g = accent.g, b = accent.b, a = 1 }
		end
		edges[part] = known
	end
	return known
end

--- The light and the dark side of a part that stands out or is set in, and nothing for one that is flat.
---@param part string
---@param instead ("raised"|"sunken")? # Whatever the part itself says
---@return beat.ui.Edge?
function Theme:edge(part, instead)
	if next(self.images) ~= nil and instead == nil then
		local drawn = self:drawn(part)
		if drawn ~= nil then return drawn end
	end
	local of = IMAGES[part]
	local own = instead or self.parts[type(of) == "string" and of or part]?.edge
	if own == nil or own == "flat" then return nil end
	local cache = self:cache()
	local edges = cache.edges
	if edges == nil then
		edges = {}
		cache.edges = edges
	end
	local known = edges[own]
	if known == nil then
		known = edge.new(channels(self.colors.edgeLight or "#ffffff66"), channels(self.colors.edgeDark or "#000000a0"), own == "sunken", math.max(1, self:px(1)))
		edges[own] = known
	end
	return known
end

---@param name string
---@return number
function Theme:type(name)
	local scaled = self.types[name]
	if scaled ~= nil then return scaled end
	local made = math.max(MIN_PIXEL_HEIGHT, math.floor((TYPE[name] or TYPE.base) * self.letters + 0.5))
	self.types[name] = made
	return made
end

---@param name string
---@param part string? # What the corner is a part of, which may have its own
---@return number
function Theme:radius(name, part)
	local said = part ~= nil and self.parts[part] or nil
	local own = said?.corners
	if own ~= nil then
		-- What is round otherwise is a box with corners where a theme asks for one.
		if name == "circle" or name == "full" then
			if own >= ROUNDNESS.round then return RADII.full end
			return math.floor(RADII.md * self.scale * own + 0.5)
		end
		return math.floor((RADII[name] or RADII.md) * self.scale * own + 0.5)
	end
	-- What is a circle by what it is -- a play button, a badge, a color to pick -- stays one. A pill
	-- is as round as it can be at any roundness that is round at all.
	if name == "circle" then return RADII.circle end
	if name == "full" then return self.corners > 0 and RADII.full or 0 end
	return math.floor((RADII[name] or RADII.md) * self.scale * self.corners + 0.5)
end

--- The corner of an artist's picture: a circle, or as round as a cover of its size.
---@param name string # The radius a cover there has
---@return number
function Theme:artistRadius(name)
	return self.roundArtists and RADII.full or self:radius(name, "covers")
end

--- A builder with the family this theme draws in. Every text style starts here.
---@param font string? # One of the skin's own, where it has one that is called that
---@return wonderland.StyleBuilder
function Theme:s(font)
	return sty():font(font ~= nil and self.fonts[font] or self.fontFamily)
end

--- A table a view keeps what it builds from this theme in -- style builders above all -- so a frame
--- reuses them instead of making and interning the same ones again. It belongs to the theme as it
--- draws now: a new theme is a new table, and so is each step of a crossfade, whose colours differ.
--- Keys are the caller's; a value that depends on more than the theme (a width, a state) is keyed
--- by that too.
---@return beat.ThemeCache
function Theme:cache()
	local cache = self.styleCache
	if cache == nil or self.styleCacheMix ~= self.mix then
		cache = {}
		self.styleCache = cache
		self.styleCacheMix = self.mix
	end
	return cache or {}
end

--- This theme as it is in a player bar whose words have a color of their own, or itself where they don't. It is another only
--- in that, and keeps its styles for itself.
---@return beat.Theme
function Theme:inBar()
	local ink = self.colors.barText
	if ink == nil then return self end
	local cache = self:cache()
	local made = cache.inBar --[[@as beat.Theme?]]
	if made ~= nil then return made end
	local colors, plain = {}, ink:sub(1, 7)
	for token, color in pairs(self.colors) do colors[token] = color end
	colors.text, colors.muted, colors.faint = plain, plain .. "c8", plain .. "a0"
	colors.hover, colors.active, colors.border = plain .. "1c", plain .. "30", plain .. "28"
	made = setmetatable({ colors = colors, root = self, styleCache = {}, styleCacheMix = self.mix }, { __index = self }) --[[@as beat.Theme]]
	cache.inBar = made
	return made
end

-- The theme and accent names are the module's two tables, so the sorted lists are built once and
-- handed back: a settings page asks for them on every frame, and sorting them each time is a list
-- and a sort the frame did not need.
---@type string[]?
local namesCache
---@type string[]?
local accentsCache

---@return string[]
function theme.names()
	local list = namesCache
	if list == nil then
		---@type string[]
		local made = {}
		for name in pairs(THEMES) do made[#made + 1] = name end
		table.sort(made)
		namesCache = made
		list = made
	end
	---@cast list string[]
	return list
end

---@return string[]
function theme.accents()
	local list = accentsCache
	if list == nil then
		---@type string[]
		local made = {}
		for name in pairs(ACCENTS) do made[#made + 1] = name end
		table.sort(made)
		accentsCache = made
		list = made
	end
	---@cast list string[]
	return list
end

--- The colour an accent is, whatever it is drawn on.
---@param name string
---@return string
function theme.pickedColour(name)
	local made = ACCENTS[name] == nil and tone.parse(name) or nil
	-- An accent cannot be said in terms of itself, and is drawn whole.
	if made ~= nil then return tone.colour(made, ALBUM, ACCENTS.lime.colour):sub(1, 7) end
	return (accentDefinition(name) or ACCENTS.lime).colour
end

--- Whether an accent is one of beat's own, by name.
---@param name string
---@return boolean
function theme.isPreset(name)
	return ACCENTS[name] ~= nil
end

--- What an accent looks like on a palette, which is not always the colour that was picked.
---@param name string
---@param paletteName string
---@return string
function theme.accentColour(name, paletteName)
	return visibleAccent((paletteOf(paletteName)), accentDefinition(name) or ACCENTS.lime).colour
end

---@param name string
---@param paletteName string
---@return string
function theme.accentInk(name, paletteName)
	return visibleAccent((paletteOf(paletteName)), accentDefinition(name) or ACCENTS.lime).ink
end

return theme
