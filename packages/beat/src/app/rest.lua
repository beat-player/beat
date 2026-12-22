-- What the app gives back once it has stopped changing: memory that was taken to get to this screen and
-- that standing still, or playing a track on it, has no use for.
--
-- Each of these is asked of the thing that holds it rather than timed there, because an app that stands
-- still runs nothing that could count the time: hood drops a staging buffer after so many frames with no
-- upload, and there are no frames.
local memory = require("beat.memory")

-- How long nothing has to have changed before what pictures were uploaded through is given back, and the
-- driver's shader compiler, which made its last pipeline for the first frame. Longer than the pauses
-- between the covers of a page coming in, each of which would take the staging again.
local STAGING_AFTER = 2

-- And before the C library gives back the rooms its heap has empty. The threads that decoded the page's
-- covers and read the library let their states go within twenty seconds, and what they freed is in it.
local TRIM_AFTER = 25

-- How long a window has to have been hidden before what only drawing it needs is let go: longer than a
-- look at another window, after which the first frames back should be as quick as the last ones were.
local HIDDEN_AFTER = 40

--- What is asked of the renderer; a run with no window may have none, or none with a device yet.
---@alias beat.RestRenderer { device: { queue: { releaseStaging: fun(self: unknown): boolean }, releaseCompiler: fun(self: unknown) }? }

---@class beat.Rest
---@field changedAt number? # When something last changed on screen
---@field stagingHeld boolean # Whether uploads may have left staging memory since it was last given back
---@field trimmed boolean # Whether the C heap was given back since the last change
---@field hiddenAt number? # When the window was hidden, while it is
---@field emptied boolean # Whether that has been long enough
local Rest = {}
Rest.__index = Rest

---@return beat.Rest
function Rest.new()
	return setmetatable({ changedAt = nil, stagingHeld = true, trimmed = false, hiddenAt = nil, emptied = false }, Rest)
end

--- One tick of the app.
---@param now number
---@param changed boolean # Whether this tick changed what is on screen
---@param hidden boolean
---@param renderer beat.RestRenderer?
function Rest:step(now, changed, hidden, renderer)
	if changed or self.changedAt == nil then
		self.changedAt = now
		self.stagingHeld, self.trimmed = true, false
	end
	local still = now - self.changedAt

	if self.stagingHeld and still >= STAGING_AFTER then
		local device = renderer ~= nil and renderer.device or nil
		-- One that is still being read from is asked for again at the next tick.
		self.stagingHeld = device ~= nil and not device.queue:releaseStaging()
		if device ~= nil then device:releaseCompiler() end
	end
	if not self.trimmed and still >= TRIM_AFTER then
		self.trimmed = true
		memory.trim()
	end

	if not hidden then
		self.hiddenAt, self.emptied = nil, false
		return
	end
	self.hiddenAt = self.hiddenAt or now
	if not self.emptied and now - self.hiddenAt >= HIDDEN_AFTER then
		self.emptied = true
		-- The traces are nearly all of them the screen's, and a shown window compiles the ones it runs
		-- again. Nobody is waiting for a frame, so the collector can go all the way round at once.
		jit.flush()
		collectgarbage()
		collectgarbage()
		memory.trim()
	end
end

return Rest
