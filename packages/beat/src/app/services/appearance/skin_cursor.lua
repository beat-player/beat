-- Takes the pointer's own picture away while a skin draws one, and gives it back the moment it doesn't: when the script
-- stops, fails, or draws nothing where the pointer is, when the window isn't in front, and when it is turned off.
local ffi = require("ffi")
local jit = require("jit")

local skinCursor = {}

-- How long after a frame that drew one it may be gone.
local KEEP = 0.35

---@class beat.CursorWindow
---@field setCursor (fun(self: beat.CursorWindow, shape: string))?
---@field resetCursor (fun(self: beat.CursorWindow))?
---@field getOrCreateBlankCursor (fun(self: beat.CursorWindow): number)?
---@field display unknown
---@field id unknown
---@field currentCursor unknown

local hidden ---@type { window: beat.CursorWindow, shape: string?, seenAt: number }?

--- Shows nothing where the pointer is.
---@param window beat.CursorWindow
---@return boolean
local function blank(window)
	if jit.os == "Windows" then
		pcall(ffi.cdef, "void *SetCursor(void *cursor);")
		-- It is asked for again with every move, and then there is none.
		window.currentCursor = nil
		return pcall(function() ffi.load("user32").SetCursor(nil) end)
	end
	if window.getOrCreateBlankCursor == nil then return false end
	return pcall(function()
		pcall(ffi.cdef, "int XDefineCursor(void *display, unsigned long window, unsigned long cursor); int XFlush(void *display);")
		local x11, display = ffi.load("libX11.so.6"), ffi.cast("void *", window.display)
		x11.XDefineCursor(display, window.id, window:getOrCreateBlankCursor())
		x11.XFlush(display)
	end)
end

--- Whether it can be done here at all.
---@param window unknown
---@return boolean
function skinCursor.canHide(window)
	local own = window --[[@as beat.CursorWindow?]]
	return own ~= nil and own.setCursor ~= nil and (jit.os == "Windows" or own.getOrCreateBlankCursor ~= nil)
end

--- A frame has just drawn one where the pointer is.
---@param window unknown
---@param now number
function skinCursor.hide(window, now)
	if hidden ~= nil and hidden.window == window then
		hidden.seenAt = now
		return
	end
	if not skinCursor.canHide(window) then return end
	skinCursor.show()
	local own = window --[[@as beat.CursorWindow]]
	if not blank(own) then return end
	local state = { window = own, seenAt = now } ---@type { window: beat.CursorWindow, shape: string?, seenAt: number }
	hidden = state
	-- The screen says what the pointer should look like as it goes over things, which is kept for later.
	rawset(own, "setCursor", function(_, shape) state.shape = shape end)
	rawset(own, "resetCursor", function() state.shape = nil end)
end

--- Gives it back, as it would be by now.
function skinCursor.show()
	local state = hidden
	if state == nil then return end
	hidden = nil
	local window = state.window
	rawset(window, "setCursor", nil)
	rawset(window, "resetCursor", nil)
	pcall(function()
		if state.shape ~= nil then window:setCursor(state.shape) else window:resetCursor() end
	end)
end

--- The pointer moved: by the next frame there has to be one again.
---@param now number
function skinCursor.moved(now)
	if hidden ~= nil and now - hidden.seenAt > KEEP then skinCursor.show() end
end

---@return boolean
function skinCursor.isHidden() return hidden ~= nil end

return skinCursor
