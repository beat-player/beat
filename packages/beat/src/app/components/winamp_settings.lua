-- What there is to say about Winamp skins: whether its window is kept, at its size or twice that, or drawn again in its colors, and the
-- way to add one.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local settingsList = require("beat.app.components.settings_list")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local settings = {}

---@type beat.ThemePickMessage
local PICK = { type = "themePick" }

---@param values table<string, unknown>?
---@return beat.winamp.Style
function settings.style(values)
	local said = values?.style
	-- What was "original" before there was a large one was nobody's choice, so it isn't taken for one.
	return said == "small" and "original" or said == "redrawn" and said or "double"
end

local ROW, GAP = 36, 10

---@param app beat.App
---@param ctx beat.PluginSettingsContext
function settings.view(app, ctx)
	local theme = app.services.appearance.theme
	local chosen = settings.style(ctx.values)
	local wide, row = theme:px(270), theme:px(ROW)
	---@param label string
	---@param control wonderland.Element
	local function line(label, control)
		return div():style(sty():row():w(ctx.width):h(row):align("center"):justify("space-between")):children(
			text(label):style(theme:s():w(math.max(theme:px(60), ctx.width - wide - theme:px(GAP))):text(theme:type("sm")):fg(theme:color("text")):ellipsis()), control
		)
	end
	local looks = settingsList.segmented(app, {
		width = wide,
		options = {
			{ label = "Large", message = ctx.set("style", "large"), selected = chosen == "double" },
			{ label = "Small", message = ctx.set("style", "small"), selected = chosen == "original" },
			{ label = "Redrawn", message = ctx.set("style", "redrawn"), selected = chosen == "redrawn" }
		}
	})
	return div():style(sty():column():w(ctx.width):h(row * 2 + theme:px(GAP)):gap(theme:px(GAP))):children(
		line("How the next one looks", looks),
		line("Add a .wsz, or drop it on the Skins page", ui.button(app:ui(app.window or { width = ctx.width, height = ctx.width }), { label = "Choose file", onClick = PICK, width = wide, height = theme:px(32) }))
	)
end

---@param app beat.App
function settings.height(app)
	local theme = app.services.appearance.theme
	return theme:px(ROW) * 2 + theme:px(GAP)
end

return settings
