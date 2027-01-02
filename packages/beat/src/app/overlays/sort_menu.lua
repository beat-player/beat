-- The sort choices, anchored under the library's sort button.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local metrics = require("beat.app.components.helpers.metrics")
local popup = require("beat.app.components.popup")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local SORT_OPTIONS = {
	{ key = "title", label = "Title" },
	{ key = "artist", label = "Artist" },
	{ key = "albumArtist", label = "Album artist" },
	{ key = "year", label = "Year" },
	{ key = "recent", label = "Recently added" },
	{ key = "modified", label = "File last modified" }
}

---@class beat.SortMenuOverlay: beat.OverlaySurface
local sortMenu = { light = true, leaves = true }

---@param app beat.App
---@param params beat.OverlayParams
function sortMenu.new(app, params)
	return {}
end

---@param app beat.App
---@param overlay beat.OverlayInstance
---@param message beat.AnyMessage
function sortMenu.update(app, overlay, message)
	if message.type == "sort" then
		app.services.settings.values.sort = message.value or "title"
		app.services.settings:changed()
		app:close(overlay)
		return true
	end
	return false
end

---@param app beat.App
---@param overlay beat.OverlayInstance
---@param window wonderland.RenderWindow
function sortMenu.view(app, overlay, window)
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local panelWidth = theme:px(210)
	local rows = {}
	for _, option in ipairs(SORT_OPTIONS) do
		local active = app.services.settings.values.sort == option.key
		local rowStyle = sty()
			:row():wrel(1.0):h(theme:space(32)):gap(theme:px(8)):align("center"):justify("space-between")
			:pad(0, theme:px(10), 0, theme:px(10)):radius(theme:radius("sm", "rows"))
			:fg(active and theme.accentInk or theme:color("text"))
		if active then rowStyle:bg(theme:color("accent")) end
		rows[#rows + 1] = div()
			:style(rowStyle)
			:hover(
				sty()
					:row():wrel(1.0):h(theme:space(32)):gap(theme:px(8)):align("center"):justify("space-between")
					:pad(0, theme:px(10), 0, theme:px(10)):radius(theme:radius("sm", "rows")):bg(theme:color("accent")):fg(theme.accentInk)
			):onClick({ type = "sort", value = option.key })
			:children(
				{
					text(option.label):style(theme:s():w(theme:px(150)):text(theme:type("sm")):ellipsis()),
					active and ui.icon(ctx, { name = "check", size = theme:px(15), colour = theme.accentInk }) or div()
				}
			)
	end

	local panel = div()
		:style(
			theme:fill(sty()
				:w(panelWidth):column():h((theme:space(32) + theme:px(2)) * #SORT_OPTIONS + theme:px(10)):pad(theme:px(6) - theme:stroke("menus")):gap(theme:px(2))
				:radius(theme:radius("md", "menus")), "menu"):border(theme:stroke("menus"), theme:color("border"))
				:shadow(0, theme:px(12), theme:px(32), "#00000070")
		):onClick({ type = "keep" }):children(rows)

	-- Under its button, or as far up as it takes for all of it to be on a low screen.
	local height = (theme:space(32) + theme:px(2)) * #SORT_OPTIONS + theme:px(10)
	local top = math.max(theme:px(8), math.min(theme:px(window.width < 560 ? 156 : 138), window.height - height - theme:px(8)))
	return div()
		:style(
			sty()
				:fill():offset(0, 0):z(70):column():align("end")
				:pad(top, metrics.pad(app), 0, 0)
		):children((popup.fold(app, panel, panelWidth, theme:px(#SORT_OPTIONS * 34 + 10), "down")))
end

return sortMenu
