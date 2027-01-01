-- Skins dropped on the window: taken on every page and over anything that is open, without taking a backup for one.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local path = require("path")
local image = require("image")
local Archive = require("archive")
local threading = require("threading")
local App = require("beat.app")

local root = os.tmpname() .. "-beat-drops"
os.remove(root)
fs.mkdirAll(root)
test.afterAll(function() fs.rmdir(root) end)

---@param name string
---@param contents table<string, string>
---@return string
local function zipped(name, contents)
	local zip, file = path.join(root, name .. ".zip"), path.join(root, name)
	assert(Archive.new(contents):save(zip))
	if zip ~= file .. ".zip" or name:match("%.%w+$") then assert(os.rename(zip, file)) return file end
	return zip
end

---@param name string
---@return string
local function plain(name)
	local file = path.join(root, name .. ".json")
	fs.write(file, '{ "name": "' .. name .. '", "colors": { "accent": "#5eead4" } }')
	return file
end

---@param name string
---@return string
local function winamp(name)
	local contents = { ["pledit.txt"] = "[Text]\r\nNormal=#00FF00\r\nNormalBG=#000000\r\n" }
	for sheet, size in pairs({ main = { 275, 116 }, pledit = { 280, 186 }, cbuttons = { 136, 36 }, posbar = { 307, 10 }, shufrep = { 92, 85 }, numbers = { 99, 13 }, titlebar = { 344, 87 } }) do
		contents[sheet .. ".bmp"] = assert(image.new(size[1], size[2], 4):encode("bmp"))
	end
	return zipped(name .. ".wsz", contents)
end

---@param files string[]
local function drop(files)
	App:event({ name = "fileDrop", paths = files })
	local service = App.services.themeInstall
	for _ = 1, 400 do
		if service.worker == nil then break end
		service:step()
		threading.sleep(5)
	end
	test.equal(service.worker, nil)
end

---@return string?
local function worn() return App.services.appearance.file?.name end

local function start()
	App.uiPlugin = nil
	App:init({ scan = false })
end

test.it("adds a skin on any page, before there is a library", function()
	start()
	for at, kind in ipairs({ "home", "library", "playlists", "settings", "plugins", "themes" }) do
		App.navigator.page = App.navigator:pageFor({ kind = kind })
		drop({ plain("Plain " .. at) })
		test.equal(worn(), "Plain " .. at, kind)
		drop({ zipped("Zipped " .. at, { ["skin.json"] = '{ "name": "Zipped ' .. at .. '" }' }) })
		test.equal(worn(), "Zipped " .. at, kind)
		drop({ winamp("Amp " .. at) })
		test.equal(worn(), "Amp " .. at, kind)
	end
	App.services.playback.player:close()
end)

test.it("adds all of them when there are several", function()
	start()
	drop({ winamp("One"), zipped("Two", { ["skin.json"] = '{ "name": "Two" }' }), winamp("Three") })
	test.equal(worn(), "Three")
	local has = {} ---@type table<string, true>
	for _, file in ipairs(App.services.appearance.files) do has[file.name] = true end
	test.truthy(has.One and has.Two and has.Three)
	App.services.playback.player:close()
end)

test.it("leaves the editor first, so the skin that was edited stays and the new one is not changed", function()
	start()
	drop({ plain("Edited") })
	App:act({ type = "editSkin" })
	test.truthy(App:overlay("skin_editor"))
	drop({ plain("New") })
	test.equal(App:overlay("skin_editor"), nil)
	test.equal(worn(), "New")
	App.services.appearance:flush()
	local folder = path.join(require("beat.paths").file("themes"))
	test.equal(fs.read(path.join(folder, "New.json")), fs.read(path.join(root, "New.json")))
	test.truthy(fs.read(path.join(folder, "Edited.json")))
	App.services.playback.player:close()
end)

test.it("still takes a backup for one, even with a skin in it", function()
	start()
	local backup = zipped("saved", { ["beat-backup.json"] = "{}", ["themes/a/skin.json"] = "{}" })
	drop({ backup })
	test.equal(App.services.backup.pendingFile, backup)
	test.equal(worn(), nil)
	App.services.playback.player:close()
end)
