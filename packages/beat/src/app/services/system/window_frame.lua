-- The title bar and the border the desktop puts around the window, for a skin that draws its own. Only where that has been
-- tried: on Linux, and on Windows, where winit does it and the system keeps the borders and the edges to hold. Everywhere
-- else a skin keeps the desktop's, and what it says of this is as if it said nothing.
local ffi = require("ffi")

--- What winit has for it on Windows.
---@class beat.FrameCalls
---@field setFrame (fun(self: beat.FrameCalls, on: boolean))?
---@field startDrag fun(self: beat.FrameCalls, edge: string?)
---@field minimize fun(self: beat.FrameCalls)
---@field toggleMaximize fun(self: beat.FrameCalls)
---@field requestClose fun(self: beat.FrameCalls)

---@class beat.WindowFrame
---@field isHidden boolean
---@field pressedAt number
local frame = { isSupported = jit.os == "Linux" and rawget(_G, "LDE_ANDROID_APP") == nil, isHidden = false, pressedAt = 0 }
-- A winit from before it could has no such call.
if jit.os == "Windows" then frame.isSupported = (require("winit").Window --[[@as beat.FrameCalls]]).setFrame ~= nil end

-- Pressed again within this, it is a double click.
local TWICE = 0.35
local MOVE = 8
---@type table<string, number>
local EDGES = { topLeft = 0, top = 1, topRight = 2, right = 3, corner = 4, bottom = 5, bottomLeft = 6, left = 7 }
-- What the pointer looks like over each, as the font of cursors X has numbers them.
---@type table<string, number>
local CURSORS = { topLeft = 134, top = 116, topRight = 136, right = 108, corner = 14, bottom = 116, bottomLeft = 12, left = 108 }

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
			unsigned long beat_frame_cursor(void*, unsigned int) __asm__("XCreateFontCursor");
			int beat_frame_define(void*, unsigned long, unsigned long) __asm__("XDefineCursor");
			int beat_frame_undefine(void*, unsigned long) __asm__("XUndefineCursor");
			int beat_frame_read(void*, unsigned long, unsigned long, long, long, int, unsigned long, unsigned long*, int*, unsigned long*, unsigned long*, unsigned long**) __asm__("XGetWindowProperty");
			int beat_frame_free(void*) __asm__("XFree");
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
	if not frame.isSupported then return end
	local calls = window --[[@as beat.FrameCalls]]
	if calls.setFrame ~= nil then
		frame.isHidden = isHidden
		calls:setFrame(not isHidden)
		return
	end
	if own.display == nil then return end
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

--- Which edge or corner of the window a point is on, if it is on one.
---@param width number
---@param height number
---@param x number
---@param y number
---@param side number # How far in the edges go
---@param corner number # And the corners, along both of theirs
---@return string?
function frame.edgeAt(width, height, x, y, side, corner)
	if x < 0 or y < 0 or x >= width or y >= height then return nil end
	local left, right, top, bottom = x < side, x >= width - side, y < side, y >= height - side
	if not (left or right or top or bottom) then return nil end
	local atLeft, atRight, atTop, atBottom = x < corner, x >= width - corner, y < corner, y >= height - corner
	if atTop and atLeft then return "topLeft" end
	if atTop and atRight then return "topRight" end
	if atBottom and atLeft then return "bottomLeft" end
	if atBottom and atRight then return "corner" end
	return left and "left" or right and "right" or top and "top" or "bottom"
end

--- Whether the window is as large as the screen, where it has no edges to hold.
---@param window table
---@return boolean
local function isMaximized(window)
	local lib, display = x11(), window.display
	local kind, format, count, left, data = ffi.new("unsigned long[1]"), ffi.new("int[1]"), ffi.new("unsigned long[1]"), ffi.new("unsigned long[1]"), ffi.new("unsigned long*[1]")
	if lib.beat_frame_read(display, window.id, lib.beat_frame_atom(display, "_NET_WM_STATE", 0), 0, 32, 0, 4, kind, format, count, left, data) ~= 0 or data[0] == nil then return false end
	local wide, full, found = lib.beat_frame_atom(display, "_NET_WM_STATE_MAXIMIZED_VERT", 0), lib.beat_frame_atom(display, "_NET_WM_STATE_FULLSCREEN", 0), false
	for at = 0, assert(tonumber(count[0])) - 1 do found = found or data[0][at] == wide or data[0][at] == full end
	lib.beat_frame_free(data[0])
	return found
end

local cursors = {} ---@type table<number, ffi.cdata*>
frame.edge = nil ---@type string? # The one the pointer is on

--- Takes what the pointer does at the edges of a window without the desktop's, before anything in the window has it: what
--- scrolls is there too.
---@param event { name: string, window: table?, x: number?, y: number?, button: number? }
---@param side number
---@param corner number
---@return boolean taken
function frame.take(event, side, corner)
	local own = event.window
	local isMove = event.name == "mouseMove"
	if not frame.isHidden or own == nil or own.display == nil or not isMove and event.name ~= "mousePress" then return false end
	local edge = frame.edgeAt(own.width, own.height, assert(event.x), assert(event.y), side, corner)
	-- Asked for as it comes to one, and not for each place along it.
	if edge ~= nil and frame.edge == nil and isMaximized(own) then edge = nil end
	if edge ~= frame.edge then
		frame.edge = edge
		local lib = x11()
		if edge ~= nil then
			local shape = assert(CURSORS[edge])
			cursors[shape] = cursors[shape] or lib.beat_frame_cursor(own.display, shape)
			lib.beat_frame_define(own.display, own.id, cursors[shape])
		else
			lib.beat_frame_undefine(own.display, own.id)
		end
		lib.beat_frame_flush(own.display)
	end
	if edge == nil then return false end
	if not isMove and event.button == 1 then frame.act(own --[[@as wonderland.RenderWindow]], "drag", edge, 0) end
	return true
end

--- The same by winit's own calls.
---@param window beat.FrameCalls
---@param action string
---@param edge string?
local function ask(window, action, edge)
	if action == "drag" then
		window:startDrag(edge == "corner" and "bottomRight" or edge)
	elseif action == "close" then
		window:requestClose()
	elseif action == "minimize" then
		window:minimize()
	elseif action == "maximize" then
		window:toggleMaximize()
	end
end

--- What a title bar does, for one that a skin draws.
---@param window wonderland.RenderWindow
---@param action string
---@param edge string?
---@param now number
function frame.act(window, action, edge, now)
	local own = window --[[@as table<string, any>]]
	if not frame.isSupported or own.setFrame == nil and own.display == nil then return end
	if action == "drag" and edge == nil then
		local isTwice = now - frame.pressedAt < TWICE
		frame.pressedAt = isTwice and 0 or now
		if isTwice then action = "maximize" end
	end
	if own.setFrame ~= nil then
		ask(window --[[@as beat.FrameCalls]], action, edge)
	elseif action == "drag" then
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
