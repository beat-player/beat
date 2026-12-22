-- The theme, and the crossfade from the one before it. A theme is remade from the settings
-- whenever the listener picks a different one; the old theme's colours are kept for a moment and
-- mixed in frame by frame, so the screen turns rather than blinking. The accent picker turns the
-- crossfade off: its colours change under the pointer and trailing them would lag the hand.
--
-- The palette module beside this file is private: a view reads the live theme from `theme` and
-- asks this service which themes and accents exist, so the choices and the instance they make
-- stay in one place.
local wonderland = require("wonderland")
local theme = require("beat.app.services.appearance.theme")
local files = require("beat.app.services.appearance.files")
local tone = require("beat.app.services.appearance.tone")
local system = require("beat.app.services.appearance.system")
local links = require("beat.app.services.system.links")
local platform = require("beat.platform")

local time = wonderland.time

local FADE_TIME = 0.22

-- How often an automatic theme looks at the clock, and at the desktop, which someone turns by hand
-- and watches for.
local AUTO_CHECK = 30
local SYSTEM_CHECK = 5

-- How often the folder of theme files is read while the app is open. They are a few short files, and
-- a second is soon enough to see what a save did.
local FILES_CHECK = 1

-- How long after the last change to a theme its file is written: a width that is dragged is one
-- change, not one for each pixel.
local SAVE_DELAY = 0.4

--- Whether an automatic theme is the dark one now.
---@param values beat.Settings
---@return boolean
local function isDarkNow(values)
	if values.autoBy == "system" then
		local dark = system.dark()
		if dark ~= nil then return dark end
	end
	local now = os.date("*t") --[[@as osdate]]
	local minute = now.hour * 60 + now.min
	local from, to = values.autoFrom, values.autoTo
	-- A day can run past midnight, for someone whose day does.
	local day = from <= to and (minute >= from and minute < to) or from > to and (minute >= from or minute < to)
	return not day
end

--- The theme a setting means. `auto` is resolved here rather than in the file: a launch at noon and
--- the same launch at midnight read the same setting and still get the screen they should.
---@param values beat.Settings
---@param list beat.ThemeFile[]
---@return string name
---@return beat.ThemeFile? file # When it is one a person made
local function resolve(values, list)
	local name = values.theme
	local dark = true
	if name == "auto" then
		dark = isDarkNow(values)
		name = dark and values.autoDark or values.autoLight
	end
	for _, file in ipairs(list) do
		if file.id == name then return name, file end
	end
	if theme.has(name) then return name, nil end
	return dark and "night" or "day", nil
end

--- The theme for the settings: its scale, times the screen's density, so a phone at 2.6 pixels a
--- point draws the same physical sizes a desktop draws at 1.
---@param values beat.Settings
---@param list beat.ThemeFile[]
---@param signals table<string, number>? # What moves the colors that move
---@return beat.Theme
---@return beat.ThemeFile?
local function themeFor(values, list, signals)
	local name, file = resolve(values, list)
	local accent = file?.accent or values.accent
	if not theme.isPreset(accent) then accent = theme.pickedColour(accent, signals) end
	local made = theme.new(name, accent, (file?.scale or values.uiScale) * platform.screen().density, {
		roundness = values.roundness,
		border = values.border,
		sidebarWidth = values.sidebarWidth,
		coverPlay = values.coverPlay,
		roundArtists = values.roundArtists,
		signals = signals
	})
	return made, file
end

--- What the colors that are on are made from: whether the cover is one of them, and which signals.
---@param accent string
---@param file beat.ThemeFile?
---@return boolean album
---@return string[]? moves
local function sourcesOf(accent, file)
	local album, moves, seen = false, nil, {}
	---@param made beat.Tone?
	local function add(made)
		if made == nil then return end
		if made.base == "album" then album = true end
		for _, signal in ipairs(made.signals) do
			if not seen[signal.name] then
				seen[signal.name] = true
				moves = moves or {}
				moves[#moves + 1] = signal.name
			end
		end
	end
	add(not theme.isPreset(accent) and tone.parse(accent) or nil)
	for _, made in pairs(file?.tones or {}) do add(made) end
	return album, moves
end

--- The messages this service answers, each with the handler that takes it.
---@class beat.AppearanceHandlers
---@field theme fun(self: beat.AppearanceService, message: beat.ThemeMessage)
---@field accent fun(self: beat.AppearanceService, message: beat.AccentMessage)
---@field uiScale fun(self: beat.AppearanceService, message: beat.UiScaleMessage)
---@field roundness fun(self: beat.AppearanceService, message: beat.RoundnessMessage)
---@field coverPlay fun(self: beat.AppearanceService, message: beat.CoverPlayMessage)
---@field roundArtists fun(self: beat.AppearanceService, message: beat.RoundArtistsMessage)
---@field border fun(self: beat.AppearanceService, message: beat.BorderMessage)
---@field sidebarWidth fun(self: beat.AppearanceService, message: beat.SidebarWidthMessage)
---@field themeColor fun(self: beat.AppearanceService, message: beat.ThemeColorMessage)
---@field themeName fun(self: beat.AppearanceService, message: beat.ThemeNameMessage)
---@field themeAuto fun(self: beat.AppearanceService, message: beat.ThemeAutoMessage)
---@field createTheme fun(self: beat.AppearanceService)
---@field openThemes fun(self: beat.AppearanceService)

---@class beat.AppearanceService: beat.Service
---@field on beat.AppearanceHandlers?
---@field settings beat.SettingsService
---@field motion beat.MotionService
---@field theme beat.Theme
---@field file beat.ThemeFile? # The file the theme is from, when it is one a person made
---@field edits beat.ThemeEdit[] # What was changed in that file and is not written to it yet
---@field edited beat.ThemeFile? # Which file those are for
---@field saveAt number? # When they are written
---@field opening boolean? # A drag has just opened the sidebar, and not reached its edge yet
---@field autoResolved string # the palette `auto` resolved to, so a turn of the clock can be noticed
---@field checkedAt number? # when an automatic theme last looked at the clock
---@field fade { start: number }?
---@field given beat.ThemeFile[] # The themes plugins came with
---@field fromAlbum boolean # Whether the theme has the cover's color in it
---@field moves string[]? # The signals that move its colors, if any do
---@field signals table<string, number> # Every signal there is, from nought to one
---@field moved table<number, beat.Theme> # The theme at each step it has been moved to
---@field movedTo number
---@field movedAt number?
---@field albumColour string? # The accent of the cover that is playing, for when that is the accent
---@field files beat.ThemeFile[] # The themes in the themes folder
---@field filesBytes string # What they were read from
---@field filesAt number? # And when
local Appearance = {}
Appearance.__index = Appearance
Appearance.needs = { "settings", "motion", "registry" }

-- How finely a signal moves a color, by how many of them do. Each step is a theme of its own, kept for
-- as long as nothing else about it changes, so a song goes back and forth between a handful of them.
local STEPS = { 8, 5, 4 }

-- And how often at the most: twelve a second is a beat that is seen, and no more frames than it takes.
local MOVE_EVERY = 1 / 12

---@param deps { settings: beat.SettingsService, motion: beat.MotionService, registry: beat.Registry? }
---@return beat.AppearanceService
function Appearance.new(deps)
	local values = deps.settings.values
	local list, bytes = {}, ""
	local read, from = files.read(nil)
	list, bytes = read or {}, from
	local given = {}
	if deps.registry ~= nil then
		for _, entry in ipairs(deps.registry:themes()) do
			local made = files.from(entry.id, entry.name, entry.definition)
			made.plugin = entry.plugin.name
			given[#given + 1] = made
		end
	end
	for at, made in ipairs(given) do table.insert(list, at, made) end
	theme.setFiles(list)
	theme.setSources("#ffffff", values.accent)
	local current, file = themeFor(values, list)
	local album, moves = sourcesOf(file?.accent or values.accent, file)
	return setmetatable(
		{
			settings = deps.settings,
			motion = deps.motion,
			theme = current,
			file = file,
			edits = {},
			given = given,
			fromAlbum = album,
			moves = moves,
			signals = {},
			moved = {},
			movedTo = 0,
			autoResolved = current.name,
			checkedAt = nil,
			fade = nil,
			albumColour = nil,
			files = list,
			filesBytes = bytes,
			filesAt = nil
		},
		Appearance
	)
end

-- The preset accents, before a custom colour is added to the picker by hand.
---@return string[]
function Appearance:accents()
	return theme.accents()
end

--- What an accent looks like on the theme that is on, so a picker can show a choice before it is
--- applied rather than reading it back from the live theme.
---@param name string
---@return string
function Appearance:accentColour(name)
	return theme.accentColour(theme.pickedColour(name), self.theme.name)
end

--- The colour that was picked, which on a theme it would be lost against is not the one drawn.
---@param name string
---@return string
function Appearance:pickedColour(name)
	return theme.pickedColour(name)
end

--- The accent of the cover that is playing. It turns the screen at once: a fade is a style for every
--- step between two colours, and a listening day is a great many of those.
---@param colour string
---@return boolean changed
function Appearance:setAlbumColour(colour)
	if self.albumColour == colour then return false end
	self.albumColour = colour
	theme.setSources(colour, self.settings.values.accent)
	if not self.fromAlbum then return false end
	self:screenChanged()
	return true
end

--- Sets a number that colors can move with. beat keeps "bass", "mids", "treble" and "level"; a plugin's
--- are named as everything else of its is, "my-plugin:energy".
---@param name string
---@param value number # From nought to one
function Appearance:signal(name, value)
	self.signals[name] = value > 1 and 1 or value > 0 and value or 0
end

--- The ink that reads on `name`'s colour.
---@param name string
---@return string
function Appearance:accentInk(name)
	return theme.accentInk(theme.pickedColour(name), self.theme.name)
end

--- Makes the theme again from the settings and the file it is from.
function Appearance:remake()
	local values = self.settings.values
	theme.setSources(self.albumColour or "#ffffff", values.accent)
	self.theme, self.file = themeFor(values, self.files)
	self.autoResolved = self.theme.name
	self.fromAlbum, self.moves = sourcesOf(self:accentChoice(), self.file)
	self.moved, self.movedTo = { [0] = self.theme }, 0
end

--- Puts the theme where its signals are. Which step that is comes to one number, so a tick in which
--- nothing has moved far enough is a little arithmetic.
---@param now number
---@return boolean changed
function Appearance:move(now)
	local moves = self.moves
	if moves == nil or self.fade ~= nil then return false end
	if self.movedAt ~= nil and now - self.movedAt < MOVE_EVERY and now >= self.movedAt then return false end
	local steps = assert(STEPS[math.min(#moves, #STEPS)]) - 1
	local at = 0
	if not self.motion.clock.reduce then
		for index = 1, #moves do
			at = at * (steps + 1) + math.floor((self.signals[moves[index]] or 0) * steps + 0.5)
		end
	end
	if at == self.movedTo then return false end
	self.movedTo, self.movedAt = at, now
	local made = self.moved[at]
	if made == nil then
		local values, left = {}, at
		for index = #moves, 1, -1 do
			values[moves[index]] = (left % (steps + 1)) / steps
			left = math.floor(left / (steps + 1))
		end
		made = themeFor(self.settings.values, self.files, values)
		self.moved[at] = made
	end
	made.sidebar = self.theme.sidebar
	self.theme = made
	return true
end

---@param animate boolean? # False for a live picker, whose turns should not trail the pointer
function Appearance:change(animate)
	local previous = self.theme
	self:remake()

	if animate ~= false and previous ~= nil and not self.motion.clock.reduce then
		self.theme.fromColors = previous.colors
		self.theme.mix = 0
		self.fade = { start = time.now() }
	else
		self.fade = nil
	end

	self.settings:changed()
end

--- The screen's density or its bars are not what the theme was made for. Every measure kept against
--- the theme is worked out again from the new one; no setting changed, so nothing is saved.
function Appearance:screenChanged()
	self:remake()
	self.fade = nil
end

--- The accent as it was chosen: a preset's name, a color, or "album".
---@return string
function Appearance:accentChoice()
	return self.file?.accent or self.settings.values.accent
end

--- The scale as it was chosen, without the screen's density.
---@return number
function Appearance:scaleChoice()
	return self.file?.scale or self.settings.values.uiScale
end

--- Changes one thing about the theme that is on. One a person made keeps it in its own file; the ones
--- beat comes with keep it in the settings, together, so that day and night are the same app.
---@param setting string # Its key in the settings
---@param key string # And in a theme's file
---@param value string|number|boolean
---@param quiet boolean? # The caller puts it on the theme itself, which is not made again for it
function Appearance:set(setting, key, value, quiet)
	local file = self.file
	if file == nil or file.plugin ~= nil then
		self.settings.values[setting] = value
		self.settings:changed()
	else
		self:edit(file, { within = key == "accent" and "colors" or nil, key = key, value = value })
		file[key] = value
	end
	if not quiet then self:screenChanged() end
end

--- Keeps a change for the theme's file.
---@param file beat.ThemeFile
---@param edit beat.ThemeEdit
function Appearance:edit(file, edit)
	if self.edited ~= nil and self.edited ~= file then self:flush() end
	self.edited = file
	for at, known in ipairs(self.edits) do
		if known.within == edit.within and known.key == edit.key then
			self.edits[at] = edit
			self.saveAt = time.now() + SAVE_DELAY
			return
		end
	end
	self.edits[#self.edits + 1] = edit
	self.saveAt = time.now() + SAVE_DELAY
end

--- Writes what was changed to the theme's file.
function Appearance:flush()
	local file = self.edited
	if file == nil then return end
	files.change(file.file, self.edits)
	self.edits, self.edited, self.saveAt = {}, nil, nil
	self:readFiles()
end

local CORNER_SIZES = { square = 0, soft = 1, round = 2 }

--- What the themes page asks for. Each changes the theme that is on and the screen with it.
Appearance.on = {
	---@param self beat.AppearanceService
	---@param message beat.ThemeMessage
	theme = function(self, message)
		self:flush()
		self.settings.values.theme = message.name
		self.checkedAt = nil
		self:change()
	end,

	---@param self beat.AppearanceService
	---@param message beat.AccentMessage
	accent = function(self, message)
		-- A preset's name is beat's own word for it, so a file is given the color.
		local value = message.name
		if self.file ~= nil and theme.isPreset(value) then value = theme.pickedColour(value) end
		self:set("accent", "accent", value)
	end,

	---@param self beat.AppearanceService
	---@param message beat.UiScaleMessage
	uiScale = function(self, message) self:set("uiScale", "scale", message.value) end,

	---@param self beat.AppearanceService
	---@param message beat.RoundnessMessage
	roundness = function(self, message)
		self:set("roundness", "corners", self.file ~= nil and assert(CORNER_SIZES[message.value]) or message.value)
	end,

	---@param self beat.AppearanceService
	---@param message beat.BorderMessage
	border = function(self, message) self:set("border", "border", message.value) end,

	--- Dragging the sidebar's edge. One that was collapsed is opened by it.
	---@param self beat.AppearanceService
	---@param message beat.SidebarWidthMessage
	sidebarWidth = function(self, message)
		local width = math.floor(math.max(200, math.min(360, message.width or 264)) + 0.5)
		local values = self.settings.values
		if values.sidebarCollapsed then
			values.sidebarCollapsed = false
			self.settings:changed()
			self.opening = true
		end
		-- It opens as wide as it was. The drag began at the narrow rail, so what it says is the least
		-- there is until the pointer is out where the edge is.
		if self.opening and width <= 200 then return end
		self.opening = false
		if width == self.theme.sidebar then return end
		-- Nothing else is measured from it, and a theme for each step of a drag is every style again.
		self.theme.sidebar = width
		self:set("sidebarWidth", "sidebar", width, true)
	end,

	---@param self beat.AppearanceService
	---@param message beat.CoverPlayMessage
	coverPlay = function(self, message) self:set("coverPlay", "playButtons", message.value) end,

	---@param self beat.AppearanceService
	---@param message beat.RoundArtistsMessage
	roundArtists = function(self, message) self:set("roundArtists", "roundArtists", message.value) end,

	--- Only a theme a person made has colors to change.
	---@param self beat.AppearanceService
	---@param message beat.ThemeColorMessage
	themeColor = function(self, message)
		local file = self.file
		local made = tone.parse(message.value)
		if file == nil or file.plugin ~= nil or made == nil then return end
		if tone.plain(made) then
			file.palette[message.token] = tone.colour(made, "", "")
			file.tones[message.token], file.said[message.token] = nil, nil
		else
			file.tones[message.token], file.said[message.token] = made, message.value
		end
		self:edit(file, { within = "colors", key = message.token, value = message.value })
		self:screenChanged()
	end,

	---@param self beat.AppearanceService
	---@param message beat.ThemeNameMessage
	themeName = function(self, message)
		local file = self.file
		if file == nil or file.plugin ~= nil or not message.value:match("%S") then return end
		file.name = message.value
		self:edit(file, { key = "name", value = message.value })
	end,

	--- When the theme turns by itself, and between which two.
	---@param self beat.AppearanceService
	---@param message beat.ThemeAutoMessage
	themeAuto = function(self, message)
		self:flush()
		local values = self.settings.values
		if message.off then
			values.theme = self.theme.name
		else
			values.theme = "auto"
			values.autoBy = message.by or values.autoBy
			values.autoLight = message.light or values.autoLight
			values.autoDark = message.dark or values.autoDark
			values.autoFrom = message.from or values.autoFrom
			values.autoTo = message.to or values.autoTo
		end
		self.checkedAt = nil
		self:change()
	end,

	---@param self beat.AppearanceService
	createTheme = function(self)
		self:flush()
		local accent = self:accentChoice()
		local name = files.create(self.theme, theme.isPreset(accent) and theme.pickedColour(accent) or accent, self:scaleChoice(), self.file?.said or {})
		if name == nil then return end
		self:readFiles()
		assert(self.on).theme(self, { type = "theme", name = "file:" .. name:gsub("%.json$", "") })
	end,

	openThemes = function()
		links.openFolder(files.folder())
	end
}

--- The theme file a setting names, if it is one and still there.
---@param id string
---@return beat.ThemeFile?
function Appearance:fileFor(id)
	for _, file in ipairs(self.files) do
		if file.id == id then return file end
	end
	return nil
end

--- Reads the theme files again where one of them is not what it was.
---@return boolean changed
function Appearance:readFiles()
	local list, bytes = files.read(self.filesBytes)
	self.filesBytes = bytes
	if list == nil then return false end
	for at, made in ipairs(self.given) do table.insert(list, at, made) end
	self.files = list
	theme.setFiles(list)
	self.file = self:fileFor(self.theme.name)
	return true
end

function Appearance:step(now)
	-- An automatic theme is remade when the clock reaches the other side of the day, and checked
	-- at an interval rather than every tick: the hour is not something to read sixty times a second.
	local changed = false
	if self.saveAt ~= nil and now >= self.saveAt then
		self:flush()
		changed = true
	end
	if platform.themeFiles and self.saveAt == nil and (self.filesAt == nil or now - self.filesAt >= FILES_CHECK) then
		self.filesAt = now
		if self:readFiles() then
			self:screenChanged()
			changed = true
		end
	end
	local values = self.settings.values
	local every = values.autoBy == "system" and SYSTEM_CHECK or AUTO_CHECK
	if values.theme == "auto" and (self.checkedAt == nil or now - self.checkedAt >= every) then
		self.checkedAt = now
		if (resolve(values, self.files)) ~= self.autoResolved then
			self:change()
			changed = true
		end
	end

	if self:move(now) then changed = true end

	if self.fade == nil then return changed, self.saveAt ~= nil and SAVE_DELAY or false end
	local progress = self.motion:progress(self.fade.start, FADE_TIME, now, self.motion.ease.inOutCubic)
	-- Quantised so the crossfade reuses styles rather than interning a colour a frame.
	self.theme.mix = math.floor(progress * 32 + 0.5) / 32
	if progress >= 1 then
		self.theme.fromColors = nil
		self.fade = nil
	end
	return true, self.fade ~= nil
end

function Appearance:close()
	self:flush()
	system.close()
end

return Appearance
