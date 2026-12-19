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

return interp
