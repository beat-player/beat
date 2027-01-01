-- The pixels a cover worker decodes, handed to the window without a Lua string.
--
-- A cover is a million bytes or more. A string of that crosses from the worker's Lua state into
-- the window's by being encoded, allocated and decoded again, so every cover scrolled into view
-- leaves megabytes of garbage on the window's heap for the collector to walk. What crosses here
-- is only the address: the worker allocates the buffer from the C library (`beat.memory`), the
-- window casts the address, uploads from it, and frees it. No pixel is ever part of a
-- Lua value, and the window's heap does not see the picture at all.
require("beat.interp") -- a cover worker's state honours BEAT_INTERP too
local ffi = require("ffi")
local memory = require("beat.memory")

local coverPixels = {}

--- A pointer as eight bytes, which is what a worker can hand back through `threading` without
--- losing any of it. A Lua number would not do: Android tags the top byte of every heap pointer on
--- arm64, so an address is above 2^53 there and a double rounds it to somewhere else -- the window
--- then reads and frees memory that is not the picture. The string is the pointer's own bytes, not
--- its digits, and it is read back as a pointer rather than as an integer: a 64-bit integer that
--- passes through a double on its way to being a pointer is rounded the same way, and on arm64 an
--- out-of-range conversion saturates to 0x7fffffffffffffff.
---@param pointer ffi.cdata*
---@return string
function coverPixels.address(pointer)
	return ffi.string(ffi.new("void*[1]", pointer), ffi.sizeof("void*"))
end

---@param address string
---@return ffi.cdata* pointer
function coverPixels.pointer(address)
	return ffi.cast("uint8_t* const*", address)[0]
end

--- A buffer of `bytes` that `free` gives back. Nil when the allocator has none, which a caller
--- treats the same as a picture that did not decode.
---@param bytes number
---@return string? address
function coverPixels.alloc(bytes)
	local pointer = ffi.cast("void*", memory.alloc(bytes))
	if pointer == nil then return nil end
	return coverPixels.address(pointer)
end

--- Gives back a buffer `alloc` made, or one a worker handed over. Nothing reads the address
--- afterwards: the upload has already copied the pixels into the texture's staging memory.
---@param address string?
function coverPixels.free(address)
	if address == nil then return end
	memory.free(coverPixels.pointer(address))
end

--- What a skin makes of covers, as the one string that crosses to a worker.
---@param colors string[] # `#rrggbb`, from what is dark to what is bright
---@param pixels number? # Into how many squares a side it is divided, which are each one of the colors
---@return string
function coverPixels.look(colors, pixels) return (pixels or 0) .. table.concat(colors) end

-- Which of sixteen neighbors turn to the next color first, as it was done with four of them to choose from.
local BAYER = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 }

--- A picture in a few colors: how bright each pixel is says which.
---@param pixels ffi.cdata*? # Four channels
---@param width number
---@param height number
---@param size number # The side of the box it is for
---@param look string
---@return number? width
---@return number? height
---@return string? address
function coverPixels.recolor(pixels, width, height, size, look)
	local from = pixels --[[@as ffi.ptr<number>]]
	local palette, count = ffi.new("double[24]") --[[@as ffi.ptr<number>]], 0
	for red, green, blue in look:gmatch("#(%x%x)(%x%x)(%x%x)") do
		if count == 8 then break end
		palette[count * 3], palette[count * 3 + 1], palette[count * 3 + 2] = tonumber(red, 16) or 0, tonumber(green, 16) or 0, tonumber(blue, 16) or 0
		count += 1
	end
	if count < 2 then return nil end
	-- From the darkest to the brightest there is in it, so a dark cover isn't one dark square.
	local least, most = 255, 0
	for at = 0, width * height - 1, 7 do
		local light = from[at * 4] * 0.299 + from[at * 4 + 1] * 0.587 + from[at * 4 + 2] * 0.114
		least, most = math.min(least, light), math.max(most, light)
	end
	local range = math.max(40, most - least)
	local side = tonumber(look:match("^%d+")) or 0
	local across, down, grown = width, height, 1
	if side > 0 then
		across, down = side, math.max(1, math.floor(side * height / width + 0.5))
		grown = math.max(1, math.ceil(math.min(size, 512) / side))
	end
	local address = coverPixels.alloc(across * down * grown * grown * 4)
	if address == nil then return nil end
	local into, wide = coverPixels.pointer(address) --[[@as ffi.ptr<number>]], across * grown
	for y = 0, down - 1 do
		local top, bottom = math.floor(y * height / down), math.max(math.floor(y * height / down) + 1, math.floor((y + 1) * height / down))
		for x = 0, across - 1 do
			local left, right = math.floor(x * width / across), math.max(math.floor(x * width / across) + 1, math.floor((x + 1) * width / across))
			local light = 0
			for row = top, bottom - 1 do
				for column = left, right - 1 do
					local at = (row * width + column) * 4
					light += from[at] * 0.299 + from[at + 1] * 0.587 + from[at + 2] * 0.114
				end
			end
			local place = math.max(0, math.min(1, (light / ((bottom - top) * (right - left)) - least) / range)) * (count - 1)
			local first = math.min(count - 2, math.floor(place))
			local share = place - first
			if side > 0 then share = share > (assert(BAYER[y % 4 * 4 + x % 4 + 1]) + 0.5) / 16 and 1 or 0 end
			local one, other = first * 3, first * 3 + 3
			local r = palette[one] + (palette[other] - palette[one]) * share + 0.5
			local g = palette[one + 1] + (palette[other + 1] - palette[one + 1]) * share + 0.5
			local b = palette[one + 2] + (palette[other + 2] - palette[one + 2]) * share + 0.5
			for row = y * grown, y * grown + grown - 1 do
				for column = x * grown, x * grown + grown - 1 do
					local at = (row * wide + column) * 4
					into[at], into[at + 1], into[at + 2], into[at + 3] = r, g, b, 255
				end
			end
		end
	end
	return wide, down * grown, address
end

--- The cached cover of one album, fitted for this screen (`artwork.forAlbum`, which makes a gone
--- cache file again from `source` on this worker), as four-channel pixels the window frees once it
--- has uploaded them and the colour its page tints with. A genuinely coverless album fails the one
--- attempt and the window remembers that rather than asking again every frame.
---
--- The fitted image is copied once, straight into the buffer that crosses, and closed at once:
--- the decode's own buffer is let go of while the worker still has it rather than left for the
--- collector of a state that never runs again. Failed work is last on purpose -- an answer that
--- cannot be copied back must not leave a buffer nobody has the address of.
---@param coverCache string
---@param size number
---@param source beat.ArtworkSource?
---@param isOriginal boolean? # From the source itself, and only from the cache where that cannot be read
---@param look string? # What a skin makes of covers: see `coverPixels.look`
---@return number? width
---@return number? height
---@return string? address
---@return { r: number, g: number, b: number, accent: string? }? colour
function coverPixels.decode(coverCache, size, source, isOriginal, look)
	local artwork = require("beat.music.artwork")
	local loaded, fitted, colour = false, nil, nil
	if isOriginal and source ~= nil and source.path ~= nil then loaded, fitted, colour = pcall(artwork.forTrack, source, size) end
	if not loaded or fitted == nil then
		loaded, fitted, colour = pcall(artwork.forAlbum, { coverCache = coverCache }, size, source)
	end
	if not loaded or fitted == nil then return nil end

	local width, height = fitted.width, fitted.height
	if look ~= nil and look ~= "" then
		local address
		width, height, address = coverPixels.recolor(fitted.pixels, width, height, size, look)
		fitted:close()
		if address == nil then return nil end
		return width, height, address, colour
	end
	local bytes = width * height * 4
	local address = coverPixels.alloc(bytes)
	if address == nil then
		fitted:close()
		return nil
	end

	ffi.copy(coverPixels.pointer(address), fitted.pixels, bytes)
	fitted:close()

	return width, height, address, colour
end

return coverPixels
