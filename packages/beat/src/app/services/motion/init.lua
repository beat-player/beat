-- Everything that moves between two values: the clock the always-moving parts read
-- (how far out each overlay is), and the page slide. Both are numbers a frame is drawn from, so
-- they are advanced by one ticker here rather than attached to the elements that show them.
--
-- The clock module beside this file is private: this service hands views the curves and the
-- one-shot progress they need, so a view never reaches past the ticker that owns the clock.
local wonderland = require("wonderland")
local clock = require("beat.app.services.motion.clock")

local time = wonderland.time

-- The slide's length. The shell reads its progress every frame, so every frame of it must be
-- drawn: `step` stays busy until it ends.
local SLIDE_TIME = 0.28

-- The desktop bar's volume slider sliding out of its icon: how far out it is, 0 to 1, read by
-- the bar every frame it is drawn.
local BAR_VOLUME_KEY = "playerBarVolume"
local BAR_VOLUME_TIME = 0.2

--- The messages this service answers, each with the handler that takes it.
---@class beat.MotionHandlers
---@field reduceMotion fun(self: beat.MotionService, message: beat.ReduceMotionMessage)
---@field toggleBarVolume fun(self: beat.MotionService, message: beat.ToggleBarVolumeMessage)

---@class beat.MotionService: beat.Service
---@field on beat.MotionHandlers?
---@field settings beat.SettingsService
---@field clock beat.Motion
---@field ease beat.MotionEase # The curves a view passes to `progress`
---@field pageSlide { start: number, direction: number? }?
local Motion = {}
Motion.__index = Motion
Motion.needs = { "settings" }

---@param deps { settings: beat.SettingsService }
---@return beat.MotionService
function Motion.new(deps)
	local motionClock = clock.new(deps.settings.values.reduceMotion)
	return setmetatable({ settings = deps.settings, clock = motionClock, ease = clock.ease, pageSlide = nil }, Motion)
end

--- A one-shot progress for something a view computes itself, such as a toast fading in.
---@param start number
---@param duration number
---@param now number
---@param easing fun(t: number): number?
---@return number
function Motion:progress(start, duration, now, easing)
	return clock.progress(start, duration, now, easing)
end

--- Moves how far out something is towards `target`, from wherever it is. The clock is brought to the
--- present first, so what starts between two ticks is timed from now.
---@param key string
---@param target number
---@param duration number
---@param easing fun(t: number): number
function Motion:reveal(key, target, duration, easing)
	self.clock:update(time.now())
	self.clock:animate(key, target, duration, easing)
end

--- A new page arriving from `direction` (-1 back, 1 forward). A repeat click on the page already
--- showing must still restart a slide, so the caller wakes the ticker for its first frame.
---@param direction number
---@param at number? # When the slide started, for a test that needs a slide already under way
function Motion:slide(direction, at)
	self.pageSlide = { start = at or time.now(), direction = direction }
end

--- How far the page slide has travelled, 0 to 1; nil when there is none.
---@param now number
---@return number?
function Motion:slideProgress(now)
	if self.pageSlide == nil then return nil end
	return clock.progress(self.pageSlide.start, SLIDE_TIME, now, clock.ease.outCubic)
end

--- Whether the bar's volume slider is out or sliding out, rather than folded or folding back.
---@return boolean
function Motion:barVolumeOpen()
	local known = self.clock.values[BAR_VOLUME_KEY]
	return known ~= nil and known.to > 0
end

Motion.on = {
	--- Reducing motion takes effect at once: the clock drops to its end values for every animation
	--- that was under way, so nothing is left halfway.
	---@param self beat.MotionService
	---@param message beat.ReduceMotionMessage
	reduceMotion = function(self, message)
		self.settings.values.reduceMotion = message.value == true
		self.clock.reduce = self.settings.values.reduceMotion
		self.settings:changed()
	end,

	--- The bar's volume icon: slides the slider out, or folds it back from wherever it is.
	---@param self beat.MotionService
	---@param message beat.ToggleBarVolumeMessage
	toggleBarVolume = function(self, message)
		local open = self:barVolumeOpen()
		-- The clock only moves while something animates: brought to the present first, so the
		-- slide is timed from now rather than from the last tick.
		self.clock:update(time.now())
		self.clock:animate(BAR_VOLUME_KEY, open ? 0 : 1, BAR_VOLUME_TIME, open ? clock.ease.inCubic : clock.ease.outCubic)
	end
}

function Motion:step(now)
	local changed = self.clock:update(now)
	if self.pageSlide ~= nil then
		if now >= self.pageSlide.start + SLIDE_TIME then self.pageSlide = nil end
		changed = true
	end
	return changed, changed or self.clock:isActive()
end

return Motion
