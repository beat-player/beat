-- A playlist as the playlists page shows it: its mosaic, its name and how many tracks it holds. A
-- tile opens its playlist, where playing and shuffling are; the page stays a place to choose. The
-- New playlist tile shares the shape, so the first grid on the page reads as one thing whatever
-- the listener owns.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local format = require("beat.app.components.helpers.format")
local PlaylistArt = require("beat.app.components.playlist_art")
local cover = require("beat.app.components.cover")
local styles = require("beat.app.components.helpers.styles")

local ripple = require("beat-ui.ripple")

local div, text, sty, memo = wonderland.div, wonderland.text, wonderland.sty, wonderland.memo

local tile = {}

---@class beat.components.playlists.TileProps
---@field width number
---@field playlist beat.Playlist
---@field tracks beat.Track[]
---@field mobile boolean
---@field ui beat.ui.Context
---@field onOpen beat.Message
---@field onMenu beat.Message? # The right-click menu at where it happened; built-in lists have none
---@field art table? # The props the initial square is built from, kept for the next frame
---@field key string # What the tile's press mark is kept under: the tile is reused across frames, so its place in the frame is not its name

---@class beat.components.playlists.NewTileProps
---@field width number
---@field mobile boolean
---@field ui beat.ui.Context
---@field onCreate beat.Message

---@class beat.components.playlists.TileStyles
---@field card wonderland.StyleBuilder
---@field cardHover wonderland.StyleBuilder
---@field art wonderland.StyleBuilder
---@field artNew wonderland.StyleBuilder
---@field block wonderland.StyleBuilder
---@field name wonderland.StyleBuilder
---@field meta wonderland.StyleBuilder
---@field blockHeight number

--- The tile's cover plus the block under it. The block's height comes from the type it sets, so
--- a type scale change moves every row of the grid together rather than cutting a line in half.
---@param app beat.App
---@param props { width: number, mobile: boolean }
---@return number
function tile.height(app, props)
	local theme = app.services.appearance.theme
	local nameHeight = theme:type("base")
	local metaHeight = math.floor(theme:type("sm") * 1.2)
	local padTop = theme:px(10)
	local gap = theme:px(2)
	return props.width + padTop + nameHeight + gap + metaHeight
end

--- The tile's own box: one width, one height, and the column its picture and block sit in. It is
--- made by a function of its own so the styles builder makes no closure.
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function cardStyle(width, height)
	return sty():w(width):h(height):column()
end

---@param app beat.App
---@param width number
---@param mobile boolean
---@return beat.components.playlists.TileStyles
local function tileStyles(app, width, mobile)
	local theme = app.services.appearance.theme
	local nameHeight = theme:type("base")
	local metaHeight = math.floor(theme:type("sm") * 1.2)
	local padTop = theme:px(10)
	local gap = theme:px(2)
	local blockHeight = padTop + nameHeight + gap + metaHeight
	local height = width + blockHeight
	local radius = theme:radius("md", "covers")

	return {
		card = cardStyle(width, height),
		cardHover = cardStyle(width, height):bright(1.08),
		art = sty():size(width, width),
		-- An empty square edged in the accent: the one tile that makes something rather than opens it.
		artNew = sty()
			:size(width, width):radius(radius):bg(theme:color("accent", 0.06)):border(theme:stroke("covers"), theme:color("accent", 0.45))
			:align("center"):justify("center"),
		block = sty():column():wrel(1.0):h(blockHeight):pad(padTop, 0, 0, 0):gap(gap),
		name = theme:s():wrel(1.0):h(nameHeight):text(theme:type("base")):weight("semibold"):fg(theme:color("text")):ellipsis(),
		meta = theme:s():wrel(1.0):h(metaHeight):text(theme:type("sm")):fg(theme:color("muted")):ellipsis(),
		blockHeight = blockHeight
	}
end

--- The label under a playlist's name: how many tracks the list holds right now.
---@param tracks beat.Track[]
---@return string
local function trackCount(tracks)
	return format.count(#tracks, "track")
end

--- The tile's square: the list's first covers where the library has pictures, and the
--- playlist's initials only when there are none. A cell whose picture is still being decoded
--- stays black rather than putting a second set of letters over the art. Cells sit apart in a
--- gapped grid, so each cover keeps its own corners.
-- The albums a mosaic's cells draw, written again per tile: the array is read and kept nowhere.
---@type (beat.Album?)[]
local albumCells = {}
local EMPTY_TRACKS = {}

-- What a cell reads while the grid builds it: the app whose covers it asks and the albums the last
-- tile picked. The cell is made by a function of its own rather than one declared in the view, so
-- the frame that draws a grid of tiles makes no closure.
---@type { app: beat.App? }
local cellState = { app = nil }
-- The props a cell's cover is built from, written again for each cell: the cover reads them.
---@type beat.components.CoverProps?
local cellCoverProps

---@param slot number
---@param cell number
---@param cellRadius number
---@return wonderland.Element
local function cellAt(slot, cell, cellRadius)
	local album = albumCells[slot]
	local app = cellState.app
	if album ~= nil and app ~= nil and app.services.covers:request(album, cell) ~= nil then
		local coverProps = cellCoverProps
		if coverProps == nil then
			coverProps = { album = album, size = cell, radius = cellRadius }
			cellCoverProps = coverProps
		else
			coverProps.album, coverProps.size, coverProps.radius = album, cell, cellRadius
		end
		return cover.view(app, coverProps)
	end
	return div():style(sty():size(cell, cell):radius(cellRadius):bg("#000000"))
end

-- The pictures the cells were given, by slot; nil where a cell has none yet.
---@type (wonderland.Asset?)[]
local cellAssets = {}

-- How the square the last `pickCells` worked out is cut up, read by the build that follows it.
local cellLayout = { single = true, cellSize = 0, pictures = 0 }

--- Which albums the tile's cells show and the pictures they have so far, into `albumCells` and
--- `cellAssets`. The covers are asked for here on every frame, outside the memo, so the cover
--- service knows the tile is on screen and keeps the textures a reused tile draws.
---@param app beat.App
---@param props beat.components.playlists.TileProps
local function pickCells(app, props)
	local size = props.width
	local library = app.services.library.current
	local picked = PlaylistArt.mosaicTracks(props.tracks)
	local single = #picked <= 1
	local gap = math.max(1, math.floor(size * 0.02))
	local cellSize = single and size or math.floor((size - gap) / 2)
	local slots = single and 1 or 4
	local pictureCount = 0
	for slot = 1, 4 do
		local track = slot <= slots and picked[slot] or nil
		local album = track ~= nil and library ~= nil ? (library:album(track.albumId)) : nil
		albumCells[slot] = album
		local asset = album ~= nil ? (app.services.covers:request(album, cellSize)) : nil
		cellAssets[slot] = asset
		if asset ~= nil then pictureCount += 1 end
	end
	cellLayout.single, cellLayout.cellSize, cellLayout.pictures = single, cellSize, pictureCount
end

--- The tile's square, from what the last `pickCells` found.
---@param app beat.App
---@param props beat.components.playlists.TileProps
---@return wonderland.Element
local function artView(app, props)
	local theme = app.services.appearance.theme
	local size = props.width
	local radius = theme:radius("md", "covers")
	local single, cellSize = cellLayout.single, cellLayout.cellSize

	if cellLayout.pictures == 0 then
		local art = props.art
		if art == nil then
			art = {}
			props.art = art
		end
		art.tracks, art.size, art.radius, art.name, art.ui = EMPTY_TRACKS, size, radius, props.playlist.name, props.ui
		return PlaylistArt.view(app, art --[[@as beat.components.PlaylistArtProps]])
	end

	cellState.app = app
	if single then
		return cellAt(1, cellSize, radius)
	end
	return PlaylistArt.grid(app, cellAt, size, radius)
end

-- What the memo's builder reads, written before it is called.
---@type { app: beat.App?, props: beat.components.playlists.TileProps?, styles: beat.components.playlists.TileStyles? }
local tileBuild = { app = nil, props = nil, styles = nil }

---@return wonderland.Element
local function buildTile()
	local app, props, s = assert(tileBuild.app), assert(tileBuild.props), assert(tileBuild.styles)
	local theme = app.services.appearance.theme
	local root = div()
		:style(s.card):hover(s.cardHover):onClick(props.onOpen)
		:children(
			div():style(s.art):children(artView(app, props)),
			div():style(s.block):children(text(props.playlist.name):style(s.name), text(trackCount(props.tracks)):style(s.meta))
		)
	if props.onMenu ~= nil then root:onContextMenu(props.onMenu) end
	return ui.ripple(root, props.key, theme:color("text"))
end

--- What each tile was last built from, by its props record. A new one is made only when one of
--- them moves, so the memo compares one table rather than the tile being built on every frame.
---@type table<beat.components.playlists.TileProps, table>
local versions = setmetatable({}, { __mode = "k" })

---@param app beat.App
---@param props beat.components.playlists.TileProps
---@return wonderland.Element
function tile.view(app, props)
	local theme = app.services.appearance.theme
	local playlist = props.playlist
	local width = props.width
	local s = styles.of(theme, "playlistsTile", tostring(width) .. (props.mobile and "m" or "d")) --[[@as beat.components.playlists.TileStyles]]
	if s.card == nil then
		local built = tileStyles(app, width, props.mobile)
		for key, value in pairs(built) do s[key] = value end
	end

	pickCells(app, props)
	local tracks = props.tracks
	local generation = ripple.generation
	local version = versions[props]
	if
		version == nil
		or version.app ~= app
		or version.theme ~= theme
		or version.mix ~= theme.mix
		or version.ui ~= props.ui
		or version.width ~= width
		or version.mobile ~= props.mobile
		or version.name ~= playlist.name
		or version.tracks ~= tracks
		or version.count ~= #tracks
		or version.first ~= cellAssets[1]
		or version.second ~= cellAssets[2]
		or version.third ~= cellAssets[3]
		or version.fourth ~= cellAssets[4]
		or version.generation ~= generation
	then
		version = {
			app = app,
			theme = theme,
			mix = theme.mix,
			ui = props.ui,
			width = width,
			mobile = props.mobile,
			name = playlist.name,
			tracks = tracks,
			count = #tracks,
			first = cellAssets[1],
			second = cellAssets[2],
			third = cellAssets[3],
			fourth = cellAssets[4],
			-- A press attaches or takes off its mark's draw, which only a build does.
			generation = generation
		}
		versions[props] = version
	end

	tileBuild.app, tileBuild.props, tileBuild.styles = app, props, s
	return memo(props.key, version, buildTile)
end

-- The plus the New playlist tile draws, its size and colour written again each frame.
---@type beat.ui.IconProps
local addIcon = { name = "add", size = 0, colour = "" }

--- The first tile of the listener's own row: an empty square to fill, which opens the dialog
--- that starts a playlist rather than a page that does not exist yet.
---@param app beat.App
---@param props beat.components.playlists.NewTileProps
---@return wonderland.Element
function tile.newPlaylist(app, props)
	local theme = app.services.appearance.theme
	local ctx = props.ui
	local width = props.width
	local s = styles.of(theme, "playlistsNewTile", tostring(width) .. (props.mobile and "m" or "d")) --[[@as beat.components.playlists.TileStyles]]
	if s.card == nil then
		local built = tileStyles(app, width, props.mobile)
		for key, value in pairs(built) do s[key] = value end
	end

	addIcon.size, addIcon.colour = theme:px(props.mobile and 40 or 32), theme:color("accent")
	return div()
		:style(s.card):hover(s.cardHover):onClick(props.onCreate)
		:children(
			div():style(s.artNew):children(ui.icon(ctx, addIcon)),
			div():style(s.block):children(text("New playlist"):style(s.name))
		)
end

return tile
