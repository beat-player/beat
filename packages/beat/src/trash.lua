-- Deleting a track deletes its file. Where the platform has a trash, the file goes there so a
-- deletion can be taken back from the desktop; where it has none, or where the trash is on another
-- filesystem and a rename cannot reach it, the dialog says the file will be permanently deleted
-- before it is. No file is ever copied through the process to reach a trash on another volume.
local ffi = require("ffi")
local fs = require("fs")
local path = require("path")

local osName = jit ~= nil and jit.os or ""
-- The file worker deletes on a Lua state of its own, which the Android app's global is not set
-- in; every Android process has ANDROID_ROOT in its environment, so that is asked as well.
local android = rawget(_G, "LDE_ANDROID_APP") ~= nil or os.getenv("ANDROID_ROOT") ~= nil

local trash = {}

-- Freedesktop's home trash lives beside the app's data. The location is read when it is needed
-- rather than when the app starts: tests and portable launches point XDG_DATA_HOME somewhere else
-- before deleting anything.
---@return string
local function dataHome()
	local home = os.getenv("XDG_DATA_HOME")
	if home == nil or home == "" then
		local profile = os.getenv("HOME") or os.getenv("USERPROFILE") or "."
		home = path.join(profile, ".local", "share")
	end
	return home
end

---@return string
local function trashRoot()
	return path.join(dataHome(), "Trash")
end

-- The Linux check only needs st_dev, which is the first field of `struct stat` on every supported
-- architecture and C library. The function is declared under our own name so the fs module's
-- `struct stat` declaration and ours can never clash.
local linuxStat = nil
if osName == "Linux" and not android then
	pcall(ffi.cdef, [[ int beat_trash_stat(const char *path, void *buf) __asm__("stat"); ]])
	local found, stat = pcall(|| -> ffi.C.beat_trash_stat)
	if found and stat ~= nil then linuxStat = stat end
end

-- Android's shared storage refuses to delete a file another app created, which the caller asks
-- the person about; telling that apart needs errno, so the C library's own unlink is called.
if android then
	pcall(ffi.cdef, [[ int beat_trash_unlink(const char *path) __asm__("unlink");
		char *beat_trash_strerror(int code) __asm__("strerror"); ]])
end

local EPERM = 1
local ENOENT = 2
local EACCES = 13

local statBuffer = ffi.new("char[256]")
local devicePointer = ffi.typeof("uint64_t*")

--- The device a path is on. A path that does not exist yet is measured at its nearest existing
--- parent, which is the directory the file will be created in.
---@param target string
---@return number?
local function deviceOf(target)
	local stat = linuxStat
	if stat == nil then return nil end
	local current = target
	while current ~= "/" and not fs.exists(current) do
		local parent = path.dirname(current)
		if parent == current or parent == "." or parent == "" then break end
		current = parent
	end
	if not fs.exists(current) then return nil end
	ffi.fill(statBuffer, ffi.sizeof(statBuffer))
	local ok, code = pcall(stat, current, statBuffer)
	if not ok or code ~= 0 then return nil end
	return tonumber(ffi.cast(devicePointer, statBuffer)[0])
end

---@param file string
---@param root string
---@return boolean
local function canTrashLinux(file, root)
	local left = deviceOf(file)
	local right = deviceOf(path.join(root, "files"))
	return left ~= nil and right ~= nil and left == right
end

-- Windows' recycle bin goes through the shell; the file is given to it as a UTF-16 path with the
-- undo flag so Explorer can restore it. `SHFileOperationW` takes a double-NUL-terminated list,
-- which is why the path buffer has one more empty code unit after the one MultiByteToWideChar wrote.
local WINDOWS_STRUCT = [[
	typedef struct {
		void *hwnd;
		uint32_t wFunc;
		const uint16_t *pFrom;
		uint16_t *pTo;
		uint16_t fFlags;
		int32_t fAnyOperationsAborted;
		void *hNameMappings;
		const uint16_t *lpszProgressTitle;
	} beat_shfileopstructw;
	int beat_shfileoperationw(beat_shfileopstructw *op) __asm__("SHFileOperationW");
	int beat_sh_multibyte_to_wide(uint32_t codepage, uint32_t flags, const char *text, int textLength,
		uint16_t *wide, int wideLength) __asm__("MultiByteToWideChar");
]]
local shell32 = nil
if osName == "Windows" then
	ffi.cdef(WINDOWS_STRUCT)
	local found, library = pcall(ffi.load, "shell32")
	if found then
		local kernelOk, kernel = pcall(ffi.load, "kernel32")
		if kernelOk then shell32 = { shell = library, kernel = kernel } end
	end
end

local FO_DELETE = 3
local FOF_SILENT = 0x0004
local FOF_NOCONFIRMATION = 0x0010
local FOF_ALLOWUNDO = 0x0040
local FOF_NOERRORUI = 0x0400
local CP_UTF8 = 65001

---@param file string
---@return boolean? moved
---@return string? err
local function recycleOnWindows(file)
	if shell32 == nil then return nil, "the recycle bin is not available" end
	local wide = ffi.new("uint16_t[32768]")
	local count = shell32.kernel.beat_sh_multibyte_to_wide(CP_UTF8, 0, file, -1, wide, 32768)
	if count <= 0 then return nil, "the path could not be converted for the recycle bin" end
	wide[count] = 0

	local operation = ffi.new("beat_shfileopstructw")
	operation.hwnd = nil
	operation.wFunc = FO_DELETE
	operation.pFrom = ffi.cast("const uint16_t*", wide)
	operation.pTo = nil
	operation.fFlags = FOF_ALLOWUNDO + FOF_NOCONFIRMATION + FOF_SILENT + FOF_NOERRORUI
	operation.fAnyOperationsAborted = 0
	operation.hNameMappings = nil
	operation.lpszProgressTitle = nil
	local result = shell32.shell.beat_shfileoperationw(operation)
	if result ~= 0 then return nil, "the recycle bin refused the file (error " .. tostring(result) .. ")" end
	return true
end

--- What the desktop calls the place a deleted file goes, or nil when this platform deletes
--- permanently. The dialog uses the name in its copy.
---@return string?
function trash.container()
	if android then return nil end
	if osName == "Linux" then return "trash" end
	if osName == "Windows" then return "Recycle Bin" end
	return nil
end

--- Whether deleting this file can be taken back: on Linux only when a rename can reach the home
--- trash; on Windows whenever the recycle bin is loaded.
---@param file string
---@return boolean
function trash.recoverable(file)
	if android then return false end
	if osName == "Linux" then return canTrashLinux(file, trashRoot()) end
	if osName == "Windows" then return shell32 ~= nil end
	return false
end

---@class beat.TrashPlan
---@field trash number # Files that go to the platform's trash
---@field permanent number # Files that cannot reach it and will be deleted outright

--- How the files of one deletion will leave the disk, so the dialog can say it before asking.
---@param files string[]
---@return beat.TrashPlan
function trash.plan(files)
	local plan = { trash = 0, permanent = 0 }
	-- The dialog asks this on the UI thread before it can say anything, and a folder on a network
	-- mount answers each stat slowly: the files of one folder share its filesystem, so the folder
	-- is asked once rather than once per file.
	---@type table<string, boolean>
	local byFolder = {}
	for _, file in ipairs(files) do
		local folder = path.dirname(file)
		local recoverable = byFolder[folder]
		if recoverable == nil then
			recoverable = trash.recoverable(file)
			byFolder[folder] = recoverable
		end
		if recoverable then
			plan.trash = plan.trash + 1
		else
			plan.permanent = plan.permanent + 1
		end
	end
	return plan
end

-- Characters that may stay as they are in a .trashinfo Path: RFC 2396 unreserved characters and
-- the path separator, which the specification says must not be encoded.
---@param value string
---@return string
local function encodePath(value)
	return (value:gsub("([^%w%-%._~/])", char -> string.format("%%%02X", string.byte(char))))
end

--- Deletes a file outright, keeping the system's reason when it refuses: the delete service tells
--- a file the account may not change ("Permission denied") from any other failure by it.
---@param file string
---@return "deleted"? outcome
---@return string? err
local function removeFile(file)
	local removed, err = os.remove(file)
	if removed or not fs.exists(file) then return "deleted" end
	local reason = tostring(err)
	if reason:sub(1, #file + 2) == file .. ": " then reason = reason:sub(#file + 3) end
	return nil, "could not delete the file: " .. reason
end

---@param folder string
---@return boolean
local function ensureDirectory(folder)
	if fs.isdir(folder) then return true end
	fs.mkdirAll(folder)
	return fs.isdir(folder)
end

--- Moves one file into the freedesktop home trash and writes its .trashinfo beside the entry.
--- The info file is written first and removed if the rename does not happen, so the trash never
--- holds an entry that names a file it did not take.
---@param file string
---@param root string
---@return string? outcome
---@return string? err
local function trashOnLinux(file, root)
	if not canTrashLinux(file, root) then return removeFile(file) end

	local filesDir = path.join(root, "files")
	local infoDir = path.join(root, "info")
	if not ensureDirectory(filesDir) or not ensureDirectory(infoDir) then
		return nil, "could not create the trash folder"
	end

	local base = path.basename(file)
	if base == "" then base = "file" end
	local candidate = base
	local suffix = 2
	while fs.exists(path.join(filesDir, candidate)) or fs.exists(path.join(infoDir, candidate .. ".trashinfo")) do
		candidate = base .. "." .. tostring(suffix)
		suffix = suffix + 1
	end

	local destination = path.join(filesDir, candidate)
	local infoPath = path.join(infoDir, candidate .. ".trashinfo")
	local info = "[Trash Info]\nPath=" .. encodePath(file) .. "\nDeletionDate=" .. os.date("%Y-%m-%dT%H:%M:%S") .. "\n"
	if not fs.write(infoPath, info) then
		return nil, "could not write the trash information for " .. file
	end

	local moved, moveErr, moveCode = os.rename(file, destination)
	if not moved then
		fs.delete(infoPath)
		-- The file was on another filesystem by the time the rename ran, which the dialog already
		-- knew when it planned the deletion. Falling back here is what the plan said would happen.
		if moveCode == 18 or tostring(moveErr):lower():find("cross-device", 1, true) ~= nil then
			return removeFile(file)
		end
		return nil, tostring(moveErr or "could not move the file to the trash")
	end
	return "trashed"
end

--- Deletes a file the way the platform's plan said it would. A file that is already gone counts as
--- deleted: the library has nothing left to point at.
--- The trash `delete` moves files into on Linux. A worker thread is handed this rather than
--- reading the environment itself, so it uses the trash the app's own thread would.
---@return string
function trash.root()
	return trashRoot()
end

---@param file string
---@param root string? # The trash to use; the one `trash.root` names when nil
---@return "trashed"|"deleted"|nil outcome
---@return string? err
function trash.delete(file, root)
	if not fs.exists(file) then return "deleted" end
	if android then
		if ffi.C.beat_trash_unlink(file) == 0 then return "deleted" end
		local code = ffi.errno()
		if not fs.exists(file) then return "deleted" end
		-- Shared storage answers ENOENT, not EPERM, for a file that is there but that another app
		-- made: MediaStore's delete, which only matches the caller's own files, found nothing.
		if code == ENOENT or code == EPERM or code == EACCES then
			return nil, "could not delete the file: Operation not permitted"
		end
		return nil, "could not delete the file: " .. ffi.string(ffi.C.beat_trash_strerror(code))
	end
	if osName == "Linux" then return trashOnLinux(file, root or trashRoot()) end
	if osName == "Windows" then
		local moved, err = recycleOnWindows(file)
		if moved then return "trashed" end
		return nil, err
	end
	return removeFile(file)
end

return trash
