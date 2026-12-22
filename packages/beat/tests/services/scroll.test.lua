require("tests.support.sandbox")
-- The wheel's ease: how the offset of a scrolled box follows where the wheel sent it, frame by frame.
local test = require("lde-test")

local wonderland = require("wonderland")
local Scroll = require("beat.app.services.scroll")

local time = wonderland.time
local KEY = "page"
-- One notch is 60 pixels at a density of 1.
local NOTCH = 60

--- A scroll service with a theme of density 1 and a clock the test moves.
---@return beat.ScrollService scroll
---@return fun(at: number) setNow
---@return fun() restore
local function setup()
	local realNow = time.now
	local now = 0
	time.now = function() return now end
	local appearance = { theme = { px = function(_, value) return value end } } --[[@as unknown]]
	---@cast appearance beat.AppearanceService
	local scroll = Scroll.new({ appearance = appearance })
	scroll:setLimit(KEY, 100000)
	return scroll, function(at) now = at end, function() time.now = realNow end
end

---@param scroll beat.ScrollService
---@param by number
local function wheel(scroll, by)
	assert(Scroll.on).scroll(scroll, { type = "scroll", key = KEY, by = by } --[[@as beat.ScrollMessage]])
end

test.it("moves on the first frame after a notch and settles on it as fast as before, without overshooting", function()
	local scroll, setNow, restore = setup()
	wheel(scroll, 1)

	local frame = 1 / 144
	setNow(frame)
	scroll:step(frame)
	test.truthy(scroll:offset(KEY) > 2, "the first frame shows the notch moving")

	local settledAt, furthest = nil, 0
	for i = 2, 144 do
		local _, moving = scroll:step(i * frame)
		furthest = math.max(furthest, scroll:offset(KEY))
		if not moving and settledAt == nil then settledAt = i * frame end
	end
	restore()

	test.equal(scroll:offset(KEY), NOTCH)
	test.truthy(furthest <= NOTCH, "the offset never passes the notch")
	test.truthy(settledAt ~= nil and settledAt < 0.25, "a notch settles within a quarter of a second")
end)

test.it("keeps a steady wheel's speed steady instead of bursting at each notch", function()
	local scroll, setNow, restore = setup()
	local frame, rate = 1 / 144, 15
	local nextNotch, notches = 0, 0
	local speeds = {}
	local last = 0

	for i = 1, 144 do
		local at = i * frame
		while nextNotch <= at and notches < 20 do
			setNow(nextNotch)
			wheel(scroll, 1)
			notches = notches + 1
			nextNotch = notches / rate
		end
		setNow(at)
		scroll:step(at)
		-- Once the glide has got going, until the wheel stops.
		if at > 0.35 and at < 19 / rate then speeds[#speeds + 1] = (scroll:offset(KEY) - last) / frame end
		last = scroll:offset(KEY)
	end
	restore()

	local slowest, fastest, sum = math.huge, 0, 0
	for i = 1, #speeds do
		slowest = math.min(slowest, speeds[i])
		fastest = math.max(fastest, speeds[i])
		sum = sum + speeds[i]
	end
	-- The exponential ease this replaced swung by 1.7 times its mean at this rate.
	test.truthy((fastest - slowest) / (sum / #speeds) < 0.8, "the speed swings little between notches")
end)

test.it("does not change speed when a notch arrives mid-glide", function()
	local scroll, setNow, restore = setup()
	wheel(scroll, 1)
	setNow(0.03)
	scroll:step(0.03)
	local before = scroll.velocities[KEY]
	wheel(scroll, 1)
	restore()

	test.equal(scroll.velocities[KEY], before)
	test.equal(scroll.targets[KEY], 2 * NOTCH)
end)

test.it("takes the same path whatever the frame rate", function()
	---@param hz number
	local function offsetAt(hz)
		local scroll, setNow, restore = setup()
		wheel(scroll, 3)
		local steps = hz / 12
		for i = 1, steps do
			setNow(i / hz)
			scroll:step(i / hz)
		end
		restore()
		return scroll:offset(KEY)
	end

	local at60, at144 = offsetAt(60), offsetAt(144)
	test.truthy(math.abs(at60 - at144) < 0.01, "60 Hz and 144 Hz agree a twelfth of a second in")
end)

test.it("applies a touchpad's fraction of a notch at once, carrying a running glide with it", function()
	local scroll, setNow, restore = setup()
	wheel(scroll, 0.25)
	test.equal(scroll:offset(KEY), NOTCH / 4)
	test.equal(scroll.animating, false)

	wheel(scroll, 1)
	setNow(0.02)
	scroll:step(0.02)
	local gap = assert(scroll.targets[KEY]) - scroll:offset(KEY)
	wheel(scroll, -0.5)
	restore()

	test.equal(assert(scroll.targets[KEY]) - scroll:offset(KEY), gap)
end)
