-- Installing and removing outside plugins: the Plugins page sends a link or a file name, and this
-- service downloads the bundle into the config directory's `plugins` folder or deletes it there.
-- A plugin is only part of the app from its first frame, so a change is applied by building the app
-- again -- the same restart the switch and the restart button use -- and the result is reported as
-- a toast once the bundle has actually been read.
local files = require("beat.files")
local path = require("path")
local paths = require("beat.paths")
local Picker = require("beat.app.services.system.picker")
local PluginFiles = require("beat.app.plugin_files")
local edition = require("beat.edition")

-- The page of a store build does not offer any of this; a dropped file or a message still asks.
local NOT_ALLOWED = "This version of beat does not install plugins"

-- How often an open file dialog is checked for an answer.
local PICK_INTERVAL = 0.25

---@class beat.PluginInstallHandlers
---@field pluginInstall fun(self: beat.PluginInstallService, message: beat.PluginInstallMessage)
---@field pluginPick fun(self: beat.PluginInstallService, message: beat.PluginPickMessage)
---@field pluginImport fun(self: beat.PluginInstallService, message: beat.PluginImportMessage)
---@field pluginRemove fun(self: beat.PluginInstallService, message: beat.PluginRemoveMessage)

---@class beat.PluginInstallService: beat.Service
---@field on beat.PluginInstallHandlers?
---@field app beat.App
---@field http beat.HttpService
---@field toasts beat.ToastsService
---@field window fun(): winit.Window?
---@field pick beat.FolderPick? # The file dialog for a bundle, while it is open
---@field restarting boolean? # True while this instance has already rebuilt the app and is stale
local PluginInstall = {}
PluginInstall.__index = PluginInstall
PluginInstall.needs = { "app", "http", "toasts", "window" }

---@param deps { app: beat.App, http: beat.HttpService, toasts: beat.ToastsService, window: fun(): winit.Window? }
---@return beat.PluginInstallService
function PluginInstall.new(deps)
	return setmetatable({
		app = deps.app,
		http = deps.http,
		toasts = deps.toasts,
		window = deps.window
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

--- An older copy of a plugin in the plugins folder, under another file name.
---@class beat.PluginOldCopy
---@field file string # The file name
---@field version string?
---@field off boolean # Switched off in Settings

--- The other files in the plugins folder that declare this plugin. A file that ran is known by the
--- name it declared; a switched-off one by the name it declared the last time it ran.
---@param app beat.App
---@param plugin string
---@param name string # The newly installed file's name, which is not an old copy
---@return beat.PluginOldCopy[]
local function olderCopies(app, plugin, name)
	local found = {}
	for _, entry in ipairs(app.pluginStates or {}) do
		if not entry.builtin and entry.file ~= nil then
			local file = path.basename(entry.file)
			if file ~= name then
				if entry.state == "off" then
					local identity = PluginFiles.identity(file)
					if identity ~= nil and identity.name == plugin then
						found[#found + 1] = { file = file, version = identity.version, off = true }
					end
				elseif entry.state ~= "failed" and entry.name == plugin then
					found[#found + 1] = { file = file, version = entry.version, off = false }
				end
			end
		end
	end
	return found
end

--- What installing over an older copy says: the version it moved to, or that it is the same one.
---@param plugin string
---@param version string?
---@param old string?
---@return string
local function replacedText(plugin, version, old)
	if version ~= nil and version ~= old then return "Updated " .. plugin .. " to " .. version end
	return "Replaced " .. plugin
end

--- The new file takes over from older copies of the same plugin: they are deleted, and a switch
--- that had one of them off now holds the new file off, so installing an update never turns a
--- plugin on or leaves a second copy to clash with at the next start. The plugin's settings are
--- keyed by its name and stay as they are. The app is built again once the old files are gone when
--- what loaded is not yet what the folder will hold: the old copy won, or the plugin must be off.
---@param app beat.App
---@param entry beat.PluginStatus # The installed file's entry after the restart that read it
---@param name string
---@param olds beat.PluginOldCopy[]
local function replaceOlder(app, entry, name, olds)
	local settings = app.services.settings
	local off = false
	for _, old in ipairs(olds) do
		if old.off then off = true end
		if settings ~= nil then
			local list = settings.values.disabledPlugins
			for at = #list, 1, -1 do
				if list[at] == old.file then table.remove(list, at) end
			end
		end
	end
	if settings ~= nil then
		if off then table.insert(settings.values.disabledPlugins, name) end
		settings:changed()
	end

	local message = replacedText(entry.name, entry.version, assert(olds[1]).version)
	local rebuild = off or entry.state ~= "loaded"
	local folder = paths.file("plugins")
	local outstanding = #olds
	local failed = nil
	local gone = {}
	for _, old in ipairs(olds) do
		files.delete(path.join(folder, old.file), function(result)
			outstanding -= 1
			if result.ok then
				gone[old.file] = true
			elseif failed == nil then
				failed = old.file
			end
			if outstanding > 0 then return end
			if rebuild then
				app:restart()
			else
				-- The new copy is already the loaded one and the old ones only sat skipped, so the
				-- list loses their rows without building the app again.
				local states = app.pluginStates
				for at = #states, 1, -1 do
					local file = states[at].file
					if file ~= nil and gone[path.basename(file)] then table.remove(states, at) end
				end
			end
			local toasts = app.services.toasts
			if failed ~= nil then
				toasts:show("Installed " .. name .. " but could not remove the old copy " .. failed, "error")
			else
				toasts:show(message, "info")
			end
		end)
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
	-- A file that declares a plugin an older file also declares is listed as skipped when the
	-- older one happens to be newer on disk; either way it is the copy to keep.
	if entry ~= nil and (entry.state == "loaded" or entry.state == "skipped") then
		local olds = olderCopies(app, entry.name, name)
		if #olds > 0 then
			replaceOlder(app, entry, name, olds)
			return
		end
	end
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
	if not edition.outsidePlugins then
		self.toasts:show(NOT_ALLOWED, "error")
		return false
	end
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

--- Copies a `.lua` plugin bundle from anywhere on disk into the plugins folder and loads it
--- the way an installed URL does. The original file is left where it is; picking a file that is
--- already in the plugins folder reloads it in place. The copy is the file worker's: the bundle
--- can be on a network share, and the app is rebuilt once it has landed.
---@param source string
---@return boolean started
function PluginInstall:importFile(source)
	if not edition.outsidePlugins then
		self.toasts:show(NOT_ALLOWED, "error")
		return false
	end
	local name = path.basename(source or "")
	if name == "" or name == "." or name == ".." or name == ".lua" or name:sub(-4) ~= ".lua" then
		self.toasts:show("Choose a .lua plugin bundle", "error")
		return false
	end
	local clash = builtinClash(self.app, name)
	if clash ~= nil then
		self.toasts:show("Cannot install over the built-in plugin " .. clash, "error")
		return false
	end
	local target = path.join(paths.file("plugins"), name)
	if path.normalize(source) == path.normalize(target) then
		self:reload(target, name, true)
		return true
	end
	files.copy(source, target, function(result)
		if not result.ok then
			self.toasts:show("Could not copy " .. name .. " into the plugins folder", "error")
			return
		end
		self:reload(target, name, true)
	end)
	return true
end

--- Opens the system file dialog for a `.lua` plugin bundle. Its answer is read in `step`, the
--- way the cover picker and the equalizer's profile import read theirs.
function PluginInstall:pickPlugin()
	if not edition.outsidePlugins then
		self.toasts:show(NOT_ALLOWED, "error")
		return
	end
	if self.pick ~= nil then return end
	self.pick = Picker.startFile(self.window(), {
		title = "Choose a plugin bundle",
		filters = { { name = "Lua plugins", extensions = { "lua" } } }
	})
end

--- Drops an open file dialog's result file so a rebuild leaves nothing behind.
function PluginInstall:cancelPick()
	local pick = self.pick
	if pick ~= nil then
		self.pick = nil
		Picker.cancel(pick)
	end
end

--- Deletes a plugin bundle from the plugins folder and reloads the app without it.
--- The file worker deletes it; the app is rebuilt once it is gone.
---@param file string
---@return boolean started
function PluginInstall:remove(file)
	local name = path.basename(file or "")
	if name == "" or name == "." or name == ".." or name:sub(-4) ~= ".lua" then
		self.toasts:show("That plugin file is not in the plugins folder", "error")
		return false
	end
	local target = path.join(paths.file("plugins"), name)
	files.delete(target, function(result)
		if not result.ok then
			self.toasts:show("Could not remove " .. name, "error")
			return
		end
		self:reload(target, name, false)
	end)
	return true
end

--- Reads the open file dialog's answer. Importing a chosen bundle rebuilds the app, which
--- abandons the rest of this tick through `App:tick`'s generation check.
---@return boolean changed
---@return boolean|number busy
function PluginInstall:step()
	local pick = self.pick
	if pick == nil then return false, false end
	local chosen, status = Picker.poll(pick)
	if chosen ~= nil then
		self.pick = nil
		self:importFile(chosen)
		return true, false
	elseif status ~= nil then
		self.pick = nil
		if status == "no-picker" then
			self.toasts:show("No file picker is available on this device", "error")
		elseif status == "failed" then
			self.toasts:show("Could not read that file", "error")
		end
		return true, false
	end
	return false, PICK_INTERVAL
end

function PluginInstall:close()
	self:cancelPick()
end

function PluginInstall:release()
	self:cancelPick()
end

PluginInstall.on = {
	---@param self beat.PluginInstallService
	---@param message beat.PluginInstallMessage
	pluginInstall = function(self, message) self:install(message.url) end,
	---@param self beat.PluginInstallService
	---@param _message beat.PluginPickMessage
	pluginPick = function(self, _message) self:pickPlugin() end,
	---@param self beat.PluginInstallService
	---@param message beat.PluginImportMessage
	pluginImport = function(self, message)
		if type(message.path) == "string" then self:importFile(message.path) end
	end,
	---@param self beat.PluginInstallService
	---@param message beat.PluginRemoveMessage
	pluginRemove = function(self, message) self:remove(message.file) end
}

return PluginInstall
