-- Reading the pictures a skin brings, at the size they are drawn at. For threads: nothing here is of the app's.
local pictures = {}

--- Reads a picture and makes it as small as it may be, which for one that is blurred is very small: stretching it is
--- most of the blur.
---@param path string
---@param most number
---@param blur number # From 0 to 1
---@param isClear boolean # Keep what can be seen through
---@param grown number? # How many pixels each of what is left is made, a square of them
---@return number? width
---@return number? height
---@return string? address
function pictures.decode(path, most, blur, isClear, grown)
	local ffi = require("ffi")
	local pixels = require("beat.music.cover_pixels")
	local ok, source = pcall(require("image").load, path, { channels = 4 })
	if not ok or source == nil then return nil end
	local from = source.pixels
	if from == nil then return nil end
	if source.channels ~= 4 then
		source = source:convert(4)
		from = assert(source.pixels)
	end
	local size = math.min(most, math.max(source.width, source.height)) / (1 + blur * 48)
	local share = math.min(1, size / math.max(source.width, source.height))
	local width, height = math.max(2, math.floor(source.width * share + 0.5)), math.max(2, math.floor(source.height * share + 0.5))
	local address = pixels.alloc(width * height * 4)
	if address == nil then return nil end
	local into = pixels.pointer(address)
	for y = 0, height - 1 do
		local top = math.floor(y * source.height / height)
		local bottom = math.max(top + 1, math.floor((y + 1) * source.height / height))
		for x = 0, width - 1 do
			local left = math.floor(x * source.width / width)
			local right = math.max(left + 1, math.floor((x + 1) * source.width / width))
			local r, g, b, seen = 0, 0, 0, 0
			for row = top, bottom - 1 do
				local at = (row * source.width + left) * 4
				for _ = left, right - 1 do
					-- What can't be seen has a color too, which is not to show at the edges.
					local share = isClear and from[at + 3] / 255 or 1
					r, g, b, seen = r + from[at] * share, g + from[at + 1] * share, b + from[at + 2] * share, seen + share
					at = at + 4
				end
			end
			local count, at = (bottom - top) * (right - left), (y * width + x) * 4
			local of = math.max(seen, 1e-6)
			into[at], into[at + 1], into[at + 2], into[at + 3] = r / of + 0.5, g / of + 0.5, b / of + 0.5, seen / count * 255 + 0.5
		end
	end
	source:close()
	if blur > 0 then
		-- What is left are steps from one pixel to the next, which three rounds take away.
		local copy = ffi.new("uint8_t[?]", width * height * 4)
		for _ = 1, 3 do
			ffi.copy(copy, into, width * height * 4)
			for y = 0, height - 1 do
				for x = 0, width - 1 do
					for channel = 0, 2 do
						local sum = 0
						for down = -1, 1 do
							local row = math.max(0, math.min(height - 1, y + down)) * width
							for right = -1, 1 do sum = sum + copy[(row + math.max(0, math.min(width - 1, x + right))) * 4 + channel] end
						end
						into[(y * width + x) * 4 + channel] = sum / 9 + 0.5
					end
				end
			end
		end
	end
	if grown ~= nil and grown > 1 and math.max(width, height) * grown <= 4096 then
		local large = pixels.alloc(width * height * grown * grown * 4)
		if large ~= nil then
			local from32 = ffi.cast("uint32_t *", into) --[[@as table<number, number>]]
			local to32 = ffi.cast("uint32_t *", pixels.pointer(large)) --[[@as table<number, number>]]
			for y = 0, height * grown - 1 do
				local row = math.floor(y / grown) * width
				for x = 0, width * grown - 1 do to32[y * width * grown + x] = from32[row + math.floor(x / grown)] end
			end
			pixels.free(address)
			return width * grown, height * grown, large
		end
	end
	return width, height, address
end

--- Reads several, one after the other: a skin has an icon for everything, and a thread for each would be too many.
---@param list string # A path and a size for each, a line apiece
---@return string # For each its width and height in five digits and then its address, or nothing but noughts
function pictures.decodeAll(list)
	local pictures = require("beat.app.services.appearance.pictures")
	local made = {} ---@type string[]
	for path, size in list:gmatch("([^\n]*)\n(%d+)\n") do
		local width, height, address = pictures.decode(path, assert(tonumber(size)), 0, true)
		made[#made + 1] = address ~= nil and ("%05d%05d"):format(width, height) .. address or ("0"):rep(18)
	end
	return table.concat(made)
end

return pictures
