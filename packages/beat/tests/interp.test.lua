require("tests.support.sandbox")
local test = require("lde-test")
local interp = require("beat.interp")

test.it("leaves the compiler off for a launch and turns it on once", function()
	-- Under BEAT_INTERP, or where there is no compiler, it stays off whatever is asked.
	local before = jit.status()
	interp.hold()
	test.equal(jit.status(), false)
	interp.release()
	test.equal(jit.status(), before)

	-- Later ticks leave a compiler somebody else turned off alone.
	jit.off()
	interp.release()
	test.equal(jit.status(), false)
	if before then jit.on() end
end)
