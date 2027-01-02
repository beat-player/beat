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
local gradient = require("beat.app.services.appearance.gradient")
local widgets = require("beat.app.services.appearance.widgets")
local system = require("beat.app.services.appearance.system")
local links = require("beat.app.services.system.links")
local platform = require("beat.platform")
local model = require("beat.app.services.settings.model")

local json = require("json")
local time = wonderland.time

local FADE_TIME = 0.22

-- How often an automatic theme looks at the clock, and at the desktop, which someone turns by hand
-- and watches for.
local AUTO_CHECK = 30
-- A system that is asked is only looked at, which costs nothing.
local SYSTEM_CHECK = 1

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

--- Whether a skin can be used here. A phone can't have one that says it has no layout for it.
---@param file beat.ThemeFile
---@return boolean
local function usable(file) return file.mobile ~= false or not (platform.android or platform.ios) end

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
		if file.id == name and usable(file) then return name, file end
	end
	if theme.has(name) then return name, nil end
	return dark and "night" or "day", nil
end

--- The theme for the settings: its scale, times the screen's density, so a phone at 2.6 pixels a
--- point draws the same physical sizes a desktop draws at 1.
---@param values beat.Settings
---@param list beat.ThemeFile[]
---@return beat.Theme
---@return beat.ThemeFile?
local function themeFor(values, list)
	local name, file = resolve(values, list)
	local accent = file?.accent or values.accent
	if not theme.isPreset(accent) then accent = theme.pickedColour(accent) end
	local made = theme.new(name, accent, math.min(file?.scale or values.uiScale, platform.maxScale) * platform.screen().density, {
		roundness = values.roundness,
		border = values.border,
		font = values.font,
		fontSize = values.fontSize,
		density = values.density,
		picture = values.picture ~= "" and values.picture or nil,
		pictureBlur = values.pictureBlur,
		glass = values.glass,
		glassPage = values.glassPage,
		glassTint = values.glassTint,
		sidebarWidth = values.sidebarWidth,
		coverPlay = values.coverPlay,
		press = values.press,
		roundArtists = values.roundArtists,
		trackArtists = values.trackArtists,
		scrollText = values.scrollText,
		compactLists = values.compactLists
	})
	-- A finger needs its room.
	if platform.android or platform.ios then made.density, made.compactLists = math.max(0.9, made.density), false end
	return made, file
end

--- Whether the cover that is playing is what any of the colors that are on are made from.
---@param accent string
---@param file beat.ThemeFile?
---@return boolean
local function isFromAlbum(accent, file)
	if not theme.isPreset(accent) and tone.parse(accent)?.base == "album" then return true end
	for _, made in pairs(file?.tones or {}) do
		if made.base == "album" then return true end
	end
	for _, stops in pairs(file?.gradients or {}) do
		for _, stop in ipairs(stops) do
			if stop.tone.base == "album" then return true end
		end
	end
	return false
end

--- The messages this service answers, each with the handler that takes it.
---@class beat.AppearanceHandlers
---@field theme fun(self: beat.AppearanceService, message: beat.ThemeMessage)
---@field accent fun(self: beat.AppearanceService, message: beat.AccentMessage)
---@field uiScale fun(self: beat.AppearanceService, message: beat.UiScaleMessage)
---@field roundness fun(self: beat.AppearanceService, message: beat.RoundnessMessage)
---@field ownCursor fun(self: beat.AppearanceService, message: beat.OwnCursorMessage)
---@field coverPlay fun(self: beat.AppearanceService, message: beat.CoverPlayMessage)
---@field pressLook fun(self: beat.AppearanceService, message: beat.PressLookMessage)
---@field roundArtists fun(self: beat.AppearanceService, message: beat.RoundArtistsMessage)
---@field compactLists fun(self: beat.AppearanceService, message: beat.CompactListsMessage)
---@field skinMobile fun(self: beat.AppearanceService, message: beat.SkinMobileMessage)
---@field trackArtists fun(self: beat.AppearanceService, message: beat.TrackArtistsMessage)
---@field scrollText fun(self: beat.AppearanceService, message: beat.ScrollTextMessage)
---@field border fun(self: beat.AppearanceService, message: beat.BorderMessage)
---@field glass fun(self: beat.AppearanceService, message: beat.GlassMessage)
---@field glassPage fun(self: beat.AppearanceService, message: beat.GlassPageMessage)
---@field glassTint fun(self: beat.AppearanceService, message: beat.GlassTintMessage)
---@field sidebarWidth fun(self: beat.AppearanceService, message: beat.SidebarWidthMessage)
---@field themeFont fun(self: beat.AppearanceService, message: beat.ThemeFontMessage)
---@field density fun(self: beat.AppearanceService, message: beat.DensityMessage)
---@field pictureBlur fun(self: beat.AppearanceService, message: beat.PictureBlurMessage)
---@field themePicture fun(self: beat.AppearanceService, message: beat.ThemePictureMessage)
---@field themePart fun(self: beat.AppearanceService, message: beat.ThemePartMessage)
---@field skinMark fun(self: beat.AppearanceService, message: beat.SkinMarkMessage)
---@field skinImage fun(self: beat.AppearanceService, message: beat.SkinImageMessage)
---@field skinLayout fun(self: beat.AppearanceService, message: beat.SkinLayoutMessage)
---@field themeColor fun(self: beat.AppearanceService, message: beat.ThemeColorMessage)
---@field themeName fun(self: beat.AppearanceService, message: beat.ThemeNameMessage)
---@field themeAuto fun(self: beat.AppearanceService, message: beat.ThemeAutoMessage)
---@field resetLook fun(self: beat.AppearanceService)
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
---@field albumColour string? # The accent of the cover that is playing, for when that is the accent
---@field files beat.ThemeFile[] # The themes in the themes folder
---@field revision number # Goes up when something in one of them is changed here
---@field filesBytes string # What they were read from
---@field filesAt number? # And when
local Appearance = {}
Appearance.__index = Appearance
Appearance.needs = { "settings", "motion", "registry" }

---@param deps { settings: beat.SettingsService, motion: beat.MotionService, registry: beat.Registry? }
---@return beat.AppearanceService
function Appearance.new(deps)
	local values = deps.settings.values
	if require("beat.app.services.appearance.included").give(values) then deps.settings:changed() end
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
	return setmetatable(
		{
			settings = deps.settings,
			motion = deps.motion,
			theme = current,
			file = file,
			edits = {},
			revision = 0,
			given = given,
			fromAlbum = isFromAlbum(file?.accent or values.accent, file),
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
	self.fromAlbum = isFromAlbum(self:accentChoice(), self.file)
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

Appearance.usable = usable

--- The accent as it was chosen: a preset's name, a color, or "album".
---@return string
function Appearance:accentChoice()
	return self.file?.accent or self.settings.values.accent
end

--- The scale as it was chosen, without the screen's density.
---@return number
function Appearance:scaleChoice()
	return math.min(self.file?.scale or self.settings.values.uiScale, platform.maxScale)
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
		if value == "" then file[key] = nil else file[key] = value end
	end
	if not quiet then self:screenChanged() end
end

--- Sets one of the percentages a slider drags. It says the same one many times over between two marks,
--- and making the theme again is not free.
---@param key "glass" | "glassPage" | "glassTint" | "pictureBlur"
---@param percent number
function Appearance:slide(key, percent)
	local now = self.theme[key] --[[@as number]]
	if math.abs(now * 100 - percent) > 0.5 then self:set(key, key, percent) end
end

--- Keeps a change for the theme's file.
---@param file beat.ThemeFile
---@param edit beat.ThemeEdit
function Appearance:edit(file, edit)
	if self.edited ~= nil and self.edited ~= file then self:flush() end
	self.edited = file
	self.revision += 1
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

--- The file of the theme that is on as it is now, with every change in it.
---@return string? # Nothing for one that has none to change
function Appearance:snapshot()
	self:flush()
	local file = self.file
	return file ~= nil and file.plugin == nil and files.bytes(file.file) or nil
end

--- Makes that file what it was at one of those, and the screen with it.
---@param bytes string
function Appearance:restore(bytes)
	self:flush()
	local file = self.file
	if file == nil or file.plugin ~= nil then return end
	files.restore(file.file, bytes)
	self:readFiles()
	self:screenChanged()
end

local CORNER_SIZES = { square = 0, soft = 1, round = 2 }

--- What can be said of all of beat's own skins at once, from when that was asked on the skins page.
local LOOK = { "roundness", "border", "font", "fontSize", "density", "picture", "pictureBlur", "glass", "glassPage", "glassTint", "coverPlay", "press", "roundArtists", "trackArtists", "scrollText", "compactLists" }

--- Whether any of that is not as beat comes.
---@return boolean
function Appearance:isChanged()
	local values, usual = self.settings.values, model.defaults()
	for _, key in ipairs(LOOK) do
		if values[key] ~= usual[key] then return true end
	end
	return false
end

--- What the themes page asks for. Each changes the theme that is on and the screen with it.
Appearance.on = {
	---@param self beat.AppearanceService
	---@param message beat.ThemeMessage
	theme = function(self, message)
		self:flush()
		local values = self.settings.values
		-- "Automatic" is what the system says, where it says anything. The hours are for who asks for them.
		if message.name == "auto" and values.theme ~= "auto" and system.supported then values.autoBy = "system" end
		values.theme = message.name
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
	---@param self beat.AppearanceService
	---@param message beat.GlassMessage
	glass = function(self, message) self:slide("glass", message.value) end,
	---@param self beat.AppearanceService
	---@param message beat.GlassPageMessage
	glassPage = function(self, message) self:slide("glassPage", message.value) end,
	---@param self beat.AppearanceService
	---@param message beat.GlassTintMessage
	glassTint = function(self, message) self:slide("glassTint", message.value) end,

	--- Dragging the sidebar's edge, which also opens and collapses it.
	---@param self beat.AppearanceService
	---@param message beat.SidebarWidthMessage
	sidebarWidth = function(self, message)
		local width = math.floor(math.max(200, math.min(360, message.width or 264)) + 0.5)
		local values = self.settings.values
		if message.isFolded then
			if not values.sidebarCollapsed then
				values.sidebarCollapsed = true
				self.settings:changed()
			end
			return
		end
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
	---@param message beat.OwnCursorMessage
	ownCursor = function(self, message)
		self.settings.values.ownCursor = message.value
		self.settings:changed()
	end,
	---@param self beat.AppearanceService
	---@param message beat.CoverPlayMessage
	coverPlay = function(self, message) self:set("coverPlay", "playButtons", message.value) end,

	---@param self beat.AppearanceService
	---@param message beat.PressLookMessage
	pressLook = function(self, message) self:set("press", "press", message.value) end,

	---@param self beat.AppearanceService
	---@param message beat.RoundArtistsMessage
	roundArtists = function(self, message) self:set("roundArtists", "roundArtists", message.value) end,

	---@param self beat.AppearanceService
	---@param message beat.CompactListsMessage
	compactLists = function(self, message) self:set("compactLists", "compactLists", message.value) end,

	--- Only of a skin: beat's own are for phones too.
	---@param self beat.AppearanceService
	---@param message beat.SkinMobileMessage
	skinMobile = function(self, message)
		if self.file ~= nil and self.file.plugin == nil then self:set("mobile", "mobile", message.value) end
	end,

	---@param self beat.AppearanceService
	---@param message beat.TrackArtistsMessage
	trackArtists = function(self, message) self:set("trackArtists", "trackArtists", message.value) end,

	---@param self beat.AppearanceService
	---@param message beat.ScrollTextMessage
	scrollText = function(self, message) self:set("scrollText", "scrollText", message.value) end,

	---@param self beat.AppearanceService
	---@param message beat.DensityMessage
	density = function(self, message) self:set("density", "density", message.value) end,

	---@param self beat.AppearanceService
	---@param message beat.PictureBlurMessage
	pictureBlur = function(self, message) self:slide("pictureBlur", message.value) end,

	--- The picture behind the window, which is in the folder of the themes already. An empty name is none.
	---@param self beat.AppearanceService
	---@param message beat.ThemePictureMessage
	themePicture = function(self, message)
		self:set("picture", "picture", message.name, true)
		-- One that nothing shows through is not there.
		if message.name ~= "" and self.theme.picture == nil then
			self:set("glass", "glass", 35, true)
			self:set("glassPage", "glassPage", 70, true)
		end
		self:screenChanged()
	end,

	---@param self beat.AppearanceService
	---@param message beat.ThemeFontMessage
	themeFont = function(self, message)
		self:set("fontSize", "fontSize", message.size or 1, true)
		self:set("font", "font", message.name)
	end,

	--- One thing about one part of the app, in a theme a person made.
	---@param self beat.AppearanceService
	---@param message beat.ThemePartMessage
	themePart = function(self, message)
		local file = self.file
		if file == nil or file.plugin ~= nil then return end
		local own = file.parts[message.part] or {}
		own[message.key] = message.value
		file.parts[message.part] = next(own) ~= nil and own or nil
		self:edit(file, { within = message.part, key = message.key, value = message.value or "theme" })
		self:screenChanged()
	end,

	--- What a theme a person made draws a part of the app with, or nothing for as beat does.
	---@param self beat.AppearanceService
	---@param message beat.SkinImageMessage
	skinImage = function(self, message)
		local file = self.file
		if file == nil or file.plugin ~= nil or not theme.isImage(message.name) then return end
		local images = file.images or {}
		images[message.name] = message.value
		file.images = images
		self:edit(file, { key = "images", value = files.writeImages(images), isRaw = true })
		self:screenChanged()
	end,

	--- What is drawn over covers, in a theme a person made.
	---@param self beat.AppearanceService
	---@param message beat.SkinMarkMessage
	skinMark = function(self, message)
		local file = self.file
		if file == nil or file.plugin ~= nil then return end
		local marks = file.marks or {}
		local own = message.value
		marks[message.name] = own ~= nil and next(own) ~= nil and own or nil
		file.marks = marks
		self:edit(file, { key = "marks", value = files.writeMarks(marks), isRaw = true })
		self:screenChanged()
	end,

	--- What is in one part of the window, in a theme a person made.
	---@param self beat.AppearanceService
	---@param message beat.SkinLayoutMessage
	skinLayout = function(self, message)
		local file = self.file
		if file == nil or file.plugin ~= nil then return end
		local kind = widgets.pageOf(message.area)
		if kind ~= nil then
			local pages = file.pages or {}
			pages[kind] = message.value
			file.pages = next(pages) ~= nil and pages or nil
			self:edit(file, { key = "pages", value = widgets.writePages(pages), isRaw = true })
		elseif message.value ~= nil then
			file[message.area] = message.value
			self:edit(file, { key = message.area, value = widgets.write(message.value), isRaw = true })
		end
		self:screenChanged()
	end,

	--- Only a theme a person made has colors to change.
	---@param self beat.AppearanceService
	---@param message beat.ThemeColorMessage
	themeColor = function(self, message)
		local file = self.file
		local made, stops = tone.parse(message.value), theme.isFill(message.token) and gradient.parse(message.value) or nil
		if file == nil or file.plugin ~= nil or made == nil and stops == nil then return end
		file.gradients[message.token] = stops --[[@as beat.GradientStop[] ]]
		if stops ~= nil then
			file.tones[message.token], file.said[message.token] = nil, message.value
		elseif made == nil then
			return
		elseif tone.plain(made) then
			file.palette[message.token] = tone.colour(made, "", "")
			file.tones[message.token], file.said[message.token] = nil, nil
		else
			file.tones[message.token], file.said[message.token] = made, message.value
		end
		self:edit(file, { within = "colors", key = message.token, value = message.value })
		self:screenChanged()
	end,

	--- Any theme a person made can be named, not only the one that is on.
	---@param self beat.AppearanceService
	---@param message beat.ThemeNameMessage
	themeName = function(self, message)
		local file = self:fileFor(message.id)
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

	--- Beat's own skins as they come.
	---@param self beat.AppearanceService
	resetLook = function(self)
		local values, usual = self.settings.values, model.defaults()
		for _, key in ipairs(LOOK) do values[key] = usual[key] end
		self.settings:changed()
		self:screenChanged()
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

--- Has the fonts that widgets of another skin are written in, unless this one has its own by that name.
---@param from beat.ThemeFile
---@param wanted table<string, true?>
function Appearance:takeFonts(from, wanted)
	local file = self.file
	if file == nil or file.plugin ~= nil then return end
	local own, isOther = file.fonts or {}, false
	for name in pairs(wanted) do
		local font = from.fonts?.[name]
		if font ~= nil and own[name] == nil then own[name], isOther = font, true end
	end
	if not isOther then return end
	file.fonts = own
	self:edit(file, { key = "fonts", value = json.encode(own), isRaw = true })
	self:screenChanged()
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
