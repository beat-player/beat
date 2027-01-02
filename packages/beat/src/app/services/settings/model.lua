-- The few things a launch remembers. This is not a library cache: no track, tag, picture or
-- play history is written. It is the folder a person chose, how they like the screen, and the
-- volume they left it at.
local json = require("json")
local paths = require("beat.paths")
local autoeq = require("beat.app.services.equalizer.autoeq")
local bands = require("beat.app.services.equalizer.bands")
local battery = require("beat.app.battery")
local files = require("beat.files")

local settings = {}

---@class beat.Settings
---@field root string?
---@field theme string # A palette name, "file:" and the name of a theme file, or "auto" to follow the clock (the appearance service resolves it)
---@field accent string # A preset name, a custom #rrggbb colour, "album" for the cover that is playing, or "theme" for the theme file's own
---@field volume number
---@field isMuted boolean
---@field crossfade number # How many seconds of two songs are heard together
---@field crossfadeAlbums boolean # Also where one follows the other on an album
---@field skipSilence boolean
---@field pauseForOtherAudio boolean # Pausing for another app's audio and for a silent media stream
---@field batteryProfile beat.BatteryProfile # How much background work beat does; playback and animations keep the display's rate
---@field sort string
---@field view "grid"|"list"
---@field sidebarWidth number
---@field sidebarCollapsed boolean
---@field treeOpen string[] # Which branches of the sidebar's tree are open
---@field uiScale number
---@field roundness string # "square", "soft" or "round"
---@field border number # How thick lines are
---@field font string? # What text is set in; Quicksand if it is nil
---@field fontSize number
---@field picture string # The file of the picture behind the window, in the themes folder, or empty
---@field pictureBlur number # In percent
---@field density number # How much room there is in and between things
---@field glass number # How see-through the window is, in percent
---@field glassPage number # And how much of that the page is
---@field glassTint number # How soft the blur behind it is
---@field skinSounds boolean # Skins may make sounds
---@field ownCursor boolean # The pointer looks as it does everywhere, whatever the skin draws
---@field coverPlay boolean # A play button on every cover
---@field press "ripple"|"glow"|"sink"|"none" # What a press looks like
---@field autoBy string # What an automatic theme follows: "time" or "system"
---@field autoLight string # The theme it is by day, or while the system is light
---@field autoDark string # And by night
---@field skinsGiven string[] # Which of the skins beat comes with were put in the folder, so that one somebody deleted stays gone
---@field skinsPlaced table<string, string> # And as what, so that one nobody changed is replaced by a newer one
---@field autoFrom number # When day starts, in minutes past midnight
---@field autoTo number # And ends
---@field roundArtists boolean # Artists' pictures are circles
---@field compactLists boolean # Lists have one line for each thing and names over their columns
---@field trackArtists boolean # Lists of tracks say who each one is by
---@field scrollText boolean # The name of what plays moves where it does not fit
---@field reduceMotion boolean
---@field minimizeToTray boolean # Minimizing sends the window to the tray instead of the taskbar
---@field updateChannel "release"|"nightly"|nil # nil follows the build that is installed
---@field checkUpdates boolean # Look for a newer build once a launch
---@field lastfmSessionKey string
---@field lastfmUsername string
---@field lastfmEnabled boolean
---@field equalizerPreset string? # As the file holds it: the equalizer service validates it at start
---@field equalizerGains number[]?
---@field equalizerCustomPresets beat.EqualizerCustomPreset[]?
---@field equalizerOff boolean? # What it is set to is kept, and not heard
---@field equalizerPreamp number # The fader's own correction, in dB
---@field equalizerProfile beat.EqualizerProfile? # An imported AutoEq profile under the faders
---@field disabledPlugins string[] # Plugin files switched off by name; applied at the next start
---@field pluginDefaultsVersion number # The optional plugin list this file has been brought up to
---@field plugins table<string, table<string, unknown>> # A plugin's own values, by plugin name
---@field lastPage beat.SavedPage? # The page the last launch was on, as the app writes it down

-- The optional plugins that arrived after a settings file could already name its switches: a file
-- written before one of them existed never had the chance to say no to it, so it starts off there
-- too. The version is written with the file, which is what keeps the switch a person does turn on
-- from being turned off again at the next launch.
local PLUGIN_DEFAULTS_VERSION = 3
---@type { name: string, since: number }[]
local INTRODUCED = { { name = "debug", since = 2 }, { name = "discord", since = 3 } }

---@type beat.Settings
local DEFAULTS = {
	root = nil,
	theme = "auto",
	accent = "lime",
	volume = 0.8,
	isMuted = false,
	crossfade = 0,
	crossfadeAlbums = false,
	skipSilence = false,
	pauseForOtherAudio = true,
	batteryProfile = battery.DEFAULT,
	sort = "title",
	view = "grid",
	sidebarWidth = 264,
	sidebarCollapsed = false,
	treeOpen = { "artists" },
	uiScale = 1,
	roundness = "soft",
	border = 2,
	font = nil,
	fontSize = 1,
	density = 1,
	picture = "",
	pictureBlur = 0,
	glass = 0,
	glassPage = 60,
	glassTint = 100,
	coverPlay = true,
	skinSounds = true,
	ownCursor = false,
	press = "ripple",
	autoBy = "system",
	autoLight = "day",
	autoDark = "night",
	skinsGiven = {},
	skinsPlaced = {},
	autoFrom = 420,
	autoTo = 1140,
	roundArtists = true,
	trackArtists = false,
	scrollText = false,
	compactLists = false,
	reduceMotion = false,
	minimizeToTray = false,
	-- Nothing is chosen at first, so a build follows its own line: a nightly keeps getting
	-- nightlies and a release keeps getting releases until someone asks for the other one.
	updateChannel = nil,
	checkUpdates = true,
	lastfmSessionKey = "",
	lastfmUsername = "",
	lastfmEnabled = true,
	equalizerPreset = "flat",
	equalizerGains = { 0, 0, 0, 0, 0 },
	equalizerCustomPresets = {},
	equalizerPreamp = 0,
	equalizerProfile = nil,
	-- A fresh install starts with the stars, the performance overlay and Discord off: they are extras some
	-- people want, not part of the player. A settings file that already names its switches keeps
	-- whatever it says, so someone who turned one on is not turned off by an update.
	disabledPlugins = { "ratings", "debug", "discord" },
	pluginDefaultsVersion = PLUGIN_DEFAULTS_VERSION,
	plugins = {},
	lastPage = nil
}

--- Everything as it is before anyone changed it. Not to be changed either.
---@return beat.Settings
function settings.defaults() return DEFAULTS end

---@param value unknown
---@param fallback number
local function number(value, fallback)
	if type(value) ~= "number" or value ~= value then return fallback end
	return value
end

--- The file names of switched-off plugins, or any other names. Anything but a string in the list is not one and is
--- dropped, the same way a colour or a folder of the wrong type falls back to its default.
---@param value unknown
---@return string[]
local function pluginNames(value)
	if type(value) ~= "table" then return {} end
	local names = {}
	for _, name in ipairs(value) do
		if type(name) == "string" and name ~= "" then names[#names + 1] = name end
	end
	return names
end

--- The switches a settings file without a `disabledPlugins` key starts from: the fresh-install
--- list, copied because the settings service changes the list it was given.
---@return string[]
local function defaultPluginNames()
	local names = {}
	for _, name in ipairs(DEFAULTS.disabledPlugins) do names[#names + 1] = name end
	return names
end

--- Adds the optional plugins a file was written before to its switches. A file that already
--- carries the current version has been asked about all of them, including one a person turned
--- on, and is left as it is.
---@param data table<string, unknown>
---@param names string[]
local function addIntroduced(data, names)
	local version = type(data.pluginDefaultsVersion) == "number" and data.pluginDefaultsVersion or 1
	for _, plugin in ipairs(INTRODUCED) do
		if version < plugin.since then
			local present = false
			for _, name in ipairs(names) do
				if name == plugin.name then
					present = true
					break
				end
			end
			if not present then names[#names + 1] = plugin.name end
		end
	end
end

--- A value a plugin can keep: what JSON holds, and nothing else. A table is either a list of
--- whole-number keys from one or an object of string keys; a metatable or a cycle is not
--- something JSON can write, and neither is a number with no finite value.
---@param value unknown
---@param seen table<table, boolean>?
local function serialisable(value, seen)
	if value == json.null then return false end
	local kind = type(value)
	if kind == "nil" or kind == "string" or kind == "boolean" then return true end
	if kind == "number" then return value == value and value ~= math.huge and value ~= -math.huge end
	if kind ~= "table" then return false end

	seen = seen or {}
	if getmetatable(value) ~= nil or seen[value] then return false end
	seen[value] = true

	local numeric, strings, most = 0, 0, 0
	for key in pairs(value) do
		if type(key) == "number" then
			if key < 1 or key % 1 ~= 0 then
				seen[value] = nil
				return false
			end
			numeric += 1
			if key > most then most = key end
		elseif type(key) == "string" then
			strings += 1
		else
			seen[value] = nil
			return false
		end
	end
	if (numeric > 0 and strings > 0) or (numeric > 0 and most ~= numeric) then
		seen[value] = nil
		return false
	end

	for _, child in pairs(value) do
		if not serialisable(child, seen) then
			seen[value] = nil
			return false
		end
	end
	seen[value] = nil
	return true
end

--- Whether a value can be written to settings.json and read back: the rule `pluginSetting`
--- messages are held to. `settings.isJSONValue` is the same check, for the settings service.
---@param value unknown
function settings.isJSONValue(value)
	return serialisable(value, {})
end

--- A plugin's values as the file holds them. An entry that is not a table, or holds something
--- JSON cannot hold, loads empty rather than stopping the settings file from being read at all.
--- Names are kept even when no plugin is loaded: a plugin that is gone for a run still finds its
--- values when it comes back.
---@param value unknown
---@return table<string, unknown>
local function pluginValues(value)
	if type(value) ~= "table" or not serialisable(value, {}) then return {} end
	return value
end

--- A theme by what it is called by now: there was a black one, `amoled`.
---@param name string
---@return string
local function present(name) return name == "amoled" and "night" or name end

---@param value unknown
---@return table<string, string>
local function placed(value)
	local known = {} ---@type table<string, string>
	for id, said in pairs(type(value) == "table" and value or {}) do
		if type(id) == "string" and type(said) == "string" then known[id] = said end
	end
	return known
end

---@param value unknown
---@return string[]
local function strings(value)
	local made = {} ---@type string[]
	for _, entry in ipairs((type(value) == "table" and value or {}) --[[@as unknown[] ]]) do
		if type(entry) == "string" then made[#made + 1] = entry end
	end
	return made
end

---@param dir string?
---@return beat.Settings
---@return string
function settings.load(dir)
	local file = paths.file("settings.json", dir)
	local data = {}

	-- Through the file worker's queue: a save that has not reached the disk yet is what is read.
	local bytes = files.read(file)
	if bytes ~= nil then
		local ok, parsed = pcall(|| -> json.decode(bytes):unpack())
		if ok and type(parsed) == "table" then data = parsed end
	end

	---@type table<string, table<string, unknown>>
	local plugins = {}
	local stored = data.plugins
	if type(stored) == "table" then
		for name, value in pairs(stored) do
			if type(name) == "string" and name ~= "" then plugins[name] = pluginValues(value) end
		end
	end

	---@type beat.Settings
	local loaded = {
		root = type(data.root) == "string" and data.root or nil,
		theme = type(data.theme) == "string" and present(data.theme) or DEFAULTS.theme,
		accent = type(data.accent) == "string" and data.accent ~= "theme" and data.accent or DEFAULTS.accent,
		volume = math.max(0, math.min(1, number(data.volume, DEFAULTS.volume))),
		isMuted = data.isMuted == true,
		-- A file written before the key existed, or by hand with anything but false, keeps pausing.
		crossfade = math.max(0, math.min(12, number(data.crossfade, DEFAULTS.crossfade))),
		crossfadeAlbums = data.crossfadeAlbums == true,
		skipSilence = data.skipSilence == true,
		pauseForOtherAudio = data.pauseForOtherAudio ~= false,
		-- Only the three profile names mean anything; a file holding something else follows the default.
		batteryProfile = battery.isProfile(data.batteryProfile) and data.batteryProfile or DEFAULTS.batteryProfile,
		sort = type(data.sort) == "string" and data.sort or DEFAULTS.sort,
		view = data.view == "list" ? "list" : "grid",
		sidebarWidth = math.max(200, math.min(360, number(data.sidebarWidth, DEFAULTS.sidebarWidth))),
		sidebarCollapsed = data.sidebarCollapsed == true,
		treeOpen = data.treeOpen == nil and { "artists" } or pluginNames(data.treeOpen),
		uiScale = math.max(0.75, math.min(1.5, number(data.uiScale, DEFAULTS.uiScale))),
		roundness = (data.roundness == "square" or data.roundness == "round") and data.roundness or DEFAULTS.roundness,
		border = math.max(0, math.min(6, number(data.border, DEFAULTS.border))),
		font = type(data.font) == "string" and data.font:match("%S") and data.font or nil,
		fontSize = math.max(0.75, math.min(1.25, number(data.fontSize, DEFAULTS.fontSize))),
		picture = type(data.picture) == "string" and not data.picture:find("..", 1, true) and data.picture or "",
		pictureBlur = math.max(0, math.min(100, number(data.pictureBlur, 0))),
		density = math.max(0.7, math.min(1.4, number(data.density, DEFAULTS.density))),
		glass = math.max(0, math.min(100, number(data.glass, DEFAULTS.glass))),
		glassPage = math.max(0, math.min(100, number(data.glassPage, DEFAULTS.glassPage))),
		glassTint = math.max(0, math.min(100, number(data.glassTint, DEFAULTS.glassTint))),
		coverPlay = data.coverPlay ~= false,
		skinSounds = data.skinSounds ~= false,
		ownCursor = data.ownCursor == true,
		press = (data.press == "glow" or data.press == "sink" or data.press == "none") and data.press or DEFAULTS.press,
		autoBy = (data.autoBy == "time" or data.autoBy == "system") and data.autoBy or DEFAULTS.autoBy,
		autoLight = type(data.autoLight) == "string" and data.autoLight or DEFAULTS.autoLight,
		autoDark = type(data.autoDark) == "string" and present(data.autoDark) or DEFAULTS.autoDark,
		skinsGiven = strings(data.skinsGiven),
		skinsPlaced = placed(data.skinsPlaced),
		autoFrom = math.max(0, math.min(1439, number(data.autoFrom, DEFAULTS.autoFrom))),
		autoTo = math.max(0, math.min(1439, number(data.autoTo, DEFAULTS.autoTo))),
		roundArtists = data.roundArtists ~= false,
		trackArtists = data.trackArtists == true,
		scrollText = data.scrollText == true,
		compactLists = data.compactLists == true,
		reduceMotion = data.reduceMotion == true,
		minimizeToTray = data.minimizeToTray == true,
		-- Only the two names mean anything; a file holding something else follows the build.
		updateChannel = (data.updateChannel == "release" or data.updateChannel == "nightly") and data.updateChannel or nil,
		checkUpdates = data.checkUpdates ~= false,
		lastfmSessionKey = type(data.lastfmSessionKey) == "string" and data.lastfmSessionKey or "",
		lastfmUsername = type(data.lastfmUsername) == "string" and data.lastfmUsername or "",
		lastfmEnabled = data.lastfmEnabled ~= false,
		-- The equalizer keys are read as the file holds them. Their rules -- gains held to a range,
		-- custom presets named and counted, a preset that is gone falling back -- are about presets,
		-- so the equalizer service validates them when it starts, where those rules live.
		equalizerPreset = data.equalizerPreset,
		equalizerGains = data.equalizerGains,
		equalizerCustomPresets = data.equalizerCustomPresets,
		-- Unlike the preset keys, these two are held to their ranges here: a preamp above the fader
		-- and a profile whose filters or name are not playable are the same reading every time, and
		-- the settings file a person edits by hand is exactly where they go wrong.
		equalizerOff = data.equalizerOff == true or nil,
		equalizerPreamp = bands.clampPreamp(number(data.equalizerPreamp, 0)),
		equalizerProfile = autoeq.sanitize(data.equalizerProfile),
		-- A file that names its switches keeps them exactly; only one written before this key
		-- existed gets the fresh-install list, so turning ratings on is a switch that stays on.
		disabledPlugins = data.disabledPlugins == nil and defaultPluginNames() or pluginNames(data.disabledPlugins),
		pluginDefaultsVersion = PLUGIN_DEFAULTS_VERSION,
		plugins = plugins,
		-- The app validates what a route names when it opens it; a file written by another
		-- version, or by hand, is not trusted to name a page here.
		lastPage = type(data.lastPage) == "table" and data.lastPage or nil
	}

	-- A plugin the file was written before starts off there: the file has no word on a switch it
	-- never saw, and the overlay does not arrive on a screen that never chose it.
	addIntroduced(data, loaded.disabledPlugins)

	return loaded, file
end

--- Encodes the settings here and has the file worker write them: a home directory can be a
--- network mount, and the change that asked for the save is drawn before the disk answers. A
--- write the worker has not started yet takes these bytes instead, so a run of changes is one
--- write. The answer only says whether the settings could be encoded; a write that fails is logged.
---@param value beat.Settings
---@param dir string?
---@return boolean
---@return string?
function settings.save(value, dir)
	local file = paths.file("settings.json", dir)

	local ok, encoded = pcall(json.encode, value)
	if not ok then return false, tostring(encoded) end

	-- The file can hold a Last.fm session key, which can act on that account. Keep it private to
	-- the account that runs beat; Windows uses the user profile's own ACLs instead.
	local private = (jit == nil or jit.os ~= "Windows") and 384 or nil
	files.write(file, encoded, nil, private)
	return true
end

return settings
