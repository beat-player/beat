-- The title bar and the border the desktop puts around the window, for a skin that draws its own. Only where that has been
-- tried: on Linux. Everywhere else a skin keeps the desktop's, and what it says of this is as if it said nothing.
local ffi = require("ffi")

---@class beat.WindowFrame
---@field isHidden boolean
---@field pressedAt number
local frame = { isSupported = jit.os == "Linux" and rawget(_G, "LDE_ANDROID_APP") == nil, isHidden = false, pressedAt = 0 }

-- Pressed again within this, it is a double click.
local TWICE = 0.35
local MOVE = 8
---@type table<string, number>
local EDGES = { top = 1, right = 3, corner = 4, bottom = 5, left = 7 }

local C ---@type ffi.namespace*?

---@return ffi.namespace*
local function x11()
	if C == nil then
		ffi.cdef([[
			unsigned long beat_frame_atom(void*, const char*, int) __asm__("XInternAtom");
			int beat_frame_property(void*, unsigned long, unsigned long, unsigned long, int, int, const void*, int) __asm__("XChangeProperty");
			unsigned long beat_frame_root(void*) __asm__("XDefaultRootWindow");
			int beat_frame_pointer(void*, unsigned long, unsigned long*, unsigned long*, int*, int*, int*, int*, unsigned int*) __asm__("XQueryPointer");
			int beat_frame_ungrab(void*, unsigned long) __asm__("XUngrabPointer");
			int beat_frame_send(void*, unsigned long, int, long, void*) __asm__("XSendEvent");
			int beat_frame_iconify(void*, unsigned long, int) __asm__("XIconifyWindow");
			int beat_frame_flush(void*) __asm__("XFlush");
			typedef struct { int type; unsigned long serial; int sent; void *display; unsigned long window, kind; int format; long data[5]; long rest[16]; } beat_frame_message;
		]])
		C = ffi.load("libX11.so.6")
	end
	return assert(C)
end

---@param window table
---@param name string
---@param a number|ffi.cdata*
---@param b number|ffi.cdata*
---@param c number|ffi.cdata*
---@param d number
---@param e number
---@param isOwn boolean? # To the window itself rather than to the one that arranges them
local function tell(window, name, a, b, c, d, e, isOwn)
	local lib, display = x11(), window.display
	local message = ffi.new("beat_frame_message")
	message.type, message.window, message.kind, message.format = 33, window.id, lib.beat_frame_atom(display, name, 0), 32
	message.data[0], message.data[1], message.data[2], message.data[3], message.data[4] = a, b, c, d, e
	lib.beat_frame_send(display, isOwn and window.id or lib.beat_frame_root(display), 0, isOwn and 0 or 0x180000, message)
	lib.beat_frame_flush(display)
end

--- Has the desktop's title bar taken away, or put back. The same again costs nothing.
---@param window wonderland.RenderWindow
---@param isHidden boolean
function frame.hide(window, isHidden)
	if frame.isHidden == isHidden then return end
	local own = window --[[@as table<string, any>]]
	if not frame.isSupported or own.display == nil then return end
	frame.isHidden = isHidden
	local lib = x11()
	local hints, kind = ffi.new("long[5]", { 2, 0, isHidden and 0 or 1, 0, 0 }), lib.beat_frame_atom(own.display, "_MOTIF_WM_HINTS", 0)
	lib.beat_frame_property(own.display, own.id, kind, kind, 32, 0, hints, 5)
	lib.beat_frame_flush(own.display)
end

--- Lets the desktop move the window along with the pointer that is held down, or one of its edges.
---@param window table
---@param edge string? # Nothing to move all of it
local function follow(window, edge)
	local lib, display = x11(), window.display
	local ids, at, mask = ffi.new("unsigned long[2]"), ffi.new("int[4]"), ffi.new("unsigned int[1]")
	lib.beat_frame_pointer(display, lib.beat_frame_root(display), ids, ids + 1, at, at + 1, at + 2, at + 3, mask)
	-- The press is this window's until it lets go of it.
	lib.beat_frame_ungrab(display, 0)
	tell(window, "_NET_WM_MOVERESIZE", at[0], at[1], edge ~= nil and assert(EDGES[edge]) or MOVE, 1, 1)
end

--- What a title bar does, for one that a skin draws.
---@param window wonderland.RenderWindow
---@param action string
---@param edge string?
---@param now number
function frame.act(window, action, edge, now)
	local own = window --[[@as table<string, any>]]
	if not frame.isSupported or own.display == nil then return end
	if action == "drag" and edge == nil then
		local isTwice = now - frame.pressedAt < TWICE
		frame.pressedAt = isTwice and 0 or now
		if isTwice then action = "maximize" end
	end
	if action == "drag" then
		follow(own, edge)
	elseif action == "close" then
		-- As the desktop's own button asks for it.
		tell(own, "WM_PROTOCOLS", x11().beat_frame_atom(own.display, "WM_DELETE_WINDOW", 0), 0, 0, 0, 0, true)
	elseif action == "minimize" then
		x11().beat_frame_iconify(own.display, own.id, 0)
		x11().beat_frame_flush(own.display)
	elseif action == "maximize" then
		local lib, display = x11(), own.display
		tell(own, "_NET_WM_STATE", 2, lib.beat_frame_atom(display, "_NET_WM_STATE_MAXIMIZED_VERT", 0), lib.beat_frame_atom(display, "_NET_WM_STATE_MAXIMIZED_HORZ", 0), 1, 0)
	end
end

return frame
