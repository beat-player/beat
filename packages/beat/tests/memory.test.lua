require("tests.support.sandbox")
local test = require("lde-test")
local ffi = require("ffi")
local memory = require("beat.memory")

--- Bytes in blocks the C library took from the system one by one, or nil where it cannot say.
---@return number?
local function mappedBytes()
	pcall(ffi.cdef, [[
		struct beat_test_mallinfo { size_t arena, ordblks, smblks, hblks, hblkhd, usmblks, fsmblks, uordblks, fordblks, keepcost; };
		struct beat_test_mallinfo beat_test_mallinfo(void) __asm__("mallinfo2");
	]])
	local ok, bytes = pcall(function()
		local C = ffi.C --[[@as { beat_test_mallinfo: fun(): { hblkhd: number } }]]
		return tonumber(C.beat_test_mallinfo().hblkhd)
	end)
	return ok and bytes or nil
end

test.it("takes a large block from the system each time, after one has been freed", function()
	if mappedBytes() == nil then return end
	memory.returnLargeBlocks()
	local size = 3 * 1024 * 1024
	-- Freeing one is what makes glibc keep the next in a heap of its own.
	memory.free(memory.alloc(size))
	local before = assert(mappedBytes())
	local block = memory.alloc(size)
	local held = assert(mappedBytes()) - before
	memory.free(block)
	test.truthy(held >= size, "the block is part of a heap that keeps it")
	test.equal(mappedBytes(), before, "and it is given back when it is freed")
end)
