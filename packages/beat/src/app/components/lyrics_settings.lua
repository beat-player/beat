-- Who is asked for lyrics, and in which order.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local settingsList = require("beat.app.components.settings_list")
local sources = require("beat.app.services.lyrics.sources")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local ROW, GAP, NOTE = 52, 6, 20
local NOTES = {
	"Asked from the top down, until one has times.",
	"They are sent the title, artist, album and length.",
	"Only for songs whose lyrics you look at."
}

---@param choices beat.LyricsChoice[]
---@param at number
---@param isMoved boolean # Or else it is turned on or off
---@return string
local function with(choices, at, isMoved)
	local made = {} ---@type beat.LyricsChoice[]
	for index, choice in ipairs(choices) do made[index] = { source = choice.source, isOn = choice.isOn } end
	local own = assert(made[at])
	if isMoved then made[at - 1], made[at] = own, assert(made[at - 1]) else own.isOn = not own.isOn end
	return sources.write(made)
end

---@type beat.PluginSettingsDefinition
return {
	title = "Lyrics",
	icon = "microphone",
	keywords = "karaoke lrc words sing lrclib netease",
	defaults = {},
	---@param app beat.App
	---@param ctx beat.PluginSettingsContext
	view = function(app, ctx)
		local theme, uiCtx, width = app.services.appearance.theme, app:ui(assert(app.window)), ctx.width
		local choices, row = sources.read(ctx.values.sources), theme:px(ROW)
		local column = div():style(sty():column():w(width):gap(theme:px(GAP)))
		local arrow = theme:px(32)
		for at, choice in ipairs(choices) do
			local toggle, wide = settingsList.toggle(app, { on = choice.isOn, onClick = ctx.set("sources", with(choices, at, false)) })
			local room = width - arrow - wide - theme:px(12) * 2
			local words = div():style(sty():column():w(room):h(row):gap(theme:px(2)):justify("center")):children(
				text(choice.source.name):style(theme:s():w(room):text(theme:type("base")):weight("semibold"):fg(theme:color(choice.isOn and "text" or "muted")):ellipsis()),
				text(choice.source.about):style(theme:s():w(room):text(theme:type("sm")):fg(theme:color("muted")):ellipsis())
			)
			local up = at > 1 and ui.iconButton(uiCtx, { name = "chevronUp", size = arrow, onClick = ctx.set("sources", with(choices, at, true)), key = "lyrics.up" .. at }) or div():style(sty():size(arrow, arrow))
			column:children(div():style(sty():row():w(width):h(row):gap(theme:px(12)):align("center")):children(up, words, toggle))
		end
		local note = theme:s():w(width):h(theme:px(NOTE)):text(theme:type("xs")):fg(theme:color("faint")):ellipsis()
		for _, said in ipairs(NOTES) do column:children(text(said):style(note)) end
		return column
	end,
	---@param app beat.App
	---@param ctx beat.PluginSettingsContext
	height = function(app, ctx)
		local theme, count = app.services.appearance.theme, #sources.read(ctx.values.sources)
		return count * theme:px(ROW) + #NOTES * theme:px(NOTE) + (count + #NOTES - 1) * theme:px(GAP)
	end
}
