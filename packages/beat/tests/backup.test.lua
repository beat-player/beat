-- Backing up and restoring: an export from one config directory, restored into a fresh one, brings
-- back the settings, playlists, ratings, equalizer presets and plugins and leaves the caches out;
-- a file that is not a beat backup is refused and changes nothing.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local path = require("path")
local json = require("json")
local Archive = require("archive")
local threading = require("threading")
local files = require("beat.files")
local paths = require("beat.paths")
local App = require("beat.app")
local Picker = require("beat.app.services.system.picker")
local backupArchive = require("beat.app.services.backup.archive")

local realDirectory = paths.directory
local realStart = Picker.start
local scratch = os.tmpname() .. "-beat-backup"
os.remove(scratch)
fs.mkdirAll(scratch)

local configDirectory = path.join(scratch, "config")
paths.directory = function() return configDirectory end

local WINDOW = { width = 1200, height = 720, shouldRedraw = false }

---@param dir string
local function removeTree(dir)
	if not fs.isdir(dir) then return end
	local iterator = fs.readdir(dir)
	if iterator ~= nil then
		for entry in iterator do
			local full = path.join(dir, entry.name)
			if entry.type == "dir" then removeTree(full) else fs.delete(full) end
		end
	end
	fs.rmdir(dir)
end

---@param dir string
local function useConfig(dir)
	files.drain()
	configDirectory = dir
	fs.mkdirAll(dir)
end

---@param text string
---@return boolean
local function reported(text)
	for _, toast in ipairs(App.services.toasts.list) do
		if toast.text:find(text, 1, true) ~= nil then return true end
	end
	return false
end

--- Ticks the app until the backup service has nothing running, as the frame loop would.
local function settle()
	for at = 1, 400 do
		files.drain()
		App:tick(at, WINDOW)
		local backup = App.services.backup
		if backup.status == nil and backup.worker == nil then return end
		threading.sleep(5)
	end
	error("the backup did not finish")
end

---@param name string
---@return string
local function bundle(name)
	return 'return { name = "' .. name .. '", version = "1.0.0", setup = function(_handle) end }'
end

test.afterEach(function()
	files.drain()
	Picker.start = realStart
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
	App.layoutPlugin = nil
	App.uiPlugin = nil
end)

test.afterAll(function()
	files.drain()
	paths.directory = realDirectory
	removeTree(scratch)
end)

--- A config directory with something in every kind of file a backup carries, and the caches it
--- must leave out.
---@param dir string
---@param music string
local function populate(dir, music)
	useConfig(dir)
	fs.mkdirAll(path.join(dir, "plugins"))
	fs.write(path.join(dir, "plugins", "keeper.lua"), bundle("keeper"))
	App:init({ scan = false })
	local values = App.services.settings.values
	values.root = music
	values.theme = "day"
	values.equalizerCustomPresets = { { name = "Mine", gains = { 1, 2, 3, 2, 1 } } }
	values.plugins.keeper = { colour = "teal" }
	App.services.settings:save()
	local taxonomy = App.services.collections.taxonomy
	taxonomy:addPlaylist("Road trip")
	taxonomy:setRating("artist\0title", 4)
	App.services.collections:save()
	files.drain()

	fs.write(path.join(dir, "library.json"), "{}")
	fs.write(path.join(dir, "beat.log"), "log")
	fs.write(path.join(dir, "session.json"), "{}")
	fs.write(path.join(dir, "plugin_files.json"), "{}")
	fs.mkdirAll(path.join(dir, "musicbrainz-covers"))
	fs.write(path.join(dir, "musicbrainz-covers", "a.jpg"), "jpg")
	fs.mkdirAll(path.join(dir, ".lde-native"))
	fs.write(path.join(dir, ".lde-native", "lib.so"), "so")
end

--- Exports through the service, with the folder dialog answering `folder`.
---@param folder string
---@return string zip
local function export(folder)
	fs.mkdirAll(folder)
	Picker.start = function()
		local answer = os.tmpname()
		fs.write(answer, folder)
		return { file = answer, platform = jit.os }
	end
	App:act({ type = "backupExport" })
	settle()
	local zip = path.join(folder, "beat-backup-" .. os.date("%Y-%m-%d") .. ".zip")
	test.truthy(fs.isfile(zip), "the backup is named for today")
	return zip
end

test.it("restores settings, playlists, ratings, presets and plugins into a fresh config", function()
	local music = path.join(scratch, "music")
	fs.mkdirAll(music)
	populate(path.join(scratch, "source"), music)
	local zip = export(path.join(scratch, "out"))
	test.truthy(reported("Backup saved"), "the export said where it went")

	local entries = assert(Archive.new(zip):_decode())
	local names = {}
	for name in pairs(entries) do names[#names + 1] = name end
	table.sort(names)
	test.equal(
		table.concat(names, ","),
		"beat-backup.json,plugins/keeper.lua,settings.json,tags.json",
		"only what cannot be rebuilt is in the backup"
	)
	---@type table<string, string>
	local contents = {}
	for name, entry in pairs(entries) do contents[name] = assert(entry.content) end
	local checked = assert(backupArchive.check({ entries = contents, bundles = {} }))
	test.equal(checked.manifest.format, "beat-backup")
	test.equal(#checked.manifest.files, 3, "the manifest lists every file")

	local fresh = path.join(scratch, "fresh")
	useConfig(fresh)
	fs.mkdirAll(path.join(fresh, "plugins"))
	fs.write(path.join(fresh, "plugins", "stale.lua"), bundle("stale"))
	App:init({ scan = false })

	App:act({ type = "backupOpen", path = zip })
	settle()
	test.truthy(App:overlay("backup_restore") ~= nil, "the restore asks first")
	App:act({ type = "backupRestoreConfirm" })
	settle()
	files.drain()

	local values = App.services.settings.values
	test.equal(values.root, music, "the music folder is kept as the backup names it")
	test.equal(values.theme, "day")
	test.equal((values.plugins.keeper or {}).colour, "teal", "plugin values came back")
	local presets = App.services.settings.values.equalizerCustomPresets or {}
	test.equal(presets[1] and presets[1].name, "Mine", "the custom preset came back")
	local taxonomy = App.services.collections.taxonomy
	local found = false
	for _, playlist in ipairs(taxonomy.playlists) do
		if playlist.name == "Road trip" then found = true end
	end
	test.truthy(found, "the playlist came back")
	test.equal(taxonomy:rating("artist\0title"), 4, "the rating came back")
	test.equal(fs.read(path.join(fresh, "plugins", "keeper.lua")), bundle("keeper"), "the bundle came back")
	test.falsy(fs.isfile(path.join(fresh, "plugins", "stale.lua")), "a bundle not in the backup is gone")
	local loaded = false
	for _, entry in ipairs(App.pluginStates) do
		if entry.name == "keeper" and entry.state == "loaded" then loaded = true end
	end
	test.truthy(loaded, "the rebuilt app runs the restored plugin")
	test.falsy(fs.isfile(path.join(fresh, "library.json")), "no cache was restored")
	test.truthy(reported("Restored the backup"), "the restore was reported")
end)

test.it("leaves plugin bundles out when asked to", function()
	populate(path.join(scratch, "noplugins"), path.join(scratch, "music"))
	App:act({ type = "backupIncludePlugins", value = false })
	local zip = export(path.join(scratch, "out-noplugins"))
	local entries = assert(Archive.new(zip):_decode())
	test.equal(entries["plugins/keeper.lua"], nil)
	test.truthy(entries["settings.json"] ~= nil)
end)

test.it("refuses a corrupt or foreign file and changes nothing", function()
	local dir = path.join(scratch, "untouched")
	populate(dir, path.join(scratch, "music"))
	local settingsBefore = fs.read(path.join(dir, "settings.json"))
	local tagsBefore = fs.read(path.join(dir, "tags.json"))
	local good = export(path.join(scratch, "out-corrupt"))
	local bytes = assert(fs.read(good))

	local garbage = path.join(scratch, "garbage.zip")
	fs.write(garbage, "this is not a zip at all")
	local foreign = path.join(scratch, "foreign.zip")
	assert(Archive.new({ ["notes.txt"] = "hello" }):save(foreign))
	local truncated = path.join(scratch, "truncated.zip")
	fs.write(truncated, bytes:sub(1, math.floor(#bytes / 2)))
	local escaping = path.join(scratch, "escaping.zip")
	assert(Archive.new({
		["beat-backup.json"] = json.encode({ format = "beat-backup", version = 1, files = { { name = "../evil.lua" } } }),
		["../evil.lua"] = "x"
	}):save(escaping))

	---@type { file: string, says: string }[]
	local cases = {
		{ file = garbage, says = "not a beat backup" },
		{ file = foreign, says = "not a beat backup" },
		{ file = truncated, says = "damaged" },
		{ file = escaping, says = "does not restore" }
	}
	for _, case in ipairs(cases) do
		App.services.toasts.list = {}
		App:act({ type = "backupOpen", path = case.file })
		settle()
		test.truthy(reported(case.says), path.basename(case.file) .. " was refused with a clear error")
		test.equal(App:overlay("backup_restore"), nil, "nothing asks to restore " .. path.basename(case.file))
	end
	files.drain()
	test.equal(fs.read(path.join(dir, "settings.json")), settingsBefore, "settings are untouched")
	test.equal(fs.read(path.join(dir, "tags.json")), tagsBefore, "tags are untouched")
	test.falsy(fs.isfile(path.join(scratch, "evil.lua")))
end)

test.it("names a second backup of the day apart from the first", function()
	local folder = path.join(scratch, "twice")
	fs.mkdirAll(folder)
	local first = backupArchive.target(folder, "2026-01-02")
	fs.write(first, "x")
	test.equal(path.basename(backupArchive.target(folder, "2026-01-02")), "beat-backup-2026-01-02 (2).zip")
end)
