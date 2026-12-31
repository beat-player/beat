-- The same as `beat.app.services.voice.speech`, with the build for browsers.
local ffi = require("ffi")
local web = require("web")
local engine = require("beat.app.services.voice.web.engine")
local wake = require("beat.app.services.voice.wake")

local speech = { RATE = wake.RATE, loadsHere = true }

local get = web.define("() => " .. engine.SOURCE, {}, "object")
local loading = web.define([==[(api, cache, folder) => {
	const state = { isDone: false, error: "" };
	api.load(cache, folder).then(() => { state.isDone = true; }, (e) => { state.error = String(e.message ?? e); state.isDone = true; });
	return state;
}]==], { "object", "string", "string" }, "object")
local isDone = web.define("(state) => state.isDone", { "object" }, "bool")
local errorOf = web.define("(state) => state.error", { "object" }, "string")
local textOf = web.define("(api, name) => api.text(name)", { "object", "string" }, "string")
local forget = web.define("(api, folder) => api.forget(folder)", { "object", "string" }, "void")
local makeRecognizer = web.define("(api, folder) => api.recognizer(folder)", { "object", "string" }, "object")
local makeSpotter = web.define("(api, keywords, score, threshold) => api.spotter(keywords, score, threshold)", { "object", "string", "double", "double" }, "object")
local hear = web.define("(it, samples, count) => !!it.hear(memory.f32.slice(samples >> 2, (samples >> 2) + count))", { "object", "pointer", "int" }, "bool")
local text = web.define("(it, from) => it.text(from)", { "object", "double" }, "string")
local isEnd = web.define("(it) => it.isEnd()", { "object" }, "bool")
local start = web.define("(it) => it.start()", { "object" }, "void")
local close = web.define("(it) => it.close()", { "object" }, "void")

--- The engine with a model in it. This waits, so it is for a thread.
---@param folder string
---@return web.Object
function speech.engine(folder)
	local threading = require("threading")
	local api = get()
	local state = loading(api, engine.CACHE, folder)
	while not isDone(state) do threading.sleep(5) end
	local err = errorOf(state)
	if api == nil or err == nil or err ~= "" then error("The speech engine could not be loaded: " .. tostring(err), 0) end
	return api
end

---@param folder string
function speech.forget(folder) forget(get(), folder) end

function speech.trim() end

---@type table<number, web.Object?>
local made = {}

---@param _dir string
---@return beat.voice.Address address
function speech.loadRecognizer(_dir)
	local folder = "speech"
	local it = makeRecognizer(speech.engine(folder), folder)
	if it == nil then error("The speech model could not be loaded", 0) end
	speech.forget(folder)
	made[#made + 1] = it
	return #made
end

---@class beat.voice.web.Recognizer: beat.voice.Recognizer
---@field private it web.Object?
local Recognizer = {}
Recognizer.__index = Recognizer

---@param _dir string
---@param address beat.voice.Address
---@return beat.voice.Recognizer
function speech.recognizer(_dir, address)
	local it = assert(made[address --[[@as number]]])
	return setmetatable({ it = it }, Recognizer)
end

function Recognizer:start() start(self.it) end
function Recognizer:hear(samples, count) hear(self.it, samples, count) end
function Recognizer:text(from) return text(self.it, from or -1) or "" end
function Recognizer:isEnd() return isEnd(self.it) end

function Recognizer:finish()
	local silence = ffi.new("float[?]", speech.RATE)
	for at = 0, speech.RATE - 1 do silence[at] = (math.random() - 0.5) * 0.001 end
	self:hear(silence, speech.RATE)
end

function Recognizer:close()
	if self.it ~= nil then close(self.it) end
	self.it = nil
end

---@class beat.voice.web.Spotter: beat.voice.Spotter
---@field private it web.Object?
local Spotter = {}
Spotter.__index = Spotter

---@param _dir string
---@param phrases string[]
---@param threshold number
---@param score number?
---@return beat.voice.Spotter?
---@return string? err
function speech.spotter(_dir, phrases, threshold, score)
	local api = speech.engine("speech")
	local keywords, err = wake.keywords(textOf(api, "speech/tokens.txt") or "", phrases)
	if keywords == nil then return nil, err end
	local it = makeSpotter(api, keywords, score or 1.5, threshold)
	if it == nil then return nil, "The model for the wake word could not be loaded" end
	return setmetatable({ it = it }, Spotter)
end

function Spotter:hear(samples, count) return hear(self.it, samples, count) end

function Spotter:hearSilence() return self:hear(ffi.new("float[?]", speech.RATE), speech.RATE) end

function Spotter:close()
	if self.it ~= nil then close(self.it) end
	self.it = nil
end

return speech
