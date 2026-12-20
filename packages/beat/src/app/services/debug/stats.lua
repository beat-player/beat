-- The last second of frames, as a ring the service records into and the overlay reads once in a
-- while. It is kept apart from the service because it is arithmetic rather than the app: the
-- window and the line it comes out as are what a test can check without a window or a gpu.
---@class beat.Debug.Window
---@field times number[]
---@field durations number[]
---@field first number
---@field count number
---@field capacity number
---@field span number
local Window = {}
Window.__index = Window

--- A ring of the frames in the last `span` seconds. The arrays are made once and reused, so
--- recording a frame is two stores.
---@param span number?
---@param capacity number?
---@return beat.Debug.Window
local function newWindow(span, capacity)
	span = span or 1
	capacity = capacity or 512
	local times, durations = {}, {}
	for at = 1, capacity do
		times[at], durations[at] = 0, 0
	end
	return setmetatable({
		times = times,
		durations = durations,
		first = 1,
		count = 0,
		capacity = capacity,
		span = span
	}, Window)
end

---@param self beat.Debug.Window
---@param at number # When the frame went out
---@param duration number # How long it took to build and hand over, in milliseconds
function Window:record(at, duration)
	local index
	if self.count < self.capacity then
		self.count += 1
		index = (self.first + self.count - 2) % self.capacity + 1
	else
		-- The ring is full: the frame being replaced is the oldest one.
		index = self.first
		self.first = self.first % self.capacity + 1
	end
	self.times[index], self.durations[index] = at, duration
end

--- Drops the frames that are no longer inside the span, from the oldest end. A frame exactly a
--- span back is out: at one second without a frame the screen is idle, and the idle refresh lands
--- on that boundary rather than showing a rate of one.
---@param self beat.Debug.Window
---@param now number
function Window:prune(now)
	local cutoff = now - self.span
	while self.count > 0 and self.times[self.first] <= cutoff do
		self.first = self.first % self.capacity + 1
		self.count -= 1
	end
end

--- What the window holds at `now`: how many frames, and the average and longest of them.
---@param self beat.Debug.Window
---@param now number
---@return { frames: number, average: number, max: number }
function Window:summary(now)
	self:prune(now)
	local count = self.count
	if count == 0 then return { frames = 0, average = 0, max = 0 } end

	local total, longest, index = 0, 0, self.first
	for _ = 1, count do
		local duration = self.durations[index]
		if duration ~= nil then
			total += duration
			if duration > longest then longest = duration end
		end
		index = index % self.capacity + 1
	end

	return { frames = count, average = total / count, max = longest }
end

---@class beat.Debug.NativeStages
---@field build boolean
---@field solve boolean
---@field hit boolean

---@class beat.Debug.TraceCounts
---@field compiled number
---@field aborted number

---@class beat.Debug.Runtime
---@field mode string
---@field native beat.Debug.NativeStages
---@field states table<string, number> # VM samples by state letter: N, I, C, G, J
---@field traces beat.Debug.TraceCounts? # Nil while the JIT is off

--- Which build mode the process is actually running in. `jit.status()` says whether the
--- interpreter is the only choice right now; `hasCompiler` is false in a build without the LuaJIT
--- compiler (iOS), and `forced` is BEAT_INTERP=1, which turns the compiler off in a build that has
--- one. The no-compiler answer comes first because that build is interpreted whatever the
--- environment says.
---@param jitOn boolean
---@param hasCompiler boolean
---@param forced boolean
---@return string
local function formatMode(jitOn, hasCompiler, forced)
	if jitOn then return "JIT" end
	if not hasCompiler then return "interp (no JIT in this build)" end
	if forced then return "interp (BEAT_INTERP)" end
	return "interp"
end

---@param native beat.Debug.NativeStages
---@return string
local function formatNative(native)
	local stages = nil
	if native.build then stages = "build" end
	if native.solve then stages = stages ~= nil and stages .. " solve" or "solve" end
	if native.hit then stages = stages ~= nil and stages .. " hit" or "hit" end
	if stages == nil then return "lua" end
	return "native " .. stages
end

---@param count number
---@param total number
---@return number
local function share(count, total)
	if total == 0 then return 0 end
	return math.floor(count * 100 / total + 0.5)
end

---@param states table<string, number>
---@return string
local function formatStates(states)
	local n, i, c, g, j = states.N or 0, states.I or 0, states.C or 0, states.G or 0, states.J or 0
	local total = n + i + c + g + j
	return string.format(
		"N %d%%  I %d%%  C %d%%  G %d%%  J %d%%",
		share(n, total), share(i, total), share(c, total), share(g, total), share(j, total)
	)
end

--- The overlay's lines. The rate and the frame times are the window's, and the two memory
--- numbers are what the process holds now; a machine without `/proc/self/statm` leaves the
--- resident size out rather than showing a number it does not have. The runtime lines say which
--- mode and native stages are in use, where the main thread's samples landed, and -- while the
--- JIT is on -- how many traces were compiled and aborted over the same second.
---@param summary { frames: number, average: number, max: number }
---@param heapKiB number
---@param rssKiB number?
---@param runtime beat.Debug.Runtime?
---@return string
local function formatLine(summary, heapKiB, rssKiB, runtime)
	local first
	if summary.frames == 0 then
		first = "idle"
	else
		first = string.format("%d fps  cpu %.1f ms  max %.1f ms", summary.frames, summary.average, summary.max)
	end

	local second = string.format("lua %.1f MB", heapKiB / 1024)
	if rssKiB ~= nil then second = second .. string.format("  rss %.0f MB", rssKiB / 1024) end
	local line = first .. "\n" .. second

	if runtime ~= nil then
		line = line .. "\n" .. runtime.mode .. "  " .. formatNative(runtime.native)
		line = line .. "\n" .. formatStates(runtime.states)
		if runtime.traces ~= nil then
			line = line .. string.format("  traces %d/%d", runtime.traces.compiled, runtime.traces.aborted)
		end
	end

	return line
end

return {
	Window = { new = newWindow },
	format = formatLine,
	mode = formatMode
}
