require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local path = require("path")
local json = require("json")
local paths = require("beat.paths")
local settingsModel = require("beat.app.services.settings.model")
local SettingsService = require("beat.app.services.settings")

local function tempDir()
	local dir = os.tmpname() .. "-beat-settings"
	fs.mkdirAll(dir)
	assert(fs.isdir(dir))
	return dir
end

test.it("loads defaults when there is no file", function()
	local dir = tempDir()
	local loaded = settingsModel.load(dir)

	test.equal(loaded.theme, "auto", "as light or dark as the system is")
	test.equal(loaded.autoBy, "system")
	test.equal(loaded.accent, "lime")
	test.equal(loaded.volume, 0.8)
	test.equal(loaded.uiScale, 1)
	test.equal(loaded.batteryProfile, "balanced")
	test.falsy(loaded.root)
	test.falsy(loaded.minimizeToTray)
	test.equal(loaded.lastfmSessionKey, "")
	test.truthy(loaded.lastfmEnabled)

	fs.rmdir(dir)
end)

test.it("round-trips the settings a launch remembers", function()
	local dir = tempDir()
	local value = settingsModel.load(dir)

	value.root = "/music"
	value.theme = "day"
	value.accent = "violet"
	value.volume = 0.4
	value.isMuted = true
	value.sort = "artist"
	value.sidebarWidth = 300
	value.uiScale = 1.25
	value.reduceMotion = true
	value.minimizeToTray = true
	value.batteryProfile = "saver"
	value.lastfmSessionKey = "session"
	value.lastfmUsername = "scrobbler"
	value.lastfmEnabled = false
	value.equalizerPreset = "Custom 2"
	value.equalizerGains = { 5, 3, 0, 2, 4 }
	value.equalizerCustomPresets = { { name = "Custom", gains = { 1, 2, 3, 4, 5 } }, { name = "Custom 2", gains = { 5, 3, 0, 2, 4 } } }
	value.disabledPlugins = { "rym.lua" }

	local ok, err = settingsModel.save(value, dir)
	test.truthy(ok, err)

	local again = settingsModel.load(dir)
	test.equal(again.root, "/music")
	test.equal(again.theme, "day")
	test.equal(again.accent, "violet")
	test.equal(again.volume, 0.4)
	test.truthy(again.isMuted)
	test.equal(again.sort, "artist")
	test.equal(again.sidebarWidth, 300)
	test.equal(again.uiScale, 1.25)
	test.truthy(again.reduceMotion)
	test.truthy(again.minimizeToTray)
	test.equal(again.batteryProfile, "saver")
	test.equal(again.lastfmSessionKey, "session")
	test.equal(again.lastfmUsername, "scrobbler")
	test.equal(again.lastfmEnabled, false)
	local gains = assert(again.equalizerGains)
	local presets = assert(again.equalizerCustomPresets)
	test.equal(again.equalizerPreset, "Custom 2")
	test.equal(gains[1], 5)
	test.equal(gains[5], 4)
	test.equal(#presets, 2)
	test.equal(assert(presets[1]).name, "Custom")
	test.equal(assert(presets[2]).gains[4], 2)
	test.equal(#again.disabledPlugins, 1)
	test.equal(again.disabledPlugins[1], "rym.lua")

	fs.delete(paths.file("settings.json", dir))
	fs.rmdir(dir)
end)

test.it("holds a hand-edited battery profile to the three names", function()
	local dir = tempDir()
	fs.write(path.join(dir, "settings.json"), '{ "batteryProfile": "turbo" }')
	test.equal(settingsModel.load(dir).batteryProfile, "balanced", "an unknown profile falls back to balanced")

	fs.write(path.join(dir, "settings.json"), '{ "batteryProfile": "performance" }')
	test.equal(settingsModel.load(dir).batteryProfile, "performance")
	fs.delete(paths.file("settings.json", dir))
	fs.rmdir(dir)
end)

test.it("answers a battery profile message only for a real profile", function()
	local dir = tempDir()
	local settings = SettingsService.new({ settingsValues = settingsModel.load(dir) })
	local on = assert(SettingsService.on)
	local message = { type = "batteryProfile", value = "saver" }
	on.batteryProfile(settings, message)
	test.equal(settings.values.batteryProfile, "saver")
	test.equal(settings.revision, 1, "a real profile counts as a change")

	---@type beat.BatteryProfile
	local invalid = "turbo" --[[@as beat.BatteryProfile]]
	on.batteryProfile(settings, { type = "batteryProfile", value = invalid })
	test.equal(settings.values.batteryProfile, "saver", "an unknown value is ignored")
	test.equal(settings.revision, 1)
	fs.rmdir(dir)
end)

test.it("keeps only real file names in the switched-off plugin list", function()
	local dir = tempDir()
	fs.write(path.join(dir, "settings.json"), '{ "disabledPlugins": [ "rym.lua", 4, "", true, "lastfm.lua" ] }')

	local loaded = settingsModel.load(dir)
	test.equal(#loaded.disabledPlugins, 4, "numbers, empty strings and booleans are not names")
	test.equal(loaded.disabledPlugins[1], "rym.lua")
	test.equal(loaded.disabledPlugins[2], "lastfm.lua")
	test.equal(loaded.disabledPlugins[3], "debug", "a switch the file was written before starts off")
	test.equal(loaded.disabledPlugins[4], "discord")

	fs.delete(paths.file("settings.json", dir))
	fs.rmdir(dir)
end)

test.it("survives a settings file that is not JSON", function()
	local dir = tempDir()
	fs.write(path.join(dir, "settings.json"), "{not json")

	local loaded = settingsModel.load(dir)
	test.equal(loaded.theme, "auto", "a broken file is the defaults")

	fs.delete(paths.file("settings.json", dir))
	fs.rmdir(dir)
end)

test.it("starts with no preamp and no profile", function()
	local dir = tempDir()
	local loaded = settingsModel.load(dir)
	test.equal(loaded.equalizerPreamp, 0)
	test.falsy(loaded.equalizerProfile)
	fs.rmdir(dir)
end)

test.it("round-trips the preamp and an imported profile", function()
	local dir = tempDir()
	local value = settingsModel.load(dir)
	value.equalizerPreamp = -3.5
	value.equalizerProfile = {
		name = "HD 650",
		preamp = -4.5,
		filters = { { type = "peak", frequency = 105, gain = -2.3, q = 0.7 } }
	}

	local ok, err = settingsModel.save(value, dir)
	test.truthy(ok, err)

	local again = settingsModel.load(dir)
	test.equal(again.equalizerPreamp, -3.5)
	local profile = assert(again.equalizerProfile)
	test.equal(profile.name, "HD 650")
	test.equal(profile.preamp, -4.5)
	test.equal(#profile.filters, 1)
	test.equal(assert(profile.filters[1]).type, "peak")
	test.equal(assert(profile.filters[1]).frequency, 105)

	fs.delete(paths.file("settings.json", dir))
	fs.rmdir(dir)
end)

test.it("holds a hand-edited preamp and profile to what can play", function()
	local dir = tempDir()
	local filters = {}
	for at = 1, 25 do
		filters[at] = { type = "PK", frequency = 100 + at, gain = 99, q = 1 }
	end
	filters[#filters + 1] = { type = "??", frequency = 100, gain = 1, q = 1 }
	filters[#filters + 1] = { type = "PK", frequency = -5, gain = 1, q = 1 }
	fs.write(
		paths.file("settings.json", dir),
		json.encode({
			equalizerPreamp = 99,
			equalizerProfile = { name = "  AutoEq  ", preamp = -99, filters = filters }
		})
	)

	local loaded = settingsModel.load(dir)
	test.equal(loaded.equalizerPreamp, 6, "the fader stops at its top")
	local profile = assert(loaded.equalizerProfile)
	test.equal(profile.name, "AutoEq")
	test.equal(profile.preamp, -24)
	test.equal(#profile.filters, 20, "a file with more filters than the cap keeps the first playable ones")
	test.equal(assert(profile.filters[1]).frequency, 101)
	test.equal(assert(profile.filters[1]).gain, 24)

	fs.delete(paths.file("settings.json", dir))
	fs.rmdir(dir)
end)

test.it("drops a profile that is not a profile", function()
	local dir = tempDir()
	fs.write(paths.file("settings.json", dir), '{ "equalizerPreamp": "loud", "equalizerProfile": { "name": 7 } }')
	local loaded = settingsModel.load(dir)
	test.equal(loaded.equalizerPreamp, 0)
	test.falsy(loaded.equalizerProfile)
	fs.delete(paths.file("settings.json", dir))
	fs.rmdir(dir)
end)

test.it("counts every settings change so a memoized view redraws for it", function()
	local dir = tempDir()
	local settings = SettingsService.new({ settingsValues = settingsModel.load(dir) })
	test.equal(settings.revision, 0, "a fresh service has no changes yet")

	settings:changed()
	test.equal(settings.revision, 1, "a direct change is counted")

	local on = assert(SettingsService.on)
	on.toggleSidebar(settings, { type = "toggleSidebar" })
	test.truthy(settings.values.sidebarCollapsed)
	test.equal(settings.revision, 2, "a message that changes a value counts too")
	fs.rmdir(dir)
end)
