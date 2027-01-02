-- Search is one field over artists, albums and tracks; with nothing typed it shows what was just
-- added, narrowed by whichever tags are selected.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local albumCard = require("beat.app.components.album_card")
local cover = require("beat.app.components.cover")
local tagPills = require("beat.app.components.tag_pills")
local trackRow = require("beat.app.components.track_row")
local collectionParts = require("beat.app.components.collection_parts")
local metrics = require("beat.app.components.helpers.metrics")
local styles = require("beat.app.components.helpers.styles")
local searchField = require("beat.app.components.search_field")
local measure = require("beat.app.components.helpers.measure")
local format = require("beat.app.components.helpers.format")
local names = require("beat.music.names")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
-- Nothing, with the gap of the column on both sides.
local APART = sty():wrel(1.0):h(0)

--- The messages and props a result's row is built from, kept per track and per result list: the
--- page is built again on every scroll step, and a row is the same row until the search changes.
---@class beat.pages.SearchTrackProps: beat.components.TrackRowProps
---@field ids number[]
---@type table<beat.Track, beat.pages.SearchTrackProps>
local trackRows = setmetatable({}, { __mode = "k" })

---@type { tracks: beat.Track[], ids: number[] }?
local idsCache

---@class beat.pages.SearchPad
---@field height number?
---@field style wonderland.StyleBuilder?

---@class beat.pages.SearchPads
---@field albumTop beat.pages.SearchPad
---@field albumBottom beat.pages.SearchPad
---@field artistTop beat.pages.SearchPad
---@field artistBottom beat.pages.SearchPad
---@field trackTop beat.pages.SearchPad
---@field trackBottom beat.pages.SearchPad

-- The padding boxes that stand in for off-screen rows of each result list: a scroll step rebuilds
-- the page, and the slice's padding is the same for every frame that stays within the slice.
---@type table<beat.Theme, beat.pages.SearchPads>
local resultPads = setmetatable({}, { __mode = "k" })

---@param theme beat.Theme
---@return beat.pages.SearchPads
local function padsFor(theme)
	local kept = resultPads[theme]
	if kept == nil then
		kept = {
			albumTop = {},
			albumBottom = {},
			artistTop = {},
			artistBottom = {},
			trackTop = {},
			trackBottom = {}
		}
		resultPads[theme] = kept
	end
	return kept
end

---@param pad beat.pages.SearchPad
---@param height number
---@return wonderland.StyleBuilder
local function padStyle(pad, height)
	if pad.height ~= height then
		pad.height = height
		pad.style = sty():h(height)
	end
	return assert(pad.style)
end

-- The words a result count becomes, kept by the count: the page is built again on every frame it
-- is scrolled, and "3 results found" does not change between them.
---@type table<number, string>
local foundTexts = {}

-- What a tag pill and an artist row send, made once per tag and per artist: a result list is
-- built again on every frame, and the message names the thing rather than the frame.
---@type table<beat.Tag, table>
local tagActions = setmetatable({}, { __mode = "k" })
---@type table<beat.Artist, table>
local artistActions = setmetatable({}, { __mode = "k" })

---@param tag beat.Tag
---@return table
local function tagAction(tag)
	local known = tagActions[tag]
	if known == nil then
		known = { type = "toggleTagFilter", id = tag.id }
		tagActions[tag] = known
	end
	return known
end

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

-- The props an artist result's cover is built from, written again for each row.
local artistCoverProps = {}

-- The section headings' props, written again for each heading: the component reads them and keeps
-- nothing, so one table serves every heading of the page.
---@type beat.ui.SectionProps
local sectionProps = { title = "" }
---@type beat.NavigateMessage
local SEE_ALL_ALBUMS = { type = "navigate", page = { kind = "searchAll", category = "albums" } }
---@type beat.NavigateMessage
local SEE_ALL_ARTISTS = { type = "navigate", page = { kind = "searchAll", category = "artists" } }
---@type beat.NavigateMessage
local SEE_ALL_TRACKS = { type = "navigate", page = { kind = "searchAll", category = "tracks" } }

--- The title and the line under it, which never change with the frame.
---@class beat.pages.SearchIntroStyles
---@field title wonderland.StyleBuilder
---@field copy wonderland.StyleBuilder

---@param ctx beat.ui.Context
---@return beat.pages.SearchIntroStyles
local function introStyles(ctx)
	return {
		title = ctx:s("heading"):text(ctx:type("xxl")):weight("bold"):fg(ctx:color("text")),
		copy = ctx:s():text(ctx:type("sm")):fg(ctx:color("muted"))
	}
end

--- An artist result's row, kept for the theme: the same box, hover and words for every frame.
---@class beat.pages.SearchArtistStyles
---@field row wonderland.StyleBuilder
---@field hover wonderland.StyleBuilder
---@field art wonderland.StyleBuilder
---@field name wonderland.StyleBuilder

---@param ctx beat.ui.Context
---@param radius number
---@return beat.pages.SearchArtistStyles
local function artistStyles(ctx, radius)
	local theme = ctx.theme
	local size = math.min(theme:px(44), theme:space(56) - theme:px(6))
	return {
		row = wonderland.sty():row():h(theme:space(56)):gap(theme:px(12)):align("center"):radius(theme:radius("sm", "rows")),
		hover = wonderland.sty()
			:row():h(theme:space(56)):gap(theme:px(12)):align("center"):radius(theme:radius("sm", "rows")):bg(theme:color("hover")),
		art = wonderland.sty():size(size, size):radius(radius):bg(theme:color("elevated")),
		name = theme:s():text(theme:type("base")):weight("semibold"):fg(theme:color("text"))
	}
end

-- The headings that never change.
local RECENTLY_ADDED = { title = "Recently added" }
local ARTISTS_HEADING = { title = "Artists" }

---@class beat.pages.SearchFilterStyles
---@field label wonderland.StyleBuilder
---@field actions wonderland.StyleBuilder
---@field head wonderland.StyleBuilder
---@field allActive wonderland.StyleBuilder
---@field allIdle wonderland.StyleBuilder
---@field anyActive wonderland.StyleBuilder
---@field anyIdle wonderland.StyleBuilder
---@field clear wonderland.StyleBuilder
---@field allMessage table
---@field anyMessage table
---@field clearMessage table

---@class beat.SearchPageState: beat.PageState
---@field keepsIndex boolean? # Whether this page told the search service to keep its index

---@type beat.PageSurface
local searchPage = {}

---@return beat.Route
function searchPage.restore() return { kind = "search" } end

--- A phone opens this page with its own field in the keyboard's way: the top bar has no field
--- there, and a search screen that waits for a tap before taking a letter is a screen that asks
--- twice. Opening it from a tab starts a new search, so the last one's words go with the page
--- that showed them. A back from an album returns the page the history kept, which is the same
--- search and never comes through here.
---@param app beat.App
---@return beat.SearchPageState
function searchPage.new(app)
	local search = app.services.search
	search:keepIndex()
	local window = app.window
	if window ~= nil and metrics.mobile(app, window.width) then
		search:clear()
		app:focusField("pageSearch", 0)
	end
	return { keepsIndex = true }
end

--- Leaving drops the folded search text: it is kept for the screen that reads it, not for the rest
--- of the app.
---@param app beat.App
---@param page beat.PageInstance<beat.SearchPageState>
function searchPage.leave(app, page)
	page.state.keepsIndex = false
	app.services.search:releaseIndex()
end

---@param app beat.App
---@param page beat.PageInstance
---@param message beat.AnyMessage
function searchPage.update(app, page, message)
	local search = app.services.search

	-- A tap on the field's clear mark is a press on the mark rather than in the field, and the
	-- keyboard follows the field: it is put back where the typing was.
	if message.type == "clearPageSearch" then
		search:clear()
		app:focusField("pageSearch", 0)
		app:refresh()
		return true
	end

	-- The Search tab on the page already showing has no route to take: the tab asks for the field
	-- it would have brought up, and the caret goes back to the end of what was typed.
	if message.type == "focusPageSearch" then
		app:focusField("pageSearch", #search.query)
		return true
	end

	-- Escape clears what was typed before it leaves the page. The field belongs to the search
	-- service; the page only decides that Escape means the field first.
	if message.type == "escape" and search.query ~= "" then
		search:clear()
		app:refresh()
		return true
	end
	return false
end

--- The tag filters under search. Selecting more than one narrows to tracks that have all of
--- them; the Playlists page has the same idea as a saved smart playlist.
---@param app beat.App
---@param width number
---@return wonderland.Element?
---@return number
local function searchTagFilter(app, width)
	local tags = app.services.collections.taxonomy:visibleTags()
	if #tags == 0 then return nil, 0 end
	local theme = app.services.appearance.theme
	local search = app.services.search
	local units = metrics.units(app, width)
	local columns = units >= 900 ? 6 : units >= 600 and 4 or 3
	local pills = tagPills.view(
		app,
		{
			tags = tags,
			selected = search.tagFilter,
			action = tagAction,
			width = width,
			columns = columns
		}
	)
	if pills == nil then return nil, 0 end

	-- The words over the pills and the boxes they sit in do not change between frames: they are
	-- kept with the theme rather than made again on every scroll step.
	local filterStyles = styles.of(theme, "searchFilter") --[[@as beat.pages.SearchFilterStyles]]
	if filterStyles.label == nil then
		filterStyles.label = theme:s():wrel(1.0):text(theme:type("base")):weight("bold"):fg(theme:color("text"))
		filterStyles.actions = sty():row():w(theme:px(120)):gap(theme:px(8)):align("center"):justify("end")
		filterStyles.head = sty():row():wrel(1.0):h(theme:px(24)):justify("space-between"):align("center")
		filterStyles.allActive = theme:s():text(theme:type("xs")):weight("semibold"):fg(theme:color("accent"))
		filterStyles.allIdle = theme:s():text(theme:type("xs")):weight("semibold"):fg(theme:color("muted"))
		filterStyles.anyActive = filterStyles.allActive
		filterStyles.anyIdle = filterStyles.allIdle
		filterStyles.clear = theme:s():text(theme:type("xs")):weight("semibold"):fg(theme:color("accent"))
		filterStyles.allMessage = { type = "tagFilterMatch", value = "all" }
		filterStyles.anyMessage = { type = "tagFilterMatch", value = "any" }
		filterStyles.clearMessage = { type = "clearTagFilter" }
	end

	local headerActions = {}
	if next(search.tagFilter) ~= nil then
		headerActions[#headerActions + 1] = text("All")
			:style(search.match == "all" and filterStyles.allActive or filterStyles.allIdle)
			:onClick(filterStyles.allMessage)
		headerActions[#headerActions + 1] = text("Any")
			:style(search.match == "any" and filterStyles.anyActive or filterStyles.anyIdle)
			:onClick(filterStyles.anyMessage)
		headerActions[#headerActions + 1] = text("Clear"):style(filterStyles.clear):onClick(filterStyles.clearMessage)
	end

	local rows = math.ceil(#tags / columns)
	local height = theme:px(24) + theme:px(8) + rows * theme:px(28) + math.max(0, rows - 1) * theme:px(8) + theme:px(4)
	local boxSlot = styles.of(theme, "searchFilterBox", height) --[[@as { style: wonderland.StyleBuilder? }]]
	local box = boxSlot.style
	if box == nil then
		box = sty():column():wrel(1.0):h(height):gap(theme:px(8))
		boxSlot.style = box
	end
	return div()
		:style(assert(box))
		:children(
			div():style(filterStyles.head):children(
				text("Filter by tag"):style(filterStyles.label),
				div():style(filterStyles.actions):children(headerActions)
			),
			pills
		), height
end

-- The phone's field: a thumb-sized pill with text read at arm's length.
local MOBILE_FIELD_HEIGHT = 48

--- How tall the pinned field is on this window: a phone's field, or none where the top bar has it.
---@param app beat.App
---@param window wonderland.RenderWindow
---@return number
local function pinnedHeight(app, window)
	local ctx = app:ui(window)
	if not ctx.mobile or app.services.library.current == nil then return 0 end
	return ctx:px(MOBILE_FIELD_HEIGHT)
end

-- The pinned field's props, written again each frame: the field reads them and keeps nothing.
---@type beat.components.SearchFieldProps
local fieldProps = {
	name = "pageSearch",
	value = "",
	width = 0,
	height = 0,
	placeholder = "Artists, albums and tracks",
	clearMessage = { type = "clearPageSearch" }
}

--- On a phone the field is this page's, not the top bar's, and it stays at the top while the
--- results scroll under it. A desktop keeps the one in the top bar, which is already fixed.
---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@return wonderland.Element?
---@return number
function searchPage.header(app, page, window)
	local height = pinnedHeight(app, window)
	if height == 0 then return nil, 0 end
	fieldProps.button = app.registry:searchButton()
	fieldProps.value, fieldProps.width, fieldProps.height = app.services.search.query, metrics.contentWidth(app, window.width), height
	return searchField.view(app:ui(window), fieldProps), height
end

--- What a search that found nothing shows: a magnifier in a soft disc, what was looked for, and
--- the one way out. Every line is its own width and centred on the column, so short copy sits in
--- the middle rather than at the left of a fixed-width box.
---@param app beat.App
---@param ctx beat.ui.Context
---@param query string
---@param width number
---@return wonderland.Element
---@return number
local function noResults(app, ctx, query, width)
	local theme = app.services.appearance.theme
	local disc = theme:px(72)
	local titleSize = theme:type("lg")
	local copySize = theme:type("sm")
	local buttonHeight = theme:px(40)
	local height = theme:px(32) + disc + theme:px(18) + math.floor(titleSize * 1.3) + theme:px(6)
		+ math.floor(copySize * 1.4) + theme:px(20) + buttonHeight

	local function centred(element, lineHeight)
		return div():style(sty():row():wrel(1.0):h(lineHeight):justify("center"):align("center")):children({ element })
	end

	-- The query is the part of the title that can be any length: past the column it is cut, and
	-- only then given a width, so a title that fits is its own width and stays centred.
	local titleStyle = theme:s():text(titleSize):weight("bold"):fg(theme:color("text"))
	local title = "No results for “" .. query .. "”"
	local room = math.floor(width * 0.9)
	if (measure.width(app, title, titleStyle) or 0) > room then titleStyle = titleStyle:w(room):ellipsis() end

	return div()
		:style(sty():column():wrel(1.0):h(height):pad(theme:px(32), 0, 0, 0):align("center"))
		:children(
			{
				centred(
					div()
						:style(sty():size(disc, disc):radius(theme:radius("circle")):bg(theme:color("accent", 0.12)):align("center"):justify("center"))
						:children(ui.icon(ctx, { name = "search", size = theme:px(30), colour = theme:color("accent") })),
					disc
				),
				div():style(sty():h(theme:px(18))),
				centred(
					text(title):style(titleStyle),
					math.floor(titleSize * 1.3)
				),
				div():style(sty():h(theme:px(6))),
				centred(
					text("Check the spelling, or try fewer words."):style(theme:s():text(copySize):fg(theme:color("muted"))),
					math.floor(copySize * 1.4)
				),
				div():style(sty():h(theme:px(20))),
				centred(
					ui.button(ctx, { label = "Clear search", onClick = { type = "clearSearch" }, height = buttonHeight, width = theme:px(140) }),
					buttonHeight
				)
			}
		), height
end

--- Says how far the page scrolls. A function of its own rather than one declared in the view: a
--- closure made on every frame is a table the frame makes and a trace the compiler leaves.
---@param app beat.App
---@param window wonderland.RenderWindow
---@param pinned number # The pinned header's height, 0 without one
---@param contentHeight number
local function setScrollLimit(app, window, pinned, contentHeight)
	-- The top margin is part of the header's box, and the body under it has none of its own.
	local headerRoom = pinned > 0 and metrics.headerBox(app, pinned) - app.services.appearance.theme:space(20) or 0
	app.services.scroll:setLimit(app.navigator:key(), metrics.pageScrollLimit(app, window, contentHeight + headerRoom))
end

---@param app beat.App
---@param page beat.PageInstance<beat.SearchPageState>
---@param window wonderland.RenderWindow
function searchPage.view(app, page, window)
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local search = app.services.search
	-- A page restored from history comes back without `new`: the search screen is showing again,
	-- so the index it needs is built for the next query just as on a fresh open.
	if not page.state.keepsIndex then
		page.state.keepsIndex = true
		search:keepIndex()
	end
	local library = app.services.library.current
	if library == nil then
		return ui.emptyState(
			ctx,
			{
				title = "Search your library",
				copy = "Choose a folder first.",
				actionLabel = "Choose a folder",
				action = { type = "chooseFolder" }
			}
		)
	end

	local content = metrics.contentWidth(app, window.width)
	local filter, filterHeight = searchTagFilter(app, content)
	local columns = metrics.gridColumns(app, content)
	local gap = theme:space(16)
	local cardWidth = math.max(120, math.floor((content - gap * (columns - 1)) / columns))
	local cardHeight = albumCard.height(app, cardWidth)
	-- The phone's field is the pinned header's (see `searchPage.header`), so it is not part of what
	-- scrolls: the header's box comes out of the body's room, which is the same as asking the
	-- helper for that much more content. It is added to the height rather than to the answer
	-- because the helper clamps at zero, and a short page should not gain scroll from its header.
	local pinned = pinnedHeight(app, window)

	if search.query == "" then
		local recent = library:recentlyAdded(columns)
		local filterIds = search:filterIds()
		if #filterIds > 0 then
			local taxonomy = app.services.collections.taxonomy
			---@type beat.Album[]
			local matching = {}
			for _, album in ipairs(recent) do
				local keep = false
				for _, track in ipairs(album.tracks) do
					if taxonomy:matches(names.trackKey(track), filterIds, search.match) then
						keep = true
						break
					end
				end
				if keep then matching[#matching + 1] = album end
			end
			recent = matching
		end
		local cards = {}
		for _, album in ipairs(recent) do
			---@cast album beat.Album
			cards[#cards + 1] = albumCard.view(app, album, cardWidth, ctx)
		end
		local intro = styles.of(theme, "searchIntro", 0) --[[@as beat.pages.SearchIntroStyles]]
		if intro.title == nil then
			local built = introStyles(ctx)
			intro.title, intro.copy = built.title, built.copy
		end
		local shelf = styles.of(theme, "searchShelf", cardHeight) --[[@as { style: wonderland.StyleBuilder? }]]
		local shelfStyle = shelf.style
		if shelfStyle == nil then
			shelfStyle = sty():row():wrel(1.0):h(cardHeight):gap(gap)
			shelf.style = shelfStyle
		end
		local children = {
			text("Search your library"):style(intro.title),
			text("Artists, albums and tracks are all one field."):style(intro.copy),
			div():style(APART),
			ui.section(ctx, RECENTLY_ADDED),
			div():style(assert(shelfStyle)):children(cards)
		}

		local idleHeight = cardHeight + gap + theme:px(150)
		setScrollLimit(app, window, pinned, idleHeight)
		local column = styles.of(theme, "searchColumn", idleHeight) --[[@as { style: wonderland.StyleBuilder?, gap: number? }]]
		local columnStyle = column.style
		if columnStyle == nil or column.gap ~= gap then
			column.gap = gap
			columnStyle = sty():column():wrel(1.0):h(idleHeight):gap(gap)
			column.style = columnStyle
		end
		return div():style(assert(columnStyle)):children(children)
	end

	local albums, artists, tracks = search:results()
	local albumLimit = math.min(#albums, columns * 2)
	local artistLimit = math.min(#artists, 10)
	local trackLimit = math.min(#tracks, 100)
	-- The phone's rows are the collection table's taller two-line rows, so the page's own content
	-- is that much taller too.
	local trackRowHeight = metrics.trackRowHeight(theme, ctx.mobile)
	local artistRowHeight = theme:space(56)
	local albumRows = math.ceil(albumLimit / columns)
	local rowGap = theme:space(16)
	local sectionGap = theme:space(16)
	local columnGap = theme:space(16)
	local sectionHeight = theme:px(24)
	local countHeight = theme:px(18)
	local height = countHeight + filterHeight
	if albumLimit > 0 then
		height = height + sectionGap + sectionHeight + sectionGap + albumRows * cardHeight + math.max(0, albumRows - 1) * rowGap
	end
	if artistLimit > 0 then
		height = height + sectionGap + sectionHeight + sectionGap + artistLimit * artistRowHeight + (artistLimit - 1) * columnGap
	end
	if trackLimit > 0 then
		height = height + sectionGap + sectionHeight + sectionGap + trackLimit * trackRowHeight + (trackLimit - 1) * columnGap
	end

	local total = #albums + #artists + #tracks
	local found = total > 0

	-- Where the first row of each result list sits in the page's own content. The section
	-- headings and rows are all direct children of the column, separated by `columnGap`, so a
	-- padding box between two of them has to leave room for the two gaps it replaces as well.
	local cursor = countHeight
	if filter ~= nil then cursor = cursor + columnGap + filterHeight end
	local albumRowTop = 0
	if albumLimit > 0 then
		cursor = cursor + columnGap + sectionHeight
		albumRowTop = cursor + columnGap
		cursor = albumRowTop + albumRows * cardHeight + math.max(0, albumRows - 1) * rowGap
	end
	local artistRowTop = 0
	if artistLimit > 0 then
		cursor = cursor + columnGap + sectionHeight
		artistRowTop = cursor + columnGap
		cursor = artistRowTop + artistLimit * artistRowHeight + math.max(0, artistLimit - 1) * columnGap
	end
	local trackRowTop = 0
	if trackLimit > 0 then
		cursor = cursor + columnGap + sectionHeight
		trackRowTop = cursor + columnGap
	end

	-- A row of a list is as far from the next as the column's gap puts it.
	local viewport = metrics.viewportHeight(app, window.width, window.height)
	local scroll = app.services.scroll:offset(app.navigator:key())
	local albumFirst, albumLast, albumTop = app.services.scroll.slices(
		albumRows,
		1,
		cardHeight + columnGap,
		math.max(0, scroll - albumRowTop),
		viewport
	)
	local artistFirst, artistLast, artistTop = app.services.scroll.slices(
		artistLimit,
		1,
		artistRowHeight + columnGap,
		math.max(0, scroll - artistRowTop),
		viewport
	)
	local trackFirst, trackLast, trackTop = app.services.scroll.slices(
		trackLimit,
		1,
		trackRowHeight + columnGap,
		math.max(0, scroll - trackRowTop),
		viewport
	)

	local current = app.services.playback:current()
	local playing = app.services.playback.player:isPlaying()
	local loading = app.services.playback:isLoading()
	local pads = padsFor(theme)
	local children = {}
	if found then
		-- The field already says what was searched for; this says how much it found.
		local foundText = foundTexts[total]
		if foundText == nil then
			foundText = format.count(total, "result") .. " found"
			foundTexts[total] = foundText
		end
		local foundStyle = styles.of(theme, "searchFoundText").style
		if foundStyle == nil then
			foundStyle = theme:s():wrel(1.0):h(countHeight):text(theme:type("sm")):fg(theme:color("muted")):ellipsis()
			styles.of(theme, "searchFoundText").style = foundStyle
		end
		children[#children + 1] = text(foundText):style(foundStyle)
	end
	if filter ~= nil then children[#children + 1] = filter end

	if albumLimit > 0 then
		sectionProps.title, sectionProps.action = "Albums", nil
		if #albums > albumLimit then
			sectionProps.action = SEE_ALL_ALBUMS
		end
		children[#children + 1] = ui.section(ctx, sectionProps)
		local shelf = styles.of(theme, "searchShelf", cardHeight) --[[@as { style: wonderland.StyleBuilder? }]]
		local shelfStyle = shelf.style
		if shelfStyle == nil then
			shelfStyle = sty():row():wrel(1.0):h(cardHeight):gap(gap)
			shelf.style = shelfStyle
		end
		if albumFirst > 1 then
			local padHeight = albumTop - columnGap
			children[#children + 1] = div():style(padStyle(pads.albumTop, padHeight))
		end
		for rowAt = albumFirst, albumLast do
			local row = {}
			for columnAt = 1, columns do
				local at = (rowAt - 1) * columns + columnAt
				local album = albums[at]
				if album ~= nil and at <= albumLimit then
					row[#row + 1] = albumCard.view(app, album, cardWidth, ctx)
				end
			end
			children[#children + 1] = div():style(assert(shelfStyle)):children(row)
		end
		local hiddenAlbums = albumRows - albumLast
		if hiddenAlbums > 0 then
			local padHeight = hiddenAlbums * cardHeight + (hiddenAlbums - 1) * columnGap
			children[#children + 1] = div():style(padStyle(pads.albumBottom, padHeight))
		end
	end

	if artistLimit > 0 then
		sectionProps.title, sectionProps.action = "Artists", nil
		if #artists > artistLimit then
			sectionProps.action = SEE_ALL_ARTISTS
		end
		children[#children + 1] = ui.section(ctx, sectionProps)
		local artistBox = styles.of(theme, "searchArtist", 0) --[[@as beat.pages.SearchArtistStyles]]
		if artistBox.row == nil then
			local built = artistStyles(ctx, theme:artistRadius("sm"))
			artistBox.row, artistBox.hover, artistBox.art, artistBox.name = built.row, built.hover, built.art, built.name
		end
		if artistFirst > 1 then
			local padHeight = artistTop - columnGap
			children[#children + 1] = div():style(padStyle(pads.artistTop, padHeight))
		end
		for at = artistFirst, artistLast do
			local artist = artists[at]
			if artist ~= nil then
				local top = app.services.artistPictures:of(artist)
				local art
				if top ~= nil then
					artistCoverProps.album, artistCoverProps.size, artistCoverProps.radius = top, math.min(theme:px(44), artistRowHeight - theme:px(6)), theme:artistRadius("sm")
					art = cover.view(app, artistCoverProps --[[@as beat.components.CoverProps]])
				else
					art = div():style(artistBox.art)
				end
				children[#children + 1] = div()
					:style(artistBox.row)
					:hover(artistBox.hover)
					:onClick(artistAction(artist)):onContextMenu(artistMenu(artist))
					:children(art, text(artist.name):style(artistBox.name))
			end
		end
		local hiddenArtists = artistLimit - artistLast
		if hiddenArtists > 0 then
			local padHeight = hiddenArtists * artistRowHeight + (hiddenArtists - 1) * columnGap
			children[#children + 1] = div():style(padStyle(pads.artistBottom, padHeight))
		end
	end

	if trackLimit > 0 then
		sectionProps.title, sectionProps.action = "Tracks", nil
		if #tracks > trackLimit then
			sectionProps.action = SEE_ALL_TRACKS
		end
		children[#children + 1] = ui.section(ctx, sectionProps)
		local ids = idsCache
		if ids == nil or ids.tracks ~= tracks then
			local trackIds = {}
			for at, track in ipairs(tracks) do
				if at > trackLimit then break end
				trackIds[at] = track.id
			end
			ids = { tracks = tracks, ids = trackIds }
			idsCache = ids
		end
		if trackFirst > 1 then
			local padHeight = trackTop - columnGap
			children[#children + 1] = div():style(padStyle(pads.trackTop, padHeight))
		end
		for at = trackFirst, trackLast do
			local track = tracks[at]
			if track ~= nil then
				local props = trackRows[track]
				if props == nil or props.ids ~= ids.ids then
					props = {
						track = track,
						onClick = { type = "playTrack", trackId = track.id, trackIds = ids.ids },
						ids = ids.ids,
						index = at,
						current = current ~= nil and current.id == track.id,
						playing = playing
					}
					trackRows[track] = props
				end
				props.index = at
				props.current = current ~= nil and current.id == track.id
				props.playing = playing
				props.loading = props.current and loading
				props.width = content
				props.showAlbum = true
				props.showCover = true
				props.mobile = ctx.mobile
				props.ui = ctx
				children[#children + 1] = trackRow.view(app, props)
			end
		end
		local hiddenTracks = trackLimit - trackLast
		if hiddenTracks > 0 then
			local padHeight = hiddenTracks * trackRowHeight + (hiddenTracks - 1) * columnGap
			children[#children + 1] = div():style(padStyle(pads.trackBottom, padHeight))
		end
	end

	if not found then
		-- The empty state says what was searched for itself, so it takes the title's place.
		local empty, emptyHeight = noResults(app, ctx, search.query, content)
		height = height - countHeight + emptyHeight
		children[#children + 1] = empty
	end

	height = height + theme:space(24)
	setScrollLimit(app, window, pinned, height)
	local column = styles.of(theme, "searchColumn", height) --[[@as { style: wonderland.StyleBuilder?, gap: number? }]]
	local columnStyle = column.style
	if columnStyle == nil or column.gap ~= columnGap then
		column.gap = columnGap
		columnStyle = sty():column():wrel(1.0):h(height):gap(columnGap)
		column.style = columnStyle
	end
	return div():style(assert(columnStyle)):children(children)
end

-- What its parts are made of in this frame: everything that was found, or nothing while nothing is searched for.
local found ---@type { albums: beat.Album[], artists: beat.Artist[], tracks: beat.Track[] }?
local idle ---@type beat.Album[]
local trackProps = { tracks = {}, trackAction = function(track)
	local props = trackRows[track]
	local ids = idsCache
	if ids == nil or ids.tracks ~= assert(found).tracks then
		local list = {} ---@type number[]
		for at, one in ipairs(assert(found).tracks) do
			if at > 100 then break end
			list[at] = one.id
		end
		ids = { tracks = assert(found).tracks, ids = list }
		idsCache = ids
	end
	if props == nil or props.ids ~= ids.ids then
		props = { track = track, onClick = { type = "playTrack", trackId = track.id, trackIds = ids.ids }, ids = ids.ids, index = 1, current = false, playing = false }
		trackRows[track] = props
	end
	return props.onClick
end } --[[@as beat.components.CollectionProps]]

---@param app beat.App
---@param page beat.PageInstance<beat.SearchPageState>
---@param _window wonderland.RenderWindow
---@return boolean
function searchPage.prepare(app, page, _window)
	local search, library = app.services.search, app.services.library.current
	if library == nil then return false end
	if not page.state.keepsIndex then
		page.state.keepsIndex = true
		search:keepIndex()
	end
	if search.query == "" then
		found, idle = nil, library:recentlyAdded(24)
		return true
	end
	local albums, artists, tracks = search:results()
	found = { albums = albums, artists = artists, tracks = tracks }
	trackProps.tracks = tracks
	return true
end

---@return boolean
local function isFound() return found ~= nil and (found.albums[1] ~= nil or found.artists[1] ~= nil or found.tracks[1] ~= nil) end

searchPage.parts = {
	status = {
		label = "What was found",
		icon = "search",
		height = function(app, _, window, width)
			local theme = app.services.appearance.theme
			if found ~= nil and not isFound() then return select(2, noResults(app, app:ui(window), app.services.search.query, width)) end
			return theme:px(18)
		end,
		view = function(app, _, window, width)
			local theme = app.services.appearance.theme
			if found ~= nil and not isFound() then return (noResults(app, app:ui(window), app.services.search.query, width)) end
			local said = found ~= nil and format.count(#found.albums + #found.artists + #found.tracks, "result") .. " found" or "Search for artists, albums and tracks."
			return text(said):style(theme:s():w(width):h(theme:px(18)):text(theme:type("sm")):fg(theme:color("muted")):ellipsis())
		end
	},
	filter = {
		label = "Tags",
		icon = "edit",
		height = function(app, _, _, width) return select(2, searchTagFilter(app, width)) end,
		view = function(app, _, _, width) return (searchTagFilter(app, width)) end
	},
	albums = collectionParts.albums("Albums", function() return found ~= nil and found.albums or idle end, 2),
	artists = {
		label = "Artists",
		icon = "person",
		options = { "rows", "heading" },
		height = function(app, _, _, _, widget)
			local theme, count = app.services.appearance.theme, math.min(found ~= nil and #found.artists or 0, widget.rows or 10)
			return count > 0 and (widget.heading ~= false and theme:px(24) + theme:space(16) or 0) + count * theme:space(56) or 0
		end,
		view = function(app, _, window, width, widget)
			local theme, ctx = app.services.appearance.theme, app:ui(window)
			local rowHeight, head = theme:space(56), widget.heading ~= false and theme:px(24) + theme:space(16) or 0
			local column = div():style(sty():column():w(width))
			if head > 0 then column:children(div():style(sty():w(width):h(head)):children(ui.section(ctx, ARTISTS_HEADING))) end
			local look = artistStyles(ctx, theme:artistRadius("sm"))
			for at = 1, math.min(#assert(found).artists, widget.rows or 10) do
				local artist = assert(assert(found).artists[at])
				local album = app.services.artistPictures:of(artist)
				artistCoverProps.album, artistCoverProps.size, artistCoverProps.radius = album, math.min(theme:px(44), rowHeight - theme:px(6)), theme:artistRadius("sm")
				column:children(div():style(look.row):hover(look.hover):onClick(artistAction(artist)):onContextMenu(artistMenu(artist)):children(
					album ~= nil and cover.view(app, artistCoverProps --[[@as beat.components.CoverProps]]) or div():style(look.art), text(artist.name):style(look.name)
				))
			end
			return column
		end
	},
	tracks = collectionParts.tracks(function() return found ~= nil and found.tracks[1] ~= nil and trackProps or nil end, "Tracks", 100, "", { showAlbum = true, showCover = true })
}
searchPage.layout = { gap = 16, items = { { widget = "part", part = "status" }, { widget = "part", part = "filter" }, { widget = "part", part = "albums" }, { widget = "part", part = "artists" }, { widget = "part", part = "tracks" } } }

return searchPage
