-- Something a service announces after it has happened: the library was replaced, tags changed.
-- Services listen to the services they were given, so who can hear what is decided by what each
-- service says it needs; a page that keeps state about a service's data listens once per service.
-- Listeners are called in the order they connected: a service always hears after everything it
-- depends on.
---@class beat.Signal<T>
---@field listeners fun(value: T)[]
local Signal = {}
Signal.__index = Signal

---@generic T
---@return beat.Signal<T>
function Signal.new()
	return setmetatable({ listeners = {} }, Signal)
end

--- There is no disconnect: services are made together and dropped together, so a listener never
--- outlives what it listens to.
---@param listener fun(value: T)
function Signal:connect(listener)
	self.listeners[#self.listeners + 1] = listener
end

--- Fired once the change is complete, so a listener sees the state it is being told about. One
--- value goes with it, and a listener that wants none ignores it: forwarding a vararg cannot be
--- compiled, and a service fires on the frames its state changes.
---@param value T
function Signal:fire(value)
	for index = 1, #self.listeners do self.listeners[index](value) end
end

return Signal
