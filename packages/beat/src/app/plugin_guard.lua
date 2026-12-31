-- What stands between the app and the pages, overlays and settings cards of an outside plugin. Every
-- call into one goes through here: a call that raises switches the plugin off, and from then on what
-- it drew is answered for it. A plugin built against another version of beat is then a page that says
-- so rather than an app that closed.
local wonderland = require("wonderland")
local ui = require("beat-ui")

local pluginGuard = {}

--- What an error is caught with: the error, and where it was raised while that is still known.
---@param err unknown
---@return string
function pluginGuard.traced(err)
	return debug.traceback(tostring(err), 2)
end

local TRACE = "\nstack traceback:"

--- The error alone, out of what `traced` caught.
---@param caught string
---@return string reason
---@return string? trace # All of it, when it says where the error was raised
function pluginGuard.reasonOf(caught)
	local at = caught:find(TRACE, 1, true)
	if at == nil then return caught, nil end
	return caught:sub(1, at - 1), caught
end

---@alias beat.PluginDisable fun(plugin: beat.Plugin, reason: string)

--- What a page of a plugin that is off says in the plugin's place.
---@param app beat.App
---@param plugin beat.Plugin
---@param window wonderland.RenderWindow
---@return wonderland.Element
local function stopped(app, plugin, window)
	app.services.scroll:setLimit(app.navigator:key(), 0)
	return ui.emptyState(app:ui(window), {
		title = plugin.name .. " stopped working",
		copy = "The rest of beat is fine. It may need an update.",
		actionLabel = "Details",
		action = { type = "open", overlay = "crash", name = plugin.name }
	})
end

-- What each call answers for a plugin that is off, where that is not nothing.
---@type table<string, function>
local PAGE_ANSWERS = {
	---@param page beat.PageKey
	key = function(_, page) return page.kind end,
	new = || -> {},
	---@param page beat.PageInstance
	save = function(_, _, page) return { kind = page.kind } end,
	---@param app beat.App
	---@param window wonderland.RenderWindow
	view = function(plugin, app, _, window) return stopped(app, plugin, window) end
}
local PAGE_CALLS = { "key", "new", "update", "leave", "save", "restore", "drop", "dropHint", "view", "header" }
local PART_CALLS = { "height", "view" }
---@type table<string, function>
local PART_ANSWERS = { height = || -> 0, view = function() return nil, 0 end }
local OVERLAY_CALLS = { "new", "update", "view", "close", "gone" }

---@param surface table
---@param calls string[]
---@param needed string # The call no surface is without
---@param answers table<string, function>
---@param plugin beat.Plugin
---@param disable beat.PluginDisable
---@param original table? # What the plugin wrapped or replaced, which answers once it is off
---@return table
local function guard(surface, calls, needed, answers, plugin, disable, original)
	local guarded = {}
	for _, name in ipairs(calls) do
		if surface[name] ~= nil or name == needed then
			local answer = answers[name]
			guarded[name] = function(a, b, c, d, e, f)
				if not plugin.disabled then
					local ok, first, second = xpcall(surface[name], pluginGuard.traced, a, b, c, d, e, f)
					if ok and first == nil and name == needed and calls == PAGE_CALLS then
						ok, first = false, "a page's view returned nothing to draw"
					end
					if ok then return first, second end
					disable(plugin, tostring(first))
				end
				if original ~= nil then
					local instead = original[name]
					if instead ~= nil then return instead(a, b, c) end
				end
				if answer ~= nil then return answer(plugin, a, b, c) end
				return nil
			end
		end
	end
	-- What it says about itself -- a light overlay, one that folds away -- is read as it is.
	return setmetatable(guarded, { __index = surface })
end

---@param surface beat.PageSurface
---@param plugin beat.Plugin
---@param disable beat.PluginDisable
---@param original beat.PageSurface?
---@return beat.PageSurface
function pluginGuard.page(surface, plugin, disable, original)
	local guarded = guard(surface, PAGE_CALLS, "view", PAGE_ANSWERS, plugin, disable, original) --[[@as beat.PageSurface]]
	if surface.parts ~= nil then
		local parts = {} ---@type table<string, beat.PagePart?>
		for name, part in pairs(surface.parts) do parts[name] = guard(assert(part), PART_CALLS, "view", PART_ANSWERS, plugin, disable) --[[@as beat.PagePart]] end
		guarded.parts = parts
	end
	return guarded
end

---@param surface beat.OverlaySurface
---@param plugin beat.Plugin
---@param disable beat.PluginDisable
---@param original beat.OverlaySurface?
---@return beat.OverlaySurface
function pluginGuard.overlay(surface, plugin, disable, original)
	return guard(surface, OVERLAY_CALLS, "new", {}, plugin, disable, original) --[[@as beat.OverlaySurface]]
end

--- One of a settings card's two calls. The card is gone from the page once its plugin is off, so
--- what is answered then is only for the frame it failed in.
---@generic T
---@param call fun(app: beat.App, ctx: beat.PluginSettingsContext): T
---@param plugin beat.Plugin
---@param disable beat.PluginDisable
---@param answer fun(): T
---@return fun(app: beat.App, ctx: beat.PluginSettingsContext): T
function pluginGuard.setting(call, plugin, disable, answer)
	return function(app, ctx)
		if plugin.disabled then return answer() end
		local ok, result = xpcall(call, pluginGuard.traced, app, ctx)
		if ok and result ~= nil then return result end
		disable(plugin, ok and "its settings returned nothing" or tostring(result))
		return answer()
	end
end

---@return wonderland.Element
function pluginGuard.nothing() return wonderland.div() end

return pluginGuard
