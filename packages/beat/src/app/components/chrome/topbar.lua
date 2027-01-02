-- The top bar of a desktop: back and forward, the search field, and the way into settings. A
-- phone has no bar of its own: the search page carries a field and the bottom menu has settings.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local ripple = require("beat-ui.ripple")
local iconGlyph = require("beat-ui.icon").glyph
local cache = require("beat-ui.cache")
local metrics = require("beat.app.components.helpers.metrics")
local searchField = require("beat.app.components.search_field")
local playerBar = require("beat.app.components.chrome.player_bar")
local places = require("beat.app.components.chrome.bar_places")
local widgets = require("beat.app.services.appearance.widgets")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local memo = wonderland.memo

local topbar = {}

-- The messages the bar sends, made once: a click hands over the table the element holds.
---@type beat.BackMessage
local BACK = { type = "back" }
---@type beat.ForwardMessage
local FORWARD = { type = "forward" }
---@type beat.OpenMessage
local OPEN_TASKS = { type = "open", overlay = "tasks" }
---@type beat.NavigateMessage
local OPEN_SETTINGS = { type = "navigate", page = { kind = "settings" } }

---@class beat.components.chrome.TasksStyles
---@field content wonderland.StyleBuilder
---@field glyph wonderland.StyleBuilder
---@field badge wonderland.StyleBuilder
---@field badgeText wonderland.StyleBuilder

---@param ctx beat.ui.Context
---@param size number
---@param glyphSize number
---@param badgeSize number
---@return beat.components.chrome.TasksStyles
local function tasksStyles(ctx, size, glyphSize, badgeSize)
	return {
		content = sty():size(size, size),
		glyph = sty():size(glyphSize, glyphSize):offset((size - glyphSize) / 2, (size - glyphSize) / 2),
		badge = sty()
			:size(badgeSize, badgeSize):radius(ctx:radius("circle")):offset(size - badgeSize - ctx:px(1), ctx:px(1))
			:bg(ctx:color("accent")):align("center"):justify("center"),
		badgeText = ctx:s():text(ctx:type("xs")):weight("bold"):fg(ctx.accentInk)
	}
end

---@param ctx beat.ui.Context
---@param barWidth number
---@param barHeight number
---@param size number
---@return wonderland.StyleBuilder
local function tasksTrackStyle(ctx, barWidth, barHeight, size)
	return sty()
		:w(barWidth):h(barHeight):radius(ctx:radius("full")):bg(ctx:color("text", 0.16))
		:offset(ctx:px(4), size - barHeight - ctx:px(2))
end

---@param ctx beat.ui.Context
---@param leftWidth number
---@param pillHeight number
---@return wonderland.StyleBuilder
local function leftStyle(ctx, leftWidth, pillHeight)
	return sty():row():w(leftWidth):h(pillHeight):gap(ctx:px(10)):align("center")
end

---@param ctx beat.ui.Context
---@param rightWidth number
---@param pillHeight number
---@return wonderland.StyleBuilder
local function rightStyle(ctx, rightWidth, pillHeight)
	return sty():row():w(rightWidth):h(pillHeight):gap(ctx:px(10)):align("center"):justify("end")
end

---@param ctx beat.ui.Context
---@param topbarHeight number
---@param pad number
---@param inset number # The status bar's height, which the controls sit below
---@return wonderland.StyleBuilder
local function barStyle(ctx, topbarHeight, pad, inset)
	local style = sty()
		:row():wrel(1.0):h(topbarHeight):pad(inset, pad, 0, pad):gap(ctx:px(10)):align("center"):justify("space-between")
	-- It is a part of the page unless the theme gives it a color of its own.
	if (ctx.theme --[[@as beat.Theme]]).colors?.topbar ~= nil then ctx:fill(style, "topbar", true) end
	return style
end

--- The task list's button: an icon with how many tasks there are, and the progress of the one
--- running task when there is only one. It is absent when there are no tasks, so the top bar does
--- not have a control with nothing behind it.
---@param app beat.App
---@param ctx beat.ui.Context
---@param size number # The hit area
local function tasksButton(app, ctx, size)
	local theme = app.services.appearance.theme
	local list = app.services.tasks:tasks()
	local count = #list
	local running, runningCount = nil, 0
	for _, task in ipairs(list) do
		if task.state == "running" then
			runningCount += 1
			if running == nil then running = task end
		end
	end

	local glyphSize = math.max(16, math.floor(size * 0.58 + 0.5))
	local badgeSize = math.max(theme:px(14), math.floor(size * 0.46 + 0.5))
	local set = cache.of(ctx, tasksStyles, "topbarTasks", size, glyphSize, badgeSize) --[[@as beat.components.chrome.TasksStyles]]

	local content = div():style(set.content)
	content:children({
		div():style(set.glyph):children(
			iconGlyph(ctx, "queue", glyphSize, runningCount > 0 and theme:color("text") or theme:color("muted"))
		),
		div():style(set.badge):children(text(count > 9 and "9+" or tostring(count)):style(set.badgeText))
	})

	if runningCount == 1 and running ~= nil then
		local barWidth = size - theme:px(8)
		local barHeight = theme:px(3)
		local fraction = running.progress
		local filled = barWidth * (fraction ~= nil and fraction or 0.3)
		local track = cache.of(ctx, tasksTrackStyle, "topbarTasksBar", barWidth, barHeight, size) --[[@as wonderland.StyleBuilder]]
		-- The filled part is as wide as the task has got, which is a value that moves: its width is
		-- the one number of the bar that cannot be shared, so it is made from the value as before.
		local bar = div():style(track):clip():children({
			div():style(sty():w(filled):hrel(1.0):radius(theme:radius("full")):bg(theme:color("accent")))
		})
		content:children({ bar })
	end

	return ui.iconButton(ctx, {
		size = size,
		onClick = OPEN_TASKS,
		content = content,
		key = "topbar.tasks"
	})
end

---@param ctx beat.ui.Context
---@param size number
---@param name string
---@param action beat.Message
---@param enabled boolean
---@param key string
---@return wonderland.Element
local function navButton(ctx, size, name, action, enabled, key)
	if not enabled then
		return ui.iconButton(ctx, { name = name, size = size, active = false, key = key })
	end
	return ui.iconButton(ctx, { name = name, size = size, onClick = action, active = true, key = key })
end

---@class beat.components.chrome.TopbarProps
---@field width number # The window's width
---@field ui beat.ui.Context
---@field side number? # The sidebar's
---@field isArranged boolean?

-- The inputs the top bar's memoized buttons are built from. The search field between them makes
-- the input element, so it stays fresh; the static controls around it are kept across frames.
---@class beat.components.chrome.TopbarBuild
---@field app beat.App
---@field ctx beat.ui.Context
---@field theme beat.Theme
---@field iconSize number
---@field back boolean
---@field forward boolean
local viewBuild = {} --[[@as beat.components.chrome.TopbarBuild]]

---@type table?
local backVersion
---@type table?
local forwardVersion
---@type table?
local settingsVersion
---@type table?
local tasksVersion

---@return wonderland.Element
local function buildBack()
	local s = viewBuild
	return navButton(s.ctx, s.iconSize, "chevronLeft", BACK, s.back, "topbar.back")
end

---@return wonderland.Element
local function buildForward()
	local s = viewBuild
	return navButton(s.ctx, s.iconSize, "chevronRight", FORWARD, s.forward, "topbar.forward")
end

---@return wonderland.Element
local function buildSettings()
	local s = viewBuild
	return ui.iconButton(s.ctx, {
		name = "settings",
		size = s.iconSize,
		onClick = OPEN_SETTINGS,
		key = "topbar.settings"
	})
end

-- The search field's props, written again each frame: the field reads them and keeps nothing.
---@type beat.components.SearchFieldProps
local fieldProps = { name = "search", value = "", width = 0, placeholder = "" }

---@param value string
---@param width number
---@param placeholder string
---@param button beat.SearchButton?
---@return beat.components.SearchFieldProps
local function searchFieldOf(value, width, placeholder, button)
	fieldProps.button = button
	fieldProps.value, fieldProps.width, fieldProps.placeholder = value, width, placeholder
	return fieldProps
end

---@return wonderland.Element
local function buildTasks()
	local s = viewBuild
	return tasksButton(s.app, s.ctx, s.iconSize)
end

---@param app beat.App
---@param ctx beat.ui.Context
---@param width number
---@param short boolean
---@return wonderland.Element
local function searchView(app, ctx, width, short)
	-- It is the page's while that has something of its own to look through.
	local page = app.navigator.page
	local search = app.registry:page(page.kind).search
	if search ~= nil then
		return searchField.view(ctx, {
			name = search.field, value = search.value(app, page), width = width, placeholder = short and "Search" or search.placeholder, oninput = search.typed --[[@as fun(value: string): beat.Message]], clearMessage = search.typed("") --[[@as beat.Message]]
		})
	end
	return searchField.view(ctx, searchFieldOf(app.services.search.query, width, short and "Search" or "Search artists, albums, tracks", app.registry:searchButton()))
end

-- The same things where a skin has put them, in the top bar or anywhere else.
playerBar.draws("search", function(app, ctx, place) return searchView(app, ctx, place.width, place.width < app.services.appearance.theme:px(250)) end)
playerBar.draws("back", function(app, ctx, place, key) return navButton(ctx, place.width, "chevronLeft", BACK, #app.navigator.history > 0, key) end)
playerBar.draws("forward", function(app, ctx, place, key) return navButton(ctx, place.width, "chevronRight", FORWARD, #app.navigator.future > 0, key) end)
playerBar.draws("settings", function(_, ctx, place, key) return ui.iconButton(ctx, { name = "settings", size = place.width, onClick = OPEN_SETTINGS, key = key }) end)
playerBar.draws("tasks", function(app, ctx, place)
	if #app.services.tasks:tasks() == 0 then return nil end
	return tasksButton(app, ctx, place.width)
end)

--- Where a skin has everything in the top bar.
---@param app beat.App
---@param width number # The bar's own
---@param windowWidth number
---@param layout beat.PlayerBarLayout
---@param hasTasks boolean
---@return beat.BarPlaces
function topbar.places(app, width, windowWidth, layout, hasTasks)
	local inset = metrics.topbarInset(app, windowWidth)
	places.beside(metrics.sidebarWidth(app, windowWidth), metrics.asideWidth(app, windowWidth))
	return places.of(app.services.appearance.theme, width, layout, { height = metrics.topbarHeight(app, windowWidth) - inset, padding = metrics.pad(app, windowWidth), isPlain = true, noTasks = not hasTasks, app = app })
end

--- The bar with what a skin puts in it.
---@param app beat.App
---@param props beat.components.chrome.TopbarProps
---@param layout beat.PlayerBarLayout
---@return wonderland.Element
local function laidOut(app, props, layout)
	local ctx, theme = props.ui, app.services.appearance.theme
	local _, width = metrics.topbarPlace(app, props.width, props.side)
	-- While it is arranged by hand everything in it is there to be taken hold of.
	local hasTasks = props.isArranged == true or #app.services.tasks:tasks() > 0
	local cache_ = theme:cache()
	local kept = cache_.topbarPlaces --[[@as { width: number, window: number, hasTasks: boolean, sidebar: number, aside: number, placed: beat.BarPlaces, box: wonderland.StyleBuilder, hasSettings: boolean }?]]
	if kept == nil or kept.width ~= width or kept.window ~= props.width or kept.hasTasks ~= hasTasks or kept.sidebar ~= metrics.sidebarWidth(app, props.width) or kept.aside ~= metrics.asideWidth(app, props.width) then
		local placed = topbar.places(app, width, props.width, layout, hasTasks)
		local box = sty():w(width):h(placed.height)
		if theme.colors.topbar ~= nil or theme:image("topbar") ~= nil then theme:fill(box, "topbar", true) end
		kept = { width = width, window = props.width, hasTasks = hasTasks, sidebar = metrics.sidebarWidth(app, props.width), aside = metrics.asideWidth(app, props.width), placed = placed, box = box, hasSettings = widgets.canReachSettings(placed.list, width, placed.height) }
		cache_.topbarPlaces = kept
	end
	local bar = div():style(kept.box)
	if theme.colors.topbar ~= nil or theme:image("topbar") ~= nil then ui.edge(bar, ctx:edge("topbar")) end
	playerBar.widgets(app, ctx, "topbarLayout", kept.placed, width, bar)
	return bar
end

---@param layout beat.PlayerBarLayout?
---@return boolean
local function isSearchIn(layout)
	for _, value in pairs(layout or {}) do
		if type(value) == "table" and ((value --[[@as { widget: string? }]]).widget == "search" or isSearchIn(value --[[@as beat.PlayerBarLayout]])) then return true end
	end
	return false
end

--- Whether there is a search field around the page, which a skin can leave out.
---@param app beat.App
---@return boolean
function topbar.hasSearch(app)
	local theme = app.services.appearance.theme
	if theme.topbarLayout == nil then return true end
	local kept = theme:cache() --[[@as { hasSearch: boolean? }]]
	local hasSearch = kept.hasSearch
	if hasSearch == nil then
		hasSearch = isSearchIn(theme.topbarLayout) or isSearchIn(theme.sidebarLayout) or isSearchIn(theme.playerBar)
		kept.hasSearch = hasSearch
	end
	return hasSearch
end

---@param layout beat.PlayerBarLayout?
---@return boolean
local function isPageNamedIn(layout)
	for _, value in pairs(layout or {}) do
		if type(value) == "table" then
			local show = (value --[[@as { show: unknown }]]).show
			if (type(show) == "string" and show:find("{page}", 1, true) ~= nil) or isPageNamedIn(value --[[@as beat.PlayerBarLayout]]) then return true end
		end
	end
	return false
end

--- Whether the bar of a skin says which page this is, so that the page need not. A phone has no such bar.
---@param app beat.App
---@param width number # Of the window
---@return boolean
function topbar.namesPage(app, width)
	local theme = app.services.appearance.theme
	if theme.topbarLayout == nil or metrics.mobile(app, width) then return false end
	local kept = theme:cache() --[[@as { namesPage: boolean? }]]
	local namesPage = kept.namesPage
	if namesPage == nil then
		namesPage = isPageNamedIn(theme.topbarLayout)
		kept.namesPage = namesPage
	end
	return namesPage
end

--- Whether the settings can be gone to from here, as it was last drawn.
---@param app beat.App
---@return boolean
function topbar.hasSettings(app)
	local theme = app.services.appearance.theme
	return theme.topbarLayout == nil or (theme:cache().topbarPlaces --[[@as { hasSettings: boolean }?]])?.hasSettings == true
end

---@param app beat.App
---@param props beat.components.chrome.TopbarProps
---@return wonderland.Element
function topbar.view(app, props)
	local width = props.width
	local ctx = props.ui
	local theme = app.services.appearance.theme
	if theme.topbarLayout ~= nil then return laidOut(app, props, theme.topbarLayout) end
	local available = metrics.contentWidth(app, width)
	local tasks = app.services.tasks:tasks()
	local hasTasks = #tasks > 0
	local pillHeight = theme:px(34)
	local iconSize = theme:px(32)
	local gap = theme:px(10)
	local rightWidth = iconSize + (hasTasks and (iconSize + gap) or 0)
	local leftWidth = available - rightWidth - gap
	local searchWidth = leftWidth - theme:px(84)

	-- The tasks button's version names the count it shows and the single progress bar it can draw.
	local taskCount = #tasks
	local runningCount, runningProgress = 0, nil
	for _, task in ipairs(tasks) do
		if task.state == "running" then
			runningCount += 1
			if runningCount == 1 then runningProgress = task.progress end
		end
	end
	if runningCount ~= 1 then runningProgress = nil end

	local back = #app.navigator.history > 0
	local forward = #app.navigator.future > 0
	local mix = theme.mix
	local rippleGeneration = ripple.generation
	local version = backVersion
	if
		version == nil
		or version.rippleGeneration ~= rippleGeneration
		or version.app ~= app
		or version.theme ~= theme
		or version.mix ~= mix
		or version.assets ~= app.assets
		or version.iconSize ~= iconSize
		or version.enabled ~= back
	then
		version = {
			rippleGeneration = rippleGeneration,
			app = app,
			theme = theme,
			mix = mix,
			assets = app.assets,
			iconSize = iconSize,
			enabled = back
		}
		backVersion = version
	end
	local forwardRecord = forwardVersion
	if
		forwardRecord == nil
		or forwardRecord.rippleGeneration ~= rippleGeneration
		or forwardRecord.app ~= app
		or forwardRecord.theme ~= theme
		or forwardRecord.mix ~= mix
		or forwardRecord.assets ~= app.assets
		or forwardRecord.iconSize ~= iconSize
		or forwardRecord.enabled ~= forward
	then
		forwardRecord = {
			rippleGeneration = rippleGeneration,
			app = app,
			theme = theme,
			mix = mix,
			assets = app.assets,
			iconSize = iconSize,
			enabled = forward
		}
		forwardVersion = forwardRecord
	end
	local settingsRecord = settingsVersion
	if
		settingsRecord == nil
		or settingsRecord.rippleGeneration ~= rippleGeneration
		or settingsRecord.app ~= app
		or settingsRecord.theme ~= theme
		or settingsRecord.mix ~= mix
		or settingsRecord.assets ~= app.assets
		or settingsRecord.iconSize ~= iconSize
	then
		settingsRecord = {
			rippleGeneration = rippleGeneration,
			app = app,
			theme = theme,
			mix = mix,
			assets = app.assets,
			iconSize = iconSize
		}
		settingsVersion = settingsRecord
	end
	local tasksRecord = tasksVersion
	local tasksRevision = app.services.tasks.revision
	if
		tasksRecord == nil
		or tasksRecord.rippleGeneration ~= rippleGeneration
		or tasksRecord.app ~= app
		or tasksRecord.theme ~= theme
		or tasksRecord.mix ~= mix
		or tasksRecord.assets ~= app.assets
		or tasksRecord.iconSize ~= iconSize
		or tasksRecord.revision ~= tasksRevision
		or tasksRecord.count ~= taskCount
		or tasksRecord.runningCount ~= runningCount
		or tasksRecord.runningProgress ~= runningProgress
	then
		tasksRecord = {
			rippleGeneration = rippleGeneration,
			app = app,
			theme = theme,
			mix = mix,
			assets = app.assets,
			iconSize = iconSize,
			revision = tasksRevision,
			count = taskCount,
			runningCount = runningCount,
			runningProgress = runningProgress
		}
		tasksVersion = tasksRecord
	end

	viewBuild.app, viewBuild.ctx, viewBuild.theme = app, ctx, theme
	viewBuild.iconSize, viewBuild.back, viewBuild.forward = iconSize, back, forward

	local backButton = memo("topbar.back", version, buildBack)
	local forwardButton = memo("topbar.forward", forwardRecord, buildForward)
	local settingsButton = memo("topbar.settings", settingsRecord, buildSettings)
	local tasksButtonElement = hasTasks and memo("topbar.tasks", tasksRecord, buildTasks) or nil

	local leftBox = cache.of(ctx, leftStyle, "topbarLeft", leftWidth, pillHeight) --[[@as wonderland.StyleBuilder]]
	local left = div():style(leftBox):children(
		backButton,
		forwardButton,
		searchView(app, ctx, searchWidth, metrics.units(app, width) < 480)
	)

	local rightBox = cache.of(ctx, rightStyle, "topbarRight", rightWidth, pillHeight) --[[@as wonderland.StyleBuilder]]
	local right = div():style(rightBox)
	if tasksButtonElement ~= nil then right:children(tasksButtonElement) end
	right:children(settingsButton)

	local top = cache.of(ctx, barStyle, "topbar", metrics.topbarHeight(app, width), metrics.pad(app, width), metrics.topbarInset(app, width)) --[[@as wonderland.StyleBuilder]]

	local bar = div():style(top)
	if theme.colors.topbar ~= nil or theme:image("topbar") ~= nil then ui.edge(bar, ctx:edge("topbar")) end
	return bar:children(left, right)
end

return topbar
