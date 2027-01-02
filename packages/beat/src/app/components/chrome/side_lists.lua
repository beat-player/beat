-- Lists with a picture each that a skin can have beside the page: what plays and comes next, and every artist. Only the
-- rows that are seen are built, and only when something of them is another.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local ripple = require("beat-ui.ripple")
local cache = require("beat-ui.cache")
local names = require("beat.music.names")
local cover = require("beat.app.components.cover")
local format = require("beat.app.components.helpers.format")
local scrollBar = require("beat.app.components.helpers.scroll_bar")
local playerBar = require("beat.app.components.chrome.player_bar")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local memo, time = wonderland.memo, wonderland.time

-- Narrower than this, in a sidebar that is folded in, there are only the pictures.
local NARROW = 100
-- While the library is being read there is more of it on every frame.
local LEAST_BETWEEN = 1
local ALL_ARTISTS = { type = "navigate", page = { kind = "library" } } --[[@as beat.AnyMessage]]

---@class beat.components.chrome.SideRow
---@field title string
---@field under string
---@field album beat.Album?
---@field message beat.AnyMessage
---@field key string
---@field menu beat.AnyMessage? # What else there is, on a right-click
---@field id number? # Of an artist, for the page one is on
---@field time string? # How long a song is
---@field isAll boolean? # The row that is for all of them

---@class beat.components.chrome.SideList
---@field key string # What it is scrolled by
---@field isRound boolean
---@field rows fun(app: beat.App, widget: beat.Widget): beat.components.chrome.SideRow[] # The same table for as long as it has the same in it
---@field isOn fun(app: beat.App, row: beat.components.chrome.SideRow, at: number, widget: beat.Widget): boolean

-- What a press on a song sends, once for each.
---@type table<beat.Track, beat.AnyMessage?>
local jumps = setmetatable({}, { __mode = "k" })

---@type table<string, { stamp: unknown[], at: number, rows: beat.components.chrome.SideRow[] }?>
local kept = {}

--- The rows made last, unless one of those is another.
---@param name string
---@param a unknown
---@param b unknown
---@param c unknown
---@param d unknown
---@param e unknown
---@return beat.components.chrome.SideRow[]?
local function known(name, a, b, c, d, e)
	local own = kept[name]
	local was = own?.stamp
	if own ~= nil and was ~= nil and was[1] == a and was[2] == b and was[3] == c and was[4] == d and was[5] == e then return own.rows end
	return nil
end

---@type table<string, beat.components.chrome.SideList>
local LISTS = {
	---@type beat.components.chrome.SideList
	queue = {
		key = "side.queue", isRound = false,
		---@param app beat.App
		---@param widget beat.Widget
		---@return beat.components.chrome.SideRow[]
		rows = function(app, widget)
			local queue, library, hasCurrent = app.services.playback.player.queue, app.services.library.current, widget.current ~= false
			local position, count = queue?.position or 0, queue ~= nil and #queue.order or 0
			local name = hasCurrent and "queue" or "next"
			local rows = known(name, queue, position, queue?.order, count, library?.version)
			if rows ~= nil then return rows end
			rows = {} ---@type beat.components.chrome.SideRow[]
			for at = math.max(1, hasCurrent and position or position + 1), count do
				local track = assert(queue).tracks[(assert(queue).order[at] or 0)]
				if track ~= nil then
					local jump = jumps[track] or { type = "jumpTrack", trackId = track.id } --[[@as beat.AnyMessage]]
					jumps[track] = jump
					rows[#rows + 1] = { title = track.title, under = track.artist, time = format.clock(track.duration), album = library?.albumById[track.albumId], message = jump, key = "side.queue." .. at }
				end
			end
			-- It starts again with what plays now.
			app.services.scroll:reset("side.queue")
			kept[name] = { stamp = { queue, position, queue?.order, count, library?.version }, at = time.now(), rows = rows }
			return rows
		end,
		---@param _ beat.App
		---@param _row beat.components.chrome.SideRow
		---@param at number
		---@param widget beat.Widget
		---@return boolean
		isOn = function(_, _row, at, widget) return at == 1 and widget.current ~= false end
	},
	artists = {
		key = "side.artists", isRound = true,
		---@param app beat.App
		---@param widget beat.Widget
		---@return beat.components.chrome.SideRow[]
		rows = function(app, widget)
			local service = app.services.library
			local library = service.current
			local rows, last = known("artists", library, library?.version, widget.all, app.services.artistPictures.revision), kept.artists
			if rows ~= nil then return rows end
			if last ~= nil and last.stamp[1] == library and service:isLoading() and time.now() - last.at < LEAST_BETWEEN then return last.rows end
			rows = {}
			local sorted, folded = {}, {} ---@type beat.Artist[], table<beat.Artist, string>
			for at, artist in ipairs(library?.artists or {}) do sorted[at], folded[artist] = artist, names.fold(artist.name) end
			table.sort(sorted, function(a, b)
				local first, second = assert(folded[a]), assert(folded[b])
				if first ~= second then return first < second end
				return a.id < b.id
			end)
			if widget.all and library ~= nil then
				rows[1] = { title = "All Artists", under = format.count(#library.albums, "album"), isAll = true, message = ALL_ARTISTS, key = "side.artist.all" }
			end
			for _, artist in ipairs(sorted) do
				rows[#rows + 1] = {
					title = artist.name, under = format.count(#artist.albums, "album"), album = app.services.artistPictures:of(artist), id = artist.id,
					message = { type = "navigate", page = { kind = "artist", id = artist.id } } --[[@as beat.AnyMessage]], key = "side.artist." .. artist.id, menu = { type = "open", overlay = "menu", menu = "artist", id = artist.id } --[[@as beat.AnyMessage]]
				}
			end
			kept.artists = { stamp = { library, library?.version, widget.all, app.services.artistPictures.revision }, at = time.now(), rows = rows }
			return rows
		end,
		isOn = function(app, row)
			local page = app.navigator.page
			if row.isAll then return false end
			return page.kind == "artist" and page.id == row.id
		end
	}
}

---@param ctx beat.ui.Context
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function boxStyle(ctx, width, height) return scrollBar.style(ctx.theme --[[@as beat.Theme]], sty():column():w(width):h(height), 8, 28) end

---@param _ beat.ui.Context
---@param height number
---@return wonderland.StyleBuilder
local function spaceStyle(_, height) return sty():h(height) end

---@param ctx beat.ui.Context
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function namesStyle(ctx, width, height) return sty():column():w(width):h(height):justify("center"):gap(ctx:px(3)) end

---@param ctx beat.ui.Context
---@param width number
---@param isUnder boolean
---@param isPlaying boolean
---@return wonderland.StyleBuilder
local function wordStyle(ctx, width, isUnder, isPlaying)
	local theme = ctx.theme --[[@as beat.Theme]]
	local style = ctx:s():w(width):text(ctx:type(isUnder and "xs" or "sm")):ellipsis()
	return style:fg(ctx:color(isPlaying and (theme.colors.playing ~= nil and "playing" or "accent") or isUnder and "muted" or "text")):weight(isUnder and "regular" or "medium")
end

---@param _ beat.ui.Context
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function timeBoxStyle(_, width, height) return sty():row():w(width):h(height):align("center"):justify("end") end

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function timeStyle(ctx) return ctx:s():text(ctx:type("sm")):fg(ctx:color("text")) end

---@class beat.components.chrome.SideVersion
---@field rows beat.components.chrome.SideRow[]
---@field first number
---@field last number
---@field offset number
---@field on number # The row that is marked, or nought
---@field place beat.BarPlace
---@field mix unknown
---@field ripple number
---@field assets unknown
---@field covers (wonderland.Asset|false)[]

local build = {} --[[@as { app: beat.App, ctx: beat.ui.Context, list: beat.components.chrome.SideList, version: beat.components.chrome.SideVersion, art: number }]]
local coverProps = {} --[[@as beat.components.CoverProps]]

---@type table<string, fun(by: number?, to: number?): table>
local scrolls = {}
for _, list in pairs(LISTS) do
	local key = list.key --[[@as string]]
	---@param by number?
	---@param to number?
	---@return table
	scrolls[key] = function(by, to) return { type = "scroll", key = key, by = by, to = to } end
end

---@return wonderland.Element
local function buildList()
	local app, ctx, version, list, art = build.app, build.ctx, build.version, build.list, build.art
	local theme, place, rows = app.services.appearance.theme, version.place, version.rows
	local height = assert(place.rowHeight)
	local isNarrow = place.width < theme:px(NARROW)
	local hasBar = not isNarrow and #rows * height > place.height
	local width = place.width - (hasBar and scrollBar.width(theme, 8) + theme:px(2) or 0)
	local gap, pad = theme:px(10), isNarrow and 0 or theme:px(place.widget.size ~= nil and 4 or 6)
	local timeWidth = place.widget.times and not isNarrow and theme:px(40) or 0
	local room = math.max(1, width - art - gap - pad * 2 - (timeWidth > 0 and timeWidth + gap or 0))
	local made = {} ---@type wonderland.Element[]
	if version.first > 1 then made[1] = div():style(cache.of(ctx, spaceStyle, "sideSpace", (version.first - 1) * height) --[[@as wonderland.StyleBuilder]]) end
	for at = version.first, version.last do
		local row = assert(rows[at])
		local isOn = at == version.on
		local children = {} ---@type wonderland.Element[]
		if row.album ~= nil then
			coverProps.album, coverProps.size = row.album, art
			coverProps.radius = list.isRound and theme.roundArtists and art / 2 or theme:radius("sm", "covers")
			children[1] = cover.view(app, coverProps)
		else
			-- Nobody in particular, or an album without a picture.
			children[1] = div():style(sty():row():size(art, art):align("center"):justify("center"):radius(list.isRound and theme.roundArtists and art / 2 or theme:radius("sm", "covers")):bg(theme:color("text", 0.06))):children(
				ui.icon(ctx, { name = row.isAll and "person" or "musicalNote", size = math.floor(art * 0.6), colour = theme:color("text", 0.35) }))
		end
		if not isNarrow then
			children[2] = div():style(cache.of(ctx, namesStyle, "sideNames", room, art) --[[@as wonderland.StyleBuilder]]):children(
				text(row.title):style(cache.of(ctx, wordStyle, "sideWord", room, false, isOn and not list.isRound) --[[@as wonderland.StyleBuilder]]),
				text(row.under):style(cache.of(ctx, wordStyle, "sideWord", room, true, false) --[[@as wonderland.StyleBuilder]])
			)
			if timeWidth > 0 then children[3] = div():style(cache.of(ctx, timeBoxStyle, "sideTimeBox", timeWidth, art) --[[@as wonderland.StyleBuilder]]):children(text(row.time or ""):style(cache.of(ctx, timeStyle, "sideTime") --[[@as wonderland.StyleBuilder]])) end
		end
		local line = ui.listRow(ctx, { height = height, width = width, gap = gap, padding = pad, justify = isNarrow and "center" or nil, active = isOn, key = row.key, onClick = row.message, children = children })
		if row.menu ~= nil then line:onContextMenu(row.menu) end
		made[#made + 1] = line
	end
	local rest = (#rows - version.last) * height
	if rest > 0 then made[#made + 1] = div():style(cache.of(ctx, spaceStyle, "sideSpace", rest) --[[@as wonderland.StyleBuilder]]) end
	return scrollBar.draw(theme, div():style(cache.of(ctx, boxStyle, "sideBox", place.width, place.height) --[[@as wonderland.StyleBuilder]])
		:scroll(version.offset):onScroll(assert(scrolls[list.key]))):children(made)
end

---@param list beat.components.chrome.SideList
---@return beat.components.chrome.WidgetDraw
local function drawerOf(list)
	return function(app, ctx, place, key)
		local theme, scroll, rows, height = app.services.appearance.theme, app.services.scroll, list.rows(app, place.widget), assert(place.rowHeight)
		local most = math.max(0, #rows * height - place.height)
		scroll:setLimit(list.key, most)
		local offset = math.min(math.floor(scroll:offset(list.key) + 0.5), most)
		local first, last = scroll.slices(#rows, 1, height, offset, place.height)
		local styles = theme:cache()
		local version = styles[key] --[[@as beat.components.chrome.SideVersion?]]
		local art, on = height - theme:px(place.widget.size ~= nil and 5 or 10), 0
		for at = first, last do
			if list.isOn(app, assert(rows[at]), at, place.widget) then on = at end
		end
		local isSame = version ~= nil and version.rows == rows and version.first == first and version.last == last and version.offset == offset and version.on == on and version.place == place
			and version.mix == theme.mix and version.ripple == ripple.generation and version.assets == app.assets
		-- Every cover that is seen is asked for each time: what nobody asks for is given back.
		for at = first, last do
			local album = assert(rows[at]).album
			local asset = album ~= nil and app.services.covers:request(album, art) or false
			if isSame and assert(version).covers[at - first + 1] ~= asset then isSame = false end
		end
		if not isSame then
			local covers = {} ---@type (wonderland.Asset|false)[]
			for at = first, last do
				local album = assert(rows[at]).album
				covers[at - first + 1] = album ~= nil and app.services.covers:request(album, art) or false
			end
			version = { rows = rows, first = first, last = last, offset = offset, on = on, place = place, mix = theme.mix, ripple = ripple.generation, assets = app.assets, covers = covers }
			styles[key] = version
		end
		build.app, build.ctx, build.list, build.version, build.art = app, ctx, list, assert(version), art
		return memo(key, assert(version), buildList)
	end
end

for kind, list in pairs(LISTS) do playerBar.draws(kind, drawerOf(list)) end
