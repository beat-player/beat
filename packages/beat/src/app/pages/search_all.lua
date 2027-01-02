-- Everything search found in one category, scrolled as a grid of albums or a list of artists or
-- tracks.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local format = require("beat.app.components.helpers.format")
local albumCard = require("beat.app.components.album_card")
local cover = require("beat.app.components.cover")
local tagPills = require("beat.app.components.tag_pills")
local trackRow = require("beat.app.components.track_row")
local metrics = require("beat.app.components.helpers.metrics")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local memo = wonderland.memo

---@type beat.PageSurface
local searchAll = {}

---@param app beat.App
---@param width number
---@return number
local function tagColumns(app, width)
	local units = metrics.units(app, width)
	return units >= 900 and 6 or (units >= 600 and 4 or 3)
end

---@param theme beat.Theme
---@param tagCount number
---@param columns number
---@return number
local function tagFilterHeight(theme, tagCount, columns)
	if tagCount == 0 then return 0 end
	local rows = math.ceil(tagCount / columns)
	return theme:px(18) + theme:px(8) + rows * theme:px(28) + math.max(0, rows - 1) * theme:px(8) + theme:px(4)
end

--- Two searches of different categories are different pages: they keep their own scroll.
---@param page beat.PageKey
function searchAll.key(page)
	return "searchAll:" .. (page.category or "")
end

---@param _app beat.App
---@param page beat.PageInstance
---@return beat.SavedPage
function searchAll.save(_app, page)
	return { kind = "searchAll", category = page.category }
end

---@param _app beat.App
---@param saved beat.SavedPageInput
---@return beat.Route?
function searchAll.restore(_app, saved)
	local category = saved.category
	if category ~= "albums" and category ~= "artists" and category ~= "tracks" then return nil end
	return { kind = "searchAll", category = category }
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
	local columns = tagColumns(app, width)
	local pills = tagPills.view(
		app,
		{
			tags = tags,
			selected = search.tagFilter,
			action = |tag| -> { type = "toggleTagFilter", id = tag.id },
			width = width,
			columns = columns
		}
	)
	if pills == nil then return nil, 0 end

	local headerActions = {}
	if next(search.tagFilter) ~= nil then
		headerActions[#headerActions + 1] = text("All")
			:style(
				theme:s()
					:text(theme:type("xs")):weight("semibold")
					:fg(search.match == "all" ? (theme:color("accent")) : (theme:color("muted")))
			):onClick({ type = "tagFilterMatch", value = "all" })
		headerActions[#headerActions + 1] = text("Any")
			:style(
				theme:s()
					:text(theme:type("xs")):weight("semibold")
					:fg(search.match == "any" ? (theme:color("accent")) : (theme:color("muted")))
			):onClick({ type = "tagFilterMatch", value = "any" })
		headerActions[#headerActions + 1] = text("Clear")
			:style(theme:s():text(theme:type("xs")):weight("semibold"):fg(theme:color("accent")))
			:onClick({ type = "clearTagFilter" })
	end
	local headerChildren = {
		text("Filter by tag"):style(theme:s():wrel(1.0):text(theme:type("base")):weight("bold"):fg(theme:color("text"))),
		div():style(sty():row():w(theme:px(120)):gap(theme:px(8)):align("center"):justify("end")):children(headerActions)
	}

	local height = tagFilterHeight(theme, #tags, columns)
	return div()
		:style(sty():column():wrel(1.0):h(height):gap(theme:px(8)))
		:children(
			{
				div():style(sty():row():wrel(1.0):h(theme:px(18)):justify("space-between"):align("center")):children(headerChildren),
				pills
			}
		), height
end

---@class beat.pages.SearchAllHeaderBuild
---@field app beat.App
---@field width number
---@field label string
---@field unit string
---@field count number
---@field query string
---@field headerHeight number
local headerBuild = {} --[[@as beat.pages.SearchAllHeaderBuild]]

---@class beat.pages.SearchAllHeaderVersion
---@field app beat.App
---@field theme beat.Theme
---@field mix number
---@field assets wonderland.Assets?
---@field width number
---@field category string?
---@field query string
---@field match string
---@field count number
---@field taxonomy beat.Taxonomy
---@field revision number
---@field tagCount number
---@field selectedCount number
---@field selected number[]
---@field headerHeight number
---@type beat.pages.SearchAllHeaderVersion?
local headerVersion
---@type number[]
local selectedScratch = {}

---@return wonderland.Element
local function buildSearchAllHeader()
	local s = headerBuild
	local app = s.app
	local theme = app.services.appearance.theme
	local filter = searchTagFilter(app, s.width)
	local countText = format.count(s.count, s.unit) .. " for \"" .. s.query .. "\""
	local headerChildren = {
		text(s.label):style(theme:s("heading"):text(theme:type("xxl")):weight("bold"):fg(theme:color("text"))),
		text(countText):style(theme:s():wrel(1.0):text(theme:type("sm")):fg(theme:color("muted")):ellipsis())
	}
	if filter ~= nil then headerChildren[#headerChildren + 1] = filter end
	return div():style(sty():column():wrel(1.0):h(s.headerHeight):gap(theme:px(4))):children(headerChildren)
end

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@param only "head"|"list"? # Nothing for the whole page
---@param own number? # How wide that is
---@param above number? # Where on the page it is
---@return wonderland.Element?
---@return number?
local function build(app, page, window, only, own, above)
	local category = page.category
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local mobile = ctx.mobile
	local search = app.services.search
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
	if search.query == "" then
		return ui.emptyState(ctx, { title = "Search your library", copy = "Artists, albums and tracks are all one field." })
	end

	local albums, artists, tracks = search:results()
	local items = category == "albums" and albums or category == "artists" and artists or tracks
	-- The track rows send the list with their click, so a tap queues every result from that row on
	-- rather than that one track alone.
	local trackIds = {}
	for _, track in ipairs(tracks) do
		trackIds[#trackIds + 1] = track.id
	end
	local width = own or metrics.contentWidth(app, window.width)
	local taxonomy = app.services.collections.taxonomy
	local tagCount, tagColumnCount = 0, tagColumns(app, width)
	local visibleTags = taxonomy.tags
	local selectedCount = 0
	for at = 1, #visibleTags do
		local tag = visibleTags[at]
		if not tag.hidden then
			tagCount += 1
			if search.tagFilter[tag.id] == true then
				selectedCount += 1
				selectedScratch[selectedCount] = tag.id
			end
		end
	end
	local filterHeight = tagFilterHeight(theme, tagCount, tagColumnCount)
	local gap = theme:space(16)
	local columns = metrics.gridColumns(app, width)
	local cardWidth = math.max(120, math.floor((width - gap * (columns - 1)) / columns))
	local cardHeight = albumCard.height(app, cardWidth)
	local headerHeight = theme:px(58) + filterHeight
	local listStart = headerHeight + gap + (filterHeight > 0 and gap or 0)
	local rowHeight, perRow
	local currentTrack = app.services.playback:current()
	local playing = app.services.playback.player:isPlaying()
	local loading = app.services.playback:isLoading()

	if category == "albums" then
		rowHeight = cardHeight + gap
		perRow = columns
	elseif category == "artists" then
		rowHeight = theme:space(64)
		perRow = 1
	else
		-- A phone's track rows are the collection table's taller ones, and each one is its own
		-- slice of the list, so the slice step is the row's height.
		rowHeight = (mobile or theme.compactLists) and metrics.trackRowHeight(theme, mobile) or theme:space(54)
		perRow = 1
	end

	local count = #items
	local totalRows = category == "albums" ? math.ceil(count / columns) : count
	local viewport = metrics.viewportHeight(app, window.width, window.height)
	local scroll = app.services.scroll:offset(app.navigator:key())
	local first, last, top = app.services.scroll.slices(
		count,
		perRow,
		rowHeight,
		math.max(0, scroll - (above or listStart)),
		viewport
	)
	---@cast first number
	---@cast last number
	---@cast top number

	local unit = category == "albums" and "album" or category == "artists" and "artist" or "track"
	local label = category == "albums" and "All albums" or category == "artists" and "All artists" or "All tracks"
	local version = headerVersion
	local mix = theme.mix
	local same = version ~= nil
		and version.app == app
		and version.theme == theme
		and version.mix == mix
		and version.assets == app.assets
		and version.width == width
		and version.category == category
		and version.query == search.query
		and version.match == search.match
		and version.count == count
		and version.taxonomy == taxonomy
		and version.revision == taxonomy.revision
		and version.tagCount == tagCount
		and version.selectedCount == selectedCount
		and version.headerHeight == headerHeight
	if same then
		local selected = version.selected
		for at = 1, selectedCount do
			if selected[at] ~= selectedScratch[at] then
				same = false
				break
			end
		end
	end
	if not same then
		local selected = {}
		for at = 1, selectedCount do selected[at] = selectedScratch[at] end
		version = {
			app = app,
			theme = theme,
			mix = mix,
			assets = app.assets,
			width = width,
			category = category,
			query = search.query,
			match = search.match,
			count = count,
			taxonomy = taxonomy,
			revision = taxonomy.revision,
			tagCount = tagCount,
			selectedCount = selectedCount,
			selected = selected,
			headerHeight = headerHeight
		}
		headerVersion = version
	end
	if only == "list" and count == 0 then return nil, 0 end
	headerBuild.app, headerBuild.width = app, width
	headerBuild.label, headerBuild.unit, headerBuild.count = label, unit, count
	headerBuild.query, headerBuild.headerHeight = search.query, headerHeight
	local header = memo("searchAll.header", version, buildSearchAllHeader)

	if only == "head" then return header, headerHeight end

	local list = {}
	if top > 0 then list[#list + 1] = div():style(sty():h(top)) end

	if category == "albums" then
		local row = {}
		for at = first, last do
			local album = albums[at]
			if album ~= nil then
				row[#row + 1] = albumCard.view(app, album, cardWidth, ctx)
			end
			if #row == columns or at == last then
				list[#list + 1] = div():style(sty():row():wrel(1.0):h(rowHeight):gap(gap)):children(row)
				row = {}
			end
		end
	elseif category == "artists" then
		for at = first, last do
			local artist = artists[at]
			if artist ~= nil then
				local album = app.services.artistPictures:of(artist)
				list[#list + 1] = div()
					:style(sty():row():wrel(1.0):h(rowHeight):gap(theme:px(12)):align("center"):radius(theme:radius("sm", "rows")))
					:hover(
						sty()
							:row():wrel(1.0):h(rowHeight):gap(theme:px(12)):align("center"):radius(theme:radius("sm", "rows"))
							:bg(theme:color("hover"))
					):onClick({ type = "navigate", page = { kind = "artist", id = artist.id } }):onContextMenu({ type = "open", overlay = "menu", menu = "artist", id = artist.id })
					:children(
						{
							album ~= nil and cover.view(
								app,
								{ album = album, size = theme:px(44), radius = theme:artistRadius("sm") }
							) or div():style(sty():size(theme:px(44), theme:px(44)):radius(theme:artistRadius("sm")):bg(theme:color("elevated"))),
							text(artist.name):style(theme:s():text(theme:type("base")):weight("semibold"):fg(theme:color("text")):ellipsis())
						}
					)
			end
		end
	else
		for at = first, last do
			local track = tracks[at]
			if track ~= nil then
				list[#list + 1] = div()
					:style(sty():wrel(1.0):h(rowHeight))
					:children(
						{
							trackRow.view(
								app,
								{
									track = track,
									index = at,
									current = currentTrack ~= nil and currentTrack.id == track.id,
									playing = playing,
									loading = currentTrack ~= nil and currentTrack.id == track.id and loading,
									onClick = { type = "playTrack", trackId = track.id, trackIds = trackIds },
									width = width,
									showAlbum = true,
									showCover = true,
									mobile = mobile,
									ui = ctx
								}
							)
						}
					)
			end
		end
	end

	if only == "list" then return div():style(sty():column():w(width):h(totalRows * rowHeight)):children(list), totalRows * rowHeight end
	local contentHeight = listStart + totalRows * rowHeight
	app.services.scroll:setLimit(app.navigator:key(), metrics.pageScrollLimit(app, window, contentHeight))
	return div()
		:style(sty():column():wrel(1.0):h(contentHeight):gap(gap))
		:children({ header, div():style(sty():column():wrel(1.0):h(totalRows * rowHeight)):children(list) })
end

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@return wonderland.Element
function searchAll.view(app, page, window) return (assert(build(app, page, window))) end

---@param app beat.App
---@return boolean
function searchAll.prepare(app) return app.services.library.current ~= nil and app.services.search.query ~= "" end

searchAll.parts = {
	head = { label = "Title, tags", icon = "edit", view = function(app, page, window, width) return build(app, page, window, "head", width) end },
	list = { label = "Everything found", icon = "library", view = function(app, page, window, width, _, top) return build(app, page, window, "list", width, top) end }
}
searchAll.layout = { gap = 16, items = { { widget = "part", part = "head" }, { widget = "part", part = "list" } } }

return searchAll
