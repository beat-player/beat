-- Installing and removing outside plugins: the Plugins page sends a link or a file name, and this
-- service downloads the bundle into the config directory's `plugins` folder or deletes it there.
-- A plugin is only part of the app from its first frame, so a change is applied by building the app
-- again -- the same restart the switch and the restart button use -- and the result is reported as
-- a toast once the bundle has actually been read.
local fs = require("fs")
local path = require("path")
local paths = require("beat.paths")

---@class beat.PluginInstallHandlers
---@field pluginInstall fun(self: beat.PluginInstallService, message: beat.PluginInstallMessage)
---@field pluginRemove fun(self: beat.PluginInstallService, message: beat.PluginRemoveMessage)

---@class beat.PluginInstallService: beat.Service
---@field on beat.PluginInstallHandlers?
---@field app beat.App
---@field http beat.HttpService
---@field toasts beat.ToastsService
---@field restarting boolean? # True while this instance has already rebuilt the app and is stale
local PluginInstall = {}
PluginInstall.__index = PluginInstall
PluginInstall.needs = { "app", "http", "toasts" }

---@param deps { app: beat.App, http: beat.HttpService, toasts: beat.ToastsService }
---@return beat.PluginInstallService
function PluginInstall.new(deps)
	return setmetatable({
		app = deps.app,
		http = deps.http,
		toasts = deps.toasts
	}, PluginInstall)
end

--- The file name a plugin URL installs as: the last path segment, without a query or fragment.
---@param url string
---@return string? name
---@return string? problem
local function fileNameOf(url)
	local trimmed = url:match("^%s*(.-)%s*$") or ""
	if trimmed == "" then return nil, "Enter a plugin URL" end
	local withoutQuery = trimmed:match("^([^?#]+)") or trimmed
	local name = withoutQuery:match("([^/]+)$") or ""
	if name:sub(-4) ~= ".lua" or name == ".lua" then
		return nil, "The plugin URL must end in a .lua file"
	end
	return name
end

--- A built-in plugin's name, when this file name would install under it. Built-ins are part of beat
--- and cannot be replaced by a downloaded bundle.
---@param app beat.App
---@param name string
---@return string?
local function builtinClash(app, name)
	local stem = name:sub(1, -5)
	for _, entry in ipairs(app.pluginStates or {}) do
		if entry.builtin and (entry.name == stem or entry.name .. ".lua" == name) then return entry.name end
	end
	return nil
end

--- The status entry for the file after the restart that read it.
---@param app beat.App
---@param target string
---@param name string
---@return beat.PluginStatus?
local function entryFor(app, target, name)
	for _, entry in ipairs(app.pluginStates or {}) do
		if entry.file ~= nil and (entry.file == target or path.basename(entry.file) == name) then return entry end
	end
	return nil
end

--- Forget a switch left over for this file, so installing or removing it is not undone by an old
--- "off" in Settings.
---@param app beat.App
---@param name string
local function enableFile(app, name)
	local settings = app.services.settings
	if settings == nil then return end
	local list = settings.values.disabledPlugins
	for at = #list, 1, -1 do
		if list[at] == name then
			table.remove(list, at)
			settings:changed()
		end
	end
end

--- Rebuilds the app and reports what the bundle became. The tick that was running the download is
--- abandoned by its generation check in `App:tick`, because this service belongs to the app being
--- replaced.
---@param self beat.PluginInstallService
---@param target string
---@param name string
---@param installed boolean
function PluginInstall:reload(target, name, installed)
	if self.restarting then return end
	self.restarting = true
	local app = self.app
	enableFile(app, name)
	app:restart()
	local toasts = app.services.toasts
	if not installed then
		toasts:show("Removed " .. name, "info")
		return
	end
	local entry = entryFor(app, target, name)
	if entry ~= nil and entry.state == "loaded" then
		toasts:show("Installed " .. (entry.name or name), "info")
	else
		local reason = "it was not listed"
		if entry ~= nil then reason = entry.reason or ("it was " .. entry.state) end
		toasts:show("Could not load " .. name .. ": " .. reason, "error")
	end
end

--- Downloads a plugin bundle from a URL into the plugins folder and loads it. The URL's file name
--- must end in `.lua`, and it may not take a built-in plugin's name.
---@param url string
---@return boolean started
function PluginInstall:install(url)
	local name, problem = fileNameOf(url)
	if name == nil then
		self.toasts:show(problem or "The plugin URL is not valid", "error")
		return false
	end
	local clash = builtinClash(self.app, name)
	if clash ~= nil then
		self.toasts:show("Cannot install over the built-in plugin " .. clash, "error")
		return false
	end
	local target = path.join(paths.file("plugins"), name)
	self.http:download(
		{
			url = url,
			path = target,
			---@param ok boolean
			---@param err string?
			onDone = function(ok, err)
				if self.restarting then return end
				if not ok then
					self.toasts:show("Could not install " .. name .. ": " .. (err or "the download failed"), "error")
					return
				end
				self:reload(target, name, true)
			end
		}
	)
	return true
end

--- Deletes a plugin bundle from the plugins folder and reloads the app without it.
---@param file string
---@return boolean removed
function PluginInstall:remove(file)
	local name = path.basename(file or "")
	if name == "" or name == "." or name == ".." or name:sub(-4) ~= ".lua" then
		self.toasts:show("That plugin file is not in the plugins folder", "error")
		return false
	end
	local target = path.join(paths.file("plugins"), name)
	if not fs.delete(target) then
		self.toasts:show("Could not remove " .. name, "error")
		return false
	end
	self:reload(target, name, false)
	return true
end

PluginInstall.on = {
	---@param self beat.PluginInstallService
	---@param message beat.PluginInstallMessage
	pluginInstall = function(self, message) self:install(message.url) end,
	---@param self beat.PluginInstallService
	---@param message beat.PluginRemoveMessage
	pluginRemove = function(self, message) self:remove(message.file) end
}

return PluginInstall
