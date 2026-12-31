-- The icons a skin draws itself: a font with them where beat's own has its, or a folder of pictures, each called what
-- beat calls the icon. One that is not there is beat's own. The pictures are read when something first shows them, each at the size it is shown at, which is what keeps one
-- made of large pixels sharp.
local fs = require("fs")
local path = require("path")
local threading = require("threading")
local wonderland = require("wonderland")
local icon = require("beat-ui.icon")
local paths = require("beat.paths")
local coverPixels = require("beat.music.cover_pixels")
local pictures = require("beat.app.services.appearance.pictures")

local sty = wonderland.sty

-- How long what was drawn before is kept: a frame that shows it may still be on its way.
local KEEP_SECONDS = 1

---@class beat.SkinIcon
---@field asset wonderland.Asset? # Nil while it is read
---@field isMissing boolean? # It could not be
---@field styles table<string, wonderland.StyleBuilder> # By the color it is drawn in

---@class beat.SkinIconsService: beat.Service
---@field app beat.App
---@field folder string? # Or the font
---@field isTinted boolean
---@field files table<string, string> # Where each icon the folder has is
---@field known table<string, table<number, beat.SkinIcon>> # By name and size
---@field empty table<number, wonderland.StyleBuilder>
---@field wanted { name: string, size: number }[]
---@field reading { list: { name: string, size: number }[], folder: string?, handle: threading.Handle }?
---@field old { asset: wonderland.Asset, at: number }[]
local SkinIcons = {}
SkinIcons.__index = SkinIcons
SkinIcons.needs = { "app", "appearance" }

---@param deps { app: beat.App, appearance: beat.AppearanceService }
---@return beat.SkinIconsService
function SkinIcons.new(deps)
	local self = setmetatable({ app = deps.app, isTinted = true, files = {}, known = {}, empty = {}, wanted = {}, old = {} }, SkinIcons)
	self:open(deps.appearance.theme)
	return self
end

--- Turns to the folder of a theme.
---@param theme beat.Theme
function SkinIcons:open(theme)
	self.folder, self.isTinted = theme.icons, theme.iconTint
	self.files, self.known, self.wanted = {}, {}, {}
	icon.drawn = nil
	icon.setFace(nil)
	if theme.icons == nil then return end
	local folder = path.join(paths.file("themes"), theme.icons)
	if theme.icons:match("%.[ot]tf$") then
		local bytes = fs.read(folder)
		-- By its length as well: a font that was drawn on is another one to what keeps its letters.
		if bytes == nil or not icon.setFace(theme.icons .. #bytes, bytes) then
			require("beat.log").write("warn", "the icons of the skin are not a font that can be read: " .. theme.icons)
		end
		return
	end
	local entries = fs.isdir(folder) and fs.readdir(folder) or nil
	if entries ~= nil then
		for entry in entries do
			local name = entry.name:match("^(%w+)%.png$")
			if name ~= nil then self.files[name] = path.join(folder, entry.name) end
		end
	end
	---@param name string
	---@param size number
	---@param colour string
	icon.drawn = function(name, size, colour) return self:style(name, size, colour) end
end

--- How an icon is drawn: nothing where the skin has none, so that beat's own is.
---@param name string
---@param size number
---@param colour string
---@return wonderland.StyleBuilder?
function SkinIcons:style(name, size, colour)
	if self.files[name] == nil then return nil end
	local bySize = self.known[name]
	if bySize == nil then
		bySize = {}
		self.known[name] = bySize
	end
	local known = bySize[size]
	if known == nil then
		known = { styles = {} }
		bySize[size] = known
		self.wanted[#self.wanted + 1] = { name = name, size = size }
	end
	if known.isMissing then return nil end
	local asset = known.asset
	if asset == nil then
		-- Its room and nothing in it: beat's own for a moment would be a flash of another app.
		local empty = self.empty[size]
		if empty == nil then
			empty = sty():size(size, size)
			self.empty[size] = empty
		end
		return empty
	end
	local style = known.styles[colour]
	if style == nil then
		style = sty():size(size, size):image(asset.texture, asset.uv)
		if self.isTinted then style:bg(colour) end
		known.styles[colour] = style
	end
	return style
end

---@param now number
---@return boolean changed
---@return boolean|number busy
function SkinIcons:step(now)
	local appearance, assets = self.app.services.appearance, self.app.assets
	if assets == nil then return false, false end
	local theme = appearance.theme
	if theme.icons ~= self.folder or theme.iconTint ~= self.isTinted then
		for _, bySize in pairs(self.known) do
			for _, known in pairs(bySize) do
				if known.asset ~= nil then self.old[#self.old + 1] = { asset = known.asset, at = now } end
			end
		end
		self:open(theme)
		-- What was built with the last ones is built again.
		appearance:screenChanged()
		return true, 0.03
	end
	while self.old[1] ~= nil and now - self.old[1].at > KEEP_SECONDS do assets:release(table.remove(self.old, 1).asset) end

	local isChanged = false
	local reading = self.reading
	if reading ~= nil then
		if not reading.handle:done() then return false, 0.03 end
		self.reading = nil
		isChanged = self:take(reading, assets)
		if isChanged then appearance:screenChanged() end
	end
	if self.wanted[1] ~= nil then
		local lines = {} ---@type string[]
		for at, want in ipairs(self.wanted) do lines[at] = assert(self.files[want.name]) .. "\n" .. math.floor(want.size) .. "\n" end
		self.reading = { list = self.wanted, folder = self.folder, handle = threading.spawn(pictures.decodeAll, table.concat(lines)) }
		self.wanted = {}
		return isChanged, 0.03
	end
	return isChanged, self.old[1] ~= nil and KEEP_SECONDS or false
end

--- Takes what a thread has read, or gives it back where the skin is another one by now.
---@param reading { list: { name: string, size: number }[], folder: string?, handle: threading.Handle }
---@param assets wonderland.Assets?
---@return boolean changed
function SkinIcons:take(reading, assets)
	local ok, made = pcall(reading.handle.join, reading.handle)
	if not ok or type(made) ~= "string" then
		require("beat.log").write("warn", "the icons of the skin could not be read: " .. tostring(made))
		made = ""
	end
	local isWanted = assets ~= nil and reading.folder == self.folder
	for at, want in ipairs(reading.list) do
		local from = (at - 1) * 18
		local width, height = tonumber(made:sub(from + 1, from + 5)) or 0, tonumber(made:sub(from + 6, from + 10)) or 0
		local known = isWanted and self.known[want.name]?.[want.size] or nil
		if width > 0 then
			local address = made:sub(from + 11, from + 18)
			if known ~= nil and assets ~= nil then
				local picture = { width = width, height = height, channels = 4, pixels = coverPixels.pointer(address) } --[[@as unknown]]
				known.asset = assets:upload(picture --[[@as image.Image]])
			end
			coverPixels.free(address)
		elseif known ~= nil then
			known.isMissing = true
		end
	end
	return isWanted
end

function SkinIcons:close()
	icon.drawn = nil
	icon.setFace(nil)
	local reading, assets = self.reading, self.app.assets
	self.reading, self.folder = nil, nil
	if reading ~= nil then
		reading.folder = ""
		self:take(reading, nil)
	end
	if assets == nil then return end
	for _, bySize in pairs(self.known) do
		for _, known in pairs(bySize) do
			if known.asset ~= nil then assets:release(known.asset) end
		end
	end
	for _, old in ipairs(self.old) do assets:release(old.asset) end
	self.known, self.old = {}, {}
end

return SkinIcons
