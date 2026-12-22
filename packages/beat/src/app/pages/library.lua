-- The album shelf: every album in the library, as cards or as rows, windowed as it scrolls.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local ripple = require("beat-ui.ripple")
local format = require("beat.app.components.helpers.format")
local albumCard = require("beat.app.components.album_card")
local cover = require("beat.app.components.cover")
local libraryEmpty = require("beat.app.components.library_empty")
local metrics = require("beat.app.components.helpers.metrics")
local styles = require("beat.app.components.helpers.styles")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local memo = wonderland.memo

---@class beat.LibraryRowStyles
---@field row wonderland.StyleBuilder
---@field rowHover wonderland.StyleBuilder
---@field coverSize number
---@field coverRadius number
---@field names wonderland.StyleBuilder
---@field title wonderland.StyleBuilder
---@field artist wonderland.StyleBuilder
---@field count wonderland.StyleBuilder
---@field duration wonderland.StyleBuilder

--- The mark a view toggle draws, and the style of the box it is drawn in: one per theme and view.
---@class beat.LibraryViewMark
---@field inner number
---@field colour string
---@field mark wonderland.StyleBuilder
---@field paint fun(canvas: wonderland.Canvas)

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
---@field top number?
---@field firstPad wonderland.StyleBuilder
---@field rowHeight number?
---@field gap number?
---@field gridRow wonderland.StyleBuilder
---@field bottomPadHeight number?
---@field bottomPad wonderland.StyleBuilder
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

---@type beat.PageSurface
local libraryPage = {}

local SORT_LABELS = {
	title = "Title",
	artist = "Artist",
	year = "Year",
	recent = "Recently added",
	modified = "File modified"
}

-- The messages the header's controls send, made once rather than once per frame.
local TOGGLE_VIEW = { type = "toggleView" }
local OPEN_SORT = { type = "open", overlay = "sort_menu" }

-- The mark's draw, made where the theme it is for is built rather than in the view: a closure
-- declared in the view's own block closes its upvalues every frame, which is a block the trace
-- compiler leaves the frame for, and a frame that draws the button then runs interpreted.
---@param grid boolean
---@param inner number
---@param colour string
---@param gap number
---@return fun(canvas: wonderland.Canvas)
local function markPaint(grid, inner, colour, gap)
	return function(canvas)
		if grid then
			local tile = math.floor((canvas.width - gap) / 2)
			for at = 0, 3 do
				canvas:rect((at % 2) * (tile + gap), math.floor(at / 2) * (tile + gap), tile, tile, colour, math.max(1, math.floor(tile * 0.25)))
			end
		else
			local line = math.max(2, math.floor(inner * 0.14))
			local step = math.floor((canvas.height - line) / 2)
			for at = 0, 2 do
				local y = at * step
				canvas:rect(0, y, line, line, colour, line / 2)
				canvas:rect(line + gap, y, canvas.width - line - gap, line, colour, line / 2)
			end
		end
	end
end

--- The view the shelf would switch to, drawn rather than taken from the icon face: the face has
--- no grid, and a list from it next to a drawn grid would not match it in weight.
---@param app beat.App
---@param ctx beat.ui.Context
---@param size number
---@param grid boolean # Four tiles; otherwise three rows
local function viewButton(app, ctx, size, grid)
	local theme = app.services.appearance.theme
	local colour = theme:color("muted")
	local inner = math.max(12, math.floor(size * 0.5 + 0.5))

	-- The mark is a style and the function that draws it, both the same for every frame of a
	-- theme at this size: kept rather than made again on every scroll step.
	local kept = styles.of(theme, "libraryViewMark", grid and 1 or 0) --[[@as beat.LibraryViewMark]]
	if kept.inner ~= inner or kept.colour ~= colour then
		local mark = sty():size(inner, inner)
		local gap = math.max(2, math.floor(inner * 0.16))
		kept.inner, kept.colour, kept.mark = inner, colour, mark
		kept.paint = markPaint(grid, inner, colour, gap)
	end

	return ui.iconButton(ctx, {
		size = size,
		onClick = TOGGLE_VIEW,
		content = div():style(kept.mark):canvas(kept.paint),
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
		text("Library"):style(s.titleStyle),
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
		viewButton(s.app, s.ctx, s.viewWidth, s.list)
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
	end
	return false
end

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
function libraryPage.view(app, page, window)
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local library = app.services.library.current
	if library == nil then
		return libraryEmpty.view(app, ctx)
	end
	local albums = app.services.library:sorted(app.services.settings.values.sort)
	if #albums == 0 then
		return libraryEmpty.view(app, ctx)
	end
	local content = metrics.contentWidth(app, window.width)
	local mobile = metrics.mobile(app, window.width)

	local list = app.services.settings.values.view == "list"
	local columns = metrics.gridColumns(app, content)
	local gap = theme:space(16)
	local cardWidth = math.max(120, math.floor((content - gap * (columns - 1)) / columns))

	-- Below this the title and the controls cannot sit on one line without one covering the
	-- other, so the controls move under the title and the header grows by a row.
	local stacked = metrics.units(app, content) < 480
	local headerHeight = stacked ? (theme:px(104)) : (theme:px(58))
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
		titleStyle = theme:s():wrel(1.0):text(theme:type("xxl")):weight("bold"):fg(theme:color("text")):ellipsis()
		textStyles.title = titleStyle
	end
	local summaryStyle = textStyles.summary --[[@as wonderland.StyleBuilder]]
	if summaryStyle == nil then
		summaryStyle = theme:s():wrel(1.0):text(theme:type("sm")):fg(theme:color("muted")):ellipsis()
		textStyles.summary = summaryStyle
	end
	local summary = styles.of(theme, "librarySummary") --[[@as beat.LibrarySummary]]
	if summary.albums ~= #albums or summary.tracks ~= #library.tracks then
		summary.albums, summary.tracks = #albums, #library.tracks
		summary.text = format.count(#albums, "album") .. ", " .. format.count(#library.tracks, "track")
	end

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

	local sort = app.services.settings.values.sort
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
		or version.sort ~= view.sort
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
			sort = view.sort,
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
	headerBuild.summaryText, headerBuild.labelText = assert(summary.text), label.text
	headerBuild.sortWidth, headerBuild.viewWidth, headerBuild.list = sortWidth, viewWidth, list
	local header = memo("library.header", version, buildHeader)

	local cardHeight = albumCard.height(app, cardWidth)
	local rowHeight = list ? (theme:px(64)) : cardHeight + (theme:space(12))
	local totalRows = list and #albums or math.ceil(#albums / columns)
	local contentHeight = headerHeight + theme:space(18) + totalRows * rowHeight
	local viewport = metrics.viewportHeight(app, window.width, window.height)
	app.services.scroll:setLimit(app:pageKey(), metrics.pageScrollLimit(app, window, contentHeight))
	local scroll = app.services.scroll:offset(app:pageKey())
	local listStart = headerHeight + theme:space(18)
	local first, last, top = app.services.scroll.slices(
		#albums,
		list ? 1 : columns,
		rowHeight,
		math.max(0, scroll - listStart),
		viewport
	)
	local children = {}

	-- The padding above and below the drawn rows and the boxes around them depend on the slice and
	-- the content, which are the same for a run of scroll frames: kept rather than made again.
	local frameStyles = styles.of(theme, "libraryFrame") --[[@as beat.LibraryFrameStyles]]
	if top > 0 then
		if frameStyles.top ~= top then
			frameStyles.top = top
			frameStyles.firstPad = sty():h(top)
		end
		children[#children + 1] = div():style(frameStyles.firstPad)
	end

	if list then
		local s = styles.of(theme, mobile and "libraryRowsMobile" or "libraryRows", content) --[[@as beat.LibraryRowStyles]]
		if s.row == nil then
			local function row()
				return sty():row():w(content):h(rowHeight):gap(theme:px(14)):align("center"):radius(theme:radius("sm"))
			end
			s.row = row()
			s.rowHover = row():bg(theme:color("hover"))
			s.coverSize = theme:px(48)
			s.coverRadius = theme:radius("sm")
			-- As tall as the cover and laid from its top, so the title starts level with the
			-- picture's top edge rather than with the row's.
			-- What is left beside the cover, the two columns after the names and the gaps between them.
			local countWidth, durationWidth = theme:px(82), theme:px(78)
			local taken = s.coverSize + theme:px(14) * (mobile and 1 or 3) + (mobile and 0 or countWidth + durationWidth)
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
					:style(s.row)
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
				children[#children + 1] = row
			end
		end
	else
		if frameStyles.rowHeight ~= rowHeight or frameStyles.gap ~= gap then
			frameStyles.rowHeight, frameStyles.gap = rowHeight, gap
			frameStyles.gridRow = sty():row():wrel(1.0):h(rowHeight):gap(gap)
		end
		local gridRow = frameStyles.gridRow
		local row = {}
		for at = first, last do
			local album = albums[at]
			if album ~= nil then
				row[#row + 1] = albumCard.view(app, album, cardWidth, ctx)
				if #row == columns or at == last then
					children[#children + 1] = div():style(gridRow):children(row)
					row = {}
				end
			end
		end
	end

	local usedRows = last - first + 1
	local bottomPad = math.max(0, (totalRows - (first - 1) - usedRows) * rowHeight)
	if bottomPad > 0 then
		if frameStyles.bottomPadHeight ~= bottomPad then
			frameStyles.bottomPadHeight = bottomPad
			frameStyles.bottomPad = sty():h(bottomPad)
		end
		children[#children + 1] = div():style(frameStyles.bottomPad)
	end

	local columnHeight = totalRows * rowHeight
	if frameStyles.columnHeight ~= columnHeight then
		frameStyles.columnHeight = columnHeight
		frameStyles.column = sty():column():wrel(1.0):h(columnHeight):gap(0)
	end
	if frameStyles.contentHeight ~= contentHeight then
		frameStyles.contentHeight = contentHeight
		frameStyles.content = sty():column():wrel(1.0):h(contentHeight):gap(theme:space(18))
	end

	return div()
		:style(frameStyles.content)
		:children(header, div():style(frameStyles.column):children(children))
end

return libraryPage
