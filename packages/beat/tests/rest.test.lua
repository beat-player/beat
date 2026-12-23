-- What a still app gives back, and when: against a stand-in renderer and a clock of the test's own.
require("tests.support.sandbox")
local test = require("lde-test")
local Rest = require("beat.app.rest")

---@return beat.RestRenderer renderer
---@return { asked: number, settled: boolean, compiler: number } state
local function fakeRenderer()
	local state = { asked = 0, settled = true, compiler = 0 }
	local queue = { releaseStaging = function()
		state.asked += 1
		return state.settled
	end }
	return { device = { queue = queue, releaseCompiler = function() state.compiler += 1 end } }, state
end

test.it("gives staging back once the screen has stood still, and once only", function()
	local rest = Rest.new()
	local renderer, state = fakeRenderer()

	for at = 0, 9 do rest:step(at / 10, true, false, renderer) end
	test.equal(state.asked, 0, "nothing is taken from a screen that is changing")
	for at = 1, 60 do rest:step(at, false, false, renderer) end
	test.equal(state.asked, 1)
	test.equal(state.compiler, 1)

	rest:step(61, true, false, renderer)
	for at = 62, 70 do rest:step(at, false, false, renderer) end
	test.equal(state.asked, 2, "and again after what changed next")
end)

test.it("asks again for staging a submission was still reading", function()
	local rest = Rest.new()
	local renderer, state = fakeRenderer()
	state.settled = false

	for at = 0, 10 do rest:step(at, false, false, renderer) end
	local asked = state.asked
	test.truthy(asked > 1)
	state.settled = true
	for at = 11, 20 do rest:step(at, false, false, renderer) end
	test.equal(state.asked, asked + 1)
end)

test.it("runs where there is no renderer or no device yet", function()
	local rest = Rest.new()
	for at = 0, 60 do rest:step(at, false, false, nil) end
	rest:step(61, true, false, {})
	for at = 62, 90 do rest:step(at, false, false, {}) end
end)

test.it("collects what a window hidden for good left behind", function()
	local rest = Rest.new()
	local held = setmetatable({}, { __mode = "v" })
	for at = 0, 10 do rest:step(at, false, true, nil) end
	collectgarbage("stop")
	held[1] = {}
	rest:step(20, false, false, nil)
	for at = 21, 50 do rest:step(at, false, true, nil) end
	test.truthy(held[1] ~= nil, "the time it was shown in between starts the wait again")
	for at = 51, 90 do rest:step(at, false, true, nil) end
	collectgarbage("restart")
	test.equal(held[1], nil)
end)
