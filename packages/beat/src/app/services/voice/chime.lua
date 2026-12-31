-- What is heard when it starts to listen: two soft notes upwards, like a small wooden bar that is struck.
local ffi = require("ffi")

local chime = {}

local RATE, SECONDS = 44100, 0.6
-- D and the A above it. The second one starts before the first one is gone.
local NOTES = { { at = 0, hertz = 587.33, level = 0.75 }, { at = 0.085, hertz = 880, level = 1 } }
-- A struck bar: the overtones are quieter, and gone sooner.
local PARTIALS = { { by = 1, level = 1, fades = 0.13 }, { by = 2, level = 0.12, fades = 0.05 }, { by = 3.93, level = 0.07, fades = 0.018 } }
local ATTACK, PEAK = 0.005, 0.5

--- A WAV file in memory.
---@return ffi.cdata* bytes
---@return number size
function chime.make()
	local count = math.floor(RATE * SECONDS)
	local mix = ffi.new("double[?]", count)
	for _, note in ipairs(NOTES) do
		for _, partial in ipairs(PARTIALS) do
			local step = 2 * math.pi * note.hertz * partial.by / RATE
			for at = 0, count - 1 - math.floor(note.at * RATE) do
				local seconds = at / RATE
				local rise = seconds < ATTACK and 0.5 - 0.5 * math.cos(math.pi * seconds / ATTACK) or 1
				local index = at + math.floor(note.at * RATE)
				mix[index] = mix[index] + math.sin(step * at) * rise * math.exp(-seconds / partial.fades) * partial.level * note.level
			end
		end
	end
	local peak = 0
	for at = 0, count - 1 do peak = math.max(peak, math.abs(mix[at])) end
	local samples = ffi.new("float[?]", count)
	for at = 0, count - 1 do
		-- All of it is gone at the end, without a click.
		local left = math.min(1, (count - 1 - at) / (RATE * 0.05))
		samples[at] = mix[at] / peak * PEAK * left
	end
	return chime.toWav(samples, count, RATE)
end

---@param samples ffi.cdata* # From -1 to 1
---@param count number
---@param rate number
---@return ffi.cdata* bytes
---@return number size
function chime.toWav(samples, count, rate)
	local size = 44 + count * 2
	local bytes = ffi.new("uint8_t[?]", size)
	---@param at number
	---@param value string
	local function word(at, value) ffi.copy(bytes + at, value, 4) end
	---@param at number
	---@param value number
	local function number(at, value) ffi.cast("uint32_t*", bytes + at)[0] = value end
	word(0, "RIFF") number(4, size - 8) word(8, "WAVE") word(12, "fmt ") number(16, 16)
	-- PCM with one channel, then two bytes a sample with 16 bits.
	number(20, 0x00010001) number(24, rate) number(28, rate * 2) number(32, 0x00100002)
	word(36, "data") number(40, count * 2)
	local out = ffi.cast("int16_t*", bytes + 44)
	for at = 0, count - 1 do out[at] = samples[at] * 32767 end
	return bytes, size
end

return chime
