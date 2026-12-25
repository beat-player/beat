-- Beat's logo, decoded: the window, its title bar and the tray take the same picture, and the same
-- bytes either backend takes. They are a quarter of a megabyte the window system has a copy of once
-- it is given them, so they are kept only for as long as something shows them (see `Tray.icon`).
local ffi = require("ffi")

---@type { icon: { width: number, height: number, rgba: string }? }
local kept = setmetatable({}, { __mode = "v" })

---@return { width: number, height: number, rgba: string }?
return function()
	local decoded = kept.icon
	if decoded == nil then
		local artwork = require("beat.music.artwork")
		local iconData = require("beat.app.icon")
		local icon = artwork.decodePNG(iconData)
		if icon == nil then return nil end
		local rgba = ffi.string(icon.pixels, icon.width * icon.height * 4)
		decoded = { width = icon.width, height = icon.height, rgba = rgba }
		kept.icon = decoded
	end
	return decoded
end
