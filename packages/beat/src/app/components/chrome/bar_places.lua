-- Where each widget of the player bar, the top bar and the sidebar goes. In the bars the middle group is in the middle of the window, or as near to it as the
-- ones beside it leave room for. What can be narrower gives way when there is too little room, and then the widgets
-- that matter least are left out: the controls never are.
local metrics = require("beat.app.components.helpers.metrics")
local progress = require("beat.app.components.progress")
local widgets = require("beat.app.services.appearance.widgets")
local menuTitles = require("beat.app.components.helpers.menu_titles")
local windowFrame = require("beat.app.services.system.window_frame")

local places = {}

local PADDING, APART, GAP, ROW_GAP = 24, 32, 10, 8
local COVER, BUTTON, PLAY, SIDE_BUTTON = 40, 28, 38, 30
local TEXT_WIDTH, TEXT_LEAST = 210, 60
local PROGRESS_LEAST, PROGRESS_HEIGHT, PROGRESS_THICKNESS = 120, 12, 3
local SLIDER_WIDTH = 100
local METER_WIDTH, METER_HEIGHT = 120, 32
local SPACER = 16
local FREE_WIDTH, FREE_HEIGHT = 160, 60
-- What the app's own are, beside each other in a bar and under each other in the sidebar.
local LOGO, LOGO_HEIGHT, LOGO_WIDTH = 22, 52, 92
local LINK, LINK_WIDTH, LINK_ICON, LINK_GAP = 34, 112, 38, 2
local ICON, SEARCH_HEIGHT, SEARCH_LEAST = 32, 34, 120
-- A tree is as tall as there is room for, and no less than so many of its rows.
local BRANCH, BRANCHES_LEAST, TREE_WIDTH = 27, 4, 30
-- And so is a list with a picture each.
local SIDE_ROW, SIDE_ROWS_LEAST = 50, 2
-- And how wide and tall one letter is of those a list can be gone to by.
local LETTER = 22
local FOLDED_INNER = 80
local FILLS = { tree = true, queue = true, artists = true } ---@type table<string, true?>
local STAR, STAR_GAP, PAGE_GAP = 16, 2, 18
-- What is as wide as a page when it is under others there.
local WIDE = { text = true, divider = true, spacer = true, visualizer = true, part = true } ---@type table<string, true?>
local PLAYLIST, PLAYLIST_LEAST, PLAYLIST_GAP, HEADING = 52, 36, 3, 28

--- What goes first when there is not enough room.
local LEAST_BESIDE = { "picture", "visualizer", "cover", "spacer", "text", "progress", "volume", "controls", "open", "search" }
local NOTHING = {} ---@type table<string, true>
local LEAST = { "letters", "spacer", "picture", "visualizer", "open", "cover", "volume", "text", "progress" }

---@class beat.BarPlace
---@field widget beat.Widget
---@field isColumn boolean? # Under others rather than beside them
---@field rows number? # Of a list of playlists: how many there are, and how tall each is
---@field rowHeight number?
---@field x number
---@field y number
---@field width number
---@field height number

--- What the places depend on besides the skin.
---@class beat.BarAround
---@field inner number? # How wide the sidebar is inside
---@field links (fun(widget: beat.Widget): number)? # How many there are of the pages one goes to
---@field playlists number? # How many playlists there are to show
---@field height number?
---@field padding number? # And what a bar has unless the skin says
---@field noTasks boolean? # Nothing is running, so what shows that is not there
---@field isPlain boolean? # Its volume slider has no room to come out into
---@field isPage boolean? # A page: what is on it is as wide as it says rather than as the page
---@field app beat.App?
---@field isNarrow boolean? # A page of a phone, where there is no room for two parts beside each other
---@field share number? # How wide one of those beside each other is that doesn't say
---@field part (fun(widget: beat.Widget, width: number): number)? # How tall one of the page's own is; nought for nothing to show

--- Where anything of the bar is, drawn or not: what the editor points at.
---@class beat.BarSpot
---@field widget beat.Widget? # Nothing for a whole part of the bar
---@field parent beat.Widget[]? # The list it is in
---@field items beat.Widget[]? # And the one in it
---@field area beat.WidgetArea? # Which part of the window it is in, for whoever looks at all of them
---@field isStack boolean
---@field isEdge boolean? # An edge of the bar that has nothing along it
---@field x number
---@field y number
---@field width number
---@field height number

---@class beat.BarPlaces
---@field height number
---@field spots beat.BarSpot[]
---@field list beat.BarPlace[] # In the order they are drawn, without what is behind them

--- How large a widget is: what it wants, the least it can be, and whether it takes what is left.
---@class beat.BarBox
---@field widget beat.Widget
---@field want number
---@field least number
---@field grows boolean
---@field height number
---@field items beat.BarBox[]?
---@field gap number
---@field pad number
---@field isColumn boolean?
---@field rows number?
---@field rowHeight number?
---@field tall number # What is in it, where that is more than its height
---@field isStack boolean? # Under each other, though it is a row
---@field isTop boolean? # Beside each other from the top rather than around the middle

-- How wide what is beside the page is, for what is to be as wide as that.
local sides = { sidebar = 0, aside = 0 } ---@type table<string, number>

---@param sidebar number
---@param aside number
function places.beside(sidebar, aside) sides.sidebar, sides.aside = sidebar, aside end

--- How wide each of the links is that are beside each other without boxes, which is up to their names. Set by what knows those.
---@type fun(app: beat.App, theme: beat.Theme, widget: beat.Widget): number[], number
places.linkWidths = nil

---@param widget beat.Widget
---@param width number # The window's
---@param theme beat.Theme
---@return number?
local function said(widget, width, theme)
	local value = widget.width
	if value == "sidebar" or value == "aside" then return sides[value] end
	if type(value) == "string" then return math.floor(width * assert(tonumber(value:match("^[%d%.]+"))) / 100) end
	return value ~= nil and theme:px(value) or nil
end

---@param theme beat.Theme
---@param width number
---@param list beat.Widget[]
---@param hidden table<string, true>
---@param gap number
---@param isStack boolean
---@param around beat.BarAround
---@return beat.BarBox
local function group(theme, width, list, hidden, gap, isStack, around)
	local items = {} ---@type beat.BarBox[]
	local want, least, height, grows = 0, 0, 0, false
	if around.isPage and not isStack then
		-- Shares of a row are of what is left beside the gaps.
		width = math.max(1, width - gap * (#list - 1))
		-- And beside those that say how wide they are.
		local left, count = width, 0
		for _, widget in ipairs(list) do
			local own = said(widget, width, theme)
			if own ~= nil then left = left - own else count = count + 1 end
		end
		around.share = math.floor(math.max(left, width * 0.2) / math.max(1, count))
	end
	for _, widget in ipairs(list) do
		if not hidden[widget.widget] and not (around.noTasks and widget.widget == "tasks") and not (widget.width == "aside" and sides.aside == 0) then
			local box = places.measure(theme, width, widget, hidden, around, isStack and around.inner ~= nil)
			-- One that has nothing in it any more takes no room either.
			if box.items == nil or box.items[1] ~= nil then
				local between = items[1] ~= nil and gap or 0
				items[#items + 1] = box
				if isStack then
					want, least, height = math.max(want, box.want), math.max(least, box.least), height + between + box.height
				else
					want, least, height = want + between + box.want, least + between + box.least, math.max(height, box.height)
				end
				grows = grows or box.grows
			end
		end
	end
	return { widget = { widget = isStack and "stack" or "row" }, want = want, least = least, height = height, tall = height, grows = grows, items = items, gap = gap, pad = 0 }
end

---@param theme beat.Theme
---@param width number # The window's
---@param widget beat.Widget
---@param hidden table<string, true>
---@param around beat.BarAround
---@param isColumn boolean? # In the sidebar, under others
---@return beat.BarBox
function places.measure(theme, width, widget, hidden, around, isColumn)
	local kind = widget.widget
	local isUnder = isColumn == true
	if around.isPage then isColumn = isUnder and WIDE[kind] == true end
	if kind == "row" or kind == "stack" then
		local own, pad = said(widget, width, theme), theme:px(widget.pad or 0)
		local hasPart = around.isPage and widgets.hasPart(widget)
		local isStack = kind == "stack" or hasPart == true and around.isNarrow == true
		local inside, inner, share = width, around.inner, around.share
		if around.isPage then
			inside = math.max(1, (own or not isUnder and share or width) - pad * 2)
			around.inner = inside
		end
		local box = group(theme, inside, widget.items or {}, hidden, theme:px(widget.gap or ROW_GAP), isStack, around)
		around.inner, around.share = inner, share
		box.widget, box.isStack, box.isTop = widget, isStack, hasPart
		box.pad = pad
		if hasPart and own == nil then
			box.want, box.least, box.grows = inside, math.min(inside, box.least), isUnder
		end
		box.want, box.least, box.height = box.want + pad * 2, box.least + pad * 2, box.height + pad * 2
		if own ~= nil then box.want, box.least, box.grows = own, math.min(own, box.least), false end
		if widget.height ~= nil then box.height = theme:px(widget.height) end
		return box
	end
	if kind == "free" then
		-- As large as it says, and what is in it is where that says, from its corner. Leaving any of it out makes no room.
		local own, tall = said(widget, width, theme) or theme:px(FREE_WIDTH), theme:px(widget.height or FREE_HEIGHT)
		local items = group(theme, width, widget.items or {}, NOTHING, 0, false, around).items or {}
		return { widget = widget, want = own, least = own, grows = false, height = tall, tall = tall, gap = 0, pad = 0, items = items }
	end
	local size = type(widget.size) == "number" and theme:px(widget.size --[[@as number]]) or nil
	local own = said(widget, width, theme)
	local rows, rowHeight ---@type number?, number?
	local want, height, least, grows = 0, 0, nil, false ---@type number, number, number?, boolean
	if kind == "cover" then
		want = size or isColumn and around.inner or theme:px(COVER)
		if isColumn then want = math.min(want, assert(around.inner)) end
		height = want
	elseif kind == "text" then
		want = own or isColumn and around.inner or theme:px(TEXT_WIDTH)
		-- One over what is beside the page stays over that.
		least = type(widget.width) == "string" and sides[widget.width] ~= nil and want or math.min(want, theme:px(TEXT_LEAST))
		height = theme:type(type(widget.size) == "string" and widget.size --[[@as string]] or "base")
		local numbers = widget.digits and theme:image("digits") or nil
		if numbers ~= nil then height = math.floor(numbers.height * numbers.scale + 0.5) end
		local letters = widget.letters and theme:image("letters") or nil
		if letters ~= nil then height = math.floor(letters.height / 3 * letters.scale + 0.5) end
	elseif kind == "progress" then
		least = theme:px(PROGRESS_LEAST)
		want, grows = math.max(least, own or 0), own == nil
		height = math.max(widget.clocks and progress.height(theme) or theme:px(PROGRESS_HEIGHT), theme:px(widget.thickness or PROGRESS_THICKNESS))
	elseif kind == "controls" then
		local buttons = places.buttonsOf(widget)
		local play = theme:px(widget.playSize or PLAY)
		size = size or theme:px(BUTTON)
		for at, name in ipairs(buttons) do
			local own = widget.keyWidth ~= nil and theme:px(widget.keyWidth) or name == "play" and play or size
			want = want + (at > 1 and theme:px(widget.gap or GAP) or 0) + own
			height = math.max(height, name == "play" and play or size)
		end
	elseif kind == "volume" then
		height = size or theme:px(SIDE_BUTTON)
		want = height
		if widget.slider == "open" or around.isPlain then
			local before = widget.icon == false and 0 or height + theme:px(ROW_GAP)
			want = before + (own or theme:px(SLIDER_WIDTH))
			least = math.min(want, before + theme:px(TEXT_LEAST))
		end
	elseif kind == "open" then
		want = size or theme:px(SIDE_BUTTON)
		height = want
	elseif kind == "visualizer" then
		want, height = own or theme:px(METER_WIDTH), theme:px(widget.height or METER_HEIGHT)
		if isColumn and own == nil then want = assert(around.inner) end
		least = math.min(want, theme:px(TEXT_LEAST))
	elseif kind == "picture" then
		height = theme:px(widget.height or COVER)
		want = own or height
		-- One that is wider than the sidebar is smaller, and as tall as that makes it.
		local inner = isColumn and around.inner or want
		if want > inner then want, height = inner, math.floor(height * inner / want + 0.5) end
	elseif kind == "part" then
		want = own or isColumn and around.inner or around.share or width
		height = around.part ~= nil and around.part(widget, want) or 0
		-- One with nothing to show takes no room.
		if height <= 0 then return { widget = widget, want = 0, least = 0, grows = false, height = 0, tall = 0, gap = 0, pad = 0, items = {} } end
		grows = isColumn == true and own == nil
	elseif kind == "fader" then
		want, height = own or theme:px(20), theme:px(widget.height or 120)
	elseif kind == "curve" then
		want, height = own or isColumn and around.inner or theme:px(METER_WIDTH * 2), theme:px(widget.height or 60)
		least = math.min(want, theme:px(TEXT_LEAST))
	elseif kind == "drag" then
		want, height, grows = own or theme:px(TEXT_LEAST), theme:px(widget.height or 20), own == nil
	elseif kind == "rating" then
		height = size or theme:px(STAR)
		want = height * 5 + theme:px(STAR_GAP) * 4
	elseif kind == "spacer" then
		want, least = own or theme:px(SPACER), 0
		grows = around.isPage == true and own == nil and not isColumn
		if isColumn then want, height = 0, want end
	elseif kind == "divider" then
		want, height, grows = 1, isColumn and 1 or theme:px(COVER * 0.6), isColumn == true
	elseif kind == "logo" then
		want, least, height, grows = theme:px(LOGO_WIDTH), theme:px(LOGO), theme:px(isColumn and LOGO_HEIGHT or LINK), isColumn == true
	elseif kind == "links" then
		if isColumn then
			local count = around.links ~= nil and around.links(widget) or 3
			-- As they are without a skin: some room over them, and none under.
			height = theme:space(42) * count + math.max(0, count - 1) * theme:px(LINK_GAP) + theme:px(20)
			grows, least = true, 0
		elseif widget.isPlain and around.app ~= nil then
			local _, across = places.linkWidths(around.app, theme, widget)
			want, height = across, theme:px(LINK)
		else
			local count = widget.pages ~= nil and #widget.pages or 3
			want, height = count * theme:px(type(widget.width) == "number" and widget.width --[[@as number]] or widget.labels == false and LINK_ICON or LINK_WIDTH) + math.max(0, count - 1) * theme:px(LINK_GAP), theme:px(LINK)
		end
	elseif kind == "playlists" then
		rows = math.min(widget.count or 3, around.playlists or 3) + (widget.create == false and 0 or 1)
		rowHeight = theme:space(PLAYLIST)
		height = places.playlistsHeight(theme, widget, rows, rowHeight)
		grows, least = true, 0
	elseif kind == "menu" then
		local _, across = menuTitles.of(theme, widget.menus)
		want, height = across, theme:px(menuTitles.HEIGHT)
	elseif kind == "tree" then
		rowHeight = theme:space(BRANCH)
		want, least, grows, height = around.inner or 0, theme:px(TREE_WIDTH), true, rowHeight * BRANCHES_LEAST
	elseif kind == "queue" or kind == "artists" then
		rowHeight = size or theme:space(SIDE_ROW)
		want, least, grows, height = around.inner or 0, theme:px(TREE_WIDTH), true, rowHeight * SIDE_ROWS_LEAST
	elseif kind == "letters" then
		height = size or theme:px(LETTER)
		want, least = height * 27, math.min(height, theme:px(12)) * 27
	elseif kind == "search" then
		least = theme:px(SEARCH_LEAST)
		want, height, grows = math.max(least, own or 0), theme:px(SEARCH_HEIGHT), own == nil
	elseif kind == "back" or kind == "forward" or kind == "tasks" or kind == "settings" then
		want = size or theme:px(ICON)
		height = want
	else
		local definition = widgets.definitionOf(kind)
		if definition ~= nil then
			want = own or (isUnder or around.isPage) and (isUnder and around.inner or around.share) or theme:px(definition.width or definition.height)
			if isUnder and around.inner ~= nil then want = math.min(want, around.inner) end
			height, least, grows = theme:px(widget.height or definition.height), math.min(want, theme:px(TEXT_LEAST)), isUnder and own == nil
		end
	end
	return { widget = widget, want = want, least = least or want, grows = grows, height = height, tall = height, gap = 0, pad = 0, isColumn = isColumn, rows = rows, rowHeight = rowHeight }
end

--- How tall a list of playlists is.
---@param theme beat.Theme
---@param widget beat.Widget
---@param rows number
---@param rowHeight number
---@return number
function places.playlistsHeight(theme, widget, rows, rowHeight)
	local head = widget.heading == false and 0 or theme:px(HEADING) + theme:px(4)
	return head + rows * rowHeight + math.max(0, rows - 1) * theme:px(PLAYLIST_GAP)
end

---@type string[]
places.BUTTONS = { "shuffle", "previous", "play", "next", "repeat" }

local FRAME = { close = true, minimize = true, maximize = true } ---@type table<string, true?>
local unframed = setmetatable({}, { __mode = "k" }) ---@type table<beat.Widget, { from: string[], hasLyrics: boolean, list: string[] }?>

--- The buttons of controls. The one for lyrics is there with the plugin that has them. Where a skin can't have a title bar of its own, the desktop's has those of the window already;
--- ones the skin has in a picture stay, as it has a hole without them.
---@param widget beat.Widget
---@return string[]
function places.buttonsOf(widget)
	local said = widget.buttons or places.BUTTONS
	if widget.isHidden or widget.pictures ~= nil then return said end
	local hasLyrics = widgets.added.lyrics ~= nil
	if windowFrame.isSupported and hasLyrics then return said end
	local kept = unframed[widget]
	if kept == nil or kept.from ~= said or kept.hasLyrics ~= hasLyrics then
		local list = {} ---@type string[]
		for _, name in ipairs(said) do
			if (windowFrame.isSupported or not FRAME[name]) and (hasLyrics or name ~= "lyrics") then list[#list + 1] = name end
		end
		kept = { from = said, hasLyrics = hasLyrics, list = list }
		unframed[widget] = kept
	end
	return kept.list
end

--- How wide each of a row is, in the room there is for all of them.
---@param boxes beat.BarBox[]
---@param room number # Without what is between them
---@return number[]
local function shared(boxes, room)
	local want, slack, growing = 0, 0, 0
	for _, box in ipairs(boxes) do
		want, slack = want + box.want, slack + box.want - box.least
		if box.grows then growing = growing + 1 end
	end
	local widths = {} ---@type number[]
	local over = want - room
	for at, box in ipairs(boxes) do
		local width = box.want
		if over > 0 and slack > 0 then
			width = width - math.ceil((box.want - box.least) * math.min(1, over / slack))
		elseif over < 0 and box.grows then
			width = width + math.floor(-over / growing)
		end
		widths[at] = math.max(box.least, width)
	end
	return widths
end

---@param theme beat.Theme
---@param list beat.BarPlace[]
---@param box beat.BarBox
---@param x number
---@param y number
---@param width number
---@param spots beat.BarSpot[]
---@param parent beat.Widget[]
local function put(theme, list, box, x, y, width, spots, parent)
	local widget, items = box.widget, box.items
	if widget.x ~= nil then x = x + theme:px(widget.x) end
	if widget.y ~= nil then y = y + theme:px(widget.y) end
	spots[#spots + 1] = { widget = widget, parent = parent, items = widget.items, isStack = widget.widget == "stack", x = x, y = y, width = width, height = box.height }
	parent = widget.items or parent
	if items == nil then
		if widget.pad ~= nil then
			local pad = theme:px(widget.pad)
			x, width = x + pad, math.max(1, width - pad * 2)
		end
		if widget.widget ~= "spacer" then list[#list + 1] = { widget = widget, isColumn = box.isColumn, rows = box.rows, rowHeight = box.rowHeight, x = x, y = y, width = width, height = box.height } end
		return
	end
	-- One with a face of its own is drawn under what is in it.
	if widget.widget == "free" then
		list[#list + 1] = { widget = widget, x = x, y = y, width = width, height = box.height }
		for _, item in ipairs(items) do put(theme, list, item, x, y, item.want, spots, parent) end
		return
	end
	if (widget.fill ~= nil or widget.edge ~= nil) and items[1] ~= nil then list[#list + 1] = { widget = widget, x = x, y = y, width = width, height = box.height } end
	local pad = box.pad
	local inside = box.height - pad * 2
	x, y, width = x + pad, y + pad, width - pad * 2
	if widget.widget == "stack" or box.isStack then
		-- One that is taller than it says hangs over its lower end.
		if box.tall < inside then y = y + math.floor((inside - box.tall) / 2) end
		for _, item in ipairs(items) do
			local own = item.grows and width or math.min(width, item.want)
			local spare = width - own
			put(theme, list, item, x + (widget.align == "end" and spare or widget.align == "center" and math.floor(spare / 2) or 0), y, own, spots, parent)
			y = y + item.height + box.gap
		end
	else
		local widths = shared(items, width - box.gap * (#items - 1))
		for at, item in ipairs(items) do
			local own = assert(widths[at])
			put(theme, list, item, x, box.isTop and y or y + math.floor((inside - item.height) / 2), own, spots, parent)
			x = x + own + box.gap
		end
	end
end

--- Places everything a bar has, for a window this wide.
---@param theme beat.Theme
---@param width number
---@param layout beat.PlayerBarLayout? # Default the one the theme has
---@param around beat.BarAround? # For a bar that is not the player bar
---@return beat.BarPlaces
function places.of(theme, width, layout, around)
	around = around or {}
	layout = layout or widgets.barOf(theme.playerBar)
	local gap = theme:px(layout.gap or GAP)
	local apart, padding = theme:px(layout.apart or APART), layout.padding == nil and around.padding or theme:px(layout.padding or PADDING)
	local inner = width - padding * 2
	local hidden = {} ---@type table<string, true>
	local groups, room = {}, 0 ---@type beat.BarBox[], number
	for step = 0, #LEAST do
		if step > 0 then hidden[assert(LEAST[step])] = true end
		groups = {
			group(theme, width, layout.left or {}, hidden, gap, false, around),
			group(theme, width, layout.center or {}, hidden, gap, false, around),
			group(theme, width, layout.right or {}, hidden, gap, false, around)
		}
		local least, count = 0, 0
		for _, box in ipairs(groups) do
			if box.items?.[1] ~= nil then least, count = least + box.least, count + 1 end
		end
		room = inner - math.max(0, count - 1) * apart
		if least <= room then break end
	end

	local list = {} ---@type beat.BarPlace[]
	local spots = {} ---@type beat.BarSpot[]
	local height = around.height or metrics.playerBarHeight(theme)
	--- A whole part of the bar, which has something in it or not.
	---@param of beat.Widget[]
	---@param box beat.BarBox
	---@param x number
	---@param y number
	---@param own number
	---@param tall number
	local function part(of, box, x, y, own, tall)
		spots[#spots + 1] = { items = of, isStack = false, x = x, y = y, width = own, height = tall }
		-- The part is no widget of its own: what is in it is placed as a row without one.
		local row = { widget = "row", items = of } ---@type beat.Widget
		local at = #spots + 1
		box.widget = row
		put(theme, list, box, x, y + math.floor((tall - box.height) / 2), own, spots, of)
		table.remove(spots, at)
	end
	---@param edge beat.Widget[]?
	---@param isTop boolean
	---@return number
	local function along(edge, isTop)
		local box = group(theme, width, edge or {}, {}, gap, false, around)
		if box.items?.[1] == nil then
			if edge ~= nil then spots[#spots + 1] = { items = edge, isStack = false, isEdge = true, x = 0, y = isTop and 0 or height - 2, width = width, height = 2 } end
			return 0
		end
		local own = box.grows and width or math.min(width, box.want)
		part(assert(edge), box, math.floor((width - own) / 2), isTop and 0 or height - box.height, own, box.height)
		return box.height
	end
	local top, bottom = along(layout.top, true), along(layout.bottom, false)

	local left, center, right = assert(groups[1]), assert(groups[2]), assert(groups[3])
	local widths = shared(groups, room)
	local leftWidth, centerWidth, rightWidth = assert(widths[1]), assert(widths[2]), assert(widths[3])
	---@param of beat.Widget[]?
	---@param box beat.BarBox
	---@param x number
	---@param own number
	local function place(of, box, x, own)
		if of == nil then return end
		if box.items?.[1] ~= nil then
			part(of, box, x, top, own, height - top - bottom)
		else
			spots[#spots + 1] = { items = of, isStack = false, x = x, y = top, width = 2, height = height - top - bottom }
		end
	end
	place(layout.left, left, padding, leftWidth)
	place(layout.right, right, width - padding - rightWidth, rightWidth)
	local from = padding + (leftWidth > 0 and leftWidth + apart or 0)
	local to = width - padding - (rightWidth > 0 and rightWidth + apart or 0) - centerWidth
	local x = layout.between and math.floor((from + to) / 2) or math.floor((width - centerWidth) / 2)
	place(layout.center, center, math.max(from, math.min(to, x)), centerWidth)
	return { height = height, list = list, spots = spots }
end

--- Places everything the sidebar has: one list down from its top and one that ends at its bottom.
---@param theme beat.Theme
---@param width number # The sidebar's
---@param height number
---@param layout beat.PlayerBarLayout
---@param around beat.BarAround
---@return beat.BarPlaces
function places.column(theme, width, height, layout, around)
	local pad, gap = theme:px(layout.padding or 16), theme:px(layout.gap or 4)
	local inner = math.max(1, width - pad * 2)
	around.inner, around.isPlain = inner, true
	local hidden = {} ---@type table<string, true>
	-- There is no room for words where it is folded in.
	if inner < theme:px(FOLDED_INNER) then hidden.text = true end
	local groups = {} ---@type beat.BarBox[]
	local lists = { layout.top or {}, layout.bottom or {} }
	-- The logo has room of its own around it, and anything else is not to touch the top of the window.
	local first = layout.top?.[1]
	local lead = first ~= nil and first.widget ~= "logo" and layout.padding ~= 0 and theme:px(12) or 0
	local playlistsBox, treeBox ---@type beat.BarBox?, beat.BarBox?
	--- How tall the two lists are, after something in them is another height.
	local function tally()
		for _, side in ipairs(groups) do
			local tallest = -gap
			for _, item in ipairs(side.items or {}) do tallest = tallest + item.height + gap end
			side.height = math.max(0, tallest)
			side.tall = side.height
		end
	end
	for step = 0, #LEAST_BESIDE do
		if step > 0 then hidden[assert(LEAST_BESIDE[step])] = true end
		local total = 0
		playlistsBox, treeBox = nil, nil
		for side, widgetsOf in ipairs(lists) do
			local items, tall = {}, 0 ---@type beat.BarBox[], number
			for _, widget in ipairs(widgetsOf) do
				if not hidden[widget.widget] then
					local box = places.measure(theme, inner, widget, hidden, around, true)
					-- What is too wide for a sidebar that is folded in gives up what matters least in it.
					if box.least > inner then
						local without = {} ---@type table<string, true>
						for kind in pairs(hidden) do without[kind] = true end
						for _, kind in ipairs(LEAST_BESIDE) do
							without[kind] = true
							if box.least > inner and not without[widget.widget] then box = places.measure(theme, inner, widget, without, around, true) end
						end
					end
					if box.least <= inner and (box.items == nil or box.items[1] ~= nil) then
						tall = tall + (items[1] ~= nil and gap or 0) + box.height
						items[#items + 1] = box
						if widget.widget == "playlists" then playlistsBox = box end
						if FILLS[widget.widget] then treeBox = treeBox or box end
					end
				end
			end
			groups[side] = { widget = { widget = "stack", align = layout.align or "center" }, want = inner, least = inner, height = tall, tall = tall, grows = true, items = items, gap = gap, pad = 0 }
			total = total + tall
		end
		-- Playlists are lower first, and then fewer.
		local over = total + lead - height + theme:px(layout.bottom?.[1] ~= nil and 12 or 0)
		if playlistsBox ~= nil and over > 0 then
			local box, before = playlistsBox, playlistsBox.height
			local rows, room = assert(box.rows), before - over - places.playlistsHeight(theme, box.widget, 0, 0)
			local between = theme:px(PLAYLIST_GAP)
			local tall = math.floor((room + between) / math.max(1, rows)) - between
			if tall < theme:px(PLAYLIST_LEAST) then
				tall = theme:px(PLAYLIST_LEAST)
				rows = math.max(0, math.min(rows, math.floor((room + between) / (tall + between))))
			end
			box.rows, box.rowHeight = rows, math.min(assert(box.rowHeight), tall)
			box.height = places.playlistsHeight(theme, box.widget, rows, assert(box.rowHeight))
			box.tall = box.height
			over = over - (before - box.height)
			tally()
		end
		if over <= 0 then
			-- What is left is the tree's.
			local spare = -over - (layout.bottom?.[1] == nil and theme:px(12) or 0)
			if treeBox ~= nil and spare > 0 then
				treeBox.height = treeBox.height + spare
				treeBox.tall = treeBox.height
				tally()
			end
			break
		end
	end

	local list, spots = {}, {} ---@type beat.BarPlace[], beat.BarSpot[]
	for side, box in ipairs(groups) do
		local of = assert(lists[side])
		local isTop, floor = side == 1, theme:px(12)
		local y = isTop and lead or height - floor - box.height
		if box.items?.[1] == nil then
			if (isTop and layout.top or layout.bottom) ~= nil then
				local tall = theme:px(40)
				spots[#spots + 1] = { items = of, isStack = true, x = pad, y = isTop and floor or height - floor - tall, width = inner, height = tall }
			end
		else
			spots[#spots + 1] = { items = of, isStack = true, x = pad, y = y, width = inner, height = box.height }
			box.widget.items = of
			local at = #spots + 1
			put(theme, list, box, pad, y, inner, spots, of)
			table.remove(spots, at)
		end
	end
	return { height = height, list = list, spots = spots }
end

--- Places everything a page has, from its top down. It is as tall as that comes to.
---@param theme beat.Theme
---@param width number
---@param layout beat.PlayerBarLayout
---@param around beat.BarAround
---@return beat.BarPlaces
function places.page(theme, width, layout, around)
	around.inner, around.isPlain, around.isPage = width, true, true
	local of = layout.items or {}
	local box = group(theme, width, of, {}, theme:px(layout.gap or PAGE_GAP), true, around)
	box.widget = { widget = "stack", align = layout.align, items = of }
	local list, spots = {}, {} ---@type beat.BarPlace[], beat.BarSpot[]
	spots[1] = { items = of, isStack = true, x = 0, y = 0, width = width, height = math.max(box.height, theme:px(60)) }
	put(theme, list, box, 0, 0, width, spots, of)
	-- The page is no widget of its own.
	table.remove(spots, 2)
	return { height = box.height, list = list, spots = spots }
end

return places
