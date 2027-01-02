-- Albums with their songs beside them, under the names of who they are by: a library to read rather than to look at. Only
-- what is in sight is built, down to the songs of an album that has more of them than fit.
local wonderland = require("wonderland")
local names = require("beat.music.names")
local albumCard = require("beat.app.components.album_card")
local cover = require("beat.app.components.cover")
local format = require("beat.app.components.helpers.format")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local details = {}

local COVER, NARROW_COVER, ROW, TITLE, META, HEAD, AFTER, GAP = 206, 120, 26, 30, 28, 40, 48, 20
-- Narrower than this the covers are smaller.
local NARROW = 560

--- One thing in the list: the name of an artist, or an album.
---@class beat.components.DetailsEntry
---@field top number
---@field height number
---@field name string?
---@field album beat.Album?

---@class beat.components.Details
---@field albums beat.Album[]
---@field version number?
---@field theme beat.Theme
---@field width number
---@field cover number
---@field entries beat.components.DetailsEntry[]
---@field height number
---@field letters table<string, number> # Where the first artist of each letter is

local kept ---@type beat.components.Details?
local placedAt = 0 -- Where the list is on its page, as it was last drawn

--- The letter a name is found under.
---@param name string
---@return string
local function letterOf(name)
	local first = names.fold(name):sub(1, 1):upper()
	return first:match("%u") or "#"
end

--- Where everything is, for as long as it is right.
---@param app beat.App
---@param albums beat.Album[] # In the order of their artists
---@param width number
---@return beat.components.Details
function details.place(app, albums, width)
	local theme, version = app.services.appearance.theme, app.services.library.current?.version
	if kept ~= nil and kept.albums == albums and kept.version == version and kept.theme == theme and kept.width == width then return kept end
	local art = theme:px(width < theme:px(NARROW) and NARROW_COVER or COVER)
	local entries, letters, top, last = {}, {}, 0, nil ---@type beat.components.DetailsEntry[], table<string, number>, number, string?
	for _, album in ipairs(albums) do
		if album.artist ~= last then
			last = album.artist
			local letter = letterOf(last)
			letters[letter] = letters[letter] or top
			entries[#entries + 1] = { top = top, height = theme:px(HEAD), name = last }
			top = top + theme:px(HEAD)
		end
		local height = math.max(art, theme:px(TITLE) + theme:px(META) + #album.tracks * theme:px(ROW)) + theme:px(AFTER)
		entries[#entries + 1] = { top = top, height = height, album = album }
		top = top + height
	end
	kept = { albums = albums, version = version, theme = theme, width = width, cover = art, entries = entries, height = top, letters = letters }
	return kept
end

--- Which letters there is somebody for, as the list was last placed.
---@param app beat.App
---@return table<string, number>?
function details.letters(app)
	return kept ~= nil and kept.version == app.services.library.current?.version and app.services.appearance.theme.pages?.library ~= nil and kept.letters or nil
end

--- How far the page is scrolled for a letter.
---@param letter string
---@return number?
function details.topOf(letter)
	local at = kept?.letters[letter]
	return at ~= nil and at + placedAt or nil
end

-- What a press on a song, and the other button on it, send.
---@type table<beat.Track, { play: beat.AnyMessage, menu: beat.AnyMessage, number: string, time: string }?>
local lines = setmetatable({}, { __mode = "k" })

---@param track beat.Track
---@param album beat.Album
---@return { play: beat.AnyMessage, menu: beat.AnyMessage, number: string, time: string }
local function lineOf(track, album)
	local line = lines[track]
	if line == nil then
		line = {
			play = { type = "playTrack", trackId = track.id, albumId = album.id } --[[@as beat.AnyMessage]],
			menu = { type = "open", overlay = "menu", menu = "track", id = track.id } --[[@as beat.AnyMessage]],
			number = track.number ~= nil and tostring(track.number) or "", time = format.clock(track.duration)
		}
		lines[track] = line
	end
	return line
end

---@class beat.components.DetailsStyles
---@field width number
---@field name wonderland.StyleBuilder
---@field nameBox wonderland.StyleBuilder
---@field rule wonderland.StyleBuilder
---@field line wonderland.StyleBuilder # The same over the songs of an album
---@field title wonderland.StyleBuilder
---@field meta wonderland.StyleBuilder
---@field metaEnd wonderland.StyleBuilder
---@field ending wonderland.StyleBuilder # Around what ends at the right
---@field endingTop wonderland.StyleBuilder
---@field metaBox wonderland.StyleBuilder
---@field row wonderland.StyleBuilder
---@field hover wonderland.StyleBuilder
---@field on wonderland.StyleBuilder
---@field number wonderland.StyleBuilder
---@field song wonderland.StyleBuilder
---@field playing wonderland.StyleBuilder
---@field time wonderland.StyleBuilder

---@param theme beat.Theme
---@param placed beat.components.Details
---@return beat.components.DetailsStyles
local function stylesOf(theme, placed)
	local cached = theme:cache()
	local own = cached.albumDetails --[[@as beat.components.DetailsStyles?]]
	if own ~= nil and own.width == placed.width then return own end
	local width = placed.width
	local right = width - placed.cover - theme:px(GAP)
	local number, time, pad = theme:px(34), theme:px(64), theme:px(10)
	local song = math.max(1, right - number - time - pad * 2 - theme:px(20))
	local function row() return sty():row():w(right):h(theme:px(ROW)):pad(0, pad, 0, pad):gap(theme:px(10)):align("center"):radius(theme:radius("sm", "rows")) end
	---@param room number?
	---@param token string
	local function ink(room, token)
		local style = theme:s():text(theme:type("sm")):fg(theme:color(token))
		return room ~= nil and style:w(room):ellipsis() or style
	end
	own = {
		width = width,
		nameBox = sty():column():w(width):h(theme:px(HEAD)):gap(theme:px(4)),
		name = theme:s("heading"):w(width):text(theme:type("lg")):weight("bold"):fg(theme:color("text")):ellipsis(),
		line = sty():w(right):h(math.max(1, theme:px(1))):bg(theme:color("border")),
		rule = sty():w(width):h(math.max(1, theme:px(1))):bg(theme:color("border")),
		title = theme:s("heading"):w(right):h(theme:px(TITLE)):text(theme:type("lg")):weight("bold"):fg(theme:color("text")):ellipsis(),
		metaBox = sty():row():w(right):pad(0, pad, 0, 0):h(theme:px(META) - math.max(1, theme:px(1))):align("start"),
		meta = ink(right - time - pad, "muted"), metaEnd = ink(nil, "muted"), endingTop = sty():row():w(time):justify("end"), ending = sty():row():w(time):align("center"):justify("end"),
		row = row(), hover = row():bg(theme:color("hover")), on = theme:fill(row(), "current"),
		number = ink(number, "muted"), song = ink(song, "text"), playing = ink(song, theme.colors.playing ~= nil and "playing" or "accent"):weight("semibold"), time = ink(nil, "muted")
	}
	cached.albumDetails = own
	return own
end

---@param height number
local function space(height) return div():style(sty():h(height)) end

local coverProps = {} --[[@as beat.components.CoverProps]]

---@param app beat.App
---@param placed beat.components.Details
---@param styles beat.components.DetailsStyles
---@param entry beat.components.DetailsEntry
---@param from number # What is in sight, from the top of the entry
---@param to number
---@return wonderland.Element
local function albumView(app, placed, styles, entry, from, to)
	local theme, album = app.services.appearance.theme, assert(entry.album)
	local art, tracks, row = placed.cover, album.tracks, theme:px(ROW)
	local actions, playing = albumCard.actions(album), app.services.playback:current()
	local genre = tracks[1]?.genre
	local about = (album.year ~= nil and tostring(album.year) or "") .. (genre ~= nil and genre ~= "" and (album.year ~= nil and " · " or "") .. genre or "")
	local side = div():style(sty():column():w(placed.width - art - theme:px(GAP)):h(entry.height)):children(
		text(album.title):style(styles.title),
		div():style(styles.metaBox):children(text(about):style(styles.meta), div():style(styles.endingTop):children(text(math.max(1, math.floor(album.duration / 60 + 0.5)) .. " min"):style(styles.metaEnd))),
		div():style(styles.line)
	)
	local above = theme:px(TITLE) + theme:px(META)
	local first = math.max(1, math.min(#tracks + 1, math.floor((from - above) / row) + 1))
	local last = math.min(#tracks, math.ceil((to - above) / row))
	if first > 1 then side:children(space((first - 1) * row)) end
	for at = first, last do
		local track = assert(tracks[at])
		local line, isOn = lineOf(track, album), playing ~= nil and playing.id == track.id
		side:children(div():style(isOn and styles.on or styles.row):hover(isOn and styles.on or styles.hover):onClick(line.play):onContextMenu(line.menu):children(
			text(line.number):style(styles.number), text(track.title):style(isOn and styles.playing or styles.song), div():style(styles.ending):children(text(line.time):style(styles.time))
		))
	end
	coverProps.album, coverProps.size, coverProps.radius = album, art, theme:radius("sm", "covers")
	return div():style(sty():row():w(placed.width):h(entry.height):gap(theme:px(GAP))):children(
		div():style(sty():size(art, art)):onClick(actions.open):onContextMenu(actions.menu):children(cover.view(app, coverProps)), side
	)
end

---@param app beat.App
---@param albums beat.Album[]
---@param width number
---@param top number # Where it is on the page
---@param from number # What of the page is in sight
---@param to number
---@return wonderland.Element
function details.view(app, albums, width, top, from, to)
	local theme = app.services.appearance.theme
	local placed = details.place(app, albums, width)
	placedAt = top
	from, to = from - top, to - top
	local entries, styles = placed.entries, stylesOf(theme, placed)
	-- The first that ends after where it begins to be seen.
	local low, high = 1, #entries + 1
	while low < high do
		local middle = math.floor((low + high) / 2)
		local entry = assert(entries[middle])
		if entry.top + entry.height > from then high = middle else low = middle + 1 end
	end
	local column = div():style(sty():column():w(width):h(placed.height))
	if entries[low] ~= nil and entries[low].top > 0 then column:children(space(entries[low].top)) end
	for at = low, #entries do
		local entry = assert(entries[at])
		if entry.top >= to then break end
		if entry.name ~= nil then
			column:children(div():style(styles.nameBox):children(text(entry.name):style(styles.name), div():style(styles.rule)))
		else
			column:children(albumView(app, placed, styles, entry, from - entry.top, to - entry.top))
		end
	end
	return column
end

return details
