-- The colors a theme can say, in words.
local themeModule = require("beat.app.services.appearance.theme")
local tone = require("beat.app.services.appearance.tone")

local colors = {}

-- What a theme is made of, in the words for where it is seen.
---@type string[][]
colors.list = {
	{ "bg", "Page" },
	{ "sidebar", "Sidebar" },
	{ "topbar", "Top bar" },
	{ "buttonText", "Button text" },
	{ "current", "Current page" },
	{ "frame", "Frame" },
	{ "display", "Display" },
	{ "displayText", "Display text" },
	{ "barText", "Player bar text" },
	{ "playing", "Current song" },
	{ "stripe", "Every other row" },
	{ "edgeLight", "Light edge" },
	{ "edgeDark", "Dark edge" },
	{ "bar", "Player bar" },
	{ "surface", "Cards" },
	{ "elevated", "Dialogs" },
	{ "menu", "Menus" },
	{ "button", "Buttons" },
	{ "buttonHover", "Buttons, hovered" },
	{ "play", "Play buttons" },
	{ "field", "Text boxes" },
	{ "hover", "Hovered" },
	{ "active", "Selected" },
	{ "text", "Text" },
	{ "muted", "Soft text" },
	{ "faint", "Faint text" },
	{ "border", "Lines" },
	{ "danger", "Errors" },
	{ "success", "Success" },
	{ "warning", "Warnings" }
}

-- What each color is called, to say which one another is the same as.
---@type table<string, string>
local TOKEN_NAMES = {}
for _, token in ipairs(colors.list) do TOKEN_NAMES[assert(token[1])] = assert(token[2]) end

--- What a color is made of, in words.
---@param file beat.ThemeFile
---@param token string
---@return string
function colors.describe(file, token)
	local stops = file.gradients[token]
	if stops ~= nil then return "Gradient, " .. #stops .. " colors" end
	local made = file.tones[token]
	if made ~= nil then return tone.describe(made) end
	local colour = file.palette[token]
	if colour ~= nil then return colour:sub(1, 7) end
	if themeModule.follows(token) == nil then return token == "topbar" and "Same as page" or "Not used" end
	return "Same as " .. (TOKEN_NAMES[themeModule.follows(token) or ""] or ""):lower()
end


--- What one is called.
---@param token string
---@return string
function colors.name(token) return TOKEN_NAMES[token] or token end

return colors
