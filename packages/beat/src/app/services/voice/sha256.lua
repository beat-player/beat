-- SHA-256 of a file, piece by piece.
local bit = require("bit")
local ffi = require("ffi")

local band, bnot, bxor, ror, rshift, bswap, tobit = bit.band, bit.bnot, bit.bxor, bit.ror, bit.rshift, bit.bswap, bit.tobit

local sha256 = {}

local K, START = ffi.new("int32_t[64]"), ffi.new("int32_t[8]")
do
	-- The first bits behind the point of the roots of the first primes.
	---@param root number
	---@return number
	local function bits(root) return tobit(math.floor((root % 1) * 2 ^ 32)) end
	local at, number = 0, 2
	while at < 64 do
		local isPrime = true
		for by = 2, math.floor(math.sqrt(number)) do if number % by == 0 then isPrime = false end end
		if isPrime then
			if at < 8 then START[at] = bits(math.sqrt(number)) end
			-- `^ (1 / 3)` is not exact enough everywhere: one step of Newton makes it so.
			local root = number ^ (1 / 3)
			root = root - (root * root * root - number) / (3 * root * root)
			K[at] = bits(root)
			at += 1
		end
		number += 1
	end
end

local w = ffi.new("int32_t[64]")

---@param h ffi.cdata*
---@param block ffi.cdata* # const int32_t*, 16 of them
local function add(h, block)
	for i = 0, 15 do w[i] = bswap(block[i]) end
	for i = 16, 63 do
		local x, y = w[i - 15], w[i - 2]
		w[i] = tobit(w[i - 16] + bxor(ror(x, 7), ror(x, 18), rshift(x, 3)) + w[i - 7] + bxor(ror(y, 17), ror(y, 19), rshift(y, 10)))
	end
	local a, b, c, d, e, f, g, k = h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7]
	for i = 0, 63 do
		local one = tobit(k + bxor(ror(e, 6), ror(e, 11), ror(e, 25)) + bxor(band(e, f), band(bnot(e), g)) + K[i] + w[i])
		local two = tobit(bxor(ror(a, 2), ror(a, 13), ror(a, 22)) + bxor(band(a, b), band(a, c), band(b, c)))
		k, g, f, e, d, c, b, a = g, f, e, tobit(d + one), c, b, a, tobit(one + two)
	end
	h[0], h[1], h[2], h[3] = tobit(h[0] + a), tobit(h[1] + b), tobit(h[2] + c), tobit(h[3] + d)
	h[4], h[5], h[6], h[7] = tobit(h[4] + e), tobit(h[5] + f), tobit(h[6] + g), tobit(h[7] + k)
end

---@param path string
---@return string? # In hex, or nil if it cannot be read
function sha256.file(path)
	local file = io.open(path, "rb")
	if file == nil then return nil end
	local h = ffi.new("int32_t[8]", START)
	local total = 0
	while true do
		local part = file:read(1048576)
		local isLast = part == nil or #part < 1048576
		local bytes = part or ""
		total += #bytes
		if isLast then
			local length = total * 8
			bytes = bytes .. "\128" .. ("\0"):rep((55 - total) % 64)
				.. ffi.string(ffi.new("int32_t[2]", bswap(tobit(math.floor(length / 2 ^ 32))), bswap(tobit(length % 2 ^ 32))), 8)
		end
		local data = ffi.cast("const int32_t*", bytes)
		for at = 0, #bytes / 4 - 1, 16 do add(h, data + at) end
		if isLast then break end
	end
	file:close()
	local hex = {} ---@type string[]
	for i = 0, 7 do hex[i + 1] = bit.tohex(h[i]) end
	return table.concat(hex)
end

return sha256
