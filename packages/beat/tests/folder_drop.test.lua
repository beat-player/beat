-- A folder dropped on the window never takes the library away: a skin is added, music is offered to be copied, and
-- another music folder is only taken once somebody said so.
require("tests.support.sandbox")
local test = require("lde-test")
local ffi = require("ffi")
local fs = require("fs")
local path = require("path")
local threading = require("threading")
local App = require("beat.app")

local root = os.tmpname() .. "-beat-folder-drop"
os.remove(root)
fs.mkdirAll(root)
test.afterAll(function() fs.rmdir(root) end)

local function u32(n) return ffi.string(ffi.new("uint32_t[1]", n), 4) end
local function u16(n) return ffi.string(ffi.new("uint16_t[1]", n), 2) end
local WAV = "RIFF" .. u32(36 + 1600) .. "WAVEfmt " .. u32(16) .. u16(1) .. u16(1) .. u32(8000) .. u32(16000) .. u16(2) .. u16(16) .. "data" .. u32(1600) .. ("\0"):rep(1600)

---@param name string
---@param files table<string, string>
local function folder(name, files)
	local place = path.join(root, name)
	fs.mkdirAll(place)
	for file, content in pairs(files) do
		fs.mkdirAll(path.dirname(path.join(place, file)))
		assert(fs.write(path.join(place, file), content))
	end
	return place
end

--- Until everything that runs beside the app is done.
local function settle()
	local scan, install = App.services.scan, App.services.themeInstall
	for _ = 1, 2000 do
		scan:step(0)
		install:step()
		App.services.library:step(0)
		if scan.job == nil and scan.addJob == nil and scan.copies == nil and #scan.arrived == 0 and scan.saving == nil and install.worker == nil then return end
		threading.sleep(2)
	end
	error("it never ended")
end

local count = 0
--- The app with two songs in its library.
local function start()
	count = count + 1
	local music = folder("music" .. count, { ["a.wav"] = WAV, ["Album/b.wav"] = WAV })
	App.uiPlugin = nil
	App:init({ scan = false })
	App.services.settings.values.root = nil
	App:act({ type = "startScan", root = music })
	settle()
	test.equal(#App.services.library.current.tracks, 2)
	test.equal(App:overlay("confirm_action"), nil, "the first folder needs no question")
	return music
end

---@param music string
---@param songs number
local function has(music, songs)
	test.equal(App.services.settings.values.root, music)
	test.equal(path.normalize(App.services.library.current.root), path.normalize(music))
	test.equal(#App.services.library.current.tracks, songs)
end

local function drop(...) App:event({ name = "fileDrop", paths = { ... } }) settle() end

test.it("a skin's folder is added as a skin, and the library stays", function()
	local music = start()
	local skin = folder("bees", { ["skin.json"] = '{ "name": "Bees", "sounds": { "press": "tap.wav" } }', ["tap.wav"] = WAV, ["notes.txt"] = "no" })
	drop(skin)
	test.equal(App.services.appearance.file?.name, "Bees")
	local themes = require("beat.paths").file("themes")
	test.truthy(fs.isfile(path.join(themes, "bees/tap.wav")))
	test.falsy(fs.exists(path.join(themes, "bees/notes.txt")))
	test.equal(App:overlay("confirm_action"), nil)
	has(music, 2)
	App.services.playback.player:close()
end)

test.it("a folder of music is only copied, after a yes, and nothing there is written over", function()
	local music = start()
	local more = folder("more/Album", { ["c.wav"] = WAV, ["deep/d.wav"] = WAV, ["cover.jpg"] = "jpg", ["virus.exe"] = "no" })
	drop(more)
	has(music, 2)
	test.truthy(App:overlay("confirm_action"))
	test.falsy(fs.exists(path.join(music, "Album 2")), "nothing before the answer")
	App:act({ type = "cancelAction" })
	settle()
	test.falsy(fs.exists(path.join(music, "Album 2")), "nor after a no")
	has(music, 2)

	drop(more)
	App:act({ type = "confirmAction" })
	settle()
	has(music, 4)
	test.equal(fs.read(path.join(music, "Album 2/deep/d.wav")), WAV)
	test.truthy(fs.isfile(path.join(music, "Album 2/cover.jpg")))
	test.falsy(fs.exists(path.join(music, "Album 2/virus.exe")))
	test.truthy(fs.isfile(path.join(music, "Album/b.wav")) and fs.isfile(path.join(more, "c.wav")))
	App.services.playback.player:close()
end)

test.it("several folders are all copied and read", function()
	local music = start()
	drop(folder("one", { ["1.wav"] = WAV }), folder("two", { ["2.wav"] = WAV }))
	App:act({ type = "confirmAction" })
	settle()
	has(music, 4)
	App.services.playback.player:close()
end)

test.it("a folder without music, one that is there already, and one around the music folder do nothing", function()
	local music = start()
	for _, place in ipairs({ folder("papers", { ["a.txt"] = "a" }), music, path.join(music, "Album"), root }) do
		drop(place)
		test.equal(App:overlay("confirm_action"), nil, place)
		has(music, 2)
	end
	App.services.playback.player:close()
end)

test.it("another music folder is asked about, whoever wants it", function()
	local music = start()
	local other = folder("other", { ["x.wav"] = WAV })
	App:act({ type = "startScan", root = other })
	test.truthy(App:overlay("confirm_action"))
	has(music, 2)
	App:act({ type = "cancelAction" })
	settle()
	has(music, 2)
	App:act({ type = "startScan", root = music .. "/" })
	test.equal(App:overlay("confirm_action"), nil, "the same folder is only read again")
	settle()
	test.equal(#App.services.library.current.tracks, 2)
	App:act({ type = "startScan", root = other })
	App:act({ type = "confirmAction" })
	settle()
	has(other, 1)
	App.services.playback.player:close()
end)
