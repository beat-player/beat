-- What a backup holds and how it is written and read. `export` and `read` run on a worker thread:
-- the service hands them plain strings (the config directory, a target, a version) because a
-- thread's state has neither the app nor a test's stand-in for `paths.directory`. `check` reads
-- what the files say on the app's thread, once, after the zip is inflated.
--
-- A backup is a zip of the files in the config directory that cannot be made again -- settings
-- (equalizer presets, plugin values and the Last.fm sign-in are in there), tags (playlists,
-- ratings and play counts), the pictures chosen for artists and, when asked for, the plugin bundles -- with a manifest beside them.
-- The list is an allowlist rather than "everything but the caches": a file a later version adds is
-- left out until it is named here, instead of a new cache slipping into every backup. Album covers
-- a person changed are written into the tracks themselves, so they travel with the music.
local fs = require("fs")
local path = require("path")
local json = require("json")
local Archive = require("archive")

local archive = {}

---@param text string
---@return unknown
local function decode(text)
	return json.decode(text):unpack()
end

archive.MANIFEST = "beat-backup.json"
archive.FORMAT = "beat-backup"
archive.VERSION = 2
-- One without pictures of artists can be restored by a beat that does not know of those.
local PLAIN_VERSION = 1

-- The config files a backup carries, as they are named in the config directory and in the zip.
local CONFIG_FILES = { "settings.json", "tags.json" }

--- Whether a name in a zip is one a backup may restore: one of the config files, a picture of an
--- artist, or a plugin bundle directly in `plugins/`. Anything else -- a path out of the directory, a nested folder, a
--- cache -- is refused rather than written somewhere it was never meant to go.
---@param name string
---@return boolean
function archive.allowed(name)
	for _, file in ipairs(CONFIG_FILES) do
		if name == file then return true end
	end
	if name:match("^artists/%x+%.jpg$") ~= nil then return true end
	local bundle = name:match("^plugins/([^/\\]+)$")
	return bundle ~= nil and bundle:sub(-4) == ".lua" and #bundle > 4 and bundle:sub(1, 1) ~= "."
end

--- The plugin bundles in a config directory's `plugins` folder, by file name.
---@param dir string
---@return string[]
function archive.bundles(dir)
	local names = {}
	local iterator = fs.readdir(path.join(dir, "plugins"))
	if iterator == nil then return names end
	for entry in iterator do
		local name = "plugins/" .. entry.name
		if entry.type == "file" and archive.allowed(name) then names[#names + 1] = entry.name end
	end
	table.sort(names)
	return names
end

--- Where a new backup goes in `folder`: `beat-backup-YYYY-MM-DD.zip`, with a number after it when
--- one from the same day is already there, so a second backup never replaces the first.
---@param folder string
---@param date string
---@return string
function archive.target(folder, date)
	local base = "beat-backup-" .. date
	local file = path.join(folder, base .. ".zip")
	local at = 2
	while fs.exists(file) do
		file = path.join(folder, base .. " (" .. at .. ").zip")
		at += 1
	end
	return file
end

---@class beat.BackupManifestFile
---@field name string
---@field size number

---@class beat.BackupManifest
---@field format string
---@field version number
---@field beat string # The version of beat that wrote it
---@field platform string
---@field created string # UTC, ISO 8601
---@field plugins boolean # Whether the plugin bundles were included
---@field files beat.BackupManifestFile[]

---@class beat.BackupExportOptions
---@field beat string
---@field platform string
---@field created string
---@field plugins boolean

--- Writes a backup of `dir` to `target`. The zip is written beside the target under another name
--- and moved over it, so a failed write never leaves half a backup with the right name.
---@param dir string
---@param target string
---@param options beat.BackupExportOptions
---@return boolean ok
---@return string? err
---@return number? count # How many files went in, the manifest aside
function archive.export(dir, target, options)
	---@type table<string, string>
	local contents = {}
	---@type beat.BackupManifestFile[]
	local listed = {}
	---@param name string
	---@param file string
	local function add(name, file)
		local data = fs.read(file)
		if data == nil then return end
		contents[name] = data
		listed[#listed + 1] = { name = name, size = #data }
	end

	for _, name in ipairs(CONFIG_FILES) do add(name, path.join(dir, name)) end
	if options.plugins then
		for _, name in ipairs(archive.bundles(dir)) do add("plugins/" .. name, path.join(dir, "plugins", name)) end
	end
	local hasPictures = false
	for entry in fs.readdir(path.join(dir, "artists")) or function() end do
		local name = "artists/" .. entry.name
		if entry.type == "file" and archive.allowed(name) then
			add(name, path.join(dir, "artists", entry.name))
			hasPictures = true
		end
	end
	if #listed == 0 then return false, "There is nothing to back up yet" end

	---@type beat.BackupManifest
	local manifest = {
		format = archive.FORMAT,
		version = hasPictures and archive.VERSION or PLAIN_VERSION,
		beat = options.beat,
		platform = options.platform,
		created = options.created,
		plugins = options.plugins,
		files = listed
	}
	local encoded, err = pcall(json.encode, manifest)
	if not encoded then return false, tostring(err) end
	contents[archive.MANIFEST] = err

	-- `Archive:save` picks the format from the extension, so the partial file ends in `.zip` too.
	local part = target:gsub("%.zip$", "") .. ".partial.zip"
	local saved, saveErr = Archive.new(contents):save(part)
	if not saved then
		fs.delete(part)
		return false, saveErr or "the backup could not be written"
	end
	if not fs.move(part, target) then
		fs.delete(part)
		return false, "the backup could not be moved to " .. target
	end
	return true, nil, #listed
end

---@class beat.BackupRaw
---@field entries table<string, string> # Every file in the zip, by name
---@field bundles string[] # The plugin bundles the config directory has now

--- Reads a backup's zip on the worker: its files and the plugin bundles a restore would compare
--- them with. A file that is not a zip, or a damaged one, is refused here; what the files say is
--- checked by `check` on the app's thread, whose json module is the one the app reads them with.
---@param file string
---@param dir string # The config directory a restore would replace
---@return beat.BackupRaw? raw
---@return string? err
function archive.read(file, dir)
	local data = fs.read(file)
	if data == nil then return nil, "The backup could not be opened" end
	if data:sub(1, 2) ~= "PK" then return nil, "This file is not a beat backup" end

	local decoded, decodeErr = Archive.new(data):_decode()
	if decoded == nil then return nil, "The backup is damaged: " .. tostring(decodeErr) end
	---@type table<string, string>
	local entries = {}
	for name, entry in pairs(decoded) do
		if entry.content ~= nil then entries[name] = entry.content end
	end
	return { entries = entries, bundles = archive.bundles(dir) }
end

---@class beat.BackupContents
---@field manifest beat.BackupManifest
---@field files table<string, string> # Restored name -> bytes, for every file the manifest lists
---@field replaced string[] # Plugin bundles in the config directory the restore would remove
---@field root string? # The music folder the backup's settings name

--- Checks what a backup holds. A zip that is not a beat backup, one from a newer format, or one
--- whose manifest and contents disagree is refused with a sentence that says which; nothing is
--- written either way.
---@param raw beat.BackupRaw
---@return beat.BackupContents? contents
---@return string? err
function archive.check(raw)
	local entries = raw.entries
	local manifestText = entries[archive.MANIFEST]
	if manifestText == nil then return nil, "This file is not a beat backup" end
	local parsedOk, manifest = pcall(decode, manifestText)
	if not parsedOk or type(manifest) ~= "table" or manifest.format ~= archive.FORMAT then
		return nil, "This file is not a beat backup"
	end
	if type(manifest.version) ~= "number" or manifest.version > archive.VERSION then
		return nil, "This backup was made by a newer beat; update beat to restore it"
	end
	if type(manifest.files) ~= "table" or #manifest.files == 0 then
		return nil, "The backup's list of files is missing"
	end

	---@type table<string, string>
	local files = {}
	for _, listed in ipairs(manifest.files) do
		local name = type(listed) == "table" and listed.name or nil
		if type(name) ~= "string" or not archive.allowed(name) then
			return nil, "The backup names a file beat does not restore: " .. tostring(name)
		end
		local content = entries[name]
		if content == nil then return nil, "The backup is missing " .. name end
		local size = type(listed) == "table" and listed.size or nil
		if type(size) == "number" and size ~= #content then
			return nil, "The backup is damaged: " .. name .. " is not the size it was saved at"
		end
		files[name] = content
	end

	-- The two files the app reads at start must be what they say they are: a restore that writes
	-- something unreadable over them would leave the app on its defaults with the old data gone.
	local root = nil
	for _, name in ipairs(CONFIG_FILES) do
		local content = files[name]
		if content ~= nil then
			local ok, decoded = pcall(decode, content)
			if not ok or type(decoded) ~= "table" then return nil, "The backup is damaged: " .. name .. " is not readable" end
			if name == "settings.json" and type(decoded.root) == "string" then root = decoded.root end
		end
	end

	local replaced = {}
	if manifest.plugins == true then
		for _, name in ipairs(raw.bundles) do
			if files["plugins/" .. name] == nil then replaced[#replaced + 1] = name end
		end
	end

	return { manifest = manifest --[[@as beat.BackupManifest]], files = files, replaced = replaced, root = root }
end

return archive
