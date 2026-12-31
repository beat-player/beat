-- What can be done to a player bar while it is arranged by hand: finding a widget in it, taking one out, putting one in,
-- and where one that is held over the bar would go. Only the layout is changed; nothing here draws.
local widgets = require("beat.app.services.appearance.widgets")

local barEdit = {}

---@class beat.BarSlot
---@field list beat.Widget[] # Where it would go
---@field index number # And before which of those
---@field x number # The line that shows it, in the bar
---@field y number
---@field width number
---@field height number

--- What a widget of each kind is when it is new, in the order they are offered.
---@type { label: string, icon: string, make: beat.Widget }[]
barEdit.KINDS = {
	{ label = "Cover", icon = "disc", make = { widget = "cover" } },
	{ label = "Text", icon = "edit", make = { widget = "text", show = "title" } },
	{ label = "Progress", icon = "listNumber", make = { widget = "progress", width = 240 } },
	{ label = "Buttons", icon = "play", make = { widget = "controls" } },
	{ label = "Volume", icon = "volume", make = { widget = "volume", slider = "open" } },
	{ label = "Visualizer", icon = "musicalNote", make = { widget = "visualizer" } },
	{ label = "Arrow", icon = "chevronUp", make = { widget = "open" } },
	{ label = "Picture", icon = "library", make = { widget = "picture" } },
	{ label = "Space", icon = "add", make = { widget = "spacer" } }
}

local NAMES = { row = "Side by side", stack = "Stacked" }
for _, kind in ipairs(barEdit.KINDS) do NAMES[kind.make.widget] = kind.label end

---@param widget beat.Widget
---@return string
function barEdit.name(widget) return NAMES[widget.widget] or widget.widget end

---@generic T
---@param value T
---@return T
function barEdit.copy(value)
	if type(value) ~= "table" then return value end
	local made = {}
	for key, field in pairs(value --[[@as table<unknown, unknown>]]) do made[key] = barEdit.copy(field) end
	return made --[[@as T]]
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
---@param layout beat.PlayerBarLayout
---@param wanted beat.Widget
---@return beat.Widget[]? list
---@return number? index
---@return beat.Widget? parent
function barEdit.find(layout, wanted)
	for _, group in ipairs(widgets.GROUPS) do
		local list = layout[group] --[[@as beat.Widget[]?]]
		if list ~= nil then
			local found, index, parent = findIn(list, wanted, nil)
			if found ~= nil then return found, index, parent end
		end
	end
	return nil, nil, nil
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
---@param keep beat.Widget[]? # One that something is about to be put in
local function tidy(list, keep)
	for at = #list, 1, -1 do
		local widget = assert(list[at])
		if widget.items ~= nil then
			tidy(widget.items, keep)
			if widget.items[1] == nil and widget.items ~= keep then table.remove(list, at) end
		end
	end
end

---@param layout beat.PlayerBarLayout
---@param widget beat.Widget
---@return boolean removed
function barEdit.remove(layout, widget)
	local list, index = barEdit.find(layout, widget)
	if list == nil or index == nil then return false end
	table.remove(list, index)
	for _, group in ipairs(widgets.GROUPS) do
		if layout[group] ~= nil then tidy(layout[group] --[[@as beat.Widget[] ]]) end
	end
	return true
end

--- Puts a widget where a slot says, out of where it was if it was anywhere.
---@param layout beat.PlayerBarLayout
---@param widget beat.Widget
---@param slot beat.BarSlot
function barEdit.move(layout, widget, slot)
	local index = slot.index
	local list, from = barEdit.find(layout, widget)
	if list ~= nil and from ~= nil then
		table.remove(list, from)
		if list == slot.list and from < index then index = index - 1 end
	end
	table.insert(slot.list, math.min(index, #slot.list + 1), widget)
	for _, group in ipairs(widgets.GROUPS) do
		if layout[group] ~= nil then tidy(layout[group] --[[@as beat.Widget[] ]]) end
	end
end

--- Adds a new one beside another, or at the end of the middle.
---@param layout beat.PlayerBarLayout
---@param widget beat.Widget
---@param beside beat.Widget?
function barEdit.add(layout, widget, beside)
	local list, index
	if beside ~= nil then list, index = barEdit.find(layout, beside) end
	if list == nil or index == nil or list == layout.behind then
		if layout.center == nil then layout.center = {} end
		list, index = layout.center, #layout.center
	end
	table.insert(list, index + 1, widget)
end

--- Puts a box around a widget, which others can then be put in.
---@param layout beat.PlayerBarLayout
---@param widget beat.Widget
---@return beat.Widget? box
function barEdit.wrap(layout, widget)
	local list, index = barEdit.find(layout, widget)
	if list == nil or index == nil then return nil end
	local box = { widget = "row", pad = 6, fill = "display", edge = "sunken", items = { widget } } ---@type beat.Widget
	list[index] = box
	return box
end

--- Takes a box away and leaves what is in it where it is.
---@param layout beat.PlayerBarLayout
---@param box beat.Widget
function barEdit.unwrap(layout, box)
	local list, index = barEdit.find(layout, box)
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
---@param held beat.Widget? # One that is being moved, which can't go into itself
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
		if list ~= nil and (held == nil or not holds(held, list)) then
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
