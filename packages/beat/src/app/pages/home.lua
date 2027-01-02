-- The first screen: what is playing, what was just added, and a way into the library while it is
-- still being read.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local albumCard = require("beat.app.components.album_card")
local cover = require("beat.app.components.cover")
local libraryEmpty = require("beat.app.components.library_empty")
local metrics = require("beat.app.components.helpers.metrics")
local styles = require("beat.app.components.helpers.styles")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
-- Nothing, with the gap of the column on both sides.
local APART = sty():wrel(1.0):h(0)

-- The headings, which say the same thing on every frame.
local RECENTLY_LISTENED = { title = "Recently listened" }
local RECENTLY_ADDED = { title = "Recently added" }
local YOUR_ALBUMS = { title = "Your albums" }
local ARTISTS = { title = "Artists" }

--- The albums heard lately, kept against the taxonomy it was read from, its revision and the
--- library it was read from: home asks every frame, and answering means walking every album that
--- has a metric and sorting them. A listen is the only thing that changes the answer, and that
--- bumps the revision. The taxonomy itself is part of the key because its revision is only unique
--- within one instance.
---@type { taxonomy: beat.Taxonomy, revision: number, library: beat.Library, limit: number, albums: beat.Album[] }?
local listenedCache

---@param app beat.App
---@param library beat.Library
---@param limit number
local function listenedAlbums(app, library, limit)
	local taxonomy = app.services.collections.taxonomy
	local kept = listenedCache
	if
		kept == nil
		or kept.taxonomy ~= taxonomy
		or kept.revision ~= taxonomy.revision
		or kept.library ~= library
		or kept.limit ~= limit
	then
		kept = {
			taxonomy = taxonomy,
			revision = taxonomy.revision,
			library = library,
			limit = limit,
			albums = taxonomy:recentAlbums(library, limit)
		}
		listenedCache = kept
	end
	return kept.albums
end

---@param app beat.App
---@param albums beat.Album[]
---@param limit number?
---@param rowBox wonderland.StyleBuilder
---@param cardWidth number
---@param ctx beat.ui.Context
---@param slot number # Which shelf of the home page this row is, so a repeated album has its own card
local function cardRow(app, albums, limit, rowBox, cardWidth, ctx, slot)
	-- A count first, then a plain numeric walk: the iterator and the early break inside this loop
	-- were what left it interpreted at the root of the home shelf's trace.
	local count = #albums
	if limit ~= nil and count > limit then count = limit end
	local children = {}
	for at = 1, count do
		local album = albums[at]
		if album ~= nil then children[#children + 1] = albumCard.view(app, album, cardWidth, ctx, slot) end
	end
	return div():style(rowBox):children(children)
end

-- The props an artist's round cover is built from, written again each time: the cover reads them
-- and keeps nothing, and the shelf is built on every frame it is scrolled.
---@type beat.components.CoverProps?
local artistCoverProps

-- What a press on an artist's card sends, made once per artist: a shelf is built again on every
-- frame it is scrolled, and the message names the artist rather than the frame.
---@type table<beat.Artist, table>
local artistActions = setmetatable({}, { __mode = "k" })

---@type table<beat.Artist, table>
local artistMenus = setmetatable({}, { __mode = "k" })

---@param artist beat.Artist
---@return table
local function artistMenu(artist)
	local known = artistMenus[artist]
	if known == nil then
		known = { type = "open", overlay = "menu", menu = "artist", id = artist.id }
		artistMenus[artist] = known
	end
	return known
end

---@param artist beat.Artist
---@return table
local function artistAction(artist)
	local known = artistActions[artist]
	if known == nil then
		known = { type = "navigate", page = { kind = "artist", id = artist.id } }
		artistActions[artist] = known
	end
	return known
end

---@class beat.components.HomeArtistStyles
---@field card wonderland.StyleBuilder
---@field hover wonderland.StyleBuilder
---@field art wonderland.StyleBuilder
---@field name wonderland.StyleBuilder
---@field role wonderland.StyleBuilder

--- The box of a shelf, which depends on the card and the gap: the same for every frame of a layout, so it is kept where the
--- theme keeps what it built rather than made per frame.
---@param theme beat.Theme
---@param cardWidth number
---@param cardHeight number
---@return wonderland.StyleBuilder
local function shelfRow(theme, cardWidth, cardHeight)
	local shelf = styles.of(theme, "homeShelf", cardWidth) --[[@as { row: wonderland.StyleBuilder }]]
	local rowBox = shelf.row
	if rowBox == nil then
		rowBox = sty():row():wrel(1.0):h(cardHeight):gap(theme:space(16))
		shelf.row = rowBox
	end
	return rowBox
end

--- Artists beside each other, as wide as the covers over them.
---@param app beat.App
---@param library beat.Library
---@param from number # Which of them is the first
---@param columns number
---@param cardWidth number
---@param cardHeight number
---@param rowBox wonderland.StyleBuilder
---@return wonderland.Element
local function artistRow(app, library, from, columns, cardWidth, cardHeight, rowBox)
	local theme = app.services.appearance.theme
	local artist = styles.of(theme, "homeArtist", cardWidth) --[[@as beat.components.HomeArtistStyles]]
	if artist.card == nil then
		artist.card = sty():w(cardWidth):h(cardHeight):column():gap(theme:px(6))
		artist.hover = sty():w(cardWidth):h(cardHeight):column():gap(theme:px(6)):bright(1.08)
		artist.art = sty():size(cardWidth, cardWidth):radius(theme:artistRadius("md")):bg(theme:color("elevated"))
		artist.name = theme:s():w(cardWidth):text(theme:type("base")):weight("semibold"):fg(theme:color("text")):ellipsis()
		artist.role = theme:s():text(theme:type("sm")):fg(theme:color("muted"))
	end
	local cards = {}
	local radius = theme:artistRadius("md")
	for at = from, math.min(from + columns - 1, #library.artists) do
		local entry = library.artists[at]
		if entry ~= nil then
			local album = app.services.artistPictures:of(entry)
			local art
			if album ~= nil then
				local coverProps = artistCoverProps
				if coverProps == nil then
					coverProps = { album = album, size = cardWidth, radius = radius }
					artistCoverProps = coverProps
				else
					coverProps.album, coverProps.size, coverProps.radius = album, cardWidth, radius
				end
				art = cover.view(app, coverProps)
			else
				art = div():style(artist.art)
			end
			cards[#cards + 1] = div()
				:style(artist.card):hover(artist.hover)
				:onClick(artistAction(entry)):onContextMenu(artistMenu(entry))
				:children(art, text(entry.name):style(artist.name), text("Artist"):style(artist.role))
		end
	end
	return div():style(rowBox):children(cards)
end

---@type beat.PageSurface
local home = {}

---@return beat.Route
function home.restore() return { kind = "home" } end

-- Home is where Escape stops: there is nothing behind it to go back to.
---@param message beat.AnyMessage
function home.update(_, _, message)
	return message.type == "escape"
end

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
function home.view(app, page, window)
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local library = app.services.library.current
	local scan = app.services.scan
	if library == nil or (scan.job ~= nil and #library.tracks == 0) then
		return libraryEmpty.view(app, ctx)
	end

	local content = metrics.contentWidth(app, window.width)
	local columns = metrics.gridColumns(app, content)
	local gap = theme:space(16)
	local cardWidth = math.max(theme:px(120), math.floor((content - gap * (columns - 1)) / columns))
	local recent = library:recentlyAdded(columns)

	local cardHeight = albumCard.height(app, cardWidth)
	local sectionHeight = theme:px(24)

	local rowBox = shelfRow(theme, cardWidth, cardHeight)
	local listened = listenedAlbums(app, library, columns)
	local children = {}
	local height = 0
	-- Further from what is over it than from what it is over, so that it is seen which of them it belongs to.
	local function apart()
		children[#children + 1] = div():style(APART)
		height += gap
	end
	if #listened > 0 then
		children[#children + 1] = ui.section(ctx, RECENTLY_LISTENED)
		children[#children + 1] = cardRow(app, listened, nil, rowBox, cardWidth, ctx, 1)
		height = height + sectionHeight + cardHeight + gap * 2
	end
	if #listened > 0 then apart() end
	children[#children + 1] = ui.section(ctx, RECENTLY_ADDED)
	children[#children + 1] = cardRow(app, recent, nil, rowBox, cardWidth, ctx, 2)
	apart()
	children[#children + 1] = ui.section(ctx, YOUR_ALBUMS)
	children[#children + 1] = cardRow(app, library.albums, columns, rowBox, cardWidth, ctx, 3)
	height = height + sectionHeight + cardHeight + sectionHeight + cardHeight + gap * 4

	if #library.artists > 0 then
		apart()
		children[#children + 1] = ui.section(ctx, ARTISTS)
		children[#children + 1] = artistRow(app, library, 1, columns, cardWidth, cardHeight, rowBox)
		height = height + sectionHeight + cardHeight + gap * 2
	end

	app.services.scroll:setLimit(app.navigator:key(), metrics.pageScrollLimit(app, window, height))
	local column = styles.of(theme, "homeColumn", height) --[[@as { style: wonderland.StyleBuilder }]]
	if column.style == nil then column.style = sty():column():wrel(1.0):h(height):gap(gap) end
	return div():style(column.style):children(children)
end

--- How a shelf of so many rows is laid out in a width.
---@param app beat.App
---@param width number
---@return number columns
---@return number cardWidth
---@return number cardHeight
local function shelfSize(app, width)
	local theme = app.services.appearance.theme
	local gap = theme:space(16)
	local columns = metrics.gridColumns(app, width)
	local cardWidth = math.max(theme:px(120), math.floor((width - gap * (columns - 1)) / columns))
	return columns, cardWidth, albumCard.height(app, cardWidth)
end

--- One of the page's shelves by itself, with its heading.
---@param label string
---@param heading { title: string }
---@param slot number
---@param albumsOf (fun(app: beat.App, library: beat.Library, limit: number): beat.Album[])? # Nothing for the artists
---@return beat.PagePart
local function shelfPart(label, heading, slot, albumsOf)
	---@param app beat.App
	---@param columns number
	---@param widget beat.Widget
	---@return number rows
	---@return beat.Album[]?
	local function rowsOf(app, columns, widget)
		local library = assert(app.services.library.current)
		local wanted = widget.rows or 1
		local list = albumsOf ~= nil and albumsOf(app, library, columns * wanted) or nil
		return math.min(wanted, math.ceil(#(list or library.artists) / columns)), list
	end
	return {
		label = label,
		icon = albumsOf ~= nil and "disc" or "person",
		options = { "rows", "heading" },
		height = function(app, _, _, width, widget)
			local theme = app.services.appearance.theme
			local columns, _, cardHeight = shelfSize(app, width)
			local rows = rowsOf(app, columns, widget)
			if rows == 0 then return 0 end
			return rows * (cardHeight + theme:space(16)) - (widget.heading == false and theme:space(16) or -theme:px(24))
		end,
		view = function(app, _, window, width, widget)
			local theme, ctx = app.services.appearance.theme, app:ui(window)
			local columns, cardWidth, cardHeight = shelfSize(app, width)
			local rows, list = rowsOf(app, columns, widget)
			local rowBox = shelfRow(theme, cardWidth, cardHeight)
			local column = styles.of(theme, "homePart", width) --[[@as { style: wonderland.StyleBuilder }]]
			if column.style == nil then column.style = sty():column():w(width):gap(theme:space(16)) end
			local made = div():style(column.style)
			if widget.heading ~= false then made:children(ui.section(ctx, heading)) end
			for row = 0, rows - 1 do
				if list == nil then
					made:children(artistRow(app, assert(app.services.library.current), row * columns + 1, columns, cardWidth, cardHeight, rowBox))
				else
					local cards = {} ---@type wonderland.Element[]
					for at = row * columns + 1, math.min((row + 1) * columns, #list) do cards[#cards + 1] = albumCard.view(app, assert(list[at]), cardWidth, ctx, slot) end
					made:children(div():style(rowBox):children(cards))
				end
			end
			return made
		end
	}
end

home.needsLibrary = true
home.parts = {
	listened = shelfPart("Last played", RECENTLY_LISTENED, 1, listenedAlbums),
	added = shelfPart("Just added", RECENTLY_ADDED, 2, function(_, library, limit) return library:recentlyAdded(limit) end),
	albums = shelfPart("Albums", YOUR_ALBUMS, 3, function(_, library) return library.albums end),
	queue = require("beat.app.components.queue_list").part,
	artists = shelfPart("Artists", ARTISTS, 4)
}
home.layout = { gap = 32, items = { { widget = "part", part = "listened" }, { widget = "part", part = "added" }, { widget = "part", part = "albums" }, { widget = "part", part = "artists" } } }

return home
