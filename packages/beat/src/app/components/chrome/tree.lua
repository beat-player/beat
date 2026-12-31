-- The library as a tree in the sidebar, for a skin that wants one: what was added last, every artist, album, genre and
-- year, and the playlists. A branch is only looked through once it is open, and only the rows that are seen are built.
local wonderland = require("wonderland")
local scrollBar = require("beat.app.components.helpers.scroll_bar")
local ui = require("beat-ui")
local ripple = require("beat-ui.ripple")
local cache = require("beat-ui.cache")
local names = require("beat.music.names")
local widgets = require("beat.app.services.appearance.widgets")
local playerBar = require("beat.app.components.chrome.player_bar")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local memo, time = wonderland.memo, wonderland.time

local SCROLL = "sidebar.tree"
-- Narrower than this, in a sidebar that is folded in, there are only pictures of the pages it goes to.
local NARROW = 100
-- While the library is being read there is more of it on every frame.
local LEAST_BETWEEN = 1

---@class beat.components.chrome.TreeRow
---@field label string
---@field icon string
---@field message beat.AnyMessage
---@field branch string? # That it is one, and which
---@field isOpen boolean?
---@field isInside boolean? # Of a branch
---@field key string
---@field kind string? # The page it goes to
---@field id number?
---@field value (string|number)?

---@type table<string, { label: string, icon: string, message: beat.AnyMessage?, kind: string?, value: string? }>
local BRANCHES = {
	recent = { label = "Recently added", icon = "add", kind = "library", value = "recent", message = { type = "navigate", page = { kind = "library", by = "recent" } } },
	albums = { label = "Albums", icon = "disc", kind = "library", message = { type = "navigate", page = { kind = "library" } } },
	artists = { label = "Artists", icon = "people" },
	genres = { label = "Genres", icon = "musicalNote" },
	years = { label = "Years", icon = "calendar" },
	playlists = { label = "Playlists", icon = "playlists" }
}

---@type beat.NavigateMessage
local PLAYLISTS = { type = "navigate", page = { kind = "playlists" } }

---@param list beat.components.chrome.TreeRow[]
---@param label string
---@param icon string
---@param page beat.Route
---@param id number?
---@param value (string|number)?
local function leaf(list, label, icon, page, id, value)
	list[#list + 1] = {
		label = label, icon = icon, message = { type = "navigate", page = page }, isInside = true,
		kind = page.kind, id = id, value = value, key = "tree." .. page.kind .. "." .. tostring(id or value)
	}
end

-- What is in each branch.
---@type table<string, fun(app: beat.App, list: beat.components.chrome.TreeRow[])>
local INSIDE = {
	artists = function(app, list)
		local library = app.services.library.current
		if library == nil then return end
		local artists, folded = {}, {} ---@type beat.Artist[], table<beat.Artist, string>
		for at, artist in ipairs(library.artists) do artists[at], folded[artist] = artist, names.fold(artist.name) end
		table.sort(artists, function(a, b)
			local first, second = assert(folded[a]), assert(folded[b])
			if first ~= second then return first < second end
			return a.id < b.id
		end)
		for _, artist in ipairs(artists) do leaf(list, artist.name, "person", { kind = "artist", id = artist.id }, artist.id) end
	end,
	genres = function(app, list)
		for _, genre in ipairs(app.services.library:genres()) do leaf(list, genre, "musicalNote", { kind = "library", by = "genre", value = genre }, nil, "genre:" .. genre) end
	end,
	years = function(app, list)
		for _, year in ipairs(app.services.library:years()) do leaf(list, tostring(year), "calendar", { kind = "library", by = "year", value = year }, nil, "year:" .. year) end
	end,
	playlists = function(app, list)
		for _, playlist in ipairs(app.services.collections:recentPlaylists(500)) do leaf(list, playlist.name, "playlists", { kind = "playlist", id = playlist.id }, playlist.id) end
	end
}

---@class beat.components.chrome.TreeModel
---@field library beat.Library?
---@field version number?
---@field taxonomy beat.Taxonomy
---@field revision number
---@field opened string
---@field at number
---@field rows beat.components.chrome.TreeRow[]

---@type table<beat.Widget, beat.components.chrome.TreeModel>
local models = setmetatable({}, { __mode = "k" })

--- Every row there is, whether it is seen or not.
---@param app beat.App
---@param widget beat.Widget
---@return beat.components.chrome.TreeRow[]
local function rowsOf(app, widget)
	local service, taxonomy = app.services.library, app.services.collections.taxonomy
	local library, opened = service.current, table.concat(app.services.settings.values.treeOpen, ",")
	local known = models[widget]
	if known ~= nil and known.library == library and known.taxonomy == taxonomy and known.revision == taxonomy.revision and known.opened == opened then
		if known.version == library?.version or service:isLoading() and time.now() - known.at < LEAST_BETWEEN then return known.rows end
	end
	local rows, isOpen = {}, {} ---@type beat.components.chrome.TreeRow[], table<string, true>
	for _, name in ipairs(app.services.settings.values.treeOpen) do isOpen[name] = true end
	for _, name in ipairs(widget.branches or widgets.BRANCHES) do
		local branch, inside = assert(BRANCHES[name]), INSIDE[name]
		rows[#rows + 1] = {
			label = branch.label, icon = branch.icon, kind = branch.kind, value = branch.value, key = "tree." .. name,
			branch = inside ~= nil and name or nil, isOpen = isOpen[name],
			message = branch.message or { type = "treeToggle", name = name }
		}
		if inside ~= nil and isOpen[name] then inside(app, rows) end
	end
	models[widget] = { library = library, version = library?.version, taxonomy = taxonomy, revision = taxonomy.revision, opened = opened, at = time.now(), rows = rows }
	return rows
end

---@param ctx beat.ui.Context
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function boxStyle(ctx, width, height) return scrollBar.style(ctx.theme --[[@as beat.Theme]], sty():column():w(width):h(height), 8, 28) end

---@param ctx beat.ui.Context
---@param width number
---@param isOn boolean
---@param isBranch boolean
---@return wonderland.StyleBuilder
local function wordStyle(ctx, width, isOn, isBranch)
	local style = ctx:s():w(width):text(ctx:type("sm")):fg(ctx:color(isOn and "text" or isBranch and "text" or "muted")):ellipsis()
	return isBranch and style:weight("semibold") or style
end

---@param _ beat.ui.Context
---@param height number
---@return wonderland.StyleBuilder
local function spaceStyle(_, height) return sty():h(height) end

---@param _ beat.ui.Context
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function arrowStyle(_, width, height) return sty():row():w(width):h(height):align("center"):justify("center") end

---@param ctx beat.ui.Context
---@param theme beat.Theme
---@param place beat.BarPlace
---@param page beat.PageInstance
---@return wonderland.Element
local function icons(ctx, theme, place, page)
	local made, height = {}, math.max(assert(place.rowHeight), theme:px(34)) ---@type wonderland.Element[], number
	for _, name in ipairs(place.widget.branches or widgets.BRANCHES) do
		local branch = assert(BRANCHES[name])
		local message = branch.message or name == "playlists" and PLAYLISTS or nil
		if message ~= nil then
			local isOn = page.kind == (branch.kind or name) and (branch.kind == nil or page.by == branch.value)
			made[#made + 1] = ui.listRow(ctx, {
				height = height, width = place.width, padding = 0, justify = "center", active = isOn, key = "tree." .. name, onClick = message,
				children = { ui.icon(ctx, { name = branch.icon, size = theme:px(19), colour = theme:color(isOn and "text" or "muted") }) }
			})
		end
	end
	return div():style(sty():column():w(place.width):h(place.height)):children(made)
end

---@class beat.components.chrome.TreeVersion
---@field rows beat.components.chrome.TreeRow[]
---@field first number
---@field last number
---@field offset number
---@field page beat.PageInstance
---@field place beat.BarPlace
---@field mix unknown
---@field ripple number
---@field assets unknown

---@class beat.components.chrome.TreeBuild
---@field ctx beat.ui.Context
---@field theme beat.Theme
---@field version beat.components.chrome.TreeVersion
---@field rowHeight number
local build = {} --[[@as beat.components.chrome.TreeBuild]]

---@param by number?
---@param to number?
local function onScroll(by, to) return { type = "scroll", key = SCROLL, by = by, to = to } end

---@return wonderland.Element
local function buildTree()
	local ctx, theme, version, height = build.ctx, build.theme, build.version, build.rowHeight
	local place, page, rows = version.place, version.page, version.rows
	local value = page.by == "recent" and "recent" or page.by ~= nil and page.by .. ":" .. tostring(page.value) or nil
	local hasBar = #rows * height > place.height
	local width = place.width - (hasBar and scrollBar.width(theme, 8) + theme:px(2) or 0)
	local arrow, icon, gap, pad = theme:px(14), theme:px(16), theme:px(7), theme:px(4)
	local made = {} ---@type wonderland.Element[]
	if version.first > 1 then made[1] = div():style(cache.of(ctx, spaceStyle, "treeSpace", (version.first - 1) * height) --[[@as wonderland.StyleBuilder]]) end
	for at = version.first, version.last do
		local row = assert(rows[at])
		local isBranch = not row.isInside
		local isOn = row.kind == page.kind and row.id == page.id and row.value == value
		local before = isBranch and arrow or arrow + theme:px(12)
		local mark = div():style(cache.of(ctx, arrowStyle, "treeArrow", before, height) --[[@as wonderland.StyleBuilder]])
		if row.branch ~= nil then mark:children(ui.icon(ctx, { name = row.isOpen and "chevronDown" or "chevronRight", size = theme:px(12), colour = theme:color("muted") })) end
		local room = width - before - icon - gap * 2 - pad * 2
		made[#made + 1] = ui.listRow(ctx, {
			height = height, width = width, gap = gap, padding = pad, active = isOn, key = row.key, onClick = row.message,
			children = {
				mark, ui.icon(ctx, { name = row.icon, size = icon, colour = theme:color(isOn and "text" or "muted") }),
				text(row.label):style(cache.of(ctx, wordStyle, "treeWord", room, isOn, isBranch) --[[@as wonderland.StyleBuilder]])
			}
		})
	end
	local rest = (#rows - version.last) * height
	if rest > 0 then made[#made + 1] = div():style(cache.of(ctx, spaceStyle, "treeSpace", rest) --[[@as wonderland.StyleBuilder]]) end
	return scrollBar.draw(theme, div():style(cache.of(ctx, boxStyle, "treeBox", place.width, place.height) --[[@as wonderland.StyleBuilder]])
		:scroll(version.offset):onScroll(onScroll)):children(made)
end

playerBar.draws("tree", function(app, ctx, place, key)
	local theme, scroll = app.services.appearance.theme, app.services.scroll
	if place.width < theme:px(NARROW) then return icons(ctx, theme, place, app.navigator.page) end
	local rows, height = rowsOf(app, place.widget), assert(place.rowHeight)
	local most = math.max(0, #rows * height - place.height)
	scroll:setLimit(SCROLL, most)
	local offset = math.min(math.floor(scroll:offset(SCROLL) + 0.5), most)
	local first, last = scroll.slices(#rows, 1, height, offset, place.height)
	local kept, page = theme:cache(), app.navigator.page
	local version = kept.tree --[[@as beat.components.chrome.TreeVersion?]]
	if version == nil or version.rows ~= rows or version.first ~= first or version.last ~= last or version.offset ~= offset or version.page ~= page
		or version.place ~= place or version.mix ~= theme.mix or version.ripple ~= ripple.generation or version.assets ~= app.assets then
		version = { rows = rows, first = first, last = last, offset = offset, page = page, place = place, mix = theme.mix, ripple = ripple.generation, assets = app.assets }
		kept.tree = version
	end
	build.ctx, build.theme, build.version, build.rowHeight = ctx, theme, version, height
	return memo(key, version, buildTree)
end)
