-- The same as `beat.app.services.voice.speaker`, with the build for browsers.
local ffi = require("ffi")
local web = require("web")
local speech = require("beat.app.services.voice.web.speech")

local make = web.define("(api) => api.speaker()", { "object" }, "object")
local say = web.define("(it, text, voice, speed) => { try { return it.say(text, voice, speed); } catch (_) { return null; } }", { "object", "string", "int", "double" }, "object")
local count = web.define("(sound) => sound.samples.length", { "object" }, "int")
local rate = web.define("(sound) => sound.sampleRate", { "object" }, "int")
local copy = web.define("(sound, into) => { memory.f32.set(sound.samples, into >> 2); }", { "object", "pointer" }, "void")
local close = web.define("(it) => it.close()", { "object" }, "void")

---@class beat.voice.web.Speaker: beat.voice.Speaker
---@field private it web.Object?
local Speaker = {}
Speaker.__index = Speaker

---@param _dir string
---@return beat.voice.Speaker?
---@return string? err
function Speaker.new(_dir)
	local it = make(speech.engine("speak"))
	if it == nil then return nil, "The voice could not be loaded" end
	speech.forget("speak")
	return setmetatable({ it = it }, Speaker)
end

function Speaker:say(text, voice, speed)
	local made = say(self.it, text, voice, speed)
	if made == nil then return nil end
	local samples = ffi.new("float[?]", count(made))
	copy(made, samples)
	return { samples = samples, n = count(made), sample_rate = rate(made) }
end

function Speaker:free(_sound) end

function Speaker:close()
	if self.it ~= nil then close(self.it) end
	self.it = nil
end

return Speaker
