-- The small things beat draws over covers: what plays, what is being opened, and the button that plays one. A skin can have
-- a picture or a script for each, or none of them.
local wonderland = require("wonderland")
local styles = require("beat.app.components.helpers.styles")

local div, sty = wonderland.div, wonderland.sty

local mark = {}

---@class beat.components.MarkStyles
---@field box wonderland.StyleBuilder?
---@field asset wonderland.Asset?
---@field image wonderland.StyleBuilder?

--- Whether a skin says there is to be none.
---@param theme beat.Theme
---@param name beat.MarkName
---@return boolean
function mark.isHidden(theme, name) return theme.marks[name]?.hidden == true end

--- What a skin has for one of them.
---@param app beat.App
---@param name beat.MarkName
---@param size number # Of the square it has
---@return wonderland.Element? # Nothing where the skin has none of its own, or one that can't be drawn
function mark.view(app, name, size)
	local theme = app.services.appearance.theme
	local own = theme.marks[name == "pause" and "play" or name]
	local file = own?.file
	if file == nil then return nil end
	local kept = styles.of(theme, "mark" .. name, size) --[[@as beat.components.MarkStyles]]
	if kept.box == nil then kept.box = sty():size(size, size) end
	if file:sub(-4) == ".lua" then
		local draw = app.services.skinScripts?.drawer(app.services.skinScripts, file, name, size)
		return draw ~= nil and div():style(assert(kept.box)):canvas(draw) or nil
	end
	local asset = app.services.backdrop?.image(app.services.backdrop, file, 1)
	if asset == nil then return nil end
	if kept.image == nil or kept.asset ~= asset then
		kept.asset, kept.image = asset, sty():size(size, size):image(asset.texture, asset.uv)
	end
	return div():style(assert(kept.image))
end

return mark
