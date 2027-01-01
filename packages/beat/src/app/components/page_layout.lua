-- A page as a skin has it: its own parts and any other widgets, one under the other or side by side. Where they are is
-- worked out again only when one of them is another height, and a part that is out of sight is not made.
local wonderland = require("wonderland")
local metrics = require("beat.app.components.helpers.metrics")
local places = require("beat.app.components.chrome.bar_places")
local playerBar = require("beat.app.components.chrome.player_bar")
local widgets = require("beat.app.services.appearance.widgets")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local pageLayout = {}

-- How tall a part is in the skin editor that has nothing to show, so that it can be taken hold of.
local EMPTY = 44

--- One of the page's own parts, as it was last placed.
---@class beat.components.PageEntry
---@field widget beat.Widget
---@field part beat.PagePart?
---@field width number
---@field height number
---@field top number
---@field asked number # In which frame it last said how tall it is
---@field element wonderland.Element? # What it is, where it had to be made to know
---@field isEmpty boolean?

---@class beat.components.PagePlaced
---@field layout beat.PlayerBarLayout
---@field width number
---@field isNarrow boolean
---@field isArranged boolean
---@field entries beat.components.PageEntry[]
---@field byWidget table<beat.Widget, beat.components.PageEntry?>
---@field places beat.BarPlaces
---@field box wonderland.StyleBuilder

-- What the parts are asked with, which is the same for all of them in a frame.
---@class beat.components.PageNow
---@field app beat.App
---@field page beat.PageInstance
---@field window wonderland.RenderWindow
---@field surface beat.PageSurface
---@field placed beat.components.PagePlaced
---@field from number # What is in sight
---@field to number
local now = {} --[[@as beat.components.PageNow]]
local frame = 0

--- All of a page as it is without a skin. Its list is where it is scrolled to less what is over it.
---@type beat.PagePart
local WHOLE = {
	label = "Whole page",
	icon = "library",
	view = function(app, page, window, _, _, top)
		local scroll, key = app.services.scroll, app.navigator:key()
		local offset = scroll.offsets[key]
		if offset ~= nil and top > 0 then scroll.offsets[key] = math.max(0, offset - top) end
		metrics.pageHeight = nil
		local made = now.surface.view(app, page, window)
		scroll.offsets[key] = offset
		local height = metrics.pageHeight
		if height == nil then
			-- It only said how far it scrolls.
			local theme = app.services.appearance.theme
			height = (scroll:limit(key) or 0) + metrics.viewportHeight(app, window.width, window.height) - theme:space(20) - metrics.pageEnd(theme)
		end
		return made, math.max(1, height)
	end
}

--- What a page has of its own, by the name a skin gives it.
---@param surface beat.PageSurface
---@param name string?
---@return beat.PagePart?
function pageLayout.part(surface, name)
	if name == "page" then return WHOLE end
	return name ~= nil and surface.parts?.[name] or nil
end

---@type beat.PlayerBarLayout
local ONLY_WHOLE = { items = { { widget = "part", part = "page" } } }

--- What is on a page without a skin.
---@param surface beat.PageSurface
---@return beat.PlayerBarLayout
function pageLayout.default(surface) return surface.layout or ONLY_WHOLE end

--- How tall a part is now.
---@param entry beat.components.PageEntry
local function ask(entry)
	entry.asked = frame
	local part, height = entry.part, 0
	if part ~= nil and part.height ~= nil then
		height = part.height(now.app, now.page, now.window, entry.width, entry.widget)
	elseif part ~= nil then
		local made, tall = part.view(now.app, now.page, now.window, entry.width, entry.widget, entry.top)
		entry.element = made
		height = made ~= nil and tall or 0
	end
	entry.isEmpty = height <= 0
	if entry.isEmpty and now.placed.isArranged then height = now.app.services.appearance.theme:px(EMPTY) end
	entry.height = height
end

---@param widget beat.Widget
---@param width number
---@return number
local function heightOf(widget, width)
	local placed = now.placed
	local entry = placed.byWidget[widget]
	if entry == nil then
		entry = { widget = widget, part = pageLayout.part(now.surface, widget.part), width = width, height = 0, top = 0, asked = 0 }
		placed.byWidget[widget] = entry
		placed.entries[#placed.entries + 1] = entry
	end
	if entry.asked ~= frame or entry.width ~= width then
		entry.width = width
		ask(entry)
	end
	return entry.height
end

--- Where everything on a page is, kept for as long as it is right.
---@param app beat.App
---@param area beat.WidgetArea
---@param surface beat.PageSurface
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@param width number
---@param layout beat.PlayerBarLayout
---@param isArranged boolean
---@return beat.components.PagePlaced
function pageLayout.place(app, area, surface, page, window, width, layout, isArranged)
	local theme = app.services.appearance.theme
	local isNarrow = metrics.mobile(app, window.width)
	local cache, key = theme:cache(), "placed." .. area
	local placed = cache[key] --[[@as beat.components.PagePlaced?]]
	frame = frame + 1
	now.app, now.page, now.window, now.surface = app, page, window, surface
	local isSame = placed ~= nil and placed.layout == layout and placed.width == width and placed.isNarrow == isNarrow and placed.isArranged == isArranged
	if placed == nil or not isSame then
		placed = { layout = layout, width = width, isNarrow = isNarrow, isArranged = isArranged, entries = {}, byWidget = {} } --[[@as beat.components.PagePlaced]]
		cache[key] = placed
	end
	now.placed = placed
	for _, entry in ipairs(placed.entries) do
		local before = entry.height
		ask(entry)
		if entry.height ~= before then isSame = false end
	end
	if isSame then return placed end

	placed.places = places.page(theme, width, layout, { isNarrow = isNarrow, part = heightOf })
	placed.box = sty():w(width):h(placed.places.height)
	for _, place in ipairs(placed.places.list) do
		local entry = placed.byWidget[place.widget]
		if entry ~= nil and entry.top ~= place.y then
			entry.top = place.y
			-- What it has in sight is another part of it there.
			if entry.element ~= nil then ask(entry) end
		end
	end
	return placed
end

playerBar.draws("part", function(app, _, place)
	local entry = now.placed.byWidget[place.widget]
	if entry == nil then return nil end
	local made = entry.element
	entry.element = nil
	if entry.isEmpty then
		-- Only the editor has a place for one of these.
		local theme = app.services.appearance.theme
		return div():style(sty():row():w(place.width):h(place.height):align("center"):justify("center"):radius(theme:radius("sm", "cards")):bg(theme:color("text", 0.06))):children(
			text((entry.part?.label or tostring(place.widget.part)) .. " (nothing to show)"):style(theme:s():text(theme:type("sm")):fg(theme:color("muted")))
		)
	end
	if made ~= nil then return made end
	if place.y > now.to or place.y + place.height < now.from then return nil end
	return (assert(entry.part).view(app, now.page, now.window, entry.width, place.widget, place.y))
end)

--- A page with what a skin has on it.
---@param app beat.App
---@param surface beat.PageSurface
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@param layout beat.PlayerBarLayout
---@param isArranged boolean
---@return wonderland.Element
function pageLayout.view(app, surface, page, window, layout, isArranged)
	local area = "page:" .. page.kind
	local width = metrics.contentWidth(app, window.width)
	local placed = pageLayout.place(app, area, surface, page, window, width, layout, isArranged)
	local scroll, key = app.services.scroll, app.navigator:key()
	local height, viewport = placed.places.height, metrics.viewportHeight(app, window.width, window.height)
	local whole ---@type beat.components.PageEntry?
	for _, entry in ipairs(placed.entries) do
		if entry.part == WHOLE then whole = entry end
	end
	-- One that has something of its own over its list has less room for that, and says so itself.
	local own = whole ~= nil and scroll:limit(key) or 0
	scroll:setLimit(key, whole ~= nil and own > 0 and own + height - whole.height or metrics.pageScrollLimit(app, window, height))
	local offset = math.min(scroll:offset(key), scroll:limit(key) or 0)
	now.from, now.to = offset - viewport * 0.25, offset + viewport * 1.25
	local content = div():style(placed.box)
	playerBar.widgets(app, app:ui(window), area, placed.places, width, content)
	return content
end

--- What a skin has on a page, where it is to be that: without any music some of beat's own only say so.
---@param app beat.App
---@param surface beat.PageSurface
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@return beat.PlayerBarLayout?
function pageLayout.of(app, surface, page, window)
	local kind = page.kind
	local layout = app.services.appearance.theme.pages?.[kind]
	if layout == nil or not widgets.canArrange(kind) then return nil end
	if surface.needsLibrary then
		local library = app.services.library.current
		if library == nil or #library.tracks == 0 then return nil end
	end
	-- What an album that is gone says instead is the page's own.
	if surface.prepare ~= nil and not surface.prepare(app, page, window) then return nil end
	return layout
end

return pageLayout
