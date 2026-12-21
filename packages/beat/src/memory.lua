-- Memory one thread allocates and another reads or frees: the spectrum's ring, a reader's PCM ring,
-- a decoded cover's pixels. Every Lua state in the process reaches the same C library through the
-- FFI, so a block one state takes from `malloc` is one any other can give back with `free`.
--
-- The functions are declared under names of our own, bound to the C symbols, so another module's
-- declaration of `malloc` or `free` can never clash with these.
local ffi = require("ffi")

pcall(ffi.cdef, [[
	void* beat_memory_alloc(size_t size) __asm__("malloc");
	void beat_memory_free(void* pointer) __asm__("free");
]])

---@class beat.MemoryLib
---@field beat_memory_alloc fun(size: number): ffi.cdata*
---@field beat_memory_free fun(pointer: ffi.cdata*)

---@type beat.MemoryLib
local C = ffi.C --[[@as beat.MemoryLib]]

local memory = {}

--- A block of `size` bytes, or a null pointer when there is none.
---@param size number
---@return ffi.cdata*
function memory.alloc(size)
	return C.beat_memory_alloc(size)
end

--- Gives back a block `alloc` made, in this state or any other.
---@param pointer ffi.cdata*
function memory.free(pointer)
	C.beat_memory_free(pointer)
end

return memory
