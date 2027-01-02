-- The artist screen: a hero of their first cover, their top tracks, and every album.
local fs = require("fs")
local wonderland = require("wonderland")
local ui = require("beat-ui")
local artwork = require("beat.music.artwork")
local format = require("beat.app.components.helpers.format")
local albumCard = require("beat.app.components.album_card")
local cover = require("beat.app.components.cover")
local trackRow = require("beat.app.components.track_row")
local collection = require("beat.app.components.collection")
local collectionParts = require("beat.app.components.collection_parts")
local metrics = require("beat.app.components.helpers.metrics")
local styles = require("beat.app.components.helpers.styles")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@class beat.pages.ArtistStyles
---@field content number
---@field heroSize number
---@field heroHeight number
---@field topHeight number
---@field albumsHeight number
---@field contentHeight number
---@field hero wonderland.StyleBuilder
---@field art wonderland.StyleBuilder
---@field nameColumn wonderland.StyleBuilder
---@field label wonderland.StyleBuilder
---@field name wonderland.StyleBuilder
---@field count wonderland.StyleBuilder
---@field actionsRow wonderland.StyleBuilder
---@field play wonderland.StyleBuilder
---@field playLabel wonderland.StyleBuilder
---@field topBox wonderland.StyleBuilder
---@field albumRow wonderland.StyleBuilder
---@field column wonderland.StyleBuilder
---@field albumColumn wonderland.StyleBuilder
---@field topTitle string? # The counts the words were made for
---@field topCount number?
---@field albumCount number?
---@field counts string?

--- The boxes and text styles of the page, kept for the window and the artist's shape: a page is
--- built again on every scroll step, and these depend on neither the scroll nor the frame.
---@param theme beat.Theme
---@param content number
---@param heroSize number
---@param heroHeight number
---@param albumsHeight number
---@param contentHeight number
---@param topHeight number
---@return beat.pages.ArtistStyles
local function pageStyles(theme, content, heroSize, heroHeight, albumsHeight, contentHeight, topHeight)
	local kept = styles.of(theme, "artistPage", content) --[[@as beat.pages.ArtistStyles]]
	if
		kept.heroSize == heroSize
		and kept.heroHeight == heroHeight
		and kept.topHeight == topHeight
		and kept.albumsHeight == albumsHeight
		and kept.contentHeight == contentHeight
	then
		return kept
	end
	local gap = theme:space(16)
	local radius = theme:artistRadius("lg")
	kept.content, kept.heroSize, kept.heroHeight = content, heroSize, heroHeight
	kept.topHeight, kept.albumsHeight, kept.contentHeight = topHeight, albumsHeight, contentHeight
	kept.hero = sty():row():wrel(1.0):h(heroHeight):pad(0, 0, 0, 0):gap(theme:space(24)):align("center")
	kept.art = sty():size(heroSize, heroSize):radius(radius):bg(theme:color("elevated"))
	kept.nameColumn = sty():column():h(heroHeight):justify("center"):gap(theme:px(8))
	kept.label = theme:s():text(theme:type("xs")):weight("bold"):fg(theme:color("muted"))
	kept.name = theme:s("heading"):text(theme:type("hero")):weight("bold"):fg(theme:color("text"))
	kept.count = theme:s():text(theme:type("sm")):fg(theme:color("muted"))
	kept.actionsRow = sty():row():h(theme:px(38)):gap(theme:px(10)):align("center")
	kept.play = theme:fill(sty()
		:size(theme:px(38), theme:px(38)):radius(theme:radius("circle", "play")), "play"):align("center")
		:justify("center")
	kept.playLabel = theme:s():text(theme:type("sm")):weight("semibold"):fg(theme:color("text"))
	kept.topBox = sty():column():wrel(1.0):h(topHeight):gap(2)
	kept.albumRow = sty():row():wrel(1.0):h("auto"):gap(gap)
	kept.albumColumn = sty():column():wrel(1.0):h(albumsHeight):gap(gap)
	kept.column = sty():column():wrel(1.0):h(contentHeight):gap(theme:space(24))
	return kept
end

--- The props an album's cover is built from, written again each time: the cover reads them and
--- keeps nothing, and the shelf is built on every frame it is scrolled.
---@type beat.components.CoverProps?
local heroCoverProps

-- What the Play all control sends, made once per artist: the page is built again on every frame.
---@type table<beat.Artist, table>
local playActions = setmetatable({}, { __mode = "k" })

---@param artist beat.Artist
---@return table
local function playAction(artist)
	local known = playActions[artist]
	if known == nil then
		known = { type = "playArtist", id = artist.id }
		playActions[artist] = known
	end
	return known
end

-- And what a press on the picture does, and the menu of an artist.
---@type table<beat.Artist, { open: table, menu: table }>
local pictureActions = setmetatable({}, { __mode = "k" })

---@param artist beat.Artist
---@return { open: table, menu: table }
local function pictureAction(artist)
	local known = pictureActions[artist]
	if known == nil then
		known = { open = { type = "open", overlay = "artist_picture", id = artist.id }, menu = { type = "open", overlay = "menu", menu = "artist", id = artist.id } }
		pictureActions[artist] = known
	end
	return known
end

--- A top track's row props and the message it sends, kept per track: the same six rows are handed
--- over again on every frame, and only what is playing changes.
---@class beat.pages.ArtistTrackRow
---@field props beat.components.TrackRowProps
---@field artistId number

---@type table<beat.Track, beat.pages.ArtistTrackRow>
local topRows = setmetatable({}, { __mode = "k" })

---@param track beat.Track
---@param artistId number
---@return beat.components.TrackRowProps
local function topRow(track, artistId)
	local known = topRows[track]
	if known == nil or known.artistId ~= artistId then
		local message = { type = "playTrack", trackId = track.id, artistId = artistId }
		---@type beat.pages.ArtistTrackRow
		local made = { artistId = artistId, props = { track = track, index = 0, current = false, playing = false, onClick = message, showAlbum = true } }
		topRows[track] = made
		known = made
	end
	return (known --[[@as beat.pages.ArtistTrackRow]]).props
end

---@type beat.PageSurface
local artistPage = {}

---@param page beat.PageKey
---@return string
function artistPage.key(page)
	return "artist:" .. tostring(page.id)
end

--- Written down by the artist's name, which survives a rescan; the id is only the order that scan
--- found it in. An artist a later scan dropped has nothing to reopen, and is written down as home.
---@param app beat.App
---@param page beat.PageInstance
---@return beat.SavedPage
function artistPage.save(app, page)
	local library = app.services.library.current
	local artist = library ~= nil ? (library:artist(page.id --[[@as number]] )) : nil
	if artist == nil then return { kind = "home" } end
	return { kind = "artist", artistName = artist.name }
end

---@param app beat.App
---@param saved beat.SavedPageInput
---@return beat.Route?
function artistPage.restore(app, saved)
	local library = app.services.library.current
	local artistName = saved.artistName
	if library == nil or type(artistName) ~= "string" then return nil end
	local artist = library:findArtist(artistName)
	if artist == nil then return nil end
	return { kind = "artist", id = artist.id }
end

local PICTURE_DROP = { icon = "person", title = "Drop to set picture", copy = "Release to use it as the artist's picture" }

---@param app beat.App
---@param page beat.PageInstance
---@return beat.DropHint?
function artistPage.dropHint(app, page)
	local library = app.services.library.current
	return library ~= nil and library:artist(page.id --[[@as number]]) ~= nil and PICTURE_DROP or nil
end

--- An image dropped on an artist is offered as their picture.
---@param app beat.App
---@param page beat.PageInstance
---@param paths string[]
---@return boolean
function artistPage.drop(app, page, paths)
	local library = app.services.library.current
	local artist = library ~= nil and library:artist(page.id --[[@as number]]) or nil
	if artist == nil then return false end
	for _, path in ipairs(paths) do
		if fs.isfile(path) and artwork.isCoverImage(path) then
			if app:overlay("artist_picture") ~= nil then
				app:act({ type = "coverPicked", path = path })
			else
				app:act({ type = "open", overlay = "artist_picture", id = artist.id, path = path })
			end
			return true
		end
	end
	return false
end

--- Read from the library each frame: a page kept in the history outlives the scan that made
--- it, and says so rather than showing an artist that is gone.
---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@return wonderland.Element
function artistPage.view(app, page, window)
	local id = assert(page.id)
	local ctx = app:ui(window)
	local library = app.services.library.current
	local artist = library ~= nil ? (library:artist(id)) : nil
	if artist == nil then
		return ui.emptyState(
			ctx,
			{
				title = "Artist not found",
				copy = "The scan no longer has them.",
				actionLabel = "Library",
				action = { type = "navigate", page = { kind = "library" } }
			}
		)
	end
	local theme = app.services.appearance.theme
	local content = metrics.contentWidth(app, window.width)
	local heroSize = math.min(theme:px(160), math.floor(content * 0.24))
	-- On a phone the words are taller than the picture.
	local words = math.floor((theme:type("xs") + theme:type("hero") + theme:type("sm")) * 1.3) + theme:px(38) + theme:px(8) * 3
	local heroHeight = math.max(heroSize + theme:space(24), words)
	local album = app.services.artistPictures:of(artist)
	local columns = metrics.gridColumns(app, content)
	local gap = theme:space(16)
	local cardWidth = math.max(120, math.floor((content - gap * (columns - 1)) / columns))
	local cardHeight = albumCard.height(app, cardWidth)
	local topCount = math.min(6, #artist.tracks)
	local topHeight = theme:px(24) + topCount * (theme.compactLists and metrics.trackRowHeight(theme) + 2 or theme:px(48))
	local albumRows = math.ceil(#artist.albums / columns)
	local rowHeight = cardHeight + gap
	local albumsHeight = theme:px(24) + albumRows * rowHeight
	local albumStart = heroHeight + topHeight + theme:space(144)
	local contentHeight = albumStart + albumsHeight
	local viewport = metrics.viewportHeight(app, window.width, window.height)
	app.services.scroll:setLimit(app.navigator:key(), metrics.pageScrollLimit(app, window, contentHeight))
	local scroll = app.services.scroll:offset(app.navigator:key())
	local first, last, sliceTop = app.services.scroll.slices(
		#artist.albums,
		columns,
		rowHeight,
		math.max(0, scroll - albumStart),
		viewport
	)

	local s = pageStyles(theme, content, heroSize, heroHeight, albumsHeight, contentHeight, topHeight)
	if s.topCount ~= #artist.tracks or s.albumCount ~= #artist.albums then
		s.topCount, s.albumCount = #artist.tracks, #artist.albums
		s.counts = format.count(#artist.albums, "album") .. " · " .. format.count(#artist.tracks, "track")
	end

	local action = playAction(artist)
	local art
	if album ~= nil then
		local coverProps = heroCoverProps
		if coverProps == nil then
			coverProps = { album = album, size = heroSize, radius = theme:artistRadius("lg"), glow = true, sheen = true }
			heroCoverProps = coverProps
		else
			coverProps.album, coverProps.size, coverProps.radius = album, heroSize, theme:artistRadius("lg")
		end
		art = cover.view(app, coverProps)
	else
		art = div():style(s.art)
	end
	local pictures = pictureAction(artist)
	art:onClick(pictures.open):onContextMenu(pictures.menu)
	local hero = div():style(s.hero):children(
		art,
		div()
			:style(s.nameColumn)
			:children(
				text("ARTIST"):style(s.label),
				text(artist.name):style(s.name),
				text(assert(s.counts)):style(s.count),
				div()
					:style(s.actionsRow)
					:children(
						div()
							:style(s.play):onClick(action)
							:children(ui.icon(ctx, { name = "play", size = theme:px(18), colour = theme.playInk })),
						text("Play all"):style(s.playLabel):onClick(action),
						collection.more(ctx, pictures.menu)
					)
			)
	)

	local current = app.services.playback:current()
	local playing = app.services.playback.player:isPlaying()
	local loading = app.services.playback:isLoading()
	local top = {}
	for index, track in ipairs(artist.tracks) do
		if index > 6 then break end
		local props = topRow(track, artist.id)
		props.index = index
		props.current = current?.id == track.id
		props.playing = playing
		props.loading = props.current and loading
		props.width = content
		top[#top + 1] = trackRow.view(app, props)
	end

	local rows = {}
	if sliceTop > 0 then
		local pad = styles.of(theme, "artistSlicePad", sliceTop) --[[@as { style: wonderland.StyleBuilder? }]]
		if pad.style == nil then pad.style = sty():h(sliceTop) end
		rows[#rows + 1] = div():style(assert(pad.style))
	end
	local row = {}
	for at = first, last do
		local release = artist.albums[at]
		if release ~= nil then
			row[#row + 1] = albumCard.view(app, release, cardWidth, ctx)
		end
		if #row == columns or at == last then
			rows[#rows + 1] = div():style(s.albumRow):children(row)
			row = {}
		end
	end

	return div()
		:style(s.column)
		:children(
			hero,
			ui.section(ctx, { title = "Top tracks" }),
			div():style(s.topBox):children(top),
			ui.section(ctx, { title = "Albums" }),
			div():style(s.albumColumn):children(rows)
		)
end

-- What its parts are made of in this frame.
local now ---@type beat.components.CollectionProps?
local shown ---@type beat.Artist?

--- The same for an artist as for an album, made once for each.
---@type table<beat.Artist, beat.components.CollectionProps?>
local collections = setmetatable({}, { __mode = "k" })

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@return boolean
function artistPage.prepare(app, page, window)
	local library = app.services.library.current
	local artist = library ~= nil and library:artist(page.id --[[@as number]]) or nil
	shown, now = artist, nil
	if artist == nil then return false end
	local props = collections[artist]
	if props == nil then
		local id = artist.id
		props = {
			window = window, label = "ARTIST", title = artist.name, meta = "", playIcon = "play", playAction = playAction(artist),
			shuffleAction = { type = "playArtist", id = id, shuffle = true }, tracks = artist.tracks, trackAction = |track| -> topRow(track, id).onClick,
			coverAction = pictureAction(artist).open, coverMenu = pictureAction(artist).menu, moreAction = pictureAction(artist).menu,
			cover = function(size)
				local theme, album = app.services.appearance.theme, app.services.artistPictures:of(artist)
				if album == nil then return div():style(sty():size(size, size):radius(theme:artistRadius("lg")):bg(theme:color("elevated"))) end
				return cover.view(app, { album = album, size = size, radius = theme:artistRadius("lg"), glow = true })
			end
		} --[[@as beat.components.CollectionProps]]
		collections[artist] = props
	end
	props.window, props.tracks = window, artist.tracks
	props.meta = format.count(#artist.albums, "album") .. " · " .. format.count(#artist.tracks, "track")
	now = props
	return true
end

artistPage.parts = collectionParts.of(|| -> now, "There is nothing by them.")
artistPage.parts.artist = nil
artistPage.parts.top = collectionParts.tracks(|| -> now, "Top tracks", 6, "There is nothing by them.", { showAlbum = true })
artistPage.parts.albums = collectionParts.albums("Albums", || -> shown?.albums)
artistPage.layout = { gap = 20, items = { collectionParts.head({ "label", "title", "meta", "actions" }), { widget = "part", part = "top" }, { widget = "part", part = "albums" } } }

return artistPage
