-- The menus old programs had along their top, for a skin that wants them: File, View and the rest. What is in them opens
-- as an overlay under the bar, see `overlays/menu_bar.lua`.
local wonderland = require("wonderland")
local cache = require("beat-ui.cache")
local ui = require("beat-ui")
local menuTitles = require("beat.app.components.helpers.menu_titles")
local playerBar = require("beat.app.components.chrome.player_bar")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local memo = wonderland.memo

---@param ctx beat.ui.Context
---@param width number
---@param height number
---@param isHovered boolean
---@return wonderland.StyleBuilder
local function titleStyle(ctx, width, height, isHovered)
	local style = sty():row():gap(ctx:px(6)):w(width):h(height):align("center"):justify("center"):radius(ctx:radius("sm", "rows"))
	return isHovered and ctx:fill(style, "hover") or style
end

---@param ctx beat.ui.Context
---@return wonderland.StyleBuilder
local function wordStyle(ctx) return ctx:s():text(ctx:type("sm")):fg(ctx:color("text")) end

---@param ctx beat.ui.Context
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function barStyle(ctx, width, height) return sty():row():w(width):h(height) end

---@class beat.components.chrome.MenuBarBuild
---@field app beat.App
---@field ctx beat.ui.Context
---@field place beat.BarPlace
---@field area string
local build = {} --[[@as beat.components.chrome.MenuBarBuild]]

---@return wonderland.Element
local function buildBar()
	local app, ctx, place, area = build.app, build.ctx, build.place, build.area
	local theme = app.services.appearance.theme
	local plain = cache.of(ctx, wordStyle, "menuBarWord") --[[@as wonderland.StyleBuilder]]
	local made = {} ---@type wonderland.Element[]
	for at, title in ipairs((menuTitles.of(theme, place.widget.menus))) do
		made[at] = div():style(cache.of(ctx, titleStyle, "menuBarTitle", title.width, place.height, false) --[[@as wonderland.StyleBuilder]])
			:hover(cache.of(ctx, titleStyle, "menuBarTitle", title.width, place.height, true) --[[@as wonderland.StyleBuilder]])
			:onClick({ type = "open", overlay = "menu_bar", menu = title.id, menus = place.widget.menus, area = area, x = place.x, y = place.y, height = place.height })
			:children(text(title.label):style(title.hasArrow and menuTitles.style(theme, title) or plain))
		if title.hasArrow then made[at]:children(ui.icon(ctx, { name = "chevronDown", size = theme:px(menuTitles.ARROW), colour = theme:color("text") })) end
	end
	return div():style(cache.of(ctx, barStyle, "menuBar", place.width, place.height) --[[@as wonderland.StyleBuilder]]):children(made)
end

playerBar.draws("menu", function(app, ctx, place, key)
	local theme = app.services.appearance.theme
	local kept = theme:cache()
	local version = kept[key .. ".menu"] --[[@as { place: beat.BarPlace, mix: unknown }?]]
	if version == nil or version.place ~= place or version.mix ~= theme.mix then
		version = { place = place, mix = theme.mix }
		kept[key .. ".menu"] = version
	end
	build.app, build.ctx, build.place, build.area = app, ctx, place, assert(key:match("^%a+"))
	return memo(key, version, buildBar)
end)
