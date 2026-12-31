-- The parts of the app a theme can say something of, in words.
local themeModule = require("beat.app.services.appearance.theme")

local parts = {}

---@class beat.components.ThemePartNamed
---@field key string
---@field label string
---@field lines boolean? # Whether it has any
---@field edges boolean?
---@field corners boolean

local LABELS = {
	buttons = "Buttons", play = "Play buttons", controls = "Switches and choices", fields = "Text boxes", covers = "Covers",
	rows = "Rows and links", cards = "Cards", menus = "Menus", dialogs = "Dialogs", panels = "Panels", scrollbars = "Scrollbars"
}

---@type { label: string, value: number? }[]
parts.CORNERS = { { label = "Skin" }, { label = "Square", value = 0 }, { label = "Soft", value = 1 }, { label = "Round", value = 2 } }
---@type { label: string, value: number? }[]
parts.LINES = { { label = "Skin" }, { label = "None", value = 0 }, { label = "Thin", value = 1 }, { label = "Normal", value = 2 }, { label = "Thick", value = 4 } }

---@type { label: string, value: string? }[]
parts.EDGES = { { label = "Skin" }, { label = "Flat", value = "flat" }, { label = "Raised", value = "raised" }, { label = "Sunken", value = "sunken" } }

---@type beat.components.ThemePartNamed[]
parts.list = {}
for at, part in ipairs(themeModule.parts()) do parts.list[at] = { key = part.key, label = assert(LABELS[part.key]), lines = part.lines, edges = part.edges, corners = not part.frame and not part.bar } end

---@param key unknown
---@return beat.components.ThemePartNamed?
function parts.named(key)
	for _, part in ipairs(parts.list) do
		if part.key == key then return part end
	end
	return nil
end

---@param choices { label: string, value: number? }[]
---@param value number
---@return string
local function word(choices, value)
	for _, choice in ipairs(choices) do
		if choice.value == value then return choice.label end
	end
	return tostring(value)
end

--- What a part has of its own.
---@param own beat.ThemePart?
---@return string
function parts.describe(own)
	if own == nil then return "Like the rest of the skin" end
	local words = {} ---@type string[]
	if own.corners ~= nil then words[1] = word(parts.CORNERS, own.corners) .. " corners" end
	if own.border ~= nil then words[#words + 1] = own.border == 0 and "no lines" or word(parts.LINES, own.border):lower() .. " lines" end
	if own.edge ~= nil then words[#words + 1] = own.edge end
	if own.width ~= nil then words[#words + 1] = own.width .. " wide" end
	if own.arrows then words[#words + 1] = "arrows" end
	local said = table.concat(words, ", ")
	return said:sub(1, 1):upper() .. said:sub(2)
end

return parts
