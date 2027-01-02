-- The equalizer: the ten bands, the shapes they can take and the presets this person saved, and
-- the one place that tells the audio player what they are. It is a service of its own rather than
-- a part of playback because shaping the sound is a deliberate act -- the transport never asks --
-- and because what it remembers is settings that outlive every track. The band and preset numbers
-- are in `bands.lua` beside this file: the service owns the rules, the panel only draws them.
local files = require("beat.files")
local path = require("path")
local bands = require("beat.app.services.equalizer.bands")
local autoeq = require("beat.app.services.equalizer.autoeq")
local Picker = require("beat.app.services.system.picker")
local listen = require("beat.app.services.equalizer.listen")
local threading = require("threading")
local time = require("wonderland").time

--- The messages this service answers, each with the handler that takes it.
---@class beat.EqualizerHandlers
---@field equalizerPreset fun(self: beat.EqualizerService, message: beat.EqualizerPresetMessage)
---@field newEqualizerPreset fun(self: beat.EqualizerService, message: beat.NewEqualizerPresetMessage)
---@field editEqualizerPreset fun(self: beat.EqualizerService, message: beat.EditEqualizerPresetMessage)
---@field equalizerGain fun(self: beat.EqualizerService, message: beat.EqualizerGainMessage)
---@field equalizerPower fun(self: beat.EqualizerService)
---@field equalizerPreamp fun(self: beat.EqualizerService, message: beat.EqualizerPreampMessage)
---@field equalizerImportFile fun(self: beat.EqualizerService, message: beat.ImportEqualizerProfileMessage)
---@field equalizerImportText fun(self: beat.EqualizerService, message: beat.PasteEqualizerProfileMessage)
---@field equalizerClearProfile fun(self: beat.EqualizerService, message: beat.ClearEqualizerProfileMessage)
---@field saveEqualizerPresetRename fun(self: beat.EqualizerService, message: beat.SaveEqualizerPresetRenameMessage)
---@field deleteEqualizerPreset fun(self: beat.EqualizerService, message: beat.DeleteEqualizerPresetMessage)

---@class beat.EqualizerService: beat.Service
---@field on beat.EqualizerHandlers?
---@field frequencies number[]
---@field labels string[]
---@field minimum number
---@field maximum number
---@field preampMinimum number
---@field preampMaximum number
---@field settings beat.SettingsService
---@field playback beat.PlaybackService
---@field toasts beat.ToastsService
---@field emit fun(message: beat.Message)
---@field window fun(): winit.Window?
---@field pick beat.FolderPick? # The profile file dialog, while it is open
---@field bandTable treble.Equalizer.Bands? # What the player was last given, preamp included
---@field curveValues number[]? # The response the panel draws, made with the bands
---@field listening { path: string, handle: threading.Handle }? # The song that is listened to, for the automatic preset
---@field known table<string, number[]> # What that came to, by the song's file
---@field knownCount number
---@field shapedFor string? # The song it is shaped for, or on the way to be
---@field glide { from: number[], to: number[], start: number, at: number }?
---@field presetsCache beat.EqualizerService.PresetsCache? # The panel's list, kept until a saved preset changes
local Equalizer = {}
Equalizer.__index = Equalizer
Equalizer.needs = { "settings", "playback", "toasts", "emit", "window" }

local NOTHING = {} ---@type treble.Equalizer.Bands

-- How many presets the panel's add button will make. A file that already holds more is left alone
-- on load, because refusing them would throw away shapes someone saved deliberately.
local CUSTOM_LIMIT = 8

-- What a loaded file is allowed to hand the panel: the same cap the settings model used to apply.
local LOAD_LIMIT = 32

-- How often a dialog that is still open is asked for its answer. It is a file check, not a frame
-- of work, and the native chooser is on a thread of its own.
local PICK_INTERVAL = 0.25

-- How long the automatic preset takes from the shape of one song to that of the next, and in how many steps.
local GLIDE_SECONDS, GLIDE_STEPS = 1.2, 12
-- How often it is looked whether a song has been listened to, and how many are kept in mind.
local LISTEN_INTERVAL, MOST_KNOWN = 0.05, 500

---@param deps {
--- settings: beat.SettingsService,
--- playback: beat.PlaybackService,
--- toasts: beat.ToastsService,
--- emit: fun(message: beat.Message),
--- window: fun(): winit.Window?,
--- }
---@return beat.EqualizerService
function Equalizer.new(deps)
	local self = setmetatable({
		-- The panel needs the bands it draws; going through one place keeps its sliders and the
		-- player's bands from disagreeing about order or count.
		frequencies = bands.frequencies,
		labels = bands.labels,
		minimum = bands.minimum,
		maximum = bands.maximum,
		preampMinimum = bands.preampMinimum,
		preampMaximum = bands.preampMaximum,
		settings = deps.settings,
		playback = deps.playback,
		toasts = deps.toasts,
		emit = deps.emit,
		window = deps.window,
		pick = nil,
		bandTable = nil,
		curveValues = nil,
		known = {},
		knownCount = 0,
		presetsCache = nil
	}, Equalizer)

	self:load()
	self:apply()

	return self
end

--- What the settings file held is a hint, not a promise: a hand-edited file can hold any gain, a
--- preset that no longer exists under a name, or the same custom name twice. Every gain is held to
--- the range, custom presets that repeat a built-in or each other are dropped, and a preset that is
--- gone falls back to the custom gains that were stored or to Flat -- the same reading the settings
--- model did when it owned these keys. The result is written straight back, so the first save on
--- disk is clean again.
function Equalizer:load()
	local values = self.settings.values
	local preset = type(values.equalizerPreset) == "string" and values.equalizerPreset or "flat"
	local customs = {}
	local used = {}
	for _, builtin in ipairs(bands.presets) do
		used[builtin.name] = true
		used[builtin.id] = true
	end
	if type(values.equalizerCustomPresets) == "table" then
		for _, item in ipairs(values.equalizerCustomPresets) do
			if type(item) == "table" and type(item.name) == "string" and item.name ~= "" and not used[item.name] and #customs < LOAD_LIMIT then
				customs[#customs + 1] = { name = item.name, gains = bands.read(item.gains) }
				used[item.name] = true
			end
		end
	end
	local custom
	for _, entry in ipairs(customs) do
		if preset == entry.name then custom = entry end
	end
	local gains = values.equalizerGains ~= nil and bands.read(values.equalizerGains) or (custom ~= nil and bands.copyGains(
		custom.gains
	)) or bands.presetGains(preset)
	if bands.preset(preset) == nil and custom == nil then
		preset = type(values.equalizerGains) == "table" ? "custom" : "flat"
	end

	if bands.preset(preset) ~= nil then gains = bands.presetGains(preset) end
	values.equalizerPreset = preset
	values.equalizerGains = gains
	values.equalizerCustomPresets = customs
	values.equalizerOff = values.equalizerOff == true or nil
	-- The fader's preamp and the imported profile follow the same rule: read once, held to what the
	-- player can take, and written back so the next save is already clean.
	values.equalizerPreamp = bands.clampPreamp(values.equalizerPreamp)
	values.equalizerProfile = autoeq.sanitize(values.equalizerProfile)
end

--- The bank the audio player is given. Called at start and after every change, so what sounds is
--- always the selection the panel shows: the faders, the imported profile's filters under
--- them and the preamp the two add up to. The curve is made here as well, once per change, because
--- it is the same bank the player is hearing -- a frame only plots it.
function Equalizer:apply()
	local values = self.settings.values
	local bank = bands.combine(values.equalizerGains, values.equalizerPreamp, values.equalizerProfile)
	if values.equalizerPreset == "auto" then
		-- Nobody is there to turn it down for what this brings up.
		local most = 0
		for _, value in ipairs(bands.shape(bands.bands(values.equalizerGains))) do most = math.max(most, value) end
		bank.preamp = math.max(bands.preampFloor, (bank.preamp or 0) - most)
	end
	self.bandTable = bank
	self.curveValues = bands.shape(bank)
	-- Nothing for it to do is nothing it is given.
	local isHeard = values.equalizerOff ~= true and (bank.preamp ~= 0 or #bank > #bands.frequencies)
	for at = 1, values.equalizerOff ~= true and #bands.frequencies or 0 do isHeard = isHeard or assert(bank[at]).gain ~= 0 end
	self.playback.player:setEqualizer(isHeard and bank or NOTHING)
end

-- ────────────────────────────────────────────────────────────────
-- what the panel draws
-- ────────────────────────────────────────────────────────────────

-- Settings has no revision of its own, so the cached list keeps the settings records it was made
-- from: the table, its length and each record's identity say whether a preset was added or removed,
-- and a name or a gain edited in place is copied onto the wrapper before it is handed back. The
-- panel reads this list on every frame, so the check costs comparisons and the rebuild only a
-- changed list.
local NO_CUSTOMS = {}

--- A saved preset's wrapper: the panel's preset plus the record it was made from.
---@class beat.EqualizerCacheEntry: beat.EqualizerPreset
---@field source beat.EqualizerCustomPreset

---@class beat.EqualizerService.PresetsCache
---@field customs table[]
---@field count number
---@field entries beat.EqualizerCacheEntry[] # The saved presets' wrappers, by that order
---@field list beat.EqualizerPreset[]

--- The built-in shapes and the ones this person has saved, in the order the panel draws them.
---@return beat.EqualizerPreset[]
function Equalizer:presets()
	local customs = self.settings.values.equalizerCustomPresets
	if type(customs) ~= "table" then customs = NO_CUSTOMS end
	local count = #customs

	local kept = self.presetsCache
	if kept ~= nil and kept.customs == customs and kept.count == count then
		local entries = kept.entries
		local fresh = true
		for at, source in ipairs(customs) do
			local entry = entries[at]
			if entry == nil or entry.source ~= source then
				fresh = false
				break
			end
			-- A rename or an edit changes the record in place: the wrapper points at what it now
			-- holds rather than making the panel rebuild its list.
			entry.id = source.name
			entry.name = source.name
			entry.gains = source.gains
		end
		if fresh then return kept.list end
	end

	local list = {}
	local builtins = bands.presets
	for at = 1, #builtins do list[#list + 1] = builtins[at] end
	local entries = {}
	for at = 1, count do
		local preset = customs[at]
		local entry = { id = preset.name, name = preset.name, gains = preset.gains, custom = true, source = preset }
		list[#list + 1] = entry
		entries[#entries + 1] = entry
	end
	self.presetsCache = { customs = customs, count = count, entries = entries, list = list }
	return list
end

--- A preset by its id, which for a saved one is its name.
---@param id string?
---@return beat.EqualizerPreset?
function Equalizer:find(id)
	if id == nil then return nil end
	for _, preset in ipairs(self:presets()) do
		if preset.id == id then return preset end
	end
	return nil
end

--- The id of the shape the bands currently are, for the panel to mark it.
---@return string
function Equalizer:selected()
	return self.settings.values.equalizerPreset or "flat"
end

--- Whether what it is set to is heard.
---@return boolean
function Equalizer:isOn() return self.settings.values.equalizerOff ~= true end

---@param isOn boolean
function Equalizer:turn(isOn)
	local values = self.settings.values
	if (values.equalizerOff ~= true) == isOn then return end
	values.equalizerOff = not isOn or nil
	self:apply()
	self.settings:changed()
end

--- The ten gains the panel's faders show.
---@return number[]
function Equalizer:gains()
	return self.settings.values.equalizerGains or {}
end

--- The preamp fader's own value, before the profile's correction is added.
---@return number
function Equalizer:preamp()
	return self.settings.values.equalizerPreamp or 0
end

---@return beat.EqualizerProfile?
function Equalizer:profile()
	return self.settings.values.equalizerProfile
end

--- The response the panel draws, sampled when the bank last changed.
---@return number[]
function Equalizer:curve()
	return self.curveValues or {}
end

--- The bank itself: the fader bands, the profile's filters and the preamp. The panel does not
--- draw it, but a caller asking what the player was told reads it here.
---@return treble.Equalizer.Bands
function Equalizer:bank()
	return self.bandTable or {}
end

-- ────────────────────────────────────────────────────────────────
-- the preamp and the imported profile
-- ────────────────────────────────────────────────────────────────

--- The fader's preamp. It does not change which preset is selected: the profile and the correction
--- are about the level, not the shape, and a preset's gains are still the bands a person chose.
---@param value number?
function Equalizer:setPreamp(value)
	local values = self.settings.values
	values.equalizerPreamp = bands.clampPreamp(value)
	-- Who sets it wants to hear it.
	values.equalizerOff = nil
	self:apply()
	self.settings:changed()
end

--- Stores a parsed profile under the faders and makes it heard. The profile is cleaned once more
--- here rather than trusted: a caller with a table it built itself goes through the same rules a
--- picked file does.
---@param profile beat.ParsedEqualizerProfile?
function Equalizer:store(profile)
	local clean = autoeq.sanitize(profile)
	if clean == nil then
		self.toasts:show("That profile has no bands to import", "error")
		return
	end
	self.settings.values.equalizerProfile, self.settings.values.equalizerOff = clean, nil
	self:apply()
	self.settings:changed()
end

--- Reads a profile the person chose, which can be on any disk, on the file worker; it is applied
--- when the bytes arrive.
---@param file string
function Equalizer:importFile(file)
	files.readAsync(file, function(result) self:importRead(file, result.data) end)
end

--- The bytes of a picked profile file, once the file worker has read them.
---@param file string
---@param text string?
function Equalizer:importRead(file, text)
	if text == nil then
		self.toasts:show("Could not read that profile", "error")
		return
	end
	local profile = autoeq.parse(text)
	if profile == nil then
		self.toasts:show("That file is not an EqualizerAPO profile", "error")
		return
	end

	-- The file name without its extension is the name the chip shows: it is what a person chose in
	-- the dialog and what AutoEq named the model.
	local name = path.basename(file)
	local extension = path.extension(file)
	if extension ~= "" then name = name:sub(1, #name - #extension - 1) end
	name = name:match("^%s*(.-)%s*$")
	profile.name = name ~= "" and name or "Imported profile"
	self:store(profile)
end

---@param text string?
function Equalizer:importText(text)
	if type(text) ~= "string" or text:find("%S") == nil then
		self.toasts:show("The clipboard has no profile text", "error")
		return
	end
	local profile = autoeq.parse(text)
	if profile == nil then
		self.toasts:show("That does not look like an EqualizerAPO profile", "error")
		return
	end
	profile.name = "Pasted profile"
	self:store(profile)
end

--- Opens the system file dialog. The answer is read in `step`, like the folder picker's: on
--- Linux the chooser runs on a worker thread, and on the other platforms the modal call has
--- already returned by the time this function does.
function Equalizer:pickProfile()
	if self.pick ~= nil then return end
	self.pick = Picker.startFile(self.window(), {
		title = "Choose equalizer profile",
		filters = { { name = "EqualizerAPO profile", extensions = { "txt" } } }
	})
end

--- Drops the imported profile, leaving the faders and the fader's preamp as they were.
function Equalizer:clearProfile()
	if self.settings.values.equalizerProfile == nil then return end
	self.settings.values.equalizerProfile = nil
	self:apply()
	self.settings:changed()
end

--- Has a song listened to, unless it was. One at a time.
---@private
---@param path string
function Equalizer:hear(path)
	if self.known[path] ~= nil or self.listening ~= nil then return end
	local ok, handle = pcall(threading.spawn, function() return require("beat.app.services.equalizer.listen").file(path) end)
	if not ok then return self:learn(path, nil) end
	local thread = handle --[[@as threading.Handle]]
	thread:giveFile(path)
	self.listening = { path = path, handle = thread }
end

--- One that can't be listened to is left as it is.
---@private
---@param path string
---@param levels number[]?
function Equalizer:learn(path, levels)
	if self.knownCount >= MOST_KNOWN then self.known, self.knownCount = {}, 0 end
	self.known[path], self.knownCount = levels ~= nil and listen.gains(levels) or bands.presetGains("flat"), self.knownCount + 1
end

--- The automatic preset: shapes the sound for the song that plays, and has the one after it listened to meanwhile.
---@private
---@return boolean? changed
---@return number? busy
function Equalizer:follow()
	local values = self.settings.values
	local listening = self.listening
	if listening ~= nil and listening.handle:done() then
		self.listening = nil
		local ok, levels = pcall(listening.handle.join, listening.handle)
		self:learn(listening.path, ok and type(levels) == "table" and levels --[[@as number[] ]] or nil)
		listening = nil
	end
	local player = self.playback.player
	local track = player:current()
	if values.equalizerPreset ~= "auto" or values.equalizerOff == true or track == nil then
		self.shapedFor, self.glide = nil, nil
		return nil, listening ~= nil and LISTEN_INTERVAL or nil
	end

	local wanted = self.known[track.path]
	if wanted == nil then
		if player:isPlaying() then self:hear(track.path) end
	elseif self.shapedFor ~= track.path then
		self.shapedFor = track.path
		self.glide = { from = bands.sanitize(values.equalizerGains), to = wanted, start = time.now(), at = 0 }
	elseif player:isPlaying() then
		local queue = player.queue
		local following = queue ~= nil and queue:upcomingAt(1) or nil
		if following ~= nil then self:hear(following.path) end
	end

	local glide = self.glide
	if glide == nil then return nil, self.listening ~= nil and LISTEN_INTERVAL or nil end
	local at = math.min(GLIDE_STEPS, math.floor((time.now() - glide.start) / GLIDE_SECONDS * GLIDE_STEPS) + 1)
	if at > glide.at then
		glide.at = at
		local gains = {}
		for band, from in ipairs(glide.from) do gains[band] = from + (assert(glide.to[band]) - from) * at / GLIDE_STEPS end
		values.equalizerGains = gains
		self:apply()
		if at == GLIDE_STEPS then self.glide = nil end
		return true, GLIDE_SECONDS / GLIDE_STEPS
	end
	return nil, GLIDE_SECONDS / GLIDE_STEPS
end

--- Reads the file dialog's answer once it is written. A dialog left open or one this platform does
--- not have reports through the status `poll` gives, the same way a folder pick does.
---@param _now number
---@return boolean? changed
---@return number? busy
function Equalizer:step(_now)
	if self.pick == nil then return self:follow() end
	local chosen, status = Picker.poll(self.pick)
	if chosen ~= nil then
		self.pick = nil
		self:importFile(chosen)
		return true
	elseif status ~= nil then
		self.pick = nil
		if status == "no-picker" then
			self.toasts:show("No system file dialog is available on this machine", "error")
		elseif status == "failed" then
			self.toasts:show("Could not read that file", "error")
		end
		return true
	end
	-- Still open: a file check four times a second, not a frame of work.
	return nil, PICK_INTERVAL
end

-- ────────────────────────────────────────────────────────────────
-- the rules
-- ────────────────────────────────────────────────────────────────

--- The name a new preset gets: "Custom", then "Custom 2" and so on, so a name someone types later
--- is the only way the list can collide.
---@return string
function Equalizer:nextName()
	local used = {}
	for _, preset in ipairs(self:presets()) do used[preset.name] = true end
	local name = "Custom"
	local number = 2
	while used[name] do
		name = "Custom " .. tostring(number)
		number += 1
	end
	return name
end

--- Whether a saved name can become another: the old one does not clash with itself.
---@param oldName string
---@param newName string
---@return boolean
function Equalizer:nameFree(oldName, newName)
	for _, preset in ipairs(self:presets()) do
		if preset.name == newName and preset.name ~= oldName then return false end
	end
	return true
end

--- Choosing a shape replaces the bands with the shape's gains and remembers both. An id that no
--- longer exists -- a saved preset deleted from another window -- changes nothing.
---@param id string?
function Equalizer:select(id)
	local preset = self:find(id)
	if preset == nil then return end
	local values = self.settings.values
	values.equalizerPreset, values.equalizerOff = preset.id, nil
	self.shapedFor, self.glide = nil, nil
	values.equalizerGains = bands.copyGains(preset.gains)
	self:apply()
	self.settings:changed()
end

--- Saving the bands as they are now. The panel stops at eight so its chips keep fitting; an
--- answer rather than a silent no-op, because pressing add and seeing nothing is worse.
function Equalizer:create()
	local values = self.settings.values
	local customs = values.equalizerCustomPresets or {}
	if #customs >= CUSTOM_LIMIT then
		self.toasts:show("That is enough custom presets for now", "error")
		return
	end
	local name = self:nextName()
	local gains = bands.copyGains(values.equalizerGains or {})
	values.equalizerCustomPresets = customs
	customs[#customs + 1] = { name = name, gains = gains }
	values.equalizerPreset = name
	self:apply()
	self.settings:changed()
end

--- A fader. Moving it inside a saved preset edits that preset; moving it from a built-in shape
--- makes a one-off `custom` selection rather than quietly changing the shape everyone has.
---@param band number?
---@param value number?
function Equalizer:setGain(band, value)
	if type(band) ~= "number" or band < 1 or band > #self.frequencies then return end
	local values = self.settings.values
	local gains = bands.sanitize(values.equalizerGains or {})
	gains[band] = bands.clamp(value or 0)
	values.equalizerOff = nil
	local selected = self:find(values.equalizerPreset)
	if selected?.custom then
		for _, preset in ipairs(values.equalizerCustomPresets or {}) do
			if preset.name == selected.id then preset.gains = bands.copyGains(gains) end
		end
	else
		values.equalizerPreset = "custom"
	end
	values.equalizerGains = gains
	self:apply()
	self.settings:changed()
end

--- Renaming a saved preset. The draft is trimmed here because that is what a saved name is; an
--- empty or already used name is refused with the toast the dialog has always shown, rather than
--- a dialog that appears to save and does not.
---@param oldName string
---@param newName string?
---@return boolean
function Equalizer:rename(oldName, newName)
	local wanted = (newName or ""):match("^%s*(.-)%s*$")
	if wanted == "" then
		self.toasts:show("Choose a preset name", "error")
		return false
	end
	if not self:nameFree(oldName, wanted) then
		self.toasts:show("Choose a preset name that is not already used", "error")
		return false
	end
	local values = self.settings.values
	local found
	for _, preset in ipairs(values.equalizerCustomPresets or {}) do
		if preset.name == oldName then found = preset end
	end
	if found == nil then return false end
	found.name = wanted
	if values.equalizerPreset == oldName then values.equalizerPreset = wanted end
	self.settings:changed()
	return true
end

--- Deleting a saved preset. Deleting the selected one falls back to Flat, the shape that is always
--- there, and the player hears that immediately.
---@param name string?
---@return boolean
function Equalizer:delete(name)
	local values = self.settings.values
	---@type number?
	local at
	local customs = values.equalizerCustomPresets or {}
	for index, preset in ipairs(customs) do
		if preset.name == name then
			at = index
			break
		end
	end
	if at == nil then return false end
	table.remove(customs, at)
	if values.equalizerPreset == name then
		values.equalizerPreset = "flat"
		values.equalizerGains = bands.presetGains("flat")
		self:apply()
	end
	self.settings:changed()
	return true
end

-- ────────────────────────────────────────────────────────────────
-- the messages
-- ────────────────────────────────────────────────────────────────

--- Double-clicking a saved preset asks for the dialog that renames or deletes it. A built-in shape
--- has no such dialog: there is nothing about it this person owns.
---@param name string?
function Equalizer:edit(name)
	local preset = self:find(name)
	if preset == nil or not preset.custom then return end
	self.emit({ type = "open", overlay = "equalizer_rename", name = preset.name })
end

--- The rename dialog closes itself when it is cancelled or its backdrop is pressed; a save or a
--- delete that went through closes it from here, because whether the name was good enough to keep
--- is a rule of this service rather than a question the view can answer.
function Equalizer:closeDialog()
	self.emit({ type = "dismiss" })
end

--- The panel's controls and the dialogs they open.
Equalizer.on = {
	--- A preset chip in the panel. An id that no longer exists changes nothing, so the chip for a
	--- preset deleted from another window is harmless.
	---@param self beat.EqualizerService
	---@param message beat.EqualizerPresetMessage
	equalizerPreset = function(self, message) self:select(message.id) end,

	---@param self beat.EqualizerService
	---@param message beat.NewEqualizerPresetMessage
	newEqualizerPreset = function(self, message) self:create() end,

	---@param self beat.EqualizerService
	---@param message beat.EditEqualizerPresetMessage
	editEqualizerPreset = function(self, message) self:edit(message.name) end,

	---@param self beat.EqualizerService
	---@param message beat.EqualizerGainMessage
	equalizerGain = function(self, message) self:setGain(message.band, message.value) end,

	---@param self beat.EqualizerService
	equalizerPower = function(self) self:turn(not self:isOn()) end,

	---@param self beat.EqualizerService
	---@param message beat.EqualizerPreampMessage
	equalizerPreamp = function(self, message) self:setPreamp(message.value) end,

	--- The two ways a profile arrives. A picked file is opened by the system and read on the next
	--- tick; pasted text is already here, so it is parsed at once.
	---@param self beat.EqualizerService
	---@param message beat.ImportEqualizerProfileMessage
	equalizerImportFile = function(self, message) self:pickProfile() end,

	---@param self beat.EqualizerService
	---@param message beat.PasteEqualizerProfileMessage
	equalizerImportText = function(self, message) self:importText(message.text) end,

	---@param self beat.EqualizerService
	---@param message beat.ClearEqualizerProfileMessage
	equalizerClearProfile = function(self, message) self:clearProfile() end,

	--- A refused name leaves the dialog open, so the one that went through closes it from here.
	---@param self beat.EqualizerService
	---@param message beat.SaveEqualizerPresetRenameMessage
	saveEqualizerPresetRename = function(self, message)
		if self:rename(message.name, message.value) then self:closeDialog() end
	end,

	---@param self beat.EqualizerService
	---@param message beat.DeleteEqualizerPresetMessage
	deleteEqualizerPreset = function(self, message)
		if self:delete(message.name) then self:closeDialog() end
	end
}

return Equalizer
