-- BEAT_INTERP=1 runs beat on LuaJIT's interpreter alone, the way it runs where no JIT is allowed
-- (iOS) and the way a stretch of code runs anywhere a trace fails to compile. Benchmarks and
-- profiles taken with it show what the interpreter costs, so that cost can be worked down too.
--
-- Every Lua state applies it for itself: the app's, and each worker thread's (the audio thread,
-- prefetch readers, scan and cover workers), because a thread's state has its own compiler.
-- Requiring this module is what applies it; requiring it again in the same state does nothing.
local jit = require("jit")

local interp = {}

--- Whether this process was started to run without the JIT.
interp.enabled = os.getenv("BEAT_INTERP") == "1"

if interp.enabled then
	jit.off()
	-- Anything compiled before this state got here (the modules it loaded first) goes too.
	jit.flush()
end

local held = false

--- Leaves the compiler off until `release`. A launch runs each thing it does once -- modules, the font
--- scan, the first view -- and what the compiler makes of it takes longer than it saves and stays in the
--- heap: two hundred traces that nothing runs again.
function interp.hold()
	-- Off already, and not for this to turn on: BEAT_INTERP, or a system that allows no compiler.
	if not jit.status() then return end
	held = true
	jit.off()
end

--- Turns the compiler back on once the launch is over. Asked on every tick, and does it once.
function interp.release()
	if not held then return end
	held = false
	jit.on()
end

return interp
