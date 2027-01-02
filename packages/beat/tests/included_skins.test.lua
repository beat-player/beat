-- The skins beat comes with: there once, and no more than that.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local jit = require("jit")
local App = require("beat.app")
local paths = require("beat.paths")
local files = require("beat.app.services.appearance.files")
local included = require("beat.app.services.appearance.included")
local state = require("beat.app.services.appearance.script_state")

local folder = paths.file("themes")
local it = test.it

it("are put in the folder once, and one that was deleted stays gone", function()
	local values = { skinsGiven = {}, skinsPlaced = {} }
	test.truthy(included.give(values))
	for _, file in ipairs((files.read(nil))) do test.equal(file.problem, nil) end
	test.truthy(fs.exists(folder .. "/mixtape-86.json"))
	test.truthy(fs.exists(folder .. "/mixtape-86/tape.lua"))
	test.falsy(included.give(values))
	fs.delete(folder .. "/mixtape-86.json")
	test.falsy(included.give(values))
	test.falsy(fs.exists(folder .. "/mixtape-86.json"))
	fs.rmdir(folder .. "/mixtape-86")
end)

it("are replaced by a newer one unless somebody changed them", function()
	local skin = require("beat.app.included_skins")[1]
	local held = require(skin.files)
	local tape, version = held["tape.lua"].content, skin.version
	local function newer(content, as)
		held["tape.lua"].content, skin.version, package.loaded[skin.files] = content, as, held
	end
	local at = folder .. "/mixtape-86/tape.lua"
	local values = { skinsGiven = {}, skinsPlaced = {} }
	test.truthy(included.give(values))

	newer(tape .. "-- newer", "aaaaaaaa")
	test.truthy(included.give(values))
	test.equal(fs.read(at), tape .. "-- newer")
	test.falsy(fs.exists(folder .. "/mixtape-86.old"))
	test.falsy(included.give(values), "and only once")

	fs.write(at, "-- mine")
	newer(tape, "bbbbbbbb")
	test.truthy(included.give(values))
	test.equal(fs.read(at), tape)
	local mine = folder .. "/mixtape-86-yours"
	test.equal(fs.read(mine .. "/tape.lua"), "-- mine", "theirs is kept beside it")
	local text = assert(fs.read(mine .. ".json"))
	test.truthy(text:find("Mixtape 86 (yours)", 1, true))
	test.truthy(text:find("mixtape-86-yours/tape.lua", 1, true))
	test.falsy(text:find('"mixtape-86/', 1, true), "and draws with its own")
	skin.version = "cccccccc"
	test.truthy(included.give(values))
	test.equal(fs.read(mine .. "/tape.lua"), "-- mine", "nor does the one after it touch it")
	test.falsy(fs.exists(folder .. "/mixtape-86-yours-2"))

	-- One that is only written in another order says the same.
	local file = folder .. "/mixtape-86.json"
	local json = require("json")
	fs.write(file, json.encode(json.decode(assert(fs.read(file))):unpack()))
	skin.version = "dddddddd"
	values.theme = "file:mixtape-86"
	test.truthy(included.give(values))
	test.falsy(fs.exists(folder .. "/mixtape-86-yours-2"))
	test.equal(values.theme, "file:mixtape-86")
	-- Whoever wears theirs goes on wearing it.
	fs.write(at, "-- mine again")
	skin.version = "eeeeeeee"
	test.truthy(included.give(values))
	test.equal(values.theme, "file:mixtape-86-yours-2")
	for _, name in ipairs({ "mixtape-86-yours", "mixtape-86-yours-2" }) do
		fs.delete(folder .. "/" .. name .. ".json")
		fs.rmdir(folder .. "/" .. name)
	end

	fs.delete(folder .. "/mixtape-86.json")
	skin.version = version
	test.truthy(included.give(values))
	test.falsy(fs.exists(folder .. "/mixtape-86.json"), "one that was deleted stays gone")
	fs.rmdir(folder .. "/mixtape-86")
end)

it("leave one of the same name alone", function()
	fs.write(folder .. "/mine.json", '{ "name": "Mixtape 86" }')
	local values = { skinsGiven = {}, skinsPlaced = {} }
	test.truthy(included.give(values))
	test.equal(values.skinsGiven[1], "mixtape-86")
	test.falsy(fs.exists(folder .. "/mixtape-86.json"))
	fs.delete(folder .. "/mine.json")
end)

it("draw without an error, at any size", function()
	for _, skin in ipairs(require("beat.app.included_skins")) do
		for name, file in pairs(require(skin.files)) do
			if name:match("%.lua$") then
				local handle, problem = state.new(name, file.content)
				assert(handle, name .. ": " .. tostring(problem))
				for _, size in ipairs({ { 560, 350 }, { 164, 98 }, { 1, 1 } }) do
					local frame = state.frame()
					frame.width, frame.height, frame.right, frame.bottom, frame.scale, frame.playing, frame.dt, frame.place = size[1], size[2], size[1], size[2], 1, 1, 1 / 60, 2
					test.truthy(state.draw(handle, frame) >= 0, name .. ": " .. state.problem(handle))
				end
				state.free(handle)
			end
		end
	end
end)

test.it("words in the player bar have a color of their own where a skin says one", function()
	fs.write(folder .. "/inked.json", '{ "name": "Inked", "base": "day", "colors": { "bar": "#101010", "barText": "#fafafa" } }')
	App:init({ scan = false })
	App.services.appearance:readFiles()
	App.services.motion.clock.reduce = true
	App:act({ type = "theme", name = "file:inked" })
	local theme = App.services.appearance.theme
	local inBar = theme:inBar()
	test.equal(inBar:color("text"), "#fafafa")
	test.equal(inBar:color("bar"), "#101010")
	test.falsy(theme:color("text") == "#fafafa")
	test.equal(theme:inBar(), inBar)
	App:act({ type = "theme", name = "night" })
	test.equal(App.services.appearance.theme:inBar(), App.services.appearance.theme)
end)

test.it("the black theme that is gone is the dark one", function()
	local model = require("beat.app.services.settings.model")
	fs.write(paths.file("settings.json"), '{ "theme": "amoled", "autoDark": "amoled" }')
	local values = model.load()
	test.equal(values.theme, "night")
	test.equal(values.autoDark, "night")
	test.equal(files.parse("a.json", '{ "base": "amoled" }').problem, nil)
end)
