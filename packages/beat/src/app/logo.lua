-- Beat's logo, decoded once: the window, its title bar and the tray take the same picture, and the
-- same bytes either backend takes.
local ffi = require("ffi")

---@type { width: number, height: number, rgba: string }?
local decoded

---@return { width: number, height: number, rgba: string }?
return function()
	if decoded == nil then
		local artwork = require("beat.music.artwork")
		local iconData = require("beat.app.icon")
		local icon = artwork.decodePNG(iconData)
		if icon == nil then return nil end
		local rgba = ffi.string(icon.pixels, icon.width * icon.height * 4)
		decoded = { width = icon.width, height = icon.height, rgba = rgba }
	end
	return decoded
end
