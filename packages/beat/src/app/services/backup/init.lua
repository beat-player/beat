-- Backing up and restoring what beat remembers. A backup is one zip (see `archive.lua` for what is
-- in it); exporting writes one, and importing reads one, asks before replacing anything, writes the
-- config files through the file worker and then builds the app again from them, the way a launch
-- would. Reading and writing the zip happen on a thread of their own: a backup with its plugin
-- bundles is compressed or inflated in one go, which is not something a frame may wait for.
--
-- A desktop picks the folder to save into and the file to restore with the system's dialogs. A
-- phone has no folder to pick: the backup goes into the shared Download folder and is picked back
-- through the system's document picker (`system/documents.lua`), the only way scoped storage lets
-- an app read a file a previous install of it wrote.
local fs = require("fs")
local path = require("path")
local threading = require("threading")
local files = require("beat.files")
local paths = require("beat.paths")
local platform = require("beat.platform")
local Picker = require("beat.app.services.system.picker")
local documents = require("beat.app.services.system.documents")
local archive = require("beat.app.services.backup.archive")
local edition = require("beat.edition")

-- How often an open dialog, a worker or the phone's picker is checked for an answer.
local POLL_INTERVAL = 0.1

-- The settings file can hold a Last.fm session key: a restored one is kept as private as the
-- settings service keeps its own (see `settings.save`).
local PRIVATE = (jit == nil or jit.os ~= "Windows") and 384 or nil

---@alias beat.BackupStatus "choosing"|"waiting"|"saving"|"handing"|"reading"|"restoring"

---@class beat.BackupHandlers
---@field backupExport fun(self: beat.BackupService, message: beat.BackupExportMessage)
---@field backupImport fun(self: beat.BackupService, message: beat.BackupImportMessage)
---@field backupOpen fun(self: beat.BackupService, message: beat.BackupOpenMessage)
---@field backupIncludePlugins fun(self: beat.BackupService, message: beat.BackupIncludePluginsMessage)

---@class beat.BackupService: beat.Service
---@field on beat.BackupHandlers?
---@field app beat.App
---@field toasts beat.ToastsService
---@field window fun(): winit.Window?
---@field includePlugins boolean # Whether an export carries the plugin bundles
---@field status beat.BackupStatus? # What the backup is doing, while it does something
---@field pick beat.FolderPick? # The desktop dialog, while it is open
---@field pickKind "folder"|"file"?
---@field folder string? # Where the export goes, once chosen
---@field worker threading.Handle? # The thread writing or reading the zip
---@field handoff string? # The zip a phone's export left in the config directory for MediaStore to copy
---@field bridge beat.DocumentsBridge? # The phone's document picker, once loaded
---@field pending beat.BackupContents? # A checked backup the restore panel is asking about
---@field pendingFile string? # The file it was read from, for the panel to name
---@field importCopy string? # The phone picker's copy of the picked document, until it is read
local Backup = {}
Backup.__index = Backup
Backup.needs = { "app", "toasts", "window" }

---@param deps { app: beat.App, toasts: beat.ToastsService, window: fun(): winit.Window? }
---@return beat.BackupService
function Backup.new(deps)
	return setmetatable({
		app = deps.app,
		toasts = deps.toasts,
		window = deps.window,
		includePlugins = edition.outsidePlugins
	}, Backup)
end

--- The phone's document bridge, loaded the first time it is needed. Nil off Android, or when the
--- build has no Documents class; the desktop dialogs are used then.
---@return beat.DocumentsBridge?
function Backup:documents()
	if not platform.android then return nil end
	if self.bridge == nil then
		local bridge, err = documents.load()
		if bridge == nil then
			require("beat.log").write("warn", "no document bridge for backups: " .. tostring(err))
			return nil
		end
		self.bridge = bridge
	end
	return self.bridge
end

---@param text string
function Backup:fail(text)
	self.status = nil
	self.toasts:show(text, "error")
end

--- Starts an export: the folder dialog on a desktop, straight to writing on a phone.
function Backup:export()
	if self.status ~= nil then return end
	if platform.web or self:documents() ~= nil then
		self.folder = nil
		self:afterChoice()
		return
	end
	self.status = "choosing"
	self.pickKind = "folder"
	self.pick = Picker.start(self.window(), { title = "Choose where to save the backup" })
end

--- The place is known: what the services still hold in memory is queued for the file worker, and
--- the zip is written once the worker has caught up, so the backup is what the app has now.
function Backup:afterChoice()
	self.status = "waiting"
	self.app.serviceCollection:callEach("flush")
end

--- Writes the zip on a thread. A phone writes it into the config directory under a dot name (left
--- out of every backup) for MediaStore to copy into Download.
function Backup:startExport()
	local dir = paths.directory()
	local folder = self.folder
	local handoff = nil
	if folder == nil then
		handoff = path.join(dir, ".backup-export.zip")
		self.handoff = handoff
	end
	local date = os.date("%Y-%m-%d") --[[@as string]]
	local hasVersion, version = pcall(require, "beat.version")
	---@type beat.BackupExportOptions
	local options = {
		beat = hasVersion and type(version) == "string" and version or "unknown",
		platform = platform.android and "Android" or platform.ios and "iOS" or platform.web and "Web" or (jit and jit.os or "unknown"),
		created = os.date("!%Y-%m-%dT%H:%M:%SZ") --[[@as string]],
		plugins = self.includePlugins
	}
	self.status = "saving"
	local ok, handle = pcall(threading.spawn, function()
		local archive = require("beat.app.services.backup.archive")
		local target = handoff or archive.target(assert(folder), date)
		local written, err, count = archive.export(dir, target, options)
		return written, err or target, count
	end)
	if not ok then
		self:fail("Could not start the backup: " .. tostring(handle))
		return
	end
	self.worker = handle
end

---@param written boolean
---@param detail string # The file written, or why not
---@param count number?
function Backup:exported(written, detail, count)
	if not written then
		self:fail("Could not save the backup: " .. detail)
		return
	end
	local bridge = self.bridge
	if self.handoff ~= nil and bridge ~= nil then
		self.status = "handing"
		local err = bridge:save(detail, "beat-backup-" .. os.date("%Y-%m-%d") .. ".zip")
		if err ~= nil then self:handed("error", err) end
		return
	end
	if platform.web then
		local data = fs.read(detail)
		if data == nil then return self:handed("error", "cannot read " .. detail) end
		require("beat.app.services.system.browser").files().save("beat-backup-" .. os.date("%Y-%m-%d") .. ".zip", data)
		return self:handed("saved", "your downloads")
	end
	self.status = nil
	self.toasts:show("Backup saved to " .. detail .. " (" .. tostring(count) .. " files)", "info")
end

--- What the phone's MediaStore copy answered. The handoff file is not needed either way.
---@param kind string
---@param detail string?
function Backup:handed(kind, detail)
	if self.handoff ~= nil then
		files.delete(self.handoff)
		self.handoff = nil
	end
	if kind == "saved" then
		self.status = nil
		self.toasts:show("Backup saved to " .. tostring(detail), "info")
	elseif kind == "cancelled" then
		self.status = nil
	else
		self:fail("Could not save the backup: " .. tostring(detail))
	end
end

--- Starts an import by asking for the file.
function Backup:import()
	if self.status ~= nil then return end
	self.status = "choosing"
	local bridge = self:documents()
	if bridge ~= nil then
		local err = bridge:open()
		if err ~= nil then self:fail("Could not open the document picker: " .. err) end
		return
	end
	self.pickKind = "file"
	self.pick = Picker.startFile(self.window(), {
		title = "Choose a beat backup",
		filters = { { name = "beat backups", extensions = { "zip" } } }
	})
end

--- Reads and checks a backup on a thread; the restore panel opens once it is known to be one.
---@param file string
function Backup:open(file)
	if self.status ~= nil and self.status ~= "choosing" then return end
	if type(file) ~= "string" or file == "" then return end
	local dir = paths.directory()
	self.status = "reading"
	self.pendingFile = file
	local ok, handle = pcall(threading.spawn, function()
		return require("beat.app.services.backup.archive").read(file, dir)
	end)
	if not ok then
		self:fail("Could not read the backup: " .. tostring(handle))
		return
	end
	self.worker = handle
end

---@param raw beat.BackupRaw?
---@param err string?
function Backup:opened(raw, err)
	self.status = nil
	-- The phone's picker copied the document into the app's cache; it is read now.
	if self.importCopy ~= nil then
		files.delete(self.importCopy)
		self.importCopy = nil
	end
	local contents = nil
	if raw ~= nil then contents, err = archive.check(raw) end
	if contents == nil then
		self.pendingFile = nil
		self.toasts:show(err or "This file is not a beat backup", "error")
		return
	end
	self.pending = contents
	self.app:open("backup_restore")
end

--- The restore panel was dismissed: the checked backup is forgotten and nothing was written.
function Backup:cancelRestore()
	self.pending = nil
	self.pendingFile = nil
end

--- Replaces the config files with the backup's. What the running services still hold is queued
--- first and discarded at the rebuild, so a play count settling in memory cannot be written over
--- the restored tags afterwards. The files go through the file worker in order; once the last is
--- on disk the app is built again from them, as a launch would build it.
function Backup:restore()
	local contents = self.pending
	if contents == nil or self.status ~= nil then return end
	self.pending = nil
	self.status = "restoring"
	self.app.serviceCollection:callEach("flush")

	local dir = paths.directory()
	local outstanding = 0
	local failed = nil
	local finished = false
	-- A store build keeps the plugins folder as it is: it runs nothing from there, and what the backup
	-- holds is still in the backup for a build that does.
	local leftOut = 0
	local function done()
		if not finished and outstanding == 0 then
			finished = true
			self:restored(contents.manifest, failed, leftOut)
		end
	end
	---@param result beat.FileResult
	local function answered(result)
		outstanding -= 1
		if not result.ok and failed == nil then failed = result.err or "a file could not be written" end
		done()
	end

	for name, data in pairs(contents.files) do
		if not edition.outsidePlugins and name:sub(1, 8) == "plugins/" then
			leftOut += 1
			goto continue
		end
		outstanding += 1
		files.write(path.join(dir, name), data, answered, name == "settings.json" and PRIVATE or nil)
		::continue::
	end
	for _, bundle in ipairs(edition.outsidePlugins and contents.replaced or {}) do
		outstanding += 1
		files.delete(path.join(dir, "plugins", bundle), answered)
	end
	done()
end

---@param manifest beat.BackupManifest
---@param failed string?
---@param leftOut number? # Plugins in the backup that this build does not install
function Backup:restored(manifest, failed, leftOut)
	self.status = nil
	local app = self.app
	app:restart(true)
	local toasts = app.services.toasts
	if failed ~= nil then
		toasts:show("The backup was only partly restored: " .. failed, "error")
	elseif leftOut ~= nil and leftOut > 0 then
		toasts:show("Restored the backup without its plugins", "info")
	else
		toasts:show("Restored the backup from " .. (manifest.created or "an earlier date"):sub(1, 10), "info")
	end
end

---@param message beat.BackupIncludePluginsMessage
function Backup:setIncludePlugins(message)
	self.includePlugins = message.value == true and edition.outsidePlugins
end

--- The worker's answer, once it has one.
---@return boolean changed
function Backup:stepWorker()
	local worker = self.worker
	if worker == nil or not worker:done() then return false end
	self.worker = nil
	local status = self.status
	local ok, a, b, c = pcall(worker.join, worker)
	if status == "saving" then
		if not ok then
			self:exported(false, tostring(a))
		else
			self:exported(a == true, tostring(b), c)
		end
	elseif status == "reading" then
		if not ok then
			self:opened(nil, "Could not read the backup: " .. tostring(a))
		else
			self:opened(a, b)
		end
	end
	return true
end

--- The desktop dialog's answer.
---@return boolean changed
function Backup:stepPick()
	local pick = self.pick
	if pick == nil then return false end
	local chosen, status = Picker.poll(pick)
	if chosen == nil and status == nil then return false end
	self.pick = nil
	if chosen == nil then
		self.status = nil
		if status == "no-picker" then self.toasts:show("No file dialog is available on this device", "error") end
	elseif self.pickKind == "folder" then
		self.folder = chosen
		self:afterChoice()
	else
		self:open(chosen)
	end
	return true
end

--- The phone's picker or MediaStore copy, when one is open.
---@return boolean changed
function Backup:stepDocuments()
	local bridge = self.bridge
	local status = self.status
	if bridge == nil or (status ~= "choosing" and status ~= "handing") then return false end
	local kind, detail = bridge:poll()
	if kind == nil then return false end
	if status == "handing" then
		self:handed(kind, detail)
	elseif kind == "opened" and detail ~= nil then
		self.importCopy = detail
		self:open(detail)
	elseif kind == "cancelled" then
		self.status = nil
	else
		self:fail("Could not open the backup: " .. tostring(detail))
	end
	return true
end

---@return boolean changed
---@return boolean|number busy
function Backup:step()
	local status = self.status
	if status == nil then return false, false end
	local changed = self:stepPick()
	changed = self:stepDocuments() or changed
	changed = self:stepWorker() or changed
	if self.status == "waiting" and files.idle() then
		self:startExport()
		changed = true
	end
	if self.status == nil or self.status == "restoring" then return changed, false end
	return changed, POLL_INTERVAL
end

function Backup:close()
	local pick = self.pick
	if pick ~= nil then
		self.pick = nil
		Picker.cancel(pick)
	end
	-- A thread still writing or reading finishes on its own; its answer is not wanted by an app
	-- that is being built again.
	local worker = self.worker
	if worker ~= nil then
		self.worker = nil
		worker:detach()
	end
end

function Backup:release()
	self:close()
end

--- What a status says in the settings row, or nil when nothing is running.
---@return string?
function Backup:statusText()
	local status = self.status
	if status == "choosing" then return "Waiting for a file…" end
	if status == "waiting" or status == "saving" or status == "handing" then return "Saving the backup…" end
	if status == "reading" then return "Reading the backup…" end
	if status == "restoring" then return "Restoring…" end
	return nil
end

Backup.on = {
	---@param self beat.BackupService
	---@param _message beat.BackupExportMessage
	backupExport = function(self, _message) self:export() end,
	---@param self beat.BackupService
	---@param _message beat.BackupImportMessage
	backupImport = function(self, _message) self:import() end,
	---@param self beat.BackupService
	---@param message beat.BackupOpenMessage
	backupOpen = function(self, message)
		if fs.isfile(message.path) then
			self:open(message.path)
		else
			self.toasts:show("That backup file could not be read", "error")
		end
	end,
	---@param self beat.BackupService
	---@param message beat.BackupIncludePluginsMessage
	backupIncludePlugins = function(self, message) self:setIncludePlugins(message) end
}

return Backup
