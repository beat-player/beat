-- The beat brand mark: the B on its staff from the app icon, without the tile behind it. It is a
-- picture rather than an icon-font glyph so the shell's logo is the artwork itself; the picture is
-- white on nothing, and the box's colour is what it is drawn in.
local wonderland = require("wonderland")

local div, sty = wonderland.div, wonderland.sty

local logo = {}

---@class beat.components.LogoProps
---@field size number # The square the mark is drawn in
---@field colour string # The mark's colour

--- The mark decoded once for the process: the same bytes every window uploads.
---@type image.Image?
local decoded = nil

-- The mark's textures for each set of assets, the window's, by the size they are drawn at: a
-- picture uploaded into one is no use to another, and a window that went away takes its entry
-- with it. The mark is scaled to each size before it is uploaded, since a texture drawn at a
-- fraction of its size is sampled without averaging and its thin staff lines break up.
---@type table<wonderland.Assets, table<number, wonderland.Asset>>
local marksByAssets = setmetatable({}, { __mode = "k" })

-- The boxes the mark is drawn in, by texture, size and colour: a theme change asks for the mark in
-- the new accent, and a frame that draws it again reuses the box it was drawn in.
---@type table<wonderland.Asset, table<number, table<string, wonderland.StyleBuilder>>>
local stylesByMark = setmetatable({}, { __mode = "k" })

-- What the mark is drawn in before a window has its assets: a box of the same size, empty.
---@type table<number, wonderland.StyleBuilder>
local emptyBySize = {}

---@param assets wonderland.Assets
---@param size number
---@return wonderland.Asset?
local function markFor(assets, size)
	local bySize = marksByAssets[assets]
	if bySize == nil then
		bySize = {}
		marksByAssets[assets] = bySize
	end
	local asset = bySize[size]
	if asset ~= nil then return asset end
	local artwork = require("beat.music.artwork")
	if decoded == nil then
		decoded = artwork.decodePNG(require("beat.app.mark"))
		if decoded == nil then return nil end
	end
	-- `fit` makes a new picture, which the upload takes; the decoded one stays for other sizes.
	asset = assets:upload(artwork.fit(decoded, math.max(1, math.floor(size + 0.5))))
	bySize[size] = asset
	return asset
end

---@param app beat.App
---@param props beat.components.LogoProps
---@return wonderland.Element
function logo.view(app, props)
	local size, colour = props.size, props.colour
	local assets = app.assets
	local asset = assets ~= nil and markFor(assets, size) or nil
	if asset == nil then
		local empty = emptyBySize[size]
		if empty == nil then
			empty = sty():size(size, size)
			emptyBySize[size] = empty
		end
		return div():style(empty)
	end

	local bySize = stylesByMark[asset]
	if bySize == nil then
		bySize = {}
		stylesByMark[asset] = bySize
	end
	local byColour = bySize[size]
	if byColour == nil then
		byColour = {}
		bySize[size] = byColour
	end
	local style = byColour[colour]
	if style == nil then
		style = sty():size(size, size):image(asset.texture, asset.uv):bg(colour)
		byColour[colour] = style
	end
	return div():style(style)
end

return logo
