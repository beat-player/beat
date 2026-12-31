-- Where each widget of the player bar goes. The middle group is in the middle of the window, or as near to it as the
-- ones beside it leave room for. What can be narrower gives way when there is too little room, and then the widgets
-- that matter least are left out: the controls never are.
local metrics = require("beat.app.components.helpers.metrics")
local progress = require("beat.app.components.progress")
local widgets = require("beat.app.services.appearance.widgets")

local places = {}

local PADDING, APART, GAP, ROW_GAP = 24, 32, 10, 8
local COVER, BUTTON, PLAY, SIDE_BUTTON = 40, 28, 38, 30
local TEXT_WIDTH, TEXT_LEAST = 210, 60
local PROGRESS_LEAST, PROGRESS_HEIGHT, PROGRESS_THICKNESS = 120, 12, 3
local SLIDER_WIDTH = 100
local METER_WIDTH, METER_HEIGHT = 120, 32
local SPACER = 16

--- What goes first when there is not enough room.
local LEAST = { "spacer", "picture", "visualizer", "open", "cover", "volume", "text", "progress" }

---@class beat.BarPlace
---@field widget beat.Widget
---@field x number
---@field y number
---@field width number
---@field height number

--- Where anything of the bar is, drawn or not: what the editor points at.
---@class beat.BarSpot
---@field widget beat.Widget? # Nothing for a whole part of the bar
---@field parent beat.Widget[]? # The list it is in
---@field items beat.Widget[]? # And the one in it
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
---@field tall number # What is in it, where that is more than its height

---@param widget beat.Widget
---@param width number # The window's
---@param theme beat.Theme
---@return number?
local function said(widget, width, theme)
	local value = widget.width
	if type(value) == "string" then return math.floor(width * assert(tonumber(value:match("^[%d%.]+"))) / 100) end
	return value ~= nil and theme:px(value) or nil
end

---@param theme beat.Theme
---@param width number
---@param list beat.Widget[]
---@param hidden table<string, true>
---@param gap number
---@param isStack boolean
---@return beat.BarBox
local function group(theme, width, list, hidden, gap, isStack)
	local items = {} ---@type beat.BarBox[]
	local want, least, height, grows = 0, 0, 0, false
	for _, widget in ipairs(list) do
		if not hidden[widget.widget] then
			local box = places.measure(theme, width, widget, hidden)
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
---@return beat.BarBox
function places.measure(theme, width, widget, hidden)
	local kind = widget.widget
	if kind == "row" or kind == "stack" then
		local box = group(theme, width, widget.items or {}, hidden, theme:px(widget.gap or ROW_GAP), kind == "stack")
		box.widget = widget
		local own, pad = said(widget, width, theme), theme:px(widget.pad or 0)
		box.pad = pad
		box.want, box.least, box.height = box.want + pad * 2, box.least + pad * 2, box.height + pad * 2
		if own ~= nil then box.want, box.least, box.grows = own, math.min(own, box.least), false end
		if widget.height ~= nil then box.height = theme:px(widget.height) end
		return box
	end
	local size = type(widget.size) == "number" and theme:px(widget.size --[[@as number]]) or nil
	local own = said(widget, width, theme)
	local want, height, least, grows = 0, 0, nil, false ---@type number, number, number?, boolean
	if kind == "cover" then
		want = size or theme:px(COVER)
		height = want
	elseif kind == "text" then
		want = own or theme:px(TEXT_WIDTH)
		least = math.min(want, theme:px(TEXT_LEAST))
		height = theme:type(type(widget.size) == "string" and widget.size --[[@as string]] or "base")
	elseif kind == "progress" then
		least = theme:px(PROGRESS_LEAST)
		want, grows = math.max(least, own or 0), own == nil
		height = math.max(widget.clocks and progress.height(theme) or theme:px(PROGRESS_HEIGHT), theme:px(widget.thickness or PROGRESS_THICKNESS))
	elseif kind == "controls" then
		local buttons = widget.buttons or places.BUTTONS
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
		if widget.slider == "open" then
			want = height + theme:px(ROW_GAP) + (own or theme:px(SLIDER_WIDTH))
			least = math.min(want, height + theme:px(ROW_GAP) + theme:px(TEXT_LEAST))
		end
	elseif kind == "open" then
		want = size or theme:px(SIDE_BUTTON)
		height = want
	elseif kind == "visualizer" then
		want, height = own or theme:px(METER_WIDTH), theme:px(widget.height or METER_HEIGHT)
		least = math.min(want, theme:px(TEXT_LEAST))
	elseif kind == "picture" then
		height = theme:px(widget.height or COVER)
		want = own or height
	elseif kind == "spacer" then
		want, least = own or theme:px(SPACER), 0
	end
	return { widget = widget, want = want, least = least or want, grows = grows, height = height, tall = height, gap = 0, pad = 0 }
end

---@type string[]
places.BUTTONS = { "shuffle", "previous", "play", "next", "repeat" }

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
		if widget.widget ~= "spacer" then list[#list + 1] = { widget = widget, x = x, y = y, width = width, height = box.height } end
		return
	end
	-- One with a face of its own is drawn under what is in it.
	if (widget.fill ~= nil or widget.edge ~= nil) and items[1] ~= nil then list[#list + 1] = { widget = widget, x = x, y = y, width = width, height = box.height } end
	local pad = box.pad
	local inside = box.height - pad * 2
	x, y, width = x + pad, y + pad, width - pad * 2
	if widget.widget == "stack" then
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
			put(theme, list, item, x, y + math.floor((inside - item.height) / 2), own, spots, parent)
			x = x + own + box.gap
		end
	end
end

--- Places everything a bar has, for a window this wide.
---@param theme beat.Theme
---@param width number
---@param layout beat.PlayerBarLayout? # Default the one the theme has
---@return beat.BarPlaces
function places.of(theme, width, layout)
	layout = layout or theme.playerBar or widgets.DEFAULT
	local gap = theme:px(layout.gap or GAP)
	local apart, padding = theme:px(layout.apart or APART), theme:px(layout.padding or PADDING)
	local inner = width - padding * 2
	local hidden = {} ---@type table<string, true>
	local groups, room = {}, 0 ---@type beat.BarBox[], number
	for step = 0, #LEAST do
		if step > 0 then hidden[assert(LEAST[step])] = true end
		groups = {
			group(theme, width, layout.left or {}, hidden, gap, false),
			group(theme, width, layout.center or {}, hidden, gap, false),
			group(theme, width, layout.right or {}, hidden, gap, false)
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
	local height = metrics.playerBarHeight(theme)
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
		local box = group(theme, width, edge or {}, {}, gap, false)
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

return places
