-- What can be done to the bars and the sidebar while they are arranged by hand: finding a widget in them, taking one out,
-- putting one in, and where one that is held over them would go. Only the layout is changed; nothing here draws.
local widgets = require("beat.app.services.appearance.widgets")

local barEdit = {}

--- What is in each part of the window that can be arranged.
---@alias beat.SkinLayouts table<beat.WidgetArea, beat.PlayerBarLayout?>

---@class beat.BarSlot
---@field list beat.Widget[] # Where it would go
---@field index number # And before which of those
---@field x number # The line that shows it, in the bar
---@field y number
---@field width number
---@field height number

--- What a widget of each kind is when it is new, in the order they are offered.
---@class beat.WidgetKind
---@field label string
---@field short string? # For a font it is too wide in
---@field icon string
---@field make beat.Widget

---@type beat.WidgetKind[]
-- All of the equalizer beside each other.
local FADERS = {} ---@type beat.Widget[]
for band = 0, 10 do FADERS[band + 1] = { widget = "fader", band = band, width = 20, height = 120 } end

barEdit.KINDS = {
	{ label = "Cover", icon = "disc", make = { widget = "cover" } },
	{ label = "Text", icon = "edit", make = { widget = "text", show = "title" } },
	{ label = "Progress", short = "Bar", icon = "listNumber", make = { widget = "progress", width = 240 } },
	{ label = "Buttons", short = "Keys", icon = "play", make = { widget = "controls" } },
	{ label = "Volume", short = "Vol", icon = "volume", make = { widget = "volume", slider = "open" } },
	{ label = "Visualizer", short = "Vis", icon = "musicalNote", make = { widget = "visualizer" } },
	{ label = "Arrow", icon = "chevronUp", make = { widget = "open" } },
	{ label = "Picture", short = "Pic", icon = "library", make = { widget = "picture" } },
	{ label = "Space", icon = "add", make = { widget = "spacer" } },
	{ label = "Line", icon = "add", make = { widget = "divider" } },
	{ label = "Logo", icon = "disc", make = { widget = "logo" } },
	{ label = "Pages", icon = "home", make = { widget = "links" } },
	{ label = "Playlists", short = "Lists", icon = "playlists", make = { widget = "playlists" } },
	{ label = "Library tree", short = "Tree", icon = "library", make = { widget = "tree" } },
	{ label = "Artists", icon = "people", make = { widget = "artists" } },
	{ label = "Queue", icon = "queue", make = { widget = "queue" } },
	{ label = "Menus", icon = "viewList", make = { widget = "menu" } },
	{ label = "Search", icon = "search", make = { widget = "search" } },
	{ label = "Back", icon = "chevronLeft", make = { widget = "back" } },
	{ label = "Forward", short = "Fwd", icon = "chevronRight", make = { widget = "forward" } },
	{ label = "Tasks", icon = "queue", make = { widget = "tasks" } },
	{ label = "Settings", short = "Set", icon = "settings", make = { widget = "settings" } },
	{ label = "Equalizer", short = "EQ", icon = "equalizer", make = { widget = "row", gap = 6, items = FADERS } },
	{ label = "Equalizer curve", short = "Curve", icon = "equalizer", make = { widget = "curve", width = 240, height = 60 } }
}

--- All there are to take, those of plugins among them.
---@return beat.WidgetKind[]
function barEdit.kinds()
	local made, added = {}, {} ---@type beat.WidgetKind[], string[]
	for at, kind in ipairs(barEdit.KINDS) do made[at] = kind end
	for kind in pairs(widgets.added) do added[#added + 1] = kind end
	table.sort(added)
	for _, kind in ipairs(added) do
		local definition = assert(widgets.definitionOf(kind))
		local make = { widget = kind } --[[@as table<string, unknown>]]
		for key, value in pairs(definition.make or {}) do make[key] = value end
		made[#made + 1] = { label = definition.label, short = definition.short, icon = definition.icon, make = make --[[@as beat.Widget]] }
	end
	return made
end

local NAMES = { row = "Side by side", stack = "Stacked", free = "Free", rating = "Rating", fader = "Fader", drag = "Window handle" } ---@type table<string, string?>
for _, kind in ipairs(barEdit.KINDS) do NAMES[kind.make.widget] = NAMES[kind.make.widget] or kind.label end

--- What the parts of the page that is arranged are called.
---@type table<string, string?>
barEdit.labels = {}

---@param widget beat.Widget
---@return string
function barEdit.name(widget) return widget.part ~= nil and (barEdit.labels[widget.part] or widget.part) or NAMES[widget.widget] or widgets.definitionOf(widget.widget)?.label or widget.widget end

---@generic T
---@param value T
---@return T
function barEdit.copy(value)
	if type(value) ~= "table" then return value end
	local made = {}
	for key, field in pairs(value --[[@as table<unknown, unknown>]]) do made[key] = barEdit.copy(field) end
	return made --[[@as T]]
end

---@param value unknown
---@param made table<unknown, unknown> # Every table that was copied, and what it was copied to
---@return unknown
local function traced(value, made)
	if type(value) ~= "table" then return value end
	local own = {} ---@type table<unknown, unknown>
	made[value] = own
	for key, field in pairs(value --[[@as table<unknown, unknown>]]) do own[key] = traced(field, made) end
	return own
end

---@param list beat.Widget[]
---@param wanted beat.Widget
---@param parent beat.Widget?
---@return beat.Widget[]? list
---@return number? index
---@return beat.Widget? parent
local function findIn(list, wanted, parent)
	for at, widget in ipairs(list) do
		if widget == wanted then return list, at, parent end
		if widget.items ~= nil then
			local found, index, above = findIn(widget.items, wanted, widget)
			if found ~= nil then return found, index, above end
		end
	end
	return nil, nil, nil
end

--- The list a widget is in, where in it, and the row or stack whose list that is.
---@param layouts beat.SkinLayouts
---@param wanted beat.Widget
---@return beat.Widget[]? list
---@return number? index
---@return beat.Widget? parent
---@return beat.WidgetArea? area
function barEdit.find(layouts, wanted)
	for area, layout in pairs(layouts) do
		for _, group in ipairs(widgets.GROUPS) do
			local list = layout?.[group] --[[@as beat.Widget[]?]]
			if list ~= nil then
				local found, index, parent = findIn(list, wanted, nil)
				if found ~= nil then return found, index, parent, area end
			end
		end
	end
	return nil, nil, nil, nil
end

---@param list beat.Widget[]
---@return number
local function countIn(list)
	local count = #list
	for _, widget in ipairs(list) do
		if widget.items ~= nil then count = count + countIn(widget.items) end
	end
	return count
end

--- How many there are, boxes and what is in them.
---@param layout beat.PlayerBarLayout
---@return number
function barEdit.count(layout)
	local count = 0
	for _, group in ipairs(widgets.GROUPS) do count = count + countIn(layout[group] --[[@as beat.Widget[]?]] or {}) end
	return count
end

--- Takes out the rows and stacks that have nothing in them any more and nothing to show without it.
---@param list beat.Widget[]
local function tidy(list)
	for at = #list, 1, -1 do
		local widget = assert(list[at])
		if widget.items ~= nil then
			tidy(widget.items)
			if widget.items[1] == nil then table.remove(list, at) end
		end
	end
end

---@param layouts beat.SkinLayouts
local function tidyAll(layouts)
	for _, layout in pairs(layouts) do
		for _, group in ipairs(widgets.GROUPS) do
			local list = layout ~= nil and layout[group] --[[@as beat.Widget[]?]] or nil
			if list ~= nil then tidy(list) end
		end
	end
end

---@param layouts beat.SkinLayouts
---@param widget beat.Widget
---@return boolean removed
function barEdit.remove(layouts, widget)
	local list, index = barEdit.find(layouts, widget)
	if list == nil or index == nil then return false end
	table.remove(list, index)
	tidyAll(layouts)
	return true
end

--- Puts a widget where a slot says, out of where it was if it was anywhere.
---@param layouts beat.SkinLayouts
---@param widget beat.Widget
---@param slot beat.BarSlot
function barEdit.move(layouts, widget, slot)
	local index = slot.index
	local list, from = barEdit.find(layouts, widget)
	if list ~= nil and from ~= nil then
		table.remove(list, from)
		if list == slot.list and from < index then index = index - 1 end
	end
	table.insert(slot.list, math.min(index, #slot.list + 1), widget)
	tidyAll(layouts)
end

--- What there would be with a widget where a slot says, or without it, and what the widget is in that.
---@param layouts beat.SkinLayouts
---@param widget beat.Widget
---@param slot beat.BarSlot? # Nothing for taken out
---@return beat.SkinLayouts
---@return beat.Widget
function barEdit.tried(layouts, widget, slot)
	local made = {} ---@type table<unknown, unknown>
	local copy = traced(layouts, made) --[[@as beat.SkinLayouts]]
	local own = (made[widget] or barEdit.copy(widget)) --[[@as beat.Widget]]
	-- One whose picture is still to be picked is the room for one.
	if own.widget == "picture" and own.file == nil then own = { widget = "spacer", width = 40 } end
	if slot == nil then
		barEdit.remove(copy, own)
	else
		barEdit.move(copy, own, { list = made[slot.list] --[[@as beat.Widget[] ]], index = slot.index, x = 0, y = 0, width = 0, height = 0 })
	end
	return copy, own
end

--- Adds a new one beside another, or where there is most room for one in a part of the window.
---@param layouts beat.SkinLayouts
---@param widget beat.Widget
---@param beside beat.Widget?
---@param area beat.WidgetArea
function barEdit.add(layouts, widget, beside, area)
	local layout = assert(layouts[area])
	local list, index
	if beside ~= nil then list, index = barEdit.find(layouts, beside) end
	if list == nil or index == nil or list == layouts.playerBar?.behind then
		local group = (area == "sidebarLayout" or area == "asideLayout") and "top" or widgets.pageOf(area) ~= nil and "items" or "center"
		local groups = layout --[[@as table<string, beat.Widget[]?>]]
		local own = groups[group] or {}
		groups[group] = own
		list, index = own, #own
	end
	table.insert(list, index + 1, widget)
end

--- Puts a box around a widget, which others can then be put in.
---@param layouts beat.SkinLayouts
---@param widget beat.Widget
---@return beat.Widget? box
function barEdit.wrap(layouts, widget)
	local list, index = barEdit.find(layouts, widget)
	if list == nil or index == nil then return nil end
	local box = { widget = "row", pad = 6, fill = "display", edge = "sunken", items = { widget } } ---@type beat.Widget
	list[index] = box
	return box
end

--- Takes a box away and leaves what is in it where it is.
---@param layouts beat.SkinLayouts
---@param box beat.Widget
function barEdit.unwrap(layouts, box)
	local list, index = barEdit.find(layouts, box)
	if list == nil or index == nil or box.items == nil then return end
	table.remove(list, index)
	for at, widget in ipairs(box.items) do table.insert(list, index + at - 1, widget) end
end

---@param widget beat.Widget
---@param wanted beat.Widget[]
---@return boolean
local function holds(widget, wanted)
	if widget.items == nil then return false end
	if widget.items == wanted then return true end
	for _, item in ipairs(widget.items) do
		if holds(item, wanted) then return true end
	end
	return false
end

---@param widget beat.Widget
---@param area beat.WidgetArea?
---@return boolean
local function fits(widget, area)
	if area == nil then return true end
	if not widgets.fits(area, widget.widget) then return false end
	for _, item in ipairs(widget.items or {}) do
		if not fits(item, area) then return false end
	end
	return true
end
barEdit.fits = fits

--- How far a point is from a line.
---@param slot beat.BarSlot
---@param x number
---@param y number
---@return number
local function away(slot, x, y)
	local dx = math.max(slot.x - x, 0, x - slot.x - slot.width)
	local dy = math.max(slot.y - y, 0, y - slot.y - slot.height)
	return math.sqrt(dx * dx + dy * dy)
end

--- Where a widget held at a point of the bar would go: the nearest place between two others, or at an end.
---@param boxes beat.BarSpot[]
---@param x number
---@param y number
---@param held beat.Widget? # What it is, which can't go into itself
---@return beat.BarSlot?
function barEdit.slotAt(boxes, x, y, held)
	local best, least = nil, math.huge ---@type beat.BarSlot?, number
	---@param slot beat.BarSlot
	---@param size number # Of what it is in: of two as near, the smaller is what is pointed at
	---@param isEdge boolean? # An edge is as long as the bar, so it has to be pointed at
	local function offer(slot, size, isEdge)
		local distance = away(slot, x, y)
		if isEdge and distance > 8 then return end
		distance = distance + size * 1e-7
		if distance < least then best, least = slot, distance end
	end
	for _, spot in ipairs(boxes) do
		local list = spot.items
		if list ~= nil and (held == nil or not holds(held, list) and fits(held, spot.area)) then
			local size = spot.width * spot.height
			local last ---@type beat.BarSpot?
			local index = 1
			for _, child in ipairs(boxes) do
				if child.parent == list then
					index = 1
					for at, widget in ipairs(list) do
						if widget == child.widget then index = at end
					end
					local isDown = spot.isStack
					if isDown then
						local top = last ~= nil and (last.y + last.height + child.y) / 2 or child.y - 2
						offer({ list = list, index = index, x = spot.x, y = top - 1, width = spot.width, height = 2 }, size)
					else
						local left = last ~= nil and (last.x + last.width + child.x) / 2 or child.x - 3
						offer({ list = list, index = index, x = left - 1, y = spot.y, width = 2, height = spot.height }, size)
					end
					last = child
				end
			end
			if last ~= nil then
				if spot.isStack then
					offer({ list = list, index = index + 1, x = spot.x, y = last.y + last.height + 1, width = spot.width, height = 2 }, size)
				else
					offer({ list = list, index = index + 1, x = last.x + last.width + 2, y = spot.y, width = 2, height = spot.height }, size)
				end
			else
				offer({ list = list, index = 1, x = spot.x, y = spot.y, width = math.max(2, spot.width), height = math.max(2, spot.height) }, size, spot.isEdge)
			end
		end
	end
	return best
end

--- The widget under a point: the smallest one there.
---@param boxes beat.BarSpot[]
---@param x number
---@param y number
---@return beat.Widget?
function barEdit.widgetAt(boxes, x, y)
	local found, least = nil, math.huge ---@type beat.Widget?, number
	for _, spot in ipairs(boxes) do
		local widget = spot.widget
		-- A thin line is hard to hit, so it is a little larger than it looks.
		local spare = math.max(0, (14 - spot.height) / 2)
		if widget ~= nil and x >= spot.x and x <= spot.x + spot.width and y >= spot.y - spare and y <= spot.y + spot.height + spare then
			local size = spot.width * spot.height
			if size < least then found, least = widget, size end
		end
	end
	return found
end

return barEdit
