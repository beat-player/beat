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
local links = require("beat.app.services.system.links")
local platform = require("beat.platform")

local time = wonderland.time

local FADE_TIME = 0.22

-- How often an automatic theme looks at the clock. The hour turns once, so a check every few
-- seconds would only be arithmetic; half a minute also lets the turn land soon after it happens.
local AUTO_CHECK = 30

-- How often the folder of theme files is read while the app is open. They are a few short files, and
-- a second is soon enough to see what a save did.
local FILES_CHECK = 1

local DAY_START = 7
local NIGHT_START = 19

--- The palette a theme setting means. `auto` follows the clock, so it is resolved here rather
--- than in the file: a launch at noon and the same launch at midnight read the same setting and
--- still get the light or the dark screen they should.
---@param name string
---@return string
local function resolveName(name)
	if name ~= "auto" then return name end
	local hour = os.date("*t") --[[@as osdate]].hour
	return hour >= DAY_START and hour < NIGHT_START and "day" or "night"
end

--- The theme for the settings: the listener's UI scale, times the screen's density, so a phone at
--- 2.6 pixels a point draws the same physical sizes a desktop draws at 1.
---@param values beat.Settings
---@param albumColour string? # What the cover of the track that is on is remembered by
---@return beat.Theme
local function themeFor(values, albumColour)
	local accent = values.accent == "album" and (albumColour or "#ffffff") or values.accent
	return theme.new(resolveName(values.theme), accent, values.uiScale * platform.screen().density, values)
end

--- The messages this service answers, each with the handler that takes it.
---@class beat.AppearanceHandlers
---@field theme fun(self: beat.AppearanceService, message: beat.ThemeMessage)
---@field accent fun(self: beat.AppearanceService, message: beat.AccentMessage)
---@field uiScale fun(self: beat.AppearanceService, message: beat.UiScaleMessage)
---@field roundness fun(self: beat.AppearanceService, message: beat.RoundnessMessage)
---@field coverPlay fun(self: beat.AppearanceService, message: beat.CoverPlayMessage)
---@field roundArtists fun(self: beat.AppearanceService, message: beat.RoundArtistsMessage)
---@field createTheme fun(self: beat.AppearanceService)
---@field openThemes fun(self: beat.AppearanceService)

---@class beat.AppearanceService: beat.Service
---@field on beat.AppearanceHandlers?
---@field settings beat.SettingsService
---@field motion beat.MotionService
---@field theme beat.Theme
---@field autoResolved string # the palette `auto` resolved to, so a turn of the clock can be noticed
---@field checkedAt number? # when an automatic theme last looked at the clock
---@field fade { start: number }?
---@field albumColour string? # The accent of the cover that is playing, for when that is the accent
---@field files beat.ThemeFile[] # The themes in the themes folder
---@field filesBytes string # What they were read from
---@field filesAt number? # And when
local Appearance = {}
Appearance.__index = Appearance
Appearance.needs = { "settings", "motion" }

---@param deps { settings: beat.SettingsService, motion: beat.MotionService }
---@return beat.AppearanceService
function Appearance.new(deps)
	local values = deps.settings.values
	local list, bytes = {}, ""
	local read, from = files.read(nil)
	list, bytes = read or {}, from
	theme.setFiles(list)
	local current = themeFor(values)
	return setmetatable(
		{
			settings = deps.settings,
			motion = deps.motion,
			theme = current,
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

-- The theme names the settings screen offers, in the order it shows them. `auto` is a choice
-- rather than a palette, so it is put in front here and never reaches the palette module.
---@return string[]
-- The page's own list, made once: the theme names are fixed, so an "auto" in front of them is
-- the same list on every frame.
---@type string[]?
local namesWithAuto

function Appearance:names()
	local list = namesWithAuto
	if list == nil then
		local names = theme.names()
		list = { "auto" }
		for at = 1, #names do list[#list + 1] = names[at] end
		namesWithAuto = list
	end
	---@cast list string[]
	return list
end

-- The preset accents, before a custom colour is added to the picker by hand.
---@return string[]
function Appearance:accents()
	return theme.accents()
end

--- What an accent name or `#rrggbb` value looks like, so a picker can show a choice before it is
--- applied rather than reading it back from the live theme.
---@param name string
---@return string
function Appearance:accentColour(name)
	return theme.accentColour(self:pickedColour(name), self.theme.name)
end

--- The colour that was picked, which on a theme it would be lost against is not the one drawn.
---@param name string
---@return string
function Appearance:pickedColour(name)
	if name == "album" then return self.albumColour or "#ffffff" end
	if name == "theme" then return self.theme.accentColour end
	return theme.pickedColour(name)
end

--- The accent of the cover that is playing. It turns the screen at once: a fade is a style for every
--- step between two colours, and a listening day is a great many of those.
---@param colour string
function Appearance:setAlbumColour(colour)
	if self.albumColour == colour then return false end
	self.albumColour = colour
	if self.settings.values.accent ~= "album" then return false end
	self:screenChanged()
	return true
end

--- The ink that reads on `name`'s colour.
---@param name string
---@return string
function Appearance:accentInk(name)
	return theme.accentInk(self:pickedColour(name), self.theme.name)
end

---@param animate boolean? # False for a live picker, whose turns should not trail the pointer
function Appearance:change(animate)
	local previous = self.theme
	local values = self.settings.values
	self.theme = themeFor(values, self.albumColour)
	self.autoResolved = self.theme.name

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
	self.theme = themeFor(self.settings.values, self.albumColour)
	self.autoResolved = self.theme.name
	self.fade = nil
end

--- The settings screen's appearance controls. Each writes its key and then remakes the theme, so
--- the screen turns as the control is used.
Appearance.on = {
	---@param self beat.AppearanceService
	---@param message beat.ThemeMessage
	theme = function(self, message)
		local values = self.settings.values
		values.theme = message.name
		-- A theme that comes with an accent is drawn in it, until another one is picked. One that
		-- does not has none to be drawn in.
		local file = self:fileFor(message.name)
		if file?.accent ~= nil then values.accent = "theme" elseif values.accent == "theme" then values.accent = "lime" end
		if file?.corners ~= nil then values.roundness = "theme" elseif values.roundness == "theme" then values.roundness = "soft" end
		self:change()
	end,

	---@param self beat.AppearanceService
	---@param message beat.AccentMessage
	accent = function(self, message)
		self.settings.values.accent = message.name
		self:change()
	end,

	---@param self beat.AppearanceService
	---@param message beat.UiScaleMessage
	uiScale = function(self, message)
		self.settings.values.uiScale = message.value
		self:change()
	end,

	---@param self beat.AppearanceService
	---@param message beat.RoundnessMessage
	roundness = function(self, message)
		self.settings.values.roundness = message.value
		self:change(false)
	end,

	---@param self beat.AppearanceService
	---@param message beat.CoverPlayMessage
	coverPlay = function(self, message)
		self.settings.values.coverPlay = message.value
		self:change(false)
	end,

	---@param self beat.AppearanceService
	---@param message beat.RoundArtistsMessage
	roundArtists = function(self, message)
		self.settings.values.roundArtists = message.value
		self:change(false)
	end,

	---@param self beat.AppearanceService
	createTheme = function(self)
		local name = files.create(self.theme)
		if name == nil then return end
		self:readFiles()
		assert(self.on).theme(self, { type = "theme", name = "file:" .. name:gsub("%.json$", "") })
		links.openFolder(files.folder())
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

--- Reads the theme files again where one of them is not what it was. The accent and the corners can
--- be set beside the theme as well as in it, and what was changed last is what is drawn: a file saved
--- with another one takes them back.
---@return boolean changed
function Appearance:readFiles()
	local list, bytes = files.read(self.filesBytes)
	self.filesBytes = bytes
	if list == nil then return false end
	local values = self.settings.values
	local before = self:fileFor(values.theme)
	self.files = list
	theme.setFiles(list)
	local after = self:fileFor(values.theme)
	if before ~= nil and after ~= nil then
		if after.accent ~= before.accent and after.accent ~= nil then values.accent = "theme" end
		if after.corners ~= before.corners and after.corners ~= nil then values.roundness = "theme" end
	end
	return true
end

function Appearance:step(now)
	-- An automatic theme is remade when the clock reaches the other side of the day, and checked
	-- at an interval rather than every tick: the hour is not something to read sixty times a second.
	local changed = false
	if platform.themeFiles and (self.filesAt == nil or now - self.filesAt >= FILES_CHECK) then
		self.filesAt = now
		if self:readFiles() then
			if self.settings.values.theme:sub(1, 5) == "file:" then self:screenChanged() end
			changed = true
		end
	end
	if self.settings.values.theme == "auto" and (self.checkedAt == nil or now - self.checkedAt >= AUTO_CHECK) then
		self.checkedAt = now
		if resolveName("auto") ~= self.autoResolved then
			self:change()
			changed = true
		end
	end

	if self.fade == nil then return changed, false end
	local progress = self.motion:progress(self.fade.start, FADE_TIME, now, self.motion.ease.inOutCubic)
	-- Quantised so the crossfade reuses styles rather than interning a colour a frame.
	self.theme.mix = math.floor(progress * 32 + 0.5) / 32
	if progress >= 1 then
		self.theme.fromColors = nil
		self.fade = nil
	end
	return true, self.fade ~= nil
end

return Appearance
