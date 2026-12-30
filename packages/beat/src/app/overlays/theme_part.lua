-- The corners and lines of one part of the app, where a theme wants them to be others than everywhere else.
local wonderland = require("wonderland")
local dialog = require("beat.app.components.dialog")
local settingsList = require("beat.app.components.settings_list")
local parts = require("beat.app.components.theme_parts")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local CLOSE = { type = "dismiss" }

---@class beat.ThemePartState: beat.OverlayState
---@field part string

---@class beat.ThemePartOverlay: beat.OverlaySurface
local themePart = { leaves = true }

---@param app beat.App
---@param params beat.OverlayParams
---@return beat.ThemePartState?
function themePart.new(app, params)
	local file = app.services.appearance.file
	if file == nil or file.plugin ~= nil or parts.named(params.part) == nil then return nil end
	return { part = params.part }
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.ThemePartState>
---@param window wonderland.RenderWindow
function themePart.view(app, overlay, window)
	local theme, ctx = app.services.appearance.theme, app:ui(window)
	local part = assert(parts.named(overlay.state.part))
	local own = theme.parts[part.key] or {}
	local body = dialog.new(app, window, 460, true)

	---@param label string
	---@param key "corners"|"border"|"edge"
	---@param choices { label: string, value: (number|string)? }[]
	local function choose(label, key, choices)
		local options = {} ---@type beat.components.SettingsOption[]
		for at, choice in ipairs(choices) do
			options[at] = { label = choice.label, message = { type = "themePart", part = part.key, key = key, value = choice.value }, selected = own[key] == choice.value }
		end
		local line, height = math.ceil(theme:type("sm") * 1.3), theme:px(settingsList.SEGMENTED_HEIGHT)
		local control = settingsList.segmented(app, { options = options, width = body.inner })
		body:add(div():style(sty():column():w(body.inner):h(line + theme:px(6) + height):gap(theme:px(6))):children(
			text(label):style(theme:s():w(body.inner):h(line):text(theme:type("sm")):fg(theme:color("muted"))),
			control
		), line + theme:px(6) + height)
	end
	if part.corners then choose("Corners", "corners", parts.CORNERS) end
	if part.lines then choose("Lines", "border", parts.LINES) end
	if part.edges then choose("Edges", "edge", parts.EDGES) end
	return body:view({ title = part.label, actions = { dialog.button(app, ctx, "Done", CLOSE, "primary") } })
end

return themePart
