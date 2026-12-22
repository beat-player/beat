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

-- What a block has to be for the C library to take it from the system by itself and give it back
-- the moment it is freed. A decoded cover is a megabyte; the driver's and the font matcher's
-- working buffers at start are larger.
local LARGE_BLOCK = 256 * 1024

-- glibc's name for that limit.
local M_MMAP_THRESHOLD = -3

--- Keeps glibc giving large blocks back when they are freed. Left alone it raises the limit to the
--- size of every large block that is freed, up to 32 MB, and never lowers it: after the first cover
--- the next ones come out of each thread's own heap, which keeps the room for good -- several
--- megabytes held for decodes that are over. Asked once, before anything large is allocated.
--- Other systems' allocators do not do this and are left as they are.
function memory.returnLargeBlocks()
	if ffi.os ~= "Linux" or rawget(_G, "LDE_ANDROID_APP") ~= nil then return end
	pcall(function()
		ffi.cdef("int beat_memory_option(int option, int value) __asm__(\"mallopt\");")
		local options = ffi.C --[[@as { beat_memory_option: fun(option: number, value: number): number }]]
		options.beat_memory_option(M_MMAP_THRESHOLD, LARGE_BLOCK)
	end)
end

--- Gives the system back the rooms the C library's heap has empty. It keeps what is freed below a block
--- still in use, which after a launch is a megabyte the driver, the fonts and the covers took to start.
--- glibc's own, so nothing anywhere else.
function memory.trim()
	if ffi.os ~= "Linux" or rawget(_G, "LDE_ANDROID_APP") ~= nil then return end
	pcall(function()
		ffi.cdef("int beat_memory_trim(size_t pad) __asm__(\"malloc_trim\");")
		local heap = ffi.C --[[@as { beat_memory_trim: fun(pad: number): number }]]
		heap.beat_memory_trim(0)
	end)
end

return memory
