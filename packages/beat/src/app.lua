-- An exit from a trace is given a trace of its own after ten uses by default, and a screen has thousands
-- of exits that a session takes a few dozen times: a third of the traces, and of their memory, went to
-- those. After sixty a walk through the pages ends a megabyte smaller, and a scroll measured over three
-- runs takes no more instructions a frame.
local interp = require("beat.interp")
if jit.opt ~= nil then jit.opt.start("maxtrace=4000", "maxmcode=8192", "loopunroll=6", "hotexit=60") end

-- What the collector lets the heap grow to before it runs again: 120% of what was live, rather than
-- the default 200%. Memory LuaJIT has handed out is kept by the process once it has been, so a
-- heap allowed to double between collections -- while a library loads, while a page of covers and
-- glyphs is first drawn -- is resident memory for the rest of the run. Browsing grew it 11 MiB less
-- at 120, and the frames that collect more often are ones that allocate little to begin with.
collectgarbage("setpause", 120)

local wonderland = require("wonderland")
local ui = require("beat-ui")
local fs = require("fs")

local shell = require("beat.app.shell")
local Registry = require("beat.app.registry")
local Rest = require("beat.app.rest")
local Plugins = require("beat.app.plugins")
local PluginFiles = require("beat.app.plugin_files")
local edition = require("beat.edition")
local metrics = require("beat.app.components.helpers.metrics")
local settingsModel = require("beat.app.services.settings.model")
local ServiceCollection = require("beat.app.service_collection")
local Navigator = require("beat.app.navigator")
local Signal = require("beat.app.signal")
local platform = require("beat.platform")
local windowFrame = require("beat.app.services.system.window_frame")
local Theme = require("beat.app.services.appearance.theme")
local logo = require("beat.app.logo")
local KeyNav = require("beat.app.key_nav")
local stage = require("beat.app.stage")
local skinCursor = require("beat.app.services.appearance.skin_cursor")
local LongText = require("beat.app.services.long_text")
local measure = require("beat.app.components.helpers.measure")

-- Beat's own plugins, by module name under `beat.plugins`. Each registers the services, pages and
-- overlays of one feature; outside plugins are loaded after them, from the config directory's
-- `plugins` folder, or through `opts.plugins` for a caller that supplies them itself.
local BUILT_IN = { "beat_ui", "core", "tasks", "plugins", "library", "collections", "ratings", "playback", "metadata", "musicbrainz", "lastfm", "lyrics", "debug", "keyboard" }
-- It downloads the library it recognises speech with, which iOS runs none of and a store doesn't allow.
if edition.outsidePlugins and not platform.ios then BUILT_IN[#BUILT_IN + 1] = "voice" end
-- There is no room for a Winamp skin on a phone.
if not platform.android and not platform.ios then BUILT_IN[#BUILT_IN + 1] = "winamp" end
-- Only a desktop has a Discord running beside beat that can be told.
if not platform.android and not platform.ios and not platform.web then BUILT_IN[#BUILT_IN + 1] = "discord" end

-- What the window's keys, media keys and tray menu items ask for: by event, the field of it that
-- names the input, and the message each input sends. The tray's playback items are the same
-- messages the player bar sends. A key held with Ctrl is looked up as `ctrl+` and the key when the
-- key alone sends nothing.
local INPUT_MESSAGES = {
	keyPress = {
		field = "key",
		messages = {
			space = { type = "togglePlay" },
			left = { type = "seek", by = -5 },
			right = { type = "seek", by = 5 },
			escape = { type = "escape" },
			back = { type = "systemBack" },
			["/"] = { type = "openSearch" },
			["ctrl+f"] = { type = "openSearch" },
			["ctrl+o"] = { type = "chooseFolder" },
			["ctrl+shift+s"] = { type = "editSkin" },
			-- For a skin that can't be used: beat looks as it does without one.
			["ctrl+shift+d"] = { type = "safeLook" },
			["ctrl+,"] = { type = "navigate", page = { kind = "settings" } }
		}
	},
	mediaKey = {
		field = "action",
		messages = {
			playPause = { type = "togglePlay" },
			play = { type = "play" },
			pause = { type = "pause" },
			stop = { type = "stop" },
			next = { type = "next" },
			previous = { type = "previous" }
		}
	},
	trayMenu = {
		field = "id",
		messages = {
			toggle = { type = "togglePlay" },
			next = { type = "next" },
			previous = { type = "previous" }
		}
	}
}

--- The message a key, media key or tray menu item sends, made fresh: whoever handles it may keep it.
---@param event beat.AppEvent
---@param registry beat.Registry # For the keys of plugins
---@return beat.AnyMessage?
local function inputMessage(event, registry)
	local input = INPUT_MESSAGES[event.name]
	if input == nil then return nil end
	local name = event[input.field]
	local template = input.messages[name]
	local modifiers = event.modifiers
	if template == nil and modifiers ~= nil and modifiers.ctrl then
		local key = tostring(name):lower()
		template = modifiers.shift and input.messages["ctrl+shift+" .. key] or input.messages["ctrl+" .. key]
	end
	if template == nil and event.name == "keyPress" and type(name) == "string" then
		template = registry:keyMessage(name, modifiers ~= nil and modifiers.ctrl == true)
	end
	if template == nil then return nil end

	---@type beat.AnyMessage
	local message = {}
	for field, value in pairs(template) do message[field] = value end
	return message
end

--- The app's services by name, each one made before everything that needs it.
---@class beat.Services
---@field albumAccent beat.AlbumAccentService
---@field artistPictures beat.ArtistPicturesService
---@field backdrop beat.BackdropService
---@field appearance beat.AppearanceService
---@field themeInstall beat.ThemeInstallService
---@field skinScripts beat.SkinScriptsService
---@field skinSounds beat.SkinSoundsService
---@field backup beat.BackupService
---@field skinIcons beat.SkinIconsService
---@field collections beat.CollectionsService
---@field covers beat.CoversService
---@field debug beat.DebugService? # The performance overlay, when its plugin is on
---@field delete beat.DeleteService
---@field equalizer beat.EqualizerService
---@field files beat.FilesService
---@field haptics beat.HapticsService
---@field http beat.HttpService
---@field imagePick beat.ImagePickService
---@field longText beat.LongTextService
---@field skinPreviews beat.SkinPreviewsService
---@field keyboard beat.KeyboardService? # When its plugin is on
---@field lastfm beat.LastfmService
---@field library beat.LibraryService
---@field lyrics beat.LyricsService? # When its plugin is on
---@field media beat.MediaService? # The phone's session and notification, when its plugin is on
---@field metadata beat.MetadataService
---@field motion beat.MotionService
---@field playback beat.PlaybackService
---@field pluginInstall beat.PluginInstallService
---@field ripple beat.RippleService
---@field scan beat.ScanService
---@field scroll beat.ScrollService
---@field search beat.SearchService
---@field settings beat.SettingsService
---@field sidebar beat.SidebarService
---@field storage beat.StorageService
---@field system beat.SystemService
---@field textInput beat.TextInputService
---@field tasks beat.TasksService
---@field toasts beat.ToastsService
---@field tray beat.TrayService
---@field update beat.UpdateService

--- The window calls the app makes that the layout's own window alias does not name: a backend may
--- have them or not, and the app asks for them where it can. Optional fields keep a plain
--- `wonderland.RenderWindow` — a headless stand-in, a test's table — accepted where one is handed
--- to a function that wants these.
--- The window's events as the app reads them. Wonderland hands the whole `winit.Event`; a test
--- writes only the fields the app looks at.
---@alias beat.AppEvent
--- | winit.Event
--- | { name: "windowClose" }
--- | { window: winit.Window, name: "minimize" }
--- | { window: winit.Window, name: "restore" }
--- | { window: winit.Window, name: "trayClick" }
--- | { window: winit.Window, name: "trayMenu", id: string }
--- | { name: "fileDragEnter", x: number?, y: number? }
--- | { name: "fileDragMove", x: number?, y: number? }
--- | { name: "fileDragLeave" }
--- | { name: "fileDrop", paths: string[]? }
--- | { name: "mediaKey", action: string }
--- | { name: "mediaSeek", seconds: number }
--- | { name: "mediaShuffle", shuffle: boolean }
--- | { name: "mediaLoop", loop: "none"|"track"|"all" }
--- | { name: "mousePress" }
--- | { name: "keyPress", key: winit.KeyName, modifiers: winit.KeyModifiers? }

---@interface beat.WindowCalls
---@field setIcon (fun(self: wonderland.RenderWindow, width: number, height: number, rgba: string))?
---@field hasAlpha boolean?
---@field setGlass (fun(self: wonderland.RenderWindow, on: boolean): boolean)?
---@field setDark (fun(self: wonderland.RenderWindow, dark: boolean))?
---@field captureMediaKeys (fun(self: wonderland.RenderWindow): string[])?
---@field setNowPlaying (fun(self: wonderland.RenderWindow, playing: winit.NowPlaying?))? # iOS and Linux: what the system's own player controls show
---@field hide (fun(self: wonderland.RenderWindow))? # Off the screen and the taskbar; the loop and its media keys keep working
---@field show (fun(self: wonderland.RenderWindow))? # Back on screen, restored and in front
---@field setBackHandled (fun(self: wonderland.RenderWindow, handled: boolean))? # Android: the back gesture is the app's, as a keyPress of "back"
---@field setTextInputHandler (fun(self: wonderland.RenderWindow, handler: fun(enabled: boolean): boolean?))? # Android: a program's own editor takes the on-screen keyboard from the window
---@field setTray (fun(self: wonderland.RenderWindow, tray: winit.Tray): boolean?)? # The notification-area icon and its menu; false where there is no place for it
---@field removeTray (fun(self: wonderland.RenderWindow))? # Takes the icon away

---@class beat.App: wonderland.App
---@field window (wonderland.RenderWindow & beat.WindowCalls)?
---@field assets wonderland.Assets?
---@field keyNav beat.KeyNav? # The ring that keys move, and the labels; none without the keyboard plugin
---@field glass boolean? # Whether the window was last asked to be see-through
---@field darkTitle boolean? # And its title bar dark
---@field navigator beat.Navigator # The page showing and the pages back and forward of it
---@field overlays beat.OverlayInstance<beat.OverlayState>[] # Open over the page, the last one on top
---@field leaving beat.OverlayInstance<beat.OverlayState>[] # Closed, and drawn until they have folded away
---@field drawing beat.OverlayInstance<beat.OverlayState>? # The one whose view is being built
---@field held (fun(now: number): boolean)? # What a finger is holding, asked on every tick until it says it was let go of
---@field ticker wonderland.plugin.UI.Ticker?
---@field iconSet boolean
---@field mediaKeysTaken boolean?
---@field backTaken boolean? # The window's back gesture comes to the app rather than closing it
---@field loopHandler winit.EventManager? # What the last event came with: what leaving ends the loop through
---@field fileDrag boolean? # Files are being dragged over the window, until they leave or are dropped
---@field wasHidden boolean? # Whether the last tick saw a window nothing is showing
---@field lastCrash string? # What the last run went down with, until it is read
---@field rest beat.Rest # What is given back once nothing changes
---@field instance beat.Instance? # The claim on the config directory this copy runs under; another launch asks through it for the window
---@field registry beat.Registry # What plugins registered, and what the app asks it for
---@field pluginStates beat.PluginStatus[] # Every plugin the page lists: loaded, off, failed, doesn't fit. Not `plugins`: that is wonderland's own list of its screen plugins, and the window's events are walked down it
---@field services beat.Services # The app's services by name: `app.services.search`
---@field serviceCollection beat.ServiceCollection # What built them; steps, flushes and releases them in order
---@field messages beat.Signal<beat.AnyMessage> # Every message, as it is delivered
---@field settled beat.Signal<nil> # Fired once a message and every message it caused have been delivered
---@field queue beat.AnyMessage[] # Messages waiting their turn
---@field delivering boolean
---@field generation number # Bumped whenever the app is rebuilt, so a tick that restarts mid-step stops
---@field uiContext { window: wonderland.RenderWindow, theme: beat.Theme, assets: wonderland.Assets?, width: number, height: number, contentWidth: number, contentHeight: number, mobile: boolean, focusedId: string?, context: beat.ui.Context }?
local App = wonderland.app("Beat")

-- How long a menu or a dialog takes to come out, and to go: going is quicker, because it is over.
local OVERLAY_OPENS = 0.18
local OVERLAY_CLOSES = 0.14

--- Opens an overlay on top of the others. Its module may refuse -- the album it is for is gone
--- -- and then nothing opens.
---@param name string
---@param params table?
---@return beat.OverlayInstance?
function App:open(name, params)
	local surface = self.registry:overlay(name)
	local state = surface.new(self, params or {})
	if state == nil then return nil end
	---@cast state beat.OverlayState
	---@type beat.OverlayInstance
	local overlay = { name = name, state = state }
	self.overlays[#self.overlays + 1] = overlay
	if surface.leaves then
		local motion = self.services.motion
		local key = "overlay." .. name
		overlay.key = key
		-- One asked for again on its way out comes back from where it had got to.
		if not self:dropLeaving(name) then motion.clock:set(key, 0) end
		motion:reveal(key, 1, surface.opens or OVERLAY_OPENS, surface.ease == "outQuint" and motion.ease.outQuint or motion.ease.outCubic)
		self:wake()
	end
	self:refresh()
	return overlay
end

--- Forgets an overlay that was on its way out, and gives back what it was drawn with.
---@param name string? # Or every one
---@return boolean found
function App:dropLeaving(name)
	local found = false
	for at = #self.leaving, 1, -1 do
		local overlay = assert(self.leaving[at])
		if name == nil or overlay.name == name then
			table.remove(self.leaving, at)
			local surface = self.registry:overlay(overlay.name)
			if surface.gone ~= nil then surface.gone(self, overlay) end
			found = true
		end
	end
	return found
end

--- Drops the overlays that have finished folding away.
---@return boolean dropped
function App:sweepLeaving()
	local values = self.services.motion.clock.values
	local dropped = false
	for at = #self.leaving, 1, -1 do
		local overlay = assert(self.leaving[at])
		local known = values[assert(overlay.key)]
		if known == nil or (known.duration == 0 and known.to == 0) then
			self:dropLeaving(overlay.name)
			dropped = true
		end
	end
	return dropped
end

--- Whether the screen that covers everything is on its way out.
---@return boolean
function App:isScreenLeaving()
	for at = 1, #self.leaving do
		if self.registry:overlay(self.leaving[at].name).fullscreen then return true end
	end
	return false
end

--- Builds an overlay's view, with the overlay said to be the one being drawn: what its panel is made
--- with reads from there how far out it is.
---@param overlay beat.OverlayInstance
---@param window wonderland.RenderWindow
---@return wonderland.Element?
function App:drawOverlay(overlay, window)
	local view = self.registry:overlay(overlay.name).view
	if view == nil then return nil end
	local outer = self.drawing
	self.drawing = overlay
	local element = view(self, overlay, window)
	self.drawing = outer
	return element
end

--- Closes an overlay, or the topmost overlay with a name, and what was opened over it. Its state is
--- closed at once; a panel that folds away is drawn for a moment more.
---@generic S: beat.OverlayState
---@param which beat.OverlayInstance<S>|string
---@param now boolean? # The page under it is going too: only a screen that covers it is seen to leave
function App:close(which, now)
	for at = #self.overlays, 1, -1 do
		local overlay = self.overlays[at]
		if overlay == which or overlay.name == which then
			local motion = self.services.motion
			-- What was opened over a screen goes with it: there is nothing left under it to fold into.
			local covered = self.registry:overlay(overlay.name).fullscreen == true
			local shown = self.window ~= nil and self.window.visible ~= false and not motion.clock.reduce
			for above = #self.overlays, at, -1 do
				local closing = assert(table.remove(self.overlays, above))
				local surface = self.registry:overlay(closing.name)
				if surface.close ~= nil then surface.close(self, closing) end
				local key = closing.key
				if key ~= nil and shown and (closing == overlay or not covered) and (not now or surface.fullscreen) then
					closing.leaving = true
					table.insert(self.leaving, 1, closing)
					motion:reveal(key, 0, surface.closes or OVERLAY_CLOSES, motion.ease.inCubic)
					self:wake()
				elseif surface.gone ~= nil then
					surface.gone(self, closing)
				end
			end
			self:refresh()
			return
		end
	end
end

---@param now boolean?
function App:closeOverlays(now)
	local top = self.overlays[1]
	if top ~= nil then self:close(top, now) end
end

--- The topmost open overlay with a name. A built-in name is looked up in `beat.OverlayStates`, so
--- its own state class comes back; a plugin's namespaced name uses the base state.
---@overload fun(self: beat.App, name: string): beat.OverlayInstance<beat.OverlayState>?
---@generic K: keyof beat.OverlayStates
---@param name K
---@return beat.OverlayInstance<beat.OverlayStates[K]>?
function App:overlay(name)
	for at = #self.overlays, 1, -1 do
		if self.overlays[at].name == name then return self.overlays[at] end
	end
	return nil
end

--- Gives the window the logo as its icon, where the backend can take one. X11 reads it from the
--- `_NET_WM_ICON` property; a backend without `setIcon` leaves the window as it was.
---@param window wonderland.RenderWindow & beat.WindowCalls
function App:setIcon(window)
	if self.iconSet or window.setIcon == nil then return end

	local icon = logo()
	if icon == nil then return end

	window:setIcon(icon.width, icon.height, icon.rgba)
	self.iconSet = true
end

--- Asks for the desktop behind the window when the theme that is on is see-through, and gives it back
--- when it is not. The theme is drawn solid where there is none to be had. The title bar is the system's,
--- and is asked to be as dark or as light as the theme under it.
---@param window wonderland.RenderWindow & beat.WindowCalls
function App:setGlass(window)
	local theme = self.services.appearance.theme
	if self.darkTitle ~= theme.isDark and window.setDark ~= nil then
		self.darkTitle = theme.isDark
		window:setDark(theme.isDark)
	end
	-- A theme with a picture shows that instead.
	local wanted = theme.glass > 0 and theme.picture == nil
	if self.glass == wanted or window.setGlass == nil then return end
	self.glass = wanted
	Theme.seesThrough = window:setGlass(wanted)
	Theme.hasPane = jit.os == "Windows"
end

--- The window calls the media keys answer. Not every backend has them, so they are asked for
--- here rather than declared on the layout's window alias.
---@param window wonderland.RenderWindow & beat.WindowCalls
function App:takeMediaKeys(window)
	if self.mediaKeysTaken or window.captureMediaKeys == nil then return end
	self.mediaKeysTaken = true

	local refused = window:captureMediaKeys()
	if #refused > 0 then
		self:act(
			{
				type = "toast",
				tone = "error",
				text = "Another application is using the media keys: " .. table.concat(refused, ", ")
			}
		)
	end
end

--- A phone's back gesture goes back a page rather than closing the app; see `App:route`'s
--- systemBack, which asks before leaving from the first page.
---@param window wonderland.RenderWindow & beat.WindowCalls
function App:takeBack(window)
	if self.backTaken or window.setBackHandled == nil then return end
	self.backTaken = true
	window:setBackHandled(true)
end

--- Ends the app: the window goes, what its services would have written a moment from now is
--- written, and the loop stops, which on a phone finishes the activity. The player's X, the close
--- button and the tray's Quit all come here.
---
--- The window is taken off the screen first, before the work a close still has to do. The process
--- ends a few milliseconds after the loop does, but it writes files and shuts its Lua state down
--- first, and a window left up for that reads as an app that did not close. Destroying it is the
--- process ending; a backend that cannot take a window away leaves it to that.
function App:leave()
	local window = self.window
	if window ~= nil and window.hide ~= nil then window:hide() end
	self.serviceCollection:callEach("flush")
	if self.loopHandler ~= nil then self.loopHandler:exit() end
end

--- Plugins are part of the app from its first frame, so applying a switch means building the app
--- again in this process: every service is closed and made again, the plugin files are read
--- again, and the window stays where it is. What the old services already had and the switch
--- cannot change -- the library, its tags and the queue -- is handed to the new ones rather than
--- read back from disk. The ticker is kept when it is the one for this window: its callback reads
--- `self.tick`, so it follows the new app, and replacing it while it is the ticker wonderland is
--- running would make wonderland's ticker walk drop the replacement along with the cancelled one.
---
--- A restored backup has replaced the files those services were read from: `fresh` builds the app
--- from the files alone, as a launch would, and what the old services still hold in memory is
--- discarded rather than written over what was restored.
---@param fresh boolean?
function App:restart(fresh)
	local window = self.window
	if fresh then
		self.serviceCollection:callEach("discard")
		self:init({})
		self.window = window
		self:refresh()
		return
	end
	self.serviceCollection:callEach("flush")
	local library = self.services.library
	local current = library.current
	local scan = self.services.scan
	local scanning = scan ~= nil and (scan.job ~= nil or scan.addJob ~= nil)
	local reused = nil
	if current ~= nil and not library:isLoading() and not scanning then
		reused = { current = current, outdated = library.outdated }
	end
	local playback = self.services.playback
	---@type beat.RestartSession?
	local session = nil
	if reused ~= nil and playback ~= nil and playback.player.queue ~= nil then
		session = { queue = playback.player.queue, seconds = playback.player:position() }
	end
	self:init({
		library = reused,
		taxonomy = self.services.collections.taxonomy,
		session = session
	})
	self.window = window
	self:refresh()
end

---@param opts { scan: boolean?, plugins: table[]?, library: { current: beat.Library, outdated: string[]? }?, taxonomy: beat.Taxonomy?, session: beat.RestartSession? }?
function App:init(opts)
	opts = opts or {}
	self.generation = (self.generation or 0) + 1
	if self.serviceCollection ~= nil then self.serviceCollection:callEach("close") end
	-- The plugin modules from the old build belong to the files that provided them: release them
	-- before the folder's bundles run again so a reinstalled bundle is not refused as a clash
	-- with its own old copy, and the old code cannot keep running in its place.
	PluginFiles.release()
	self.queue = {}
	self.delivering = false
	self.uiContext = nil
	self.fileDrag = nil
	self.wasHidden = nil
	self.rest = Rest.new()
	self.messages = Signal.new()
	self.settled = Signal.new()
	self.registry = Registry.new(self)
	-- Read once, before any service exists, because what is switched off decides which plugin
	-- files are only listed rather than loaded. The same values are handed to the settings
	-- service below, so a switch and the app never disagree about what is on.
	local settingsValues = settingsModel.load()
	local outside
	if opts.plugins ~= nil then
		-- A caller -- a test, the throwaway launcher -- supplied the plugins itself; the folder is
		-- not read, and what the folder's switches say does not apply to them.
		outside = {}
		for _, module in ipairs(opts.plugins) do
			outside[#outside + 1] = { module = module, source = "given to the app" }
		end
	else
		-- A store build runs only what came with it, whatever the folder holds.
		outside = edition.outsidePlugins and PluginFiles.found(nil, settingsValues.disabledPlugins) or {}
	end
	local _, entries = Plugins.load(self.registry, BUILT_IN, outside)
	self.pluginStates = entries
	local collection = ServiceCollection.new()
	---@type table<string, beat.Service>
	local modules = self.registry:serviceModules()
	for name, module in pairs(modules) do collection:add(name, module) end
	-- What services are given besides each other. `emit` sends a message the way a click does;
	-- it is delivered after the one being handled. `pointer` is where the pointer is in the window,
	-- and `window` is the one a native dialog is shown over: the two pieces of the shell a service
	-- has to ask about rather than own.
	---@param message unknown
	local function emit(message) self:act(message) end
	collection:provide("emit", emit)
	collection:provide("messages", self.messages)
	collection:provide("settled", self.settled)
	collection:provide("options", opts)
	collection:provide("registry", self.registry)
	collection:provide("settingsValues", settingsValues)
	-- The app itself, for the one service that replaces the running program and must hand it the
	-- whole app rather than a piece of the screen.
	collection:provide("app", self)
	collection:provide("window", || -> self.window)
	collection:provide("pointer", function()
		if self.window == nil or self.layoutPlugin == nil then return nil end
		if self.layoutPlugin.pointer ~= nil then return self.layoutPlugin:pointer(self.window) end
		-- Older wonderland releases keep the pointer on the layout context itself.
		local contexts = self.layoutPlugin.contexts
		local context = contexts?.[self.window]
		return context?.pointer
	end)
	collection:build()
	self.serviceCollection = collection
	-- The plugin system's boundary: the registry builds services by the names it was given, and
	-- `beat.Services` is what those names mean to the rest of the app. An outside plugin's service
	-- is there under its own name, and one whose plugin is off is not there at all.
	self.services = collection.byName --[[@as beat.Services]]
	-- From here a plugin that fails can say so in the window rather than only in the log.
	self.registry:attach(self.services)
	if self.lastCrash ~= nil and self.generation == 1 then
		self.services.toasts:show("beat crashed last time", "error", { type = "open", overlay = "crash" })
	end

	local values = self.services.settings.values

	-- A phone keeps its music in one shared folder, and has no folder dialog to pick another from:
	-- the first launch reads that folder rather than asking.
	-- iOS moves the app's folders when it updates the app, so there the saved path is replaced too.
	local defaultFolder = platform.defaultMusicFolder()
	if defaultFolder ~= nil and (values.root == nil or (platform.ios and values.root ~= defaultFolder)) then
		values.root = defaultFolder
		self.services.settings:save()
	end

	self.services.albumAccent:resume()

	self.overlays, self.leaving, self.held = {}, {}, nil
	self.navigator = Navigator.new(self)
	local keyboard = self.services.keyboard
	self.keyNav = keyboard ~= nil and KeyNav.new(self, keyboard) or nil

	-- Until the cache from the last scan is in, the scan and the session wait rather than treating
	-- the empty library as a library without songs.
	local libraryService = self.services.library
	if libraryService:isLoading() then
		libraryService.loaded:connect(function() self.services.scan:resume() end)
	else
		self.services.scan:resume()
	end

	-- Reuse the ticker when it belongs to the same screen: a restart can happen inside its own
	-- tick (installing a plugin from an http callback), and wonderland's ticker walk would prune a
	-- replacement added during that walk along with the cancelled old one, leaving no ticks at all.
	local existing = self.ticker
	if existing ~= nil and not existing.cancelled and existing.ui == self.uiPlugin then
		existing.due = 0
	else
		if existing ~= nil and not existing.cancelled then existing.cancel() end
		self.ticker = self:onTick(|now, window| -> self:tick(now, window))
	end
end

function App:refresh()
	local window = self.window
	-- A hidden window draws nothing; the show edge presents the view from the current state.
	if window ~= nil and window.visible ~= false then self:present(window) end
end

--- Asks for a frame of the screen the app already built, without building it again: wonderland
--- walks the tree the last view made and draws it, and nothing is measured or solved. It is what
--- the things an element draws itself are updated by -- a spectrum, a playhead, a row's playing
--- mark -- because what those draw reads the app's state when the frame is drawn rather than when
--- the view was built, which is why they can move without a view.
---
--- Only worth asking for when nothing laid out changed: a service says so with the third value of
--- its `step`, and `App:tick` asks through here for what is left once every one of them has been
--- stepped.
---@param window wonderland.RenderWindow
function App:repaint(window)
	local plugin = self.layoutPlugin
	local ctx = plugin ~= nil ? (plugin.contexts[window]) : nil
	if ctx == nil then return end

	-- What the frame is for, and the only two things a repaint is: the walk that runs the draws,
	-- which `UI:frame` makes when `mustDraw` is set and the screen is not owed a view, and the
	-- loop, which is what sends the frame.
	ctx.mustDraw = true
	window.shouldRedraw = true
end

--- The UI context a component reads: the live theme, the window's box, the page's content box,
--- the phone breakpoint and where keyboard focus is. It is cached per window and input, so every
--- component in a frame shares one table rather than making its own.
---
--- This is the only beat API a plugin needs in order to draw with beat-ui:
--- `require("beat-ui").button(app:ui(window), props)`.
---@param window { width: number, height: number } # The window the frame is drawn for
---@return beat.ui.Context
function App:ui(window)
	local theme = self.services.appearance.theme
	local width, height = window.width, window.height
	local mobile = metrics.mobile(self, width)
	local contentWidth = metrics.contentWidth(self, width)
	-- Depends on whether something is playing (the player bar), so it is part of the cache key.
	local contentHeight = metrics.viewportHeight(self, width, height)
	local focusedId = nil
	if self.layoutPlugin ~= nil and self.layoutPlugin.getFocusedId ~= nil then
		focusedId = self.layoutPlugin:getFocusedId(window --[[@as wonderland.RenderWindow]])
	end

	local cached = self.uiContext
	if
		cached ~= nil
		and cached.window == window
		and cached.theme == theme
		and cached.assets == self.assets
		and cached.width == width
		and cached.height == height
		and cached.contentWidth == contentWidth
		and cached.contentHeight == contentHeight
		and cached.mobile == mobile
		and cached.focusedId == focusedId
	then
		return cached.context
	end

	local context = ui.Context.new({
		theme = theme,
		assets = self.assets,
		width = width,
		height = height,
		contentWidth = contentWidth,
		contentHeight = contentHeight,
		mobile = mobile,
		focusedId = focusedId,
		measure = |value, style| -> measure.width(self, value, style),
		line = |value, style, width| -> LongText.view(self, value, style, width)
	} --[[@as beat.ui.ContextValues]])
	self.uiContext = {
		window = window,
		theme = theme,
		assets = self.assets,
		width = width,
		height = height,
		contentWidth = contentWidth,
		contentHeight = contentHeight,
		mobile = mobile,
		focusedId = focusedId,
		context = context
	}
	return context
end

--- Put the caret in a dialog's field as soon as it opens, so typing is the next thing that
--- happens rather than a click into the field first.
---@param name string?
---@param at number? # Where the caret starts, at the end of a value that was already typed
function App:focusField(name, at)
	if self.layoutPlugin ~= nil and self.window ~= nil then
		self.layoutPlugin:setFocus(self.window, name)
		if name ~= nil and at ~= nil then
			self.layoutPlugin:setCaret(self.window, 0, at)
		end
	end
end

--- A ticker asleep for the idle interval still has a frame to show when something starts
--- moving: a page slide, a toast, a theme fade. Wake it now rather than waiting for the next
--- idle tick, which is later than the animation itself.
function App:wake()
	if self.ticker ~= nil then self.ticker.due = 0 end
end

-- ────────────────────────────────────────────────────────────────
-- messages
-- ────────────────────────────────────────────────────────────────

--- Every message goes through here: clicks, what the window's events turn into, and what services
--- emit. A message that causes messages waits its turn, so nothing is handled halfway through
--- something else.
--- Whether a value is a message: a table that names its kind.
---@param message unknown
---@return message is beat.AnyMessage
local function isMessage(message)
	return type(message) == "table" and message.type ~= nil
end

---@param message unknown
function App:act(message)
	if not isMessage(message) then return end
	self.queue[#self.queue + 1] = message
	if self.delivering then return end

	self.delivering = true
	local delivered = 0
	while #self.queue > 0 do
		delivered += 1
		if delivered > 64 then
			local stuck = self.queue[1]
			local reason = "?"
			if stuck ~= nil then reason = tostring(stuck.type) end
			self.queue = {}
			self.delivering = false
			error("messages kept causing messages: " .. reason)
		end
		local next = assert(table.remove(self.queue, 1))
		self.messages:fire(next)
		self:deliver(next)
	end
	self.delivering = false

	-- Whatever the message changed is worth a frame now rather than one at the idle interval,
	-- which is longer than the animations it starts.
	self:wake()
	self.settled:fire(nil)
end

-- The panel each of these buttons opens. One that is open takes the message itself, and closes.
---@type table<string, string?>
local PANELS = { toggleQueue = "queue", toggleMore = "more", toggleEqualizer = "equalizer", toggleVolume = "volume" }

--- Whether a message is one of the router's own kinds. The router's union is exhaustive: a
--- new kind added there is reported by the `never` helper in `App:route` until it is handled.
---@param message beat.AnyMessage
---@return message is beat.RouteMessage
local function isRouteMessage(message)
	local kind = message.type
	return kind == "navigate"
		or PANELS[kind] ~= nil
		or kind == "windowAction"
		or kind == "back"
		or kind == "escape"
		or kind == "leave"
		or kind == "systemBack"
		or kind == "forward"
		or kind == "reset"
		or kind == "open"
		or kind == "focus"
		or kind == "restartApp"
end

---@param value never
local function unhandledRoute(value)
	error("unhandled route message: " .. tostring(value), 0)
end

--- Hands a message to whatever it is for: the overlays from the top down, then the page, then the
--- one service that answers its type, then the router. A light overlay a message passes over is
--- closed by it -- a menu goes away when anything else is pressed -- and a dialog stays. `keep` is
--- a press on an overlay's own panel, which does nothing; `dismiss` is a press beside it, which
--- closes the top one. A local function rather than a method: `dispatch` is wonderland's, and it
--- is what turns the window's events into messages.
---@param app beat.App
---@param message beat.AnyMessage
local function deliverTo(app, message)
	if message.type == "keep" then return end
	if message.type == "dismiss" or ((message.type == "escape" or message.type == "systemBack") and #app.overlays > 0) then
		local top = app.overlays[#app.overlays]
		if top ~= nil then app:close(top) end
		return
	end

	local at = #app.overlays
	while at >= 1 do
		local overlay = app.overlays[at]
		if overlay == nil then break end
		local surface = app.registry:overlay(overlay.name)
		if surface.update ~= nil and surface.update(app, overlay, message) then return end
		if surface.light and app.overlays[at] == overlay then app:close(overlay) end
		at = math.min(at - 1, #app.overlays)
	end

	local page = app.navigator.page
	local surface = app.registry:page(page.kind)
	if surface.update ~= nil and surface.update(app, page, message) then return end

	if app.serviceCollection:handle(message) then
		app:refresh()
		return
	end

	if isRouteMessage(message) then app:route(message) end
end

--- Takes a message through the interceptors that asked to see its type, then hands it to whatever
--- it is for, then tells the listeners that it has been delivered. An interceptor that does not
--- call `continue` stops the message before it reaches anything.
---@param message beat.AnyMessage
function App:deliver(message)
	local proceed, current = self.registry:intercept(message, self)
	if not proceed then return end
	deliverTo(self, current)
	self.registry:notify(current, self)
end

--- The router's own messages: where the app is, not what it is about.
---   navigate  { page = route, keepFocus? }  go to a page
---   back, forward                           through the history
---   reset     { page = route }              go to a page and forget how the app got anywhere
---   open      { overlay = name, ... }        open an overlay with the rest of the message
---   focus     { field = name, at? }         give a named field the keyboard
---   escape                                  nothing was open and the page did not want it: back
---   systemBack                              the phone's back gesture: back, or ask to leave from the first page
---   leave                                   go, as the player's X and the close button do
---   restartApp                              build the app again in this process, applying plugin switches
---@param message beat.RouteMessage
function App:route(message)
	local navigator = self.navigator
	if message.type == "windowAction" then
		local window = self.window
		if window ~= nil then
			windowFrame.act(window, message.action, message.edge, wonderland.time.now())
			-- What let go of it is the desktop, so nothing says that it is let go of.
			local pointer = self.layoutPlugin ~= nil and message.action == "drag" and self.layoutPlugin:pointer(window) or nil
			if pointer ~= nil then pointer.pressed = false end
		end
	elseif message.type == "navigate" then
		navigator:go(message.page, message.keepFocus == true)
	elseif message.type == "restartApp" then
		self:restart()
	elseif message.type == "back" or message.type == "escape" then
		navigator:back()
	elseif message.type == "leave" then
		self:leave()
	elseif message.type == "systemBack" then
		if #navigator.history > 0 then
			navigator:back()
		else
			self:open("confirm_leave")
		end
	elseif message.type == "forward" then
		navigator:forward()
	elseif message.type == "reset" then
		navigator:reset(message.page)
	elseif PANELS[message.type] ~= nil then
		-- All but the equalizer are parts of the full player, and drawn by it.
		local panel = assert(PANELS[message.type])
		if panel ~= "equalizer" and self:overlay("now_playing") == nil then self:open("now_playing") end
		self:open(panel)
	elseif message.type == "open" then
		self:open(message.overlay, message)
	elseif message.type == "focus" then
		self:focusField(message.field, message.at)
	else
		unhandledRoute(message)
	end
end

---@class beat.Failure
---@field trace string # The error, and where it was raised
---@field file string? # The plugin file whose code was running

--- Looks at an error where it was raised, while the code that raised it is still on the stack.
---@param err unknown
---@return beat.Failure
local function examine(err)
	local file
	local level = 2
	local info = debug.getinfo(level, "S")
	while info ~= nil and file == nil do
		file = PluginFiles.ownerOf(info.source)
		level += 1
		info = debug.getinfo(level, "S")
	end
	return { trace = debug.traceback(tostring(err), 2), file = file }
end

--- Goes on after an error in a plugin's code: the plugin is switched off, what was being delivered
--- or drawn is dropped, and the screen is built again without it. Any other error is the app's own
--- and ends it as before.
---@param app beat.App
---@param failure beat.Failure
local function recover(app, failure)
	local plugin = failure.file ~= nil and app.registry:pluginOf(failure.file) or nil
	if plugin == nil then error(failure.trace, 0) end
	app.registry:disable(plugin, failure.trace)
	app.queue, app.delivering = {}, false
	app.drawing, app.uiContext = nil, nil
	app:refresh()
	app:wake()
end

-- A plugin's pages and services are guarded where they are called. What they leave behind is not: a
-- click handler, a canvas's draw, a callback given to a service. All of those run from an event, so
-- the loop's two calls into the app are where such an error is caught.
local dispatch, handle = App.dispatch, App.handle

--- The keys that go around a field come before the field does.
---@param self beat.App
---@param event winit.Event
---@param handler winit.EventManager
---@return beat.AnyMessage?
local function dispatchKeys(self, event, handler)
	local keyNav = self.keyNav
	if keyNav ~= nil then
		if event.name == "keyPress" then
			if stage.key(self, event, self.window) then
				self:refresh()
				handler:setMode("wait")
				return nil
			end
			if keyNav:before(event) then
				handler:setMode("wait")
				return nil
			end
		elseif event.name == "mousePress" then
			keyNav:pressed()
		end
	end
	local name, window, scripts = event.name, self.window, self.services?.skinScripts
	if (name == "mouseMove" or name == "mousePress" or name == "mouseRelease") and window ~= nil and scripts ~= nil and next(scripts.known) ~= nil and scripts:isWatching() then self:repaint(window) end
	if name == "focusOut" or name == "mouseLeave" then skinCursor.show() end
	local message = dispatch(self, event, handler)
	if message == nil then stage.event(self, event, window) end
	if name == "mouseMove" then
		skinCursor.moved(wonderland.time.now())
		if self.services?.skinSounds ~= nil then self.services.skinSounds:moved() end
	end
	return message
end

---@param event winit.Event
---@param handler winit.EventManager
---@return beat.AnyMessage?
function App:dispatch(event, handler)
	local ok, message = xpcall(dispatchKeys, examine, self, event, handler)
	if ok then return message end
	recover(self, message --[[@as beat.Failure]])
	return nil
end

---@param message beat.AnyMessage
---@param window winit.Window?
---@return wonderland.Task?
function App:handle(message, window)
	local ok, task = xpcall(handle, examine, self, message, window)
	if ok then return task end
	recover(self, task --[[@as beat.Failure]])
	return nil
end

---@param message unknown
---@param _window winit.Window?
function App:update(message, _window)
	-- Only what the screen sent: a message a service emitted is the app talking to itself, and a
	-- track starting or a scan reporting should not buzz the phone. The haptics service decides
	-- which of these messages came from a press.
	if self.services ~= nil then self.services.haptics:message(message) end
	if self.services?.skinSounds ~= nil then self.services.skinSounds:message(message --[[@as beat.AnyMessage]]) end
	self:act(message)
end

--- Files dragged over the window, or no longer: the shell draws what the page would do with them.
---@param app beat.App
---@param dragging true?
local function setFileDrag(app, dragging)
	if app.fileDrag == dragging then return end
	app.fileDrag = dragging
	app:refresh()
end

--- Files dropped on the window. Skins are added, as files or as the folder of one, the songs of any other folder can be
--- copied to the music folder, and a backup is offered for restoring. Anything else is the page's to take.
---@param app beat.App
---@param paths string[]
local function dropFiles(app, paths)
	local hasSkin, music = false, {} ---@type boolean, string[]
	for _, path in ipairs(paths) do
		if fs.isdir(path) then
			if fs.isfile(path .. "/skin.json") then
				app:act({ type = "themeImport", path = path })
				hasSkin = true
			else
				music[#music + 1] = path
			end
		elseif fs.isfile(path) and app.services.themeInstall:isSkinFile(path) then
			-- Both are a zip. One that is neither is for the backup service to say so.
			if path:sub(-4):lower() == ".zip" and not require("beat.app.services.appearance.skin_archive").isSkin(path) then
				app:act({ type = "backupOpen", path = path })
				return
			end
			app:act({ type = "themeImport", path = path })
			hasSkin = true
		end
	end
	if #music > 0 then app:act({ type = "copyMusic", folders = music }) end
	if hasSkin or #music > 0 then return end
	local page = app.navigator.page
	local surface = app.registry:page(page.kind)
	if surface.drop ~= nil and surface.drop(app, page, paths) then return end
	app:act({ type = "toast", text = "Drop a folder of music, or a skin", tone = "error" })
end

-- How far in from the edges of a window without the desktop's it is made larger, and from its corners.
local EDGE, CORNER = 6, 18
local dispatch = App.dispatch

---@param event winit.Event
---@param handler winit.EventManager
---@return beat.AnyMessage?
function App:dispatch(event, handler)
	if windowFrame.isHidden then
		local was = windowFrame.edge
		local theme = self.services.appearance.theme
		if windowFrame.take(event --[[@as { name: string, window: table?, x: number?, y: number?, button: number? }]], theme:px(EDGE), theme:px(CORNER)) then return nil end
		if was ~= nil then
			-- It has the plain pointer now, whatever was there before.
			local window = (event --[[@as { window: winit.Window? }]]).window
			local ctx = self.layoutPlugin ~= nil and window ~= nil and self.layoutPlugin.contexts[window] or nil
			if ctx ~= nil then ctx.pointing = nil end
		end
	end
	return dispatch(self, event, handler)
end

--- What the window's own events mean to the app, as messages: the app decides nothing here.
--- A test writes only the fields the app reads, so the parameter is the wider `beat.AppEvent`.
---@param event beat.AppEvent
---@param handler winit.EventManager?
function App:event(event, handler)
	-- What leaving is asked of: the loop, which ends, and the activity with it.
	self.loopHandler = handler
	local name = event.name
	local window = event.window or self.window

	if name == "windowClose" or (name == "trayMenu" and event.id == "quit") then
		-- The app goes with the window, the tray's Quit the same way the close button does.
		self:leave()
	elseif name == "minimize" then
		-- What the services would have written on close is written now: the process may be
		-- killed while the window sits in the tray.
		if window ~= nil and self.services.tray:minimize(window) then
			self.window = window
			self.serviceCollection:callEach("flush")
		end
	elseif name == "trayClick" or (name == "trayMenu" and event.id == "show") then
		if window ~= nil then self.services.tray:show(window) end
	elseif name == "fileDragEnter" then
		setFileDrag(self, true)
	elseif name == "fileDragLeave" then
		setFileDrag(self, nil)
	elseif name == "fileDrop" then
		setFileDrag(self, nil)
		dropFiles(self, event.paths or {})
	elseif name == "focusIn" or name == "mousePress" then
		-- Back in front of the user: a field that still has the focus is one the keyboard was
		-- taken from while the app was away.
		local textInput = self.services ~= nil and self.services.textInput or nil
		if textInput ~= nil and textInput.tap ~= nil then textInput:tap() end
		if name == "mousePress" then
			-- A press on the search field changes layout focus without producing a message. The
			-- focus ring is drawn from that state, so ask for the frame that shows it, and wake the
			-- ticker so the search service sees the focus and builds its index while the field
			-- waits.
			self:refresh()
			self:wake()
		end
	elseif name == "mediaSeek" then
		self:act({ type = "seek", seconds = event.seconds })
	elseif name == "mediaShuffle" then
		-- One that keeps albums together is a shuffle too, and is not swapped for a plain one.
		local queue = self.services.playback.player.queue
		if queue ~= nil and queue.shuffle ~= event.shuffle then
			self:act({ type = "shuffleMode", mode = event.shuffle and "tracks" or "off" })
		end
	elseif name == "mediaLoop" then
		self:act({ type = "repeat", mode = event.loop == "track" and "one" or event.loop == "all" and "all" or "off" })
	else
		local top, message = self.overlays[#self.overlays], nil ---@type beat.OverlayInstance?, beat.AnyMessage?
		if event.name == "keyPress" and top ~= nil then
			local press = self.registry:overlay(top.name).key
			if press ~= nil then message = press(self, top, event.key, event.modifiers) end
		end
		local keyNav = self.keyNav
		if message == nil and keyNav ~= nil and event.name == "keyPress" and keyNav:key(event) then return nil end
		message = message or inputMessage(event, self.registry)
		if message ~= nil then self:act(message) end
		if name == "keyPress" then self:refresh() end
	end
	return nil
end

-- ────────────────────────────────────────────────────────────────
-- the ticker
-- ────────────────────────────────────────────────────────────────

-- How long the ticker sleeps: a service's `step` returns its next wake-up as the second value.
-- `true` means the display's rate, a positive number asks for a tick that many seconds away, and
-- false or nil asks for nothing. The smallest request wins. The display's rate is asked as half a
-- frame of the window's display: the frame after a tick waits for the display to hand it an image
-- and calls the ticker once it has one (see wonderland's `UI:frame`), so ticks land one a refresh,
-- each just after the wait. A whole frame from a tick that came a little late lands every tick a
-- little after the refresh it was for and loses a refresh every few; a fixed sixtieth of a second
-- moved a scroll on a 144 Hz screen on two frames out of five. Nothing is drawn while the window is
-- hidden, so a hidden tick is at least a second apart, and with no request at all the ticker sleeps
-- a second.
local FRAME_TICK = 1 / 60
local HIDDEN_TICK = 1
local IDLE_TICK = 1

---@param now number
---@param window wonderland.RenderWindow
---@return number
function App:tick(now, window)
	interp.release()
	self.window = window
	if self.instance ~= nil and self.instance:poll() then
		---@cast window wonderland.RenderWindow & beat.WindowCalls
		self.services.tray:bringForward(window)
	end
	local hidden = window.visible == false
	self.services.playback.player:setBackground(hidden)

	-- The edge between shown and hidden. A hidden window draws nothing, so its covers are kept
	-- for a while rather than given back on the first tick: an unminimize or an app switch is
	-- usually short, and a cover given back is a decode to wait for when the window shows again.
	-- Only a window hidden past its battery profile's release delay gives its textures back (see
	-- `Covers:step`), and the session is written once on the way out (the process may be killed
	-- while hidden).
	local becameHidden = hidden and self.wasHidden ~= true
	local becameVisible = not hidden and self.wasHidden == true
	self.wasHidden = hidden

	local covers = self.services.covers
	local coversReleased = false
	if becameHidden then
		covers:hidden(now)
	elseif becameVisible then
		-- Back on screen: the meter must move from the frame the tap feeds again rather than
		-- wait for the staging delay, and a hide long enough to give the pictures back leaves a
		-- screen that has to ask for the ones it shows again.
		self.services.playback:resume(now)
		coversReleased = covers:shown()
		self:wake()
	end

	local changed, repaint = false, false
	local want = math.huge
	-- A service whose work is needed promptly while the window is hidden -- the media session's
	-- focus and transport commands while a track plays -- asks with a fourth return value. That
	-- wake-up is not clamped to the slow hidden tick; nothing else's is.
	local hiddenWant = math.huge
	-- Each service does what it does on its own -- a scan coming in, a toast fading -- in the
	-- order they were made, so a service steps after everything it depends on. `changed` is what
	-- the view has to be built again for, and `repaint` what only what a canvas draws moved: a
	-- track that is playing is a playhead and a spectrum, which a repaint of the screen already
	-- built shows without the view and the solve a rebuild would cost on every frame of it.
	local services = self.serviceCollection.order
	if not services then
		return IDLE_TICK
	end

	local generation = self.generation
	for at = 1, #services do
		local service = services[at]
		if service.step ~= nil then
			local stepChanged, stepBusy, stepRepaint, stepHidden = service:step(now)
			-- A service may rebuild the app from its step (installing a plugin does): the rest of
			-- this tick belongs to services that were just closed.
			if self.generation ~= generation then return FRAME_TICK end
			if stepChanged then
				changed = true
			elseif stepRepaint then
				repaint = true
			end
			if stepBusy == true then
				want = 0
			elseif type(stepBusy) == "number" and stepBusy > 0 then
				want = math.min(want, stepBusy)
			end
			if type(stepHidden) == "number" and stepHidden > 0 then
				hiddenWant = math.min(hiddenWant, stepHidden)
			end
		end
	end

	if #self.leaving > 0 and self:sweepLeaving() then changed = true end
	if platform.isTurning(now) then changed = true end
	local keyNav = self.keyNav
	if keyNav ~= nil and keyNav.awaited ~= nil and keyNav:settle(changed or self.services.scroll.animating) then changed = true end
	local held = self.held
	if held ~= nil then
		if not held(now) then self.held = nil end
		want = 0
	end

	if coversReleased then
		-- The hidden stretch gave the pictures back: the screen asks for the ones it shows
		-- again now, so the decode starts on this frame rather than at the next change a page
		-- makes. The frame that comes after this tick draws the screen built here.
		local layout = self.layoutPlugin
		if layout ~= nil then layout:refreshView(window) end
	end
	-- A hidden window draws nothing: no view rebuild and no repaint while it is away. Real state
	-- changes still set `changed`, and the show edge presents the frame from the current state, so
	-- the first visible frame is right without working on frames nobody sees.
	if not hidden then
		if changed or becameVisible then
			self:present(window)
		elseif repaint then
			self:repaint(window)
		end
	end
	if becameHidden then
		self.services.playback:flush()
	end
	self.rest:step(now, changed or becameVisible, hidden, self.renderPlugin)

	-- A hidden window -- an app sent to the background, a phone with its screen off -- shows no
	-- frame, so a track playing is no reason to come back at the display's rate: the audio thread
	-- plays the queue through on its own, and what the services still do there (a track ending, a
	-- scrobble, the session saved) is in no hurry. Stepping them sixty times a second is what made
	-- music playing in the background cost a phone most of its battery.
	if hidden then
		if hiddenWant ~= math.huge then return math.max(hiddenWant, FRAME_TICK) end
		if want == math.huge then return IDLE_TICK end
		return math.max(want, HIDDEN_TICK)
	end
	if want == math.huge then return IDLE_TICK end
	return math.max(want, self:frameInterval(window) / 2)
end

---@param window wonderland.RenderWindow
---@param assets wonderland.App.Assets
---@return wonderland.Element
function App:view(window, assets)
	self.window = window
	if platform.followWindow(window, wonderland.time.now()) then self.services.appearance:screenChanged() end
	self:setIcon(window)
	self:setGlass(window)
	self:takeMediaKeys(window)
	self:takeBack(window)
	-- The shell always hands a view its own wonderland.Assets; the interface is only what a
	-- view may load through.
	local assets = assets --[[@as wonderland.Assets]]
	self.assets = assets
	self.services.covers:use(assets)
	local screen = shell.view(self, window)
	if self.services.appearance.theme.overlay ~= nil then screen = shell.over(self, screen, window) end
	local keyNav = self.keyNav
	return keyNav ~= nil and (keyNav.isShown or keyNav.hints ~= nil) and keyNav:over(screen) or screen
end

return App
