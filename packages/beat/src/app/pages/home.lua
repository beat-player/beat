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
	local cardWidth = math.max(120, math.floor((content - gap * (columns - 1)) / columns))
	local recent = library:recentlyAdded(columns)

	local cardHeight = albumCard.height(app, cardWidth)
	local sectionHeight = theme:px(24)

	-- The shelf's own boxes, which depend on the card and the gap: the same for every frame of a
	-- layout, so they are kept where the theme keeps what it built rather than made per frame.
	local shelf = styles.of(theme, "homeShelf", cardWidth) --[[@as { row: wonderland.StyleBuilder }]]
	local rowBox = shelf.row
	if rowBox == nil then
		rowBox = sty():row():wrel(1.0):h(cardHeight):gap(gap)
		shelf.row = rowBox
	end

	local listened = listenedAlbums(app, library, columns)
	local children = {}
	local height = 0
	if #listened > 0 then
		children[#children + 1] = ui.section(ctx, RECENTLY_LISTENED)
		children[#children + 1] = cardRow(app, listened, nil, rowBox, cardWidth, ctx, 1)
		height = height + sectionHeight + cardHeight + gap * 2
	end
	children[#children + 1] = ui.section(ctx, RECENTLY_ADDED)
	children[#children + 1] = cardRow(app, recent, nil, rowBox, cardWidth, ctx, 2)
	children[#children + 1] = ui.section(ctx, YOUR_ALBUMS)
	children[#children + 1] = cardRow(app, library.albums, columns, rowBox, cardWidth, ctx, 3)
	height = height + sectionHeight + cardHeight + sectionHeight + cardHeight + gap * 4

	if #library.artists > 0 then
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
		for at = 1, math.min(columns, #library.artists) do
			local entry = library.artists[at]
			if entry ~= nil then
				local album = entry.albums[1]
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
					:onClick(artistAction(entry))
					:children(art, text(entry.name):style(artist.name), text("Artist"):style(artist.role))
			end
		end
		children[#children + 1] = ui.section(ctx, ARTISTS)
		children[#children + 1] = div():style(rowBox):children(cards)
		height = height + sectionHeight + cardHeight + gap * 2
	end

	app.services.scroll:setLimit(app.navigator:key(), metrics.pageScrollLimit(app, window, height))
	local column = styles.of(theme, "homeColumn", height) --[[@as { style: wonderland.StyleBuilder }]]
	if column.style == nil then column.style = sty():column():wrel(1.0):h(height):gap(gap) end
	return div():style(column.style):children(children)
end

return home
