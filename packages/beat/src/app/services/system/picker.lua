-- The system's folder and file dialogs, through winit, and on a phone the document picker of
-- `documents.lua`. On the desktops whose chooser is a blocking call the window waits in the
-- system's own dialog, and the chosen path is written into a file the ticker polls, so the rest of
-- the app has one place to read a result whether the dialog was shown on Windows, macOS or Linux.
--
-- On Linux the waiting is done on a thread of its own: the portal speaks D-Bus and a chooser
-- program waits on a pipe, and either would hold the window still -- no drawing, no playhead, no
-- spectrum -- for as long as the dialog is open. The worker writes the answer where `poll` reads
-- it, so the app side is the same file protocol on every platform.
local fs = require("fs")
local jit = require("jit")
local threading = require("threading")
local platform = require("beat.platform")
local documents = require("beat.app.services.system.documents")
local winit = require("winit")

--- The winit module as it arrives on a worker thread, or nil when it could not be loaded.
---@class beat.WorkerFileDialog
---@field pickFile fun(window: unknown, opts: { title: string?, filters: winit.FileFilter[]? }?): string?, string?
---@field pickFolder fun(window: unknown, opts: { title: string? }?): string?, string?

---@class beat.WorkerWinit
---@field FileDialog beat.WorkerFileDialog?

---@return beat.WorkerWinit?
local function loadWinit()
	local ok, module = pcall(require, "winit")
	if not ok then return nil end
	return module
end

local picker = {}

-- What the answer file holds where there is no path: the dialog was closed, or there was none, with
-- why after it.
local CANCEL = "__CANCEL__"
local NO_PICKER = "__NO_PICKER__"

---@class beat.FolderPick
---@field file string
---@field platform string
---@field kind "folder"|"file"? # What the dialog asks for; a pick without one is a folder pick
---@field bridge beat.DocumentsBridge? # The Android document picker, which answers here and not in the file
---@field thread threading.Handle? # The Linux worker showing the dialog, until its answer is read

--- Whether the dialog should run away from the frame loop: only a desktop Linux build has the
--- portal and chooser programs, and a phone's file dialog is the system's own activity.
---@return boolean
local function inWorker()
	return jit.os == "Linux" and not platform.android
end

--- The parent the portal dialog is shown over. Only the window's id crosses to the thread: a
--- cdata or a table is not something `threading` can copy, so anything that is not a number is
--- left out and the dialog stands on its own.
---@param window winit.Window?
---@return number?
local function parentId(window)
	if window == nil or window.id == nil then return nil end
	local ok, id = pcall(tonumber, window.id)
	return ok and id or nil
end

--- What a dialog came to, as the answer file says it.
---@param called boolean
---@param path unknown # Or what went wrong, when the call did not come back
---@param err string? # Why there was no dialog
---@return string
local function answerOf(called, path, err)
	if not called then return NO_PICKER .. tostring(path) end
	if type(path) == "string" and path ~= "" then return path end
	return err ~= nil and NO_PICKER .. err or CANCEL
end

--- The job a worker runs. It is made here, before spawning, with only copyable upvalues -- a file,
--- a title, a kind, the parent's window id and plain filters -- so `threading` can carry it into
--- its own state, where the dialog modules are loaded without the window or its display.
---@param file string
---@param title string
---@param kind "folder"|"file"
---@param windowId number?
---@param filters winit.FileFilter[]?
---@return fun()
local function dialogJob(file, title, kind, windowId, filters)
	local toAnswer = answerOf
	return function()
		local workerFs = require("fs")
		local function answer(value)
			local part = file .. ".part"
			if workerFs.write(part, value) then workerFs.move(part, file) end
		end

		local winitModule = loadWinit()
		local dialog = winitModule ~= nil and winitModule.FileDialog or nil
		---@type (fun(window: unknown, opts: { title: string?, filters: winit.FileFilter[]? }?): string?, string?)?
		local pick
		if dialog ~= nil then
			if kind == "file" then pick = dialog.pickFile else pick = dialog.pickFolder end
		end
		if pick == nil then
			answer(toAnswer(false, "winit has none here"))
			return
		end

		local parent = windowId ~= nil and { id = windowId } or nil
		answer(toAnswer(pcall(pick, parent, { title = title, filters = filters })))
	end
end

--- A browser's dialog, which does not hold up the page: it answers `poll` itself.
---@param kind "folder"|"file"
---@param filters winit.FileFilter[]?
---@return beat.FolderPick
local function pickInBrowser(kind, filters)
	require("beat.app.services.system.browser").files().pick({ directory = kind == "folder", filters = filters })
	return { file = "", platform = "Web", kind = kind }
end

--- Shows the desktop's dialog: on a worker where the chooser would hold the frame loop, else here.
--- A pick is returned even when no native picker exists; `poll` says which.
---@param window winit.Window?
---@param file string
---@param kind "folder"|"file"
---@param title string
---@param filters winit.FileFilter[]?
---@return beat.FolderPick
local function show(window, file, kind, title, filters)
	local osName = jit.os or ""
	local dialog = winit.FileDialog
	local pick = nil
	if dialog ~= nil then
		if kind == "file" then pick = dialog.pickFile else pick = dialog.pickFolder end
	end
	if pick == nil then
		fs.write(file, NO_PICKER)
		return { file = file, platform = osName, kind = kind }
	end

	if inWorker() then
		local ok, thread = pcall(threading.spawn, dialogJob(file, title, kind, parentId(window), filters))
		if ok then return { file = file, platform = osName, kind = kind, thread = thread } end
		-- A thread that cannot start is a dialog that is still better than none.
	end

	fs.write(file, answerOf(pcall(pick, window, { title = title, filters = filters })))
	return { file = file, platform = osName, kind = kind }
end

--- Asks for a folder.
---@param window winit.Window?
---@param opts { title: string? }?
---@return beat.FolderPick
function picker.start(window, opts)
	if platform.web then return pickInBrowser("folder", nil) end
	local file = os.tmpname() .. "-beat-folder"
	fs.delete(file)
	return show(window, file, "folder", opts ~= nil and opts.title or "Choose music folder", nil)
end

--- Asks Android's document picker for a file. It has no use for the title, and the filters name
--- extensions where it wants types it has none of for a Lua file, so the caller checks the answer.
---@param file string
---@return beat.FolderPick? pick
local function startDocument(file)
	local bridge, err = documents.load()
	if bridge ~= nil then err = bridge:open() end
	if err ~= nil then
		require("beat.log").write("warn", "could not open the document picker: " .. err)
		return nil
	end
	return { file = file, platform = "Android", kind = "file", bridge = bridge }
end

--- The same dialog asking for one file. A build whose platform names no file chooser answers
--- `no-picker` rather than pretending to have asked.
---@param window winit.Window?
---@param opts { title: string?, filters: winit.FileFilter[]? }?
---@return beat.FolderPick
function picker.startFile(window, opts)
	if platform.web then return pickInBrowser("file", opts ~= nil and opts.filters or nil) end
	local file = os.tmpname() .. "-beat-file"
	fs.delete(file)
	if platform.android then
		local pick = startDocument(file)
		if pick ~= nil then return pick end
	end
	local title = opts ~= nil and opts.title or "Choose profile"
	return show(window, file, "file", title, opts ~= nil and opts.filters or nil)
end

---@param bridge beat.DocumentsBridge
---@return string? path
---@return string? status
local function pollDocument(bridge)
	local kind, detail = bridge:poll()
	if kind == nil then return nil end
	if kind == "opened" then return detail end
	if kind == "cancelled" then return nil, "cancelled" end
	require("beat.log").write("warn", "the picked file could not be read: " .. tostring(detail))
	return nil, "failed"
end

--- The chosen path, or a status when the dialog was cancelled or is not available.
---@param pick beat.FolderPick
---@return string? path
---@return string? status # "cancelled", "no-picker", "failed" when the picked file could not be read, or nil while the dialog is still open
function picker.poll(pick)
	if pick == nil then return nil end
	if pick.bridge ~= nil then return pollDocument(pick.bridge) end
	if platform.web then
		local paths = require("beat.app.services.system.browser").files().picked()
		if paths == nil then return nil end
		if paths[1] == nil then return nil, "cancelled" end
		return paths[1]
	end

	if fs.isfile(pick.file) then
		local value = fs.read(pick.file)
		local thread = pick.thread
		if thread ~= nil then
			-- The worker writes its answer just before it returns, so this join is immediate; it
			-- is what gives the thread's state back rather than leaving it for the process.
			pick.thread = nil
			pcall(thread.join, thread)
		end
		if value == nil or value == "" then return nil end

		fs.delete(pick.file)
		value = value:gsub("[\r\n]+$", "")
		if value:sub(1, #NO_PICKER) == NO_PICKER then
			local why = value:sub(#NO_PICKER + 1)
			if why ~= "" then require("beat.log").write("warn", "no file dialog: " .. why) end
			return nil, "no-picker"
		end
		if value == CANCEL then return nil, "cancelled" end
		if pick.kind == "file" then
			if value ~= "" and fs.isfile(value) then return value end
		elseif value ~= "" and fs.isdir(value) then
			return value
		end
		return nil, "cancelled"
	end

	local thread = pick.thread
	if thread ~= nil and thread:done() then
		-- A worker that ended without writing an answer could not load the dialog or reach the
		-- portal; the thread's error is its own, and the app reads the same status as a build
		-- with no chooser.
		pick.thread = nil
		pcall(thread.join, thread)
		return nil, "no-picker"
	end

	return nil
end

--- How far a folder that was chosen has been looked at, where that takes long enough to say: in a browser on a phone.
---@param pick beat.FolderPick?
---@return number? done
---@return number? total
function picker.progress(pick)
	if pick == nil or not platform.web then return nil end
	return require("beat.app.services.system.browser").files().progress()
end

--- Drops a dialog that is no longer wanted. A worker already in the chooser cannot be called
--- back out of it -- the answer is written where nobody polls now -- and a synchronous call has
--- already returned by the time the app can cancel it. What is left is the answer file.
---@param pick beat.FolderPick?
function picker.cancel(pick)
	if pick ~= nil and not platform.web then
		fs.delete(pick.file)
		local part = pick.file .. ".part"
		fs.delete(part)
	end
end

return picker
