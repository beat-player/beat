-- Browsers keep the models in a cache of their own: files of the app are all in memory, and these are more than 100 MB.
local web = require("web")
local json = require("json")
local engine = require("beat.app.services.voice.web.engine")

local install = {}

local begin = web.define([==[(name, list, install) => {
	const state = { got: 0, isDone: false, error: "", isStopped: false };
	navigator.storage?.persist?.();
	install(name, JSON.parse(list), (_, size) => { if (state.isStopped) throw new Error("stopped"); state.got += size; })
		.then(() => { state.isDone = true; }, (e) => { state.error = String(e.message ?? e); state.isDone = true; });
	return state;
}]==], { "string", "string", "object" }, "object")
local installer = web.define("() => " .. engine.INSTALL, {}, "object")
local got = web.define("(state) => state.got", { "object" }, "double")
local isDone = web.define("(state) => state.isDone", { "object" }, "bool")
local errorOf = web.define("(state) => state.error", { "object" }, "string")
local stop = web.define("(state) => { state.isStopped = true; }", { "object" }, "void")
local clear = web.define("(name) => { caches.delete(name); }", { "string" }, "void")

---@class beat.voice.web.Installing
---@field state web.Object

---@param downloads beat.voice.Download[]
---@return beat.voice.web.Installing
function install.start(downloads) return { state = begin(engine.CACHE, json.encode(downloads), installer()) } end

---@param installing beat.voice.web.Installing
---@return number bytes
---@return boolean isDone
---@return string? err
function install.progress(installing)
	local err = errorOf(installing.state)
	return got(installing.state), isDone(installing.state), err ~= "" and err or nil
end

---@param installing beat.voice.web.Installing
function install.stop(installing) stop(installing.state) end

function install.remove() clear(engine.CACHE) end

return install
