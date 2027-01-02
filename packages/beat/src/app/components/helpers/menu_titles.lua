-- The names in a menu bar, and where each of them is in it: what places the bar, what draws it and what opens under it
-- have to agree on that.
local measure = require("beat.app.components.helpers.measure")

local menuTitles = {}

--- In the order they are in, wherever a skin wants fewer.
-- The first has the others in it, and is only there when it is asked for.
---@type { id: string, label: string, hasArrow: boolean? }[]
menuTitles.ALL = {
	{ id = "beat", label = "beat", hasArrow = true },
	{ id = "file", label = "File" },
	{ id = "view", label = "View" },
	{ id = "play", label = "Play" },
	{ id = "tools", label = "Tools" },
	{ id = "help", label = "Help" }
}

menuTitles.HEIGHT = 24
-- On both sides of a name.
local PAD = 9
menuTitles.ARROW = 14

---@class beat.MenuTitle
---@field id string
---@field label string
---@field x number
---@field width number
---@field hasArrow boolean?

--- Which there are, and where.
---@param theme beat.Theme
---@param chosen string[]? # Default all of them
---@return beat.MenuTitle[]
---@return number width
function menuTitles.of(theme, chosen)
	local wanted = {} ---@type table<string, true>
	for _, id in ipairs(chosen or {}) do wanted[id] = true end
	local list, x = {}, 0 ---@type beat.MenuTitle[], number
	for _, title in ipairs(menuTitles.ALL) do
		if chosen == nil and not title.hasArrow or wanted[title.id] then
			local width = math.ceil(measure.estimate(title.label, theme:type(title.hasArrow and "base" or "sm"), title.hasArrow and 0.66 or 0.56)) + theme:px(PAD) * 2 + (title.hasArrow and theme:px(menuTitles.ARROW + 6) or 0)
			list[#list + 1] = { id = title.id, label = title.label, x = x, width = width, hasArrow = title.hasArrow }
			x = x + width
		end
	end
	return list, x
end

--- How a name is written. The one that has all the others is that of the app, in bold.
---@param theme beat.Theme
---@param title beat.MenuTitle
---@return wonderland.StyleBuilder
function menuTitles.style(theme, title)
	local style = theme:s():text(theme:type(title.hasArrow and "base" or "sm")):fg(theme:color("text"))
	return title.hasArrow and style:weight("bold") or style
end

return menuTitles
