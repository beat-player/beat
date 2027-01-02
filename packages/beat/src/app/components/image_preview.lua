-- An image that was chosen but is not used yet, as it will look: read once for each size it is shown at, and given back
-- by whoever shows it.
local artwork = require("beat.music.artwork")

local imagePreview = {}

---@class beat.components.ImagePreview
---@field path string
---@field size number
---@field assets wonderland.Assets
---@field asset wonderland.Asset? # Nothing for a file that is no picture

---@class beat.components.ImagePreviewHolder
---@field preview beat.components.ImagePreview?

---@param holder beat.components.ImagePreviewHolder
function imagePreview.drop(holder)
	local kept = holder.preview
	holder.preview = nil
	if kept ~= nil and kept.asset ~= nil then kept.assets:release(kept.asset) end
end

---@param app beat.App
---@param holder beat.components.ImagePreviewHolder
---@param file string?
---@param size number
---@return wonderland.Asset?
function imagePreview.of(app, holder, file, size)
	local assets, kept = app.assets, holder.preview
	if file == nil or assets == nil then return nil end
	if kept ~= nil and kept.path == file and kept.size == size and kept.assets == assets then return kept.asset end
	imagePreview.drop(holder)
	kept = { path = file, size = size, assets = assets }
	holder.preview = kept
	local decoded = artwork.load(file)
	if decoded == nil then return nil end
	local fitted = artwork.fit(decoded, size)
	decoded:close()
	local isDone, uploaded = pcall(assets.upload, assets, fitted)
	if isDone then kept.asset = uploaded --[[@as wonderland.Asset]] else fitted:close() end
	return kept.asset
end

return imagePreview
