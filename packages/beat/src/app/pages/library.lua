-- The album shelf: every album in the library, as cards or as rows, windowed as it scrolls.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local ripple = require("beat-ui.ripple")
local format = require("beat.app.components.helpers.format")
local albumCard = require("beat.app.components.album_card")
local columnHead = require("beat.app.components.column_head")
local cover = require("beat.app.components.cover")
local details = require("beat.app.components.album_details")
local libraryEmpty = require("beat.app.components.library_empty")
local metrics = require("beat.app.components.helpers.metrics")
local styles = require("beat.app.components.helpers.styles")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local memo = wonderland.memo

---@class beat.LibraryRowStyles
---@field row wonderland.StyleBuilder
---@field striped wonderland.StyleBuilder # For every other one
---@field rowHover wonderland.StyleBuilder
---@field coverSize number
---@field coverRadius number
---@field names wonderland.StyleBuilder
---@field title wonderland.StyleBuilder
---@field artist wonderland.StyleBuilder
---@field count wonderland.StyleBuilder
---@field duration wonderland.StyleBuilder

--- The header's boxes at one width, kept per stack and width.
---@class beat.LibraryHeaderStyles
---@field titleWidth number
---@field headerHeight number
---@field titleBlock wonderland.StyleBuilder
---@field controls wonderland.StyleBuilder
---@field header wonderland.StyleBuilder

--- The header's text styles, which depend on the theme alone.
---@class beat.LibraryTextStyles
---@field title wonderland.StyleBuilder?
---@field summary wonderland.StyleBuilder?

--- The header's second line, kept with the counts it names.
---@class beat.LibrarySummary
---@field list beat.Album[]?
---@field albums number?
---@field tracks number?
---@field text string

--- The sort button's word, kept with the order and the room it has to say it in.
---@class beat.LibrarySortLabel
---@field sort string?
---@field narrow boolean?
---@field text string

--- The boxes around the drawn rows, kept with the slice and content height they were made for.
---@class beat.LibraryFrameStyles
---@field padRowHeight number?
---@field pads table<number, wonderland.StyleBuilder>
---@field rowHeight number?
---@field gap number?
---@field gridRow wonderland.StyleBuilder
---@field columnHeight number?
---@field column wonderland.StyleBuilder
---@field contentHeight number?
---@field content wonderland.StyleBuilder

--- The words a list row shows under its title and at its end, kept per album: the row is built
--- again on every frame of a scroll. An album record outlives a folder add, though, and its track
--- list and length change under it, so the words are rebuilt when the list it counts moves.
---@class beat.pages.LibraryRowText
---@field trackCount number
---@field lastTrack beat.Track?
---@field tracks beat.Track[]
---@field artist string
---@field year number?
---@field subtitle string
---@field count string
---@field number string
---@field released string
---@field duration string

---@type table<beat.Album, beat.pages.LibraryRowText>
local rowTexts = setmetatable({}, { __mode = "k" })

---@param album beat.Album
---@return beat.pages.LibraryRowText
local function rowText(album)
	local known = rowTexts[album]
	local tracks = album.tracks
	local trackCount = #tracks
	-- Sorting the same list, or adding a track to it, leaves a cheap fingerprint: the list itself,
	-- how long it is, and the last track in it. A folder removed and scanned again replaces the
	-- list, so a count that happens to match still rebuilds.
	if
		known == nil
		or known.tracks ~= tracks
		or known.trackCount ~= trackCount
		or known.lastTrack ~= tracks[trackCount]
		or known.artist ~= album.artist
		or known.year ~= album.year
	then
		known = {
			tracks = tracks,
			trackCount = trackCount,
			lastTrack = tracks[trackCount],
			artist = album.artist,
			year = album.year,
			subtitle = album.artist .. (album.year and (" · " .. album.year) or ""),
			count = format.count(trackCount, "track"),
			number = tostring(trackCount),
			released = album.year ~= nil and tostring(album.year) or "",
			duration = format.duration(album.duration)
		}
		rowTexts[album] = known
	end
	return known
end

-- The props a list row's cover is built from, written again for each row: the cover reads them and
-- keeps nothing, and the list is built again on every frame it is scrolled.
---@type beat.components.CoverProps?
local listCoverProps

-- The space above the drawn rows is made of two boxes, a multiple of this many rows and the rest:
-- a box as tall as the space itself would intern a new style for every row the list scrolls past,
-- thousands over a long library, where these heights repeat and stay a few hundred at most.
local PAD_ROWS = 64

--- The style of a box `rows` rows tall, kept with the row height it was made for.
---@param frameStyles beat.LibraryFrameStyles
---@param rows number
---@param rowHeight number
---@return wonderland.StyleBuilder
local function padStyle(frameStyles, rows, rowHeight)
	if frameStyles.padRowHeight ~= rowHeight then
		frameStyles.padRowHeight = rowHeight
		frameStyles.pads = {}
	end
	local pad = frameStyles.pads[rows]
	if pad == nil then
		pad = sty():h(rows * rowHeight)
		frameStyles.pads[rows] = pad
	end
	return pad
end

--- The box of one list row. Not a function inside the view: one that holds the view's own locals has
--- to be let go of on every return from it, which leaves the frame interpreted.
---@param theme beat.Theme
---@param width number
---@param height number
---@param pad number # Before the cover and after the last column
---@return wonderland.StyleBuilder
local function listRowStyle(theme, width, height, pad)
	return sty()
		:row():w(width):h(height):pad(0, pad, 0, pad):gap(theme:px(14)):align("center"):radius(theme:radius("sm", "rows"))
end

---@type beat.PageSurface
local libraryPage = {}

-- What there can be of it rather than all.
local KINDS = { genre = true, year = true, recent = true }

---@param _ beat.App
---@param saved beat.SavedPageInput
---@return beat.Route
function libraryPage.restore(_, saved)
	local by, value = saved?.by, saved?.value
	if type(by) ~= "string" or not KINDS[by] then return { kind = "library" } end
	if by == "genre" and type(value) ~= "string" or by == "year" and type(value) ~= "number" then return { kind = "library" } end
	return { kind = "library", by = by, value = value } --[[@as beat.Route]]
end

---@param page beat.PageKey
---@return string
function libraryPage.key(page) return page.by ~= nil and "library:" .. page.by .. ":" .. tostring(page.value) or "library" end

---@param _ beat.App
---@param page beat.PageInstance
---@return beat.SavedPage
function libraryPage.save(_, page) return { kind = "library", by = page.by, value = page.value } end

---@class beat.LibraryState: beat.PageState
---@field sort string? # What the ones added last are in the order of, once that is chosen

---@return beat.LibraryState
function libraryPage.new() return {} end

--- The order a page is in. What was added last begins with the last, whatever the library is in.
---@param app beat.App
---@param page beat.PageInstance
---@return string
local function orderOf(app, page) return page.by == "recent" and (page.state.sort --[[@as string?]] or "recent") or app.services.settings.values.sort end

local SORT_LABELS = {
	title = "Title",
	artist = "Artist",
	albumArtist = "Album artist",
	year = "Year",
	recent = "Recently added",
	modified = "File modified"
}

-- What pressing the name of a column sends.
local SORTS = { title = { type = "sort", value = "title" }, artist = { type = "sort", value = "artist" }, year = { type = "sort", value = "year" } } ---@type table<string, beat.AnyMessage>

--- How wide the columns of a list with one line for each album are.
---@class beat.LibraryColumns
---@field title number
---@field artist number
---@field year number
---@field count number
---@field duration number

---@param theme beat.Theme
---@param width number
---@return beat.LibraryColumns
local function columnsOf(theme, width)
	local year, count, duration = theme:px(50), theme:px(56), theme:px(84)
	local names = width - theme:px(20) - theme:px(12) * 4 - year - count - duration
	local artist = math.floor(names * 0.42)
	return { title = names - artist, artist = artist, year = year, count = count, duration = duration }
end

---@class beat.LibraryLineStyles
---@field columns beat.LibraryColumns
---@field row wonderland.StyleBuilder
---@field striped wonderland.StyleBuilder
---@field hover wonderland.StyleBuilder
---@field title wonderland.StyleBuilder
---@field artist wonderland.StyleBuilder
---@field year wonderland.StyleBuilder
---@field count wonderland.StyleBuilder
---@field duration wonderland.StyleBuilder

---@param theme beat.Theme
---@param width number
---@param height number
---@return beat.LibraryLineStyles
local function lineStyles(theme, width, height)
	local s = styles.of(theme, "libraryLines", width) --[[@as beat.LibraryLineStyles]]
	if s.row ~= nil then return s end
	local columns = columnsOf(theme, width)
	local function box()
		return sty():row():w(width):h(height):pad(0, theme:px(10), 0, theme:px(10)):gap(theme:px(12)):align("center"):radius(theme:radius("sm", "rows"))
	end
	---@param room number
	---@param token string
	local function ink(room, token) return theme:s():w(room):text(theme:type("sm")):fg(theme:color(token)):ellipsis() end
	s.columns = columns
	s.row, s.hover = box(), box():bg(theme:color("hover"))
	s.striped = theme.colors.stripe ~= nil and box():bg(theme:color("stripe")) or s.row
	s.title = ink(columns.title, "text"):weight("medium")
	s.artist, s.year = ink(columns.artist, "muted"), ink(columns.year, "muted")
	s.count, s.duration = ink(columns.count, "muted"), ink(columns.duration, "muted")
	return s
end

-- The messages the header's controls send, made once rather than once per frame.
local TOGGLE_VIEW = { type = "toggleView" }
local OPEN_SORT = { type = "open", overlay = "sort_menu" }

--- The button for the view the shelf would switch to.
---@param ctx beat.ui.Context
---@param size number
---@param grid boolean # Tiles; otherwise rows
local function viewButton(ctx, size, grid)
	return ui.iconButton(ctx, {
		name = grid and "viewGrid" or "viewList",
		size = size,
		onClick = TOGGLE_VIEW,
		key = "library.view"
	})
end

---@class beat.pages.LibraryHeaderBuild
---@field app beat.App
---@field ctx beat.ui.Context
---@field titleBlock wonderland.StyleBuilder
---@field controls wonderland.StyleBuilder
---@field header wonderland.StyleBuilder
---@field titleStyle wonderland.StyleBuilder
---@field titleText string
---@field summaryStyle wonderland.StyleBuilder
---@field summaryText string
---@field labelText string
---@field sortWidth number
---@field viewWidth number
---@field list boolean
local headerBuild = {} --[[@as beat.pages.LibraryHeaderBuild]]
---@type table?
local headerVersion

---@return wonderland.Element
local function buildHeader()
	local s = headerBuild
	local titleBlock = div():style(s.titleBlock):children(
		text(s.titleText):style(s.titleStyle),
		text(s.summaryText):style(s.summaryStyle)
	)
	local controls = div():style(s.controls):children(
		ui.button(
			s.ctx,
			{
				label = s.labelText,
				onClick = OPEN_SORT,
				height = s.ctx.theme:px(32),
				width = s.sortWidth,
				key = "library.sort"
			}
		),
		viewButton(s.ctx, s.viewWidth, s.list)
	)
	return div():style(s.header):children(titleBlock, controls)
end

---@param app beat.App
---@param page beat.PageInstance
---@param message beat.AnyMessage
function libraryPage.update(app, page, message)
	if message.type == "toggleView" then
		app.services.settings.values.view = app.services.settings.values.view == "list" ? "grid" : "list"
		app.services.settings:changed()
		return true
	elseif message.type == "sort" then
		if page.by == "recent" then
			page.state.sort = message.value or "recent"
			app:refresh()
			return true
		end
		app.services.settings.values.sort = message.value or "title"
		app.services.settings:changed()
		return true
	elseif message.type == "libraryLetter" then
		local key, top = app.navigator:key(), details.topOf(message.letter --[[@as string]])
		if top ~= nil then app:act({ type = "scroll", key = key, to = top }) end
		return true
	end
	return false
end

--- How the list is laid out in a width.
---@param app beat.App
---@param window wonderland.RenderWindow
---@param content number
---@param count number # Of albums
---@return boolean list
---@return boolean isCompact
---@return number columns
---@return number cardWidth
---@return number rowHeight
---@return number headHeight
---@return number totalRows
local function listShape(app, window, content, count)
	local theme = app.services.appearance.theme
	local list = app.services.settings.values.view == "list"
	local columns = metrics.gridColumns(app, content)
	local gap = theme:space(16)
	local cardWidth = math.max(theme:px(120), math.floor((content - gap * (columns - 1)) / columns))
	-- One line for each, under the names of the columns.
	local isCompact = list and theme.compactLists and not metrics.mobile(app, window.width)
	local headHeight = isCompact and columnHead.height(theme) + theme:px(4) or 0
	local rowHeight = isCompact and metrics.compactRowHeight(theme) or list and theme:space(64) or albumCard.height(app, cardWidth) + theme:space(12)
	return list, isCompact, columns, cardWidth, rowHeight, headHeight, list and count or math.ceil(count / columns)
end

--- Whether the title and the controls are under each other, and how tall that is.
---@param app beat.App
---@param content number
---@return boolean stacked
---@return number height
local function headShape(app, content)
	local theme = app.services.appearance.theme
	local stacked = metrics.units(app, content) < 480
	return stacked, stacked and theme:px(104) or theme:px(58)
end

---@param app beat.App
---@param page beat.PageInstance
---@return beat.Album[]
local function albumsOf(app, page)
	local sort = orderOf(app, page)
	return page.by ~= nil and app.services.library:some(sort, page.by, page.value) or app.services.library:sorted(sort)
end

--- The page, or one of its two parts by itself.
---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@param only "head"|"list"|nil
---@param width number? # Of a part
---@param from number? # Where on the page the list is, when it is by itself
---@return wonderland.Element
local function build(app, page, window, only, width, from)
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local library = app.services.library.current
	if library == nil then
		return libraryEmpty.view(app, ctx)
	end
	local sort = orderOf(app, page)
	local albums = albumsOf(app, page)
	if #library.albums == 0 then
		return libraryEmpty.view(app, ctx)
	end
	local content = width or metrics.contentWidth(app, window.width)
	local mobile = metrics.mobile(app, window.width)

	local list, isCompact, columns, cardWidth, rowHeight, headHeight, totalRows = listShape(app, window, content, #albums)
	local gap = theme:space(16)

	-- Below this the title and the controls cannot sit on one line without one covering the
	-- other, so the controls move under the title and the header grows by a row.
	local stacked, headerHeight = headShape(app, content)
	local viewWidth = theme:px(32)
	local sortWidth = math.max(theme:px(88), math.min(theme:px(150), content - viewWidth - theme:px(8)))
	local titleWidth = math.max(theme:px(0), content - sortWidth - viewWidth - theme:space(16))

	-- The header is the same for every frame of a theme at this width, and a scroll step builds the
	-- page again: its boxes and text styles are kept where the theme keeps what it built, and made
	-- only when the width or the name of things has changed.
	local chrome = styles.of(theme, "libraryHeader") --[[@as table<number, beat.LibraryHeaderStyles?>]]
	local textStyles = styles.of(theme, "libraryText") --[[@as beat.LibraryTextStyles]]
	local titleStyle = textStyles.title --[[@as wonderland.StyleBuilder]]
	if titleStyle == nil then
		titleStyle = theme:s("heading"):wrel(1.0):text(theme:type("xxl")):weight("bold"):fg(theme:color("text")):ellipsis()
		textStyles.title = titleStyle
	end
	local summaryStyle = textStyles.summary --[[@as wonderland.StyleBuilder]]
	if summaryStyle == nil then
		summaryStyle = theme:s():wrel(1.0):text(theme:type("sm")):fg(theme:color("muted")):ellipsis()
		textStyles.summary = summaryStyle
	end
	local summary = styles.of(theme, "librarySummary") --[[@as beat.LibrarySummary]]
	if summary.list ~= albums or summary.albums ~= #albums or summary.tracks ~= #library.tracks then
		summary.list, summary.albums, summary.tracks = albums, #albums, #library.tracks
		local tracks = #library.tracks
		if page.by ~= nil then
			tracks = 0
			for _, album in ipairs(albums) do tracks = tracks + #album.tracks end
		end
		summary.text = format.count(#albums, "album") .. ", " .. format.count(tracks, "track")
	end
	local title = page.by == nil and "Library" or page.by == "recent" and "Recently added" or tostring(page.value)

	local blockWidth = stacked and content or titleWidth
	local kept = chrome[stacked and 1 or 2]
	if kept == nil or kept.titleWidth ~= blockWidth or kept.headerHeight ~= headerHeight then
		kept = {
			titleWidth = blockWidth,
			headerHeight = headerHeight,
			titleBlock = sty():column():w(blockWidth):h(stacked and theme:px(58) or headerHeight):gap(4),
			controls = sty():row():h(theme:px(32)):gap(theme:px(8)):align("center"):justify(stacked and "start" or "end"),
			header = stacked and (sty():column():wrel(1.0):h(headerHeight):gap(theme:px(10)))
				or (sty():row():wrel(1.0):h(headerHeight):align("center"):justify("space-between"))
		}
		chrome[stacked and 1 or 2] = kept
	end

	local narrow = sortWidth < theme:px(130)
	local label = styles.of(theme, "librarySortLabel") --[[@as beat.LibrarySortLabel]]
	if label.sort ~= sort or label.narrow ~= narrow then
		label.sort, label.narrow = sort, narrow
		label.text = narrow and "Sort" or ("Sort: " .. (SORT_LABELS[sort] or sort))
	end

	-- The header is drawn on every frame of a scroll, and nothing about it changes while the list
	-- moves: the version record is replaced only when the width, the counts, the sort or the view
	-- mode move.
	local view = app.services.settings.values
	local version = headerVersion
	local mix = theme.mix
	local rippleGeneration = ripple.generation
	if
		version == nil
		or version.rippleGeneration ~= rippleGeneration
		or version.app ~= app
		or version.theme ~= theme
		or version.mix ~= mix
		or version.assets ~= app.assets
		or version.width ~= window.width
		or version.content ~= content
		or version.stacked ~= stacked
		or version.headerHeight ~= headerHeight
		or version.blockWidth ~= blockWidth
		or version.sortWidth ~= sortWidth
		or version.viewWidth ~= viewWidth
		or version.list ~= list
		or version.view ~= view.view
		or version.sort ~= sort
		or version.title ~= title
		or version.revision ~= app.services.settings.revision
		or version.albums ~= #albums
		or version.tracks ~= #library.tracks
		or version.summary ~= summary.text
		or version.label ~= label.text
	then
		version = {
			rippleGeneration = rippleGeneration,
			app = app,
			theme = theme,
			mix = mix,
			assets = app.assets,
			width = window.width,
			content = content,
			stacked = stacked,
			headerHeight = headerHeight,
			blockWidth = blockWidth,
			sortWidth = sortWidth,
			viewWidth = viewWidth,
			list = list,
			view = view.view,
			sort = sort,
			title = title,
			revision = app.services.settings.revision,
			albums = #albums,
			tracks = #library.tracks,
			summary = summary.text,
			label = label.text
		}
		headerVersion = version
	end
	headerBuild.app, headerBuild.ctx = app, ctx
	headerBuild.titleBlock, headerBuild.controls, headerBuild.header = kept.titleBlock, kept.controls, kept.header
	headerBuild.titleStyle, headerBuild.summaryStyle = titleStyle, summaryStyle
	headerBuild.titleText = title
	headerBuild.summaryText, headerBuild.labelText = assert(summary.text), label.text
	headerBuild.sortWidth, headerBuild.viewWidth, headerBuild.list = sortWidth, viewWidth, list
	local header = memo("library.header", version, buildHeader)
	if only == "head" then return header end

	local contentHeight = headerHeight + theme:space(18) + headHeight + totalRows * rowHeight
	local viewport = metrics.viewportHeight(app, window.width, window.height)
	if only == nil then app.services.scroll:setLimit(app.navigator:key(), metrics.pageScrollLimit(app, window, contentHeight)) end
	local scroll = app.services.scroll:offset(app.navigator:key())
	local listStart = (from or headerHeight + theme:space(18)) + headHeight
	local first, last, top = app.services.scroll.slices(
		#albums,
		list ? 1 : columns,
		rowHeight,
		math.max(0, scroll - listStart),
		viewport
	)
	-- The boxes around the drawn rows depend on the content, which is the same for a run of scroll
	-- frames: kept rather than made again. The column is as tall as every row, so nothing is needed
	-- below the drawn ones; the space above them is padded in whole rows.
	local frameStyles = styles.of(theme, "libraryFrame") --[[@as beat.LibraryFrameStyles]]
	local columnHeight = headHeight + totalRows * rowHeight
	if frameStyles.columnHeight ~= columnHeight then
		frameStyles.columnHeight = columnHeight
		frameStyles.column = sty():column():wrel(1.0):h(columnHeight):gap(0)
	end
	local column = div():style(frameStyles.column)
	local lines = isCompact and lineStyles(theme, content, rowHeight) or nil
	if lines ~= nil then
		local widths = lines.columns
		column:children(div():style(sty():h(headHeight)):children(columnHead.view(app, ctx, {
			{ label = "Album", width = widths.title, message = SORTS.title, sorted = sort == "title" },
			{ label = "Artist", width = widths.artist, message = SORTS.artist, sorted = sort == "artist" or sort == "albumArtist" },
			{ label = "Year", width = widths.year, message = SORTS.year, sorted = sort == "year" },
			{ label = "Tracks", width = widths.count },
			{ label = "Length", width = widths.duration }
		}, content)))
	end
	if top > 0 then
		local rowsAbove = math.floor(top / rowHeight + 0.5)
		local rest = rowsAbove % PAD_ROWS
		if rowsAbove >= PAD_ROWS then
			column:children(div():style(padStyle(frameStyles, rowsAbove - rest, rowHeight)))
		end
		if rest > 0 then column:children(div():style(padStyle(frameStyles, rest, rowHeight))) end
	end

	if lines ~= nil then
		for at = first, last do
			local album = albums[at]
			if album ~= nil then
				local actions, words = albumCard.actions(album), rowText(album)
				column:children(
					div():style(at % 2 == 0 and lines.striped or lines.row):hover(lines.hover):onClick(actions.open):onContextMenu(actions.menu):children(
						text(album.title):style(lines.title),
						text(album.artist):style(lines.artist),
						text(words.released):style(lines.year),
						text(words.number):style(lines.count),
						text(words.duration):style(lines.duration)
					)
				)
			end
		end
	elseif list then
		local s = styles.of(theme, mobile and "libraryRowsMobile" or "libraryRows", content) --[[@as beat.LibraryRowStyles]]
		if s.row == nil then
			-- As far from the cover to the end of the highlight as from the cover to its top.
			s.coverSize = math.min(theme:px(48), rowHeight - theme:px(8))
			local rowPad = (rowHeight - s.coverSize) / 2
			s.row = listRowStyle(theme, content, rowHeight, rowPad)
			s.striped = theme.colors.stripe ~= nil and listRowStyle(theme, content, rowHeight, rowPad):bg(theme:color("stripe")) or s.row
			s.rowHover = listRowStyle(theme, content, rowHeight, rowPad):bg(theme:color("hover"))
			s.coverRadius = theme:radius("sm", "covers")
			-- As tall as the cover and laid from its top, so the title starts level with the
			-- picture's top edge rather than with the row's.
			-- What is left beside the cover, the two columns after the names and the gaps between them.
			local countWidth, durationWidth = theme:px(82), theme:px(78)
			local taken = rowPad * 2 + s.coverSize + theme:px(14) * (mobile and 1 or 3) + (mobile and 0 or countWidth + durationWidth)
			local namesWidth = content - taken
			s.names = sty():column():w(namesWidth):h(s.coverSize):gap(theme:px(2))
			s.title = theme:s():w(namesWidth):text(theme:type("base")):weight("semibold"):fg(theme:color("text")):ellipsis()
			s.artist = theme:s():w(namesWidth):text(theme:type("sm")):fg(theme:color("muted")):ellipsis()
			s.count = theme:s():w(countWidth):text(theme:type("sm")):fg(theme:color("muted")):align("end")
			s.duration = theme:s():w(durationWidth):text(theme:type("sm")):fg(theme:color("faint")):align("end")
		end
		for at = first, last do
			local album = albums[at]
			if album ~= nil then
				local actions = albumCard.actions(album)
				local words = rowText(album)
				local coverProps = listCoverProps
				if coverProps == nil then
					coverProps = { album = album, size = s.coverSize, radius = s.coverRadius }
					listCoverProps = coverProps
				else
					coverProps.album, coverProps.size, coverProps.radius = album, s.coverSize, s.coverRadius
				end
				local row = div()
					:style(at % 2 == 0 and s.striped or s.row)
					:hover(s.rowHover):onClick(actions.open)
					:onContextMenu(actions.menu)
					:children(
						cover.view(app, coverProps),
						div()
							:style(s.names)
							:children(text(album.title):style(s.title), text(words.subtitle):style(s.artist))
					)
				if not mobile then
					row:children(text(words.count):style(s.count), text(words.duration):style(s.duration))
				end
				column:children(row)
			end
		end
	else
		if frameStyles.rowHeight ~= rowHeight or frameStyles.gap ~= gap then
			frameStyles.rowHeight, frameStyles.gap = rowHeight, gap
			frameStyles.gridRow = sty():row():wrel(1.0):h(rowHeight):gap(gap)
		end
		local gridRow = frameStyles.gridRow
		-- Each card goes into its row as it is made, the row into the column when it starts:
		-- `first` is the first album of a row, so a row starts every `columns` albums from it.
		local row = column
		for at = first, last do
			local album = albums[at]
			if album ~= nil then
				if (at - first) % columns == 0 then
					row = div():style(gridRow)
					column:children(row)
				end
				row:children(albumCard.view(app, album, cardWidth, ctx))
			end
		end
	end

	if only ~= nil then return column end
	if frameStyles.contentHeight ~= contentHeight then
		frameStyles.contentHeight = contentHeight
		frameStyles.content = sty():column():wrel(1.0):h(contentHeight):gap(theme:space(18))
	end

	return div()
		:style(frameStyles.content)
		:children(header, column)
end

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
function libraryPage.view(app, page, window) return build(app, page, window) end

---@param app beat.App
---@param page beat.PageInstance
---@return beat.Album[]
local function inOrderOfArtists(app, page)
	return page.by ~= nil and app.services.library:some("albumArtist", page.by, page.value) or app.services.library:sorted("albumArtist")
end

libraryPage.needsLibrary = true
libraryPage.parts = {
	head = {
		label = "Title, sorting",
		icon = "edit",
		height = function(app, _, _, width)
			local _, height = headShape(app, width)
			return height
		end,
		view = function(app, page, window, width) return build(app, page, window, "head", width) end
	},
	list = {
		label = "Album list",
		icon = "library",
		height = function(app, page, window, width)
			local _, _, _, _, rowHeight, headHeight, totalRows = listShape(app, window, width, #albumsOf(app, page))
			return headHeight + totalRows * rowHeight
		end,
		view = function(app, page, window, width, _, top) return build(app, page, window, "list", width, top) end
	}
}
-- Albums with their songs beside them. It is read by who they are by, whatever the other lists are in the order of.
libraryPage.parts.details = {
	label = "Albums and songs",
	icon = "listNumber",
	height = function(app, page, _, width) return details.place(app, inOrderOfArtists(app, page), width).height end,
	view = function(app, page, window, width, _, top)
		local offset, viewport = app.services.scroll:offset(app.navigator:key()), metrics.viewportHeight(app, window.width, window.height)
		return details.view(app, inOrderOfArtists(app, page), width, top, offset - viewport * 0.25, offset + viewport * 1.25)
	end
}
libraryPage.layout = { gap = 18, items = { { widget = "part", part = "head" }, { widget = "part", part = "list" } } }

return libraryPage
