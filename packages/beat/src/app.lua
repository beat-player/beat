-- The screen is a lot of Lua -- beat's views, and wonderland's layout, text and quad walks -- and a
-- session compiles thousands of traces. LuaJIT's defaults (1000 traces, 512 KiB of machine code)
-- are run through within seconds of browsing, and running out flushes every compiled trace at once:
-- the layout then ran interpreted for whole stretches, and a frame took ten times as long, on and
-- off, depending on when the flush landed. Room for everything the app compiles keeps it compiled;
-- what that keeps is the traces themselves, a few MiB of heap that a flush would only build again.
--
-- LuaJIT's unroll factor of 15 unrolls a loop body fifteen times into the trace that records it,
-- and a frame's loops -- the layout walk, the quad writer, a render pass's encoder -- are long
-- enough that fifteen of them pass the 4000-instruction limit of one trace. Each of those then
-- aborts with "trace too long", is retried, and aborts again: the whole walk runs interpreted
-- because a trace that never fits is a trace that never covers it. Recording a handful of copies
-- of a body keeps the frame's loops under the limit: a scroll of the library measured over three
-- interleaved runs went from 63% of a frame compiled with the defaults to 85% with the six below,
-- and its interpreted share from 18% to 8%. The same three runs put a frame of the home scroll a
-- fifth faster (0.22 ms to 0.18 ms) and left the playing screen's where it was.
--
-- An exit from a trace is given a trace of its own after ten uses by default, and a screen has thousands
-- of exits that a session takes a few dozen times: a third of the traces, and of their memory, went to
-- those. After sixty a walk through the pages ends a megabyte smaller, and a scroll measured over three
-- runs takes no more instructions a frame.
--
-- A LuaJIT built without the compiler (iOS) has no `jit.opt`; `BEAT_INTERP=1` turns the compiler
-- off to run as such a build does (see `beat.interp`).
local interp = require("beat.interp")
if jit.opt ~= nil then jit.opt.start("maxtrace=4000", "maxmcode=8192", "loopunroll=6", "hotexit=60") end

-- What the collector lets the heap grow to before it runs again: 120% of what was live, rather than
-- the default 200%. Memory LuaJIT has handed out is kept by the process once it has been, so a
-- heap allowed to double between collections -- while a library loads, while a page of covers and
-- glyphs is first drawn -- is resident memory for the rest of the run. Browsing grew it 11 MiB less
-- at 120, and the frames that collect more often are ones that allocate little to begin with.
collectgarbage("setpause", 120)

local ffi = require("ffi")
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
local Signal = require("beat.app.signal")
local platform = require("beat.platform")
local Theme = require("beat.app.services.appearance.theme")
local files = require("beat.files")

-- How long a closing app waits for the file worker to write what was queued. Long enough for a
-- settings, tags and session write and a library cache on a slow mount; short enough that a mount
-- that stopped answering does not keep a closed window's process alive.
local FILES_SHUTDOWN_MS = 3000

-- The PNG decoded: the window, its title bar and the tray all take the same bytes. They are a quarter
-- of a megabyte the window system has a copy of once it is given them, so they are kept only for as
-- long as the tray is showing them (see `App.trayIcon`).
---@type { icon: { width: number, height: number, rgba: string }? }
local iconCache = setmetatable({}, { __mode = "v" })

-- Beat's own plugins, by module name under `beat.plugins`. Each registers the services, pages and
-- overlays of one feature; outside plugins are loaded after them, from the config directory's
-- `plugins` folder, or through `opts.plugins` for a caller that supplies them itself.
local BUILT_IN = { "beat_ui", "core", "tasks", "plugins", "library", "collections", "ratings", "playback", "metadata", "musicbrainz", "lastfm", "debug" }

local MEDIA_MESSAGES = {
	playPause = "togglePlay",
	play = "play",
	pause = "pause",
	stop = "stop",
	next = "next",
	previous = "previous"
}

-- What the tray menu's playback items mean to the app: the same messages the player bar sends.
local TRAY_MESSAGES = {
	toggle = "togglePlay",
	next = "next",
	previous = "previous"
}

--- Where a navigation goes: a page kind and what picks the one page of that kind. `App:go` turns
--- it into a `beat.PageInstance`, which is what `App.page` and the history hold.
---@alias beat.Route
--- | { kind: "home" }
--- | { kind: "search" }
--- | { kind: "searchAll", category: "albums"|"artists"|"tracks" }
--- | { kind: "library" }
--- | { kind: "settings" }
--- | { kind: "plugins" }
--- | { kind: "themes" }
--- | { kind: "folders" }
--- | { kind: "album", id: number }
--- | { kind: "artist", id: number }
--- | { kind: "playlists" }
--- | { kind: "playlist", id: number }
--- | beat.PageKey

--- A page written down for the next launch. It is not a route: an album or artist is named by
--- what the library files it under -- a key or a name that survives a rescan -- rather than the
--- id the page was built with, which is only the order that scan found things in.
---@class beat.SavedPage
---@field kind string
---@field category "albums"|"artists"|"tracks"?
---@field albumKey string?
---@field artistName string?
---@field playlistId number?

--- The app's services by name, each one made before everything that needs it.
---@class beat.Services
---@field albumAccent beat.AlbumAccentService
---@field appearance beat.AppearanceService
---@field backup beat.BackupService
---@field collections beat.CollectionsService
---@field covers beat.CoversService
---@field debug beat.DebugService? # The performance overlay, when its plugin is on
---@field delete beat.DeleteService
---@field equalizer beat.EqualizerService
---@field files beat.FilesService
---@field haptics beat.HapticsService
---@field http beat.HttpService
---@field lastfm beat.LastfmService
---@field library beat.LibraryService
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
--- | { name: "mousePress" }
--- | { name: "keyPress", key: winit.KeyName, modifiers: winit.KeyModifiers? }

---@interface beat.WindowCalls
---@field setIcon (fun(self: wonderland.RenderWindow, width: number, height: number, rgba: string))?
---@field hasAlpha boolean?
---@field setGlass (fun(self: wonderland.RenderWindow, on: boolean): boolean)?
---@field setDark (fun(self: wonderland.RenderWindow, dark: boolean))?
---@field captureMediaKeys (fun(self: wonderland.RenderWindow): string[])?
---@field setNowPlaying (fun(self: wonderland.RenderWindow, playing: winit.NowPlaying?))? # iOS: what the lock screen and Control Center show
---@field hide (fun(self: wonderland.RenderWindow))? # Off the screen and the taskbar; the loop and its media keys keep working
---@field show (fun(self: wonderland.RenderWindow))? # Back on screen, restored and in front
---@field setBackHandled (fun(self: wonderland.RenderWindow, handled: boolean))? # Android: the back gesture is the app's, as a keyPress of "back"
---@field setTextInputHandler (fun(self: wonderland.RenderWindow, handler: fun(enabled: boolean): boolean?))? # Android: a program's own editor takes the on-screen keyboard from the window
---@field setTray (fun(self: wonderland.RenderWindow, tray: winit.Tray))? # The notification-area icon and its menu
---@field removeTray (fun(self: wonderland.RenderWindow))? # Takes the icon away

---@class beat.App: wonderland.App
---@field window (wonderland.RenderWindow & beat.WindowCalls)?
---@field assets wonderland.Assets?
---@field glass boolean? # Whether the window was last asked to be see-through
---@field darkTitle boolean? # And its title bar dark
---@field page beat.PageInstance
---@field history beat.PageInstance[]
---@field future beat.PageInstance[]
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
---@field trayShown boolean? # True while the minimize-to-tray icon is in the notification area
---@field trayTrackId number? # What the icon was last built for, so an unchanged message does not build it again
---@field trayTitle string?
---@field trayArtist string?
---@field trayPlaying boolean?
---@field trayIcon table?
---@field wasHidden boolean? # Whether the last tick saw a window nothing is showing
---@field rest beat.Rest # What is given back once nothing changes
---@field instance beat.Instance? # The claim on the config directory this copy runs under; another launch asks through it for the window
---@field registry beat.Registry # What plugins registered, and what the app asks it for
---@field pluginStates beat.PluginStatus[] # Every plugin the page lists: loaded, off, failed, doesn't fit. Not `plugins`: that is wonderland's own list of its screen plugins, and the window's events are walked down it
---@field services beat.Services # The app's services by name: `app.services.search`
---@field serviceOrder beat.ServiceInstance[] # Every service, each after everything it needs
---@field owners table<string, beat.Owner> # Who answers each message type, and with what
---@field messages beat.Signal<beat.AnyMessage> # Every message, as it is delivered
---@field queue beat.AnyMessage[] # Messages waiting their turn
---@field delivering boolean
---@field persistedPageKey string? # The page key the settings file already names
---@field generation number # Bumped whenever the app is rebuilt, so a tick that restarts mid-step stops
---@field uiContext { window: wonderland.RenderWindow, theme: beat.Theme, assets: wonderland.Assets?, width: number, height: number, contentWidth: number, contentHeight: number, mobile: boolean, focusedId: string?, context: beat.ui.Context }?
local App = wonderland.app("Beat")

--- Which page a route or a page is: two with the same key are the same page, and share where
--- they were scrolled to.
---@param page beat.PageKey
---@return string
function App:keyOf(page)
	local surface = self.registry:page(page.kind)
	return surface.key ~= nil ? surface.key(page) : page.kind
end

--- The page a saved route names, or nothing when it no longer resolves. It is read from the
--- library and collections the page itself would read: an album or artist id is only the order a
--- scan found it in, so the saved page names the album key and artist name instead, while a
--- playlist id is written down with its list and stays the same across launches.
--- A page as the settings file wrote it down: its fields are whatever JSON decoded, so each is
--- unknown until the route reads it.
---@class beat.SavedPageInput
---@field kind unknown
---@field category unknown
---@field albumKey unknown
---@field artistName unknown
---@field playlistId unknown

--- Whether a value is a saved page: a table, whose fields the route reads as unknown.
---@param saved unknown
---@return saved is beat.SavedPageInput
local function isSavedPage(saved)
	return type(saved) == "table"
end

---@param saved unknown
---@return beat.Route?
function App:savedRoute(saved)
	if not isSavedPage(saved) then return nil end
	if type(saved.kind) ~= "string" then return nil end
	local page = saved
	local kind = page.kind

	if kind == "home" then
		return { kind = "home" }
	elseif kind == "folders" then
		return { kind = "folders" }
	elseif kind == "library" then
		return { kind = "library" }
	elseif kind == "settings" then
		return { kind = "settings" }
	elseif kind == "themes" then
		return { kind = "themes" }
	elseif kind == "plugins" then
		return { kind = "plugins" }
	elseif kind == "playlists" then
		return { kind = "playlists" }
	elseif kind == "search" then
		return { kind = "search" }
	elseif kind == "searchAll" then
		local category = page.category
		if category ~= "albums" and category ~= "artists" and category ~= "tracks" then return nil end
		return { kind = "searchAll", category = category }
	elseif kind == "album" then
		local library = self.services.library.current
		local albumKey = page.albumKey
		if library == nil or type(albumKey) ~= "string" then return nil end
		local album = library:findAlbum(albumKey)
		if album == nil then return nil end
		return { kind = "album", id = album.id }
	elseif kind == "artist" then
		local library = self.services.library.current
		local artistName = page.artistName
		if library == nil or type(artistName) ~= "string" then return nil end
		local artist = library:findArtist(artistName)
		if artist == nil then return nil end
		return { kind = "artist", id = artist.id }
	elseif kind == "playlist" then
		local taxonomy = self.services.collections.taxonomy
		local playlistId = page.playlistId
		if taxonomy == nil or type(playlistId) ~= "number" then return nil end
		local playlist = taxonomy:playlist(playlistId)
		if playlist == nil then return nil end
		return { kind = "playlist", id = playlist.id }
	end
	return nil
end

--- The route a page is opened again from: its kind and what picks the one page of that kind, and
--- never its state, which the page module builds when it opens. An album page whose album a later
--- scan dropped has nothing to reopen, and is written down as home.
---@param page beat.PageInstance
---@return beat.SavedPage
function App:routeOf(page)
	if page.kind == "album" then
		local library = self.services.library.current
		local album = library ~= nil ? (library:album(page.id --[[@as number]] )) : nil
		if album == nil then return { kind = "home" } end
		return { kind = "album", albumKey = album.key }
	elseif page.kind == "artist" then
		local library = self.services.library.current
		local artist = library ~= nil ? (library:artist(page.id --[[@as number]] )) : nil
		if artist == nil then return { kind = "home" } end
		return { kind = "artist", artistName = artist.name }
	elseif page.kind == "playlist" and type(page.id) == "number" then
		return { kind = "playlist", playlistId = page.id }
	elseif page.kind == "searchAll" then
		return { kind = "searchAll", category = page.category }
	end
	return { kind = page.kind }
end

--- Writes down the page showing, so the next launch opens it again. A phone can end the process at
--- any moment, so this is written on every navigation rather than on the way out. Going to the
--- page already showing is not a change, and costs no write.
function App:persistPage()
	local key = self:keyOf(self.page)
	if key == self.persistedPageKey then return end
	self.persistedPageKey = key
	self.services.settings.values.lastPage = self:routeOf(self.page)
	-- Not through `changed`: that waits for the hand to be still, and the process may not be
	-- alive by then.
	self.services.settings:save()
end

--- A page for a route, with the state its module starts it with.
---@param route beat.Route
---@return beat.PageInstance
function App:pageFor(route)
	---@type beat.PageInstance
	local page = { kind = route.kind, state = {} }
	for field, value in pairs(route) do page[field] = value end
	local surface = self.registry:page(page.kind)
	page.state = surface.new ~= nil and surface.new(self, page) or {}
	return page
end

--- The page showing, with its state. A page put in place without one -- a test sets `App.page`
--- to a bare route -- is given the state its module starts with.
---@return beat.PageInstance
function App:currentPage()
	local page = self.page
	if page.state == nil then
		local surface = self.registry:page(page.kind)
		page.state = surface.new ~= nil and surface.new(self, page) or {}
	end
	return page
end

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

--- What a page change or a new library takes away: every overlay, and whatever the page being
--- left keeps only while it is looked at.
function App:closeTransient()
	self:closeOverlays(true)
	local page = self.page
	if page ~= nil then
		local surface = self.registry:page(page.kind)
		if surface.leave ~= nil then surface.leave(self, self:currentPage()) end
	end
end

--- Beat's logo, decoded for both the window's icon and the tray's: the same picture, and the
--- same bytes either backend takes.
---@return { width: number, height: number, rgba: string }?
function App:icon()
	local cached = iconCache.icon
	if cached == nil then
		local artwork = require("beat.music.artwork")
		local iconData = require("beat.app.icon")
		local icon = artwork.decodePNG(iconData)
		if icon == nil then return nil end
		cached = {
			width = icon.width,
			height = icon.height,
			rgba = ffi.string(icon.pixels, icon.width * icon.height * 4)
		}
		iconCache.icon = cached
	end
	return cached
end

--- Gives the window the logo as its icon, where the backend can take one. X11 reads it from the
--- `_NET_WM_ICON` property; a backend without `setIcon` leaves the window as it was.
---@param window wonderland.RenderWindow & beat.WindowCalls
function App:setIcon(window)
	if self.iconSet or window.setIcon == nil then return end

	local icon = self:icon()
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
	local wanted = theme.glass > 0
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

--- Takes the window off the screen now, before the work a close still has to do. The process ends
--- a few milliseconds after the loop does, but it writes files and shuts its Lua state down first,
--- and a window left up for that reads as an app that did not close. Destroying it is the process
--- ending; a backend that cannot take a window away leaves it to that.
---@param window (wonderland.RenderWindow & beat.WindowCalls)?
function App:dismissWindow(window)
	window = window or self.window
	if window ~= nil and window.hide ~= nil then window:hide() end
end

--- Ends the app: the window goes, what its services would have written a moment from now is
--- written, and the loop stops, which on a phone finishes the activity.
function App:leave()
	self:dismissWindow()
	self:flush()
	if self.loopHandler ~= nil then self.loopHandler:exit() end
end

--- Asks every service that owns a thread to stop, without waiting for it or giving back anything it
--- may still be using. What the process calls once its window is gone and just before its main
--- returns: the process ending is what reclaims the threads, their rings and their channels. No
--- thread is joined here -- one of them can be inside a read that takes seconds -- and nothing a
--- thread can still reach is closed or freed. The one thing waited for is the phone's session and
--- notification going: that teardown is posted to Android's main thread, which does not get to run
--- another step before the process ends, so asking for it and waiting is the only way it happens.
function App:releaseThreads()
	if self.services == nil then return end
	local playback = self.services.playback
	if playback ~= nil and playback.release ~= nil then playback:release() end

	local media = self.services.media
	if media ~= nil and media.release ~= nil then media:release() end

	-- A tag write is a file being rewritten, and one that is nearly done is worth the moment it
	-- takes; `release` waits no longer than that and leaves anything else to the process ending.
	local metadata = self.services.metadata
	if metadata ~= nil and metadata.release ~= nil then metadata:release() end

	-- What the services queued for the disk as they flushed -- settings, tags, the session, the
	-- library cache, a deletion still in the trash -- gets a bounded moment to land. A job stuck on
	-- a mount that stopped answering is left to the process ending, as a tag write is.
	files.release(FILES_SHUTDOWN_MS)

	-- The scan's inspectors can be in the middle of a file read; `close` cancels them and joins
	-- them on the next scan, which never comes because the process is leaving.
	local scan = self.services.scan
	if scan ~= nil then
		-- The scan service may grow a `release` of its own; until then its `close` is the
		-- non-blocking cancel it always was.
		if scan.release ~= nil then
			scan.release(scan)
		elseif scan.close ~= nil then
			scan.close(scan)
		end
	end
end

--- The icon, tooltip and menu the notification area shows, from what is loaded and playing. The
--- tooltip names the track; the menu mirrors the player bar's controls, in the order a menu reads.
---@return winit.Tray?
function App:trayData()
	local icon = self:icon()
	if icon == nil then return nil end

	local playback = self.services.playback
	local current = playback:current()
	local tooltip = "beat"
	if current ~= nil then
		tooltip = current.artist ~= "" ? (current.title .. " – " .. current.artist) : current.title
	end

	return {
		icon = { width = icon.width, height = icon.height, rgba = icon.rgba },
		tooltip = tooltip,
		menu = {
			{ id = "toggle", label = playback.player:isPlaying() ? "Pause" : "Play" },
			{ id = "next", label = "Next" },
			{ id = "previous", label = "Previous" },
			{ separator = true },
			{ id = "show", label = "Show beat", default = true },
			{ id = "quit", label = "Quit" }
		}
	}
end

--- Records what the tray was just built from, so a later message that changes none of it does not
--- build the tooltip, labels and icon wrapper again.
---@param icon table?
function App:rememberTray(icon)
	local playback = self.services.playback
	local current = playback:current()
	self.trayTrackId = current ~= nil and current.id or nil
	self.trayTitle = current ~= nil and current.title or nil
	self.trayArtist = current ~= nil and current.artist or nil
	self.trayPlaying = playback.player:isPlaying()
	self.trayIcon = icon
end

--- Keeps the icon in step with what is loaded and playing. Only while it is showing: a window
--- that was never minimized has no icon to update.
---
--- Messages arrive every time the player moves, and the menu shows only a track's name and its
--- play state: what `trayData` reads is compared first, and an unchanged tray is left alone rather
--- than built again for a tooltip that reads the same.
function App:updateTray()
	if not self.trayShown then return end
	local window = self.window
	if window == nil or window.setTray == nil then return end

	local playback = self.services.playback
	local current = playback:current()
	local trackId = current ~= nil and current.id or nil
	local title = current ~= nil and current.title or nil
	local artist = current ~= nil and current.artist or nil
	local playing = playback.player:isPlaying()
	local icon = self:icon()
	if
		icon ~= nil
		and icon == self.trayIcon
		and trackId == self.trayTrackId
		and title == self.trayTitle
		and artist == self.trayArtist
		and playing == self.trayPlaying
	then
		return
	end

	local tray = self:trayData()
	if tray ~= nil then
		window:setTray(tray)
		self:rememberTray(icon)
	end
end

--- A minimized window goes off the screen and the taskbar, with its loop, media keys and sound
--- still running. The icon that brings it back goes into the notification area, and what the
--- services would have written on close is written now: the process may be killed while hidden.
---@param window wonderland.RenderWindow & beat.WindowCalls
function App:minimizeToTray(window)
	local hide, setTray = window.hide, window.setTray
	if hide == nil or setTray == nil then return end
	local tray = self:trayData()
	if tray == nil then return end
	self.window = window
	hide(window)
	self.trayShown = true
	setTray(window, tray)
	self:rememberTray(self:icon())
	self:flush()
end

--- Brings a hidden window back, restored and in front, and takes the icon away. A click on the
--- icon and the menu's default item both come here.
---@param window wonderland.RenderWindow & beat.WindowCalls
function App:showFromTray(window)
	self.trayShown = false
	self.trayIcon = nil
	if window.show ~= nil then window:show() end
	if window.removeTray ~= nil then window:removeTray() end
end

--- What another launch of beat asks for: this copy's window, in front -- out of the tray if it is
--- there, up from the taskbar if it is minimized. A backend that cannot raise a window leaves it
--- where it is.
---@param window wonderland.RenderWindow & beat.WindowCalls
function App:bringForward(window)
	if self.trayShown then
		self:showFromTray(window)
	elseif window.show ~= nil then
		window:show()
	end
end

--- Writes what services keep until a moment later: a setting still settling, where listening got
--- to. The close button and the tray's Quit both take the app away, so both call this.
function App:flush()
	for _, service in ipairs(self.serviceOrder) do
		if service.flush ~= nil then service:flush() end
	end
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
		for _, service in ipairs(self.serviceOrder) do
			if service.discard ~= nil then service:discard() end
		end
		self:init({})
		self.window = window
		self:refresh()
		return
	end
	self:flush()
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
	for _, service in ipairs(self.serviceOrder or {}) do
		if service.close ~= nil then service:close() end
	end
	-- The plugin modules from the old build belong to the files that provided them: release them
	-- before the folder's bundles run again so a reinstalled bundle is not refused as a clash
	-- with its own old copy, and the old code cannot keep running in its place.
	PluginFiles.release()
	self.queue = {}
	self.delivering = false
	self.uiContext = nil
	self.fileDrag = nil
	self.trayShown = nil
	self.trayTrackId, self.trayTitle, self.trayArtist = nil, nil, nil
	self.trayPlaying, self.trayIcon = nil, nil
	self.wasHidden = nil
	self.rest = Rest.new()
	self.messages = Signal.new()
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
	local built = collection:build()
	-- The plugin system's boundary: the registry builds services by the names it was given, and
	-- `beat.Services` is what those names mean to the rest of the app. Every built-in service is
	-- named here; an outside plugin can add more without changing this view.
	---@type beat.Services
	local services = {
		albumAccent = collection:get("albumAccent"),
		appearance = collection:get("appearance"),
		backup = collection:get("backup"),
		collections = collection:get("collections"),
		covers = collection:get("covers"),
		debug = collection:get("debug"),
		delete = collection:get("delete"),
		equalizer = collection:get("equalizer"),
		files = collection:get("files"),
		haptics = collection:get("haptics"),
		http = collection:get("http"),
		lastfm = collection:get("lastfm"),
		library = collection:get("library"),
		media = collection:get("media"),
		metadata = collection:get("metadata"),
		motion = collection:get("motion"),
		playback = collection:get("playback"),
		pluginInstall = collection:get("pluginInstall"),
		ripple = collection:get("ripple"),
		scan = collection:get("scan"),
		scroll = collection:get("scroll"),
		search = collection:get("search"),
		settings = collection:get("settings"),
		sidebar = collection:get("sidebar"),
		storage = collection:get("storage"),
		system = collection:get("system"),
		textInput = collection:get("textInput"),
		tasks = collection:get("tasks"),
		toasts = collection:get("toasts"),
		update = collection:get("update")
	}
	self.services = services
	self.serviceOrder = built.order
	self.owners = built.owners
	-- From here a plugin that fails can say so in the window rather than only in the log.
	self.registry:attach(self.services)

	local values = self.services.settings.values

	-- A phone keeps its music in one shared folder, and has no folder dialog to pick another from:
	-- the first launch reads that folder rather than asking.
	-- iOS moves the app's folders when it updates the app, so there the saved path is replaced too.
	local defaultFolder = platform.defaultMusicFolder()
	if defaultFolder ~= nil and (values.root == nil or (platform.ios and values.root ~= defaultFolder)) then
		values.root = defaultFolder
		self.services.settings:save()
	end

	self.history = {}
	self.future = {}
	self.overlays, self.leaving, self.held = {}, {}, nil
	self.pendingPage = nil

	-- The cache from the last scan is read after the first frame, so a saved page naming an album
	-- or artist cannot be resolved yet: it is chosen once the library is in. Until then the shell
	-- shows the page a launch without that library would show, and the scan and the session wait
	-- rather than treating the empty library as a library without songs.
	local libraryService = self.services.library
	local loading = libraryService:isLoading()
	local saved = values.root ~= nil and values.lastPage or nil
	local waiting = loading and type(saved) == "table" and (saved.kind == "album" or saved.kind == "artist")
	local restored = saved ~= nil and not waiting and self:savedRoute(saved) or nil
	local fallback = { kind = values.root == nil ? "folders" : "home" }
	self.page = self:pageFor(restored or fallback)
	if waiting then self.pendingPage = { saved = saved, page = self.page } end
	-- A restored page is where the launch already was, not a navigation, so nothing is written
	-- back. Home goes under it: the phone's back gesture leaves the restored page for home rather
	-- than asking whether to close the app.
	self.persistedPageKey = self:keyOf(self.page)
	if restored ~= nil and restored.kind ~= "home" then
		self.history[1] = self:pageFor({ kind = "home" })
	end

	if loading then
		libraryService.loaded:connect(function()
			local pending = self.pendingPage
			self.pendingPage = nil
			if pending ~= nil and self.page == pending.page then
				local route = self:savedRoute(pending.saved)
				if route ~= nil then
					self.page = self:pageFor(route)
					self.history = {}
					if route.kind ~= "home" then self.history[1] = self:pageFor({ kind = "home" }) end
					self.persistedPageKey = self:keyOf(self.page)
				end
			end
			self.services.scan:resume()
		end)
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
		focusedId = focusedId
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

---@return string
function App:pageKey()
	return self:keyOf(self.page)
end

--- A ticker asleep for the idle interval still has a frame to show when something starts
--- moving: a page slide, a toast, a theme fade. Wake it now rather than waiting for the next
--- idle tick, which is later than the animation itself.
function App:wake()
	if self.ticker ~= nil then self.ticker.due = 0 end
end

---@param route beat.Route
---@param keepFocus boolean? # Whether a field already being typed in keeps the keyboard across the page change
function App:go(route, keepFocus)
	if self:keyOf(route) == self:pageKey() then
		-- A click on the page already showing does not navigate, but a screen opened over it has
		-- to go -- the album link in the playing view points at the album already underneath it --
		-- and it must still not leave a transition from a moment ago frozen on its first frame.
		self:closeOverlays()
		self:wake()
		return
	end

	self:closeTransient()
	if not keepFocus then self:focusField(nil) end
	self.history[#self.history + 1] = self.page
	self.future = {}

	self.page = self:pageFor(route)
	self:persistPage()
	-- A screen going away uncovers the page, which is movement enough.
	if not self:isScreenLeaving() then self.services.motion:slide(1) end
	self:wake()
	self:refresh()
end

--- Back and forward bring a page back as it was left: its state comes with it.
---@param from beat.PageInstance[]
---@param to beat.PageInstance[]
---@param direction number
function App:travel(from, to, direction)
	if #from == 0 then return end
	to[#to + 1] = self.page
	self:closeTransient()
	self:focusField(nil)
	self.page = assert(table.remove(from))
	self:persistPage()
	if not self:isScreenLeaving() then self.services.motion:slide(direction) end
	self:wake()
	self:refresh()
end

--- A metadata write can move every track of an album to a new album id, because albums are
--- grouped by their name and album artist. A page showing the old album, and every history entry
--- that named it, follows the tracks to the album they made rather than being left on an id the
--- library no longer has.
---@param fromId number
---@param toId number
function App:followAlbum(fromId, toId)
	if fromId == toId then return end
	local changed = false
	local page = self.page
	if page ~= nil and page.kind == "album" and page.id == fromId then
		page.id = toId
		changed = true
	end
	---@param list beat.PageInstance[]
	local function follow(list)
		for _, kept in ipairs(list) do
			if kept.kind == "album" and kept.id == fromId then
				kept.id = toId
				changed = true
			end
		end
	end
	follow(self.history)
	follow(self.future)
	if changed then
		self:persistPage()
		self:refresh()
	end
end

--- Takes pages that named deleted albums out of the history. A listener deleting the album they
--- are looking at lands on the library, the way deleting an open playlist lands on playlists.
---@param ids table<number, boolean>
function App:leaveDeletedAlbums(ids)
	local function drop(list)
		for at = #list, 1, -1 do
			local page = list[at]
			if page ~= nil and page.kind == "album" and page.id ~= nil and ids[page.id] then
				table.remove(list, at)
			end
		end
	end
	drop(self.history)
	drop(self.future)
	local page = self.page
	if page ~= nil and page.kind == "album" and page.id ~= nil and ids[page.id] then
		self:go({ kind = "library" })
		drop(self.history)
		drop(self.future)
	end
end

function App:back()
	self:travel(self.history, self.future, -1)
end

function App:forward()
	self:travel(self.future, self.history, 1)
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
	-- While the window sits in the tray the menu names the track and its play state, so a message
	-- that changes either also refreshes the icon.
	self:updateTray()
end

--- Hands a message straight to the service that owns its type, past the overlays and the page.
--- An overlay that takes a message for itself -- so that a light panel does not close on it --
--- still has the service answer it, through here.
---@param message beat.AnyMessage
---@return boolean handled # False when no service owns the type
function App:toService(message)
	local owner = self.owners[message.type]
	if owner == nil then return false end
	owner.handle(owner.service, message)
	return true
end

--- Whether a message is one of the router's own kinds. The router's union is exhaustive: a
--- new kind added there is reported by the `never` helper in `App:route` until it is handled.
---@param message beat.AnyMessage
---@return message is beat.RouteMessage
local function isRouteMessage(message)
	local kind = message.type
	return kind == "navigate"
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

	local page = app:currentPage()
	local surface = app.registry:page(page.kind)
	if surface.update ~= nil and surface.update(app, page, message) then return end

	if app:toService(message) then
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
	if message.type == "navigate" then
		self:go(message.page, message.keepFocus == true)
	elseif message.type == "restartApp" then
		self:restart()
	elseif message.type == "back" or message.type == "escape" then
		self:back()
	elseif message.type == "leave" then
		self:leave()
	elseif message.type == "systemBack" then
		if #self.history > 0 then
			self:back()
		else
			self:open("confirm_leave")
		end
	elseif message.type == "forward" then
		self:forward()
	elseif message.type == "reset" then
		self:closeTransient()
		self:focusField(nil)
		self.history, self.future = {}, {}
		self.page = self:pageFor(message.page)
		self:persistPage()
		self:refresh()
	elseif message.type == "open" then
		self:open(message.overlay, message)
	elseif message.type == "focus" then
		self:focusField(message.field, message.at)
	else
		unhandledRoute(message)
	end
end

---@param message unknown
---@param _window winit.Window?
function App:update(message, _window)
	-- Only what the screen sent: a message a service emitted is the app talking to itself, and a
	-- track starting or a scan reporting should not buzz the phone. The haptics service decides
	-- which of these messages came from a press.
	if self.services ~= nil then self.services.haptics:message(message) end
	self:act(message)
end

--- What the window's own events mean to the app, as messages: the app decides nothing here.
--- A test writes only the fields the app reads, so the parameter is the wider `beat.AppEvent`.
---@param event beat.AppEvent
---@param handler winit.EventManager?
function App:event(event, handler)
	-- What leaving is asked of: the loop, which ends, and the activity with it.
	self.loopHandler = handler

	if event.name == "windowClose" then
		-- The app goes with the window. It leaves the screen now: what its services would have
		-- written a moment from now -- a setting still settling, where listening got to -- is
		-- written after that, and the process ends right after.
		self:dismissWindow()
		self:flush()
		return nil
	end

	local window = event.window or self.window

	if event.name == "minimize" then
		if window ~= nil and self.services.settings.values.minimizeToTray then
			self:minimizeToTray(window)
		end
		return nil
	end

	if event.name == "trayClick" then
		if window ~= nil then
			self:showFromTray(window)
		end
		return nil
	end

	if event.name == "trayMenu" then
		if event.id == "show" then
			if window ~= nil then
				---@cast window wonderland.RenderWindow & beat.WindowCalls
				self:showFromTray(window)
			end
		elseif event.id == "quit" then
			-- The same take-down the close button does, then the loop stops: the window goes
			-- before the writes that follow it.
			self:dismissWindow()
			self:flush()
			if handler ~= nil then handler:exit() end
		else
			local messageType = TRAY_MESSAGES[event.id]
			if messageType ~= nil then self:act({ type = messageType }) end
		end
		return nil
	end

	if event.name == "fileDragEnter" then
		if not self.fileDrag then
			self.fileDrag = true
			self:refresh()
		end
		return nil
	elseif event.name == "fileDragMove" then
		return nil
	elseif event.name == "fileDragLeave" then
		if self.fileDrag then
			self.fileDrag = nil
			self:refresh()
		end
		return nil
	end

	if event.name == "fileDrop" then
		if self.fileDrag then
			self.fileDrag = nil
			self:refresh()
		end
		for _, drop in ipairs(event.paths or {}) do
			if fs.isdir(drop) then
				self:act({ type = "startScan", root = drop })
				return nil
			end
		end
		-- A backup is a zip, and nothing else beat takes is: wherever it is dropped, it is offered
		-- for restoring, and the backup service says so when the zip is not one of its own.
		for _, drop in ipairs(event.paths or {}) do
			if drop:sub(-4):lower() == ".zip" and fs.isfile(drop) then
				self:act({ type = "backupOpen", path = drop })
				return nil
			end
		end
		local page = self.page
		if page ~= nil and page.kind == "plugins" then
			for _, drop in ipairs(event.paths or {}) do
				if fs.isfile(drop) and drop:sub(-4) == ".lua" then
					self:act({ type = "pluginImport", path = drop })
					return nil
				end
			end
			self:act({ type = "toast", text = "Drop a .lua plugin bundle to install it", tone = "error" })
			return nil
		end
		if page ~= nil and page.kind == "themes" then
			for _, drop in ipairs(event.paths or {}) do
				if fs.isfile(drop) and drop:sub(-5):lower() == ".json" then
					self:act({ type = "themeImport", path = drop })
					return nil
				end
			end
			self:act({ type = "toast", text = "Drop a .json theme file to add it", tone = "error" })
			return nil
		end
		if page ~= nil and page.kind == "album" and type(page.id) == "number" then
			local library = self.services.library.current
			local album = library ~= nil and library:album(page.id) or nil
			if album ~= nil and platform.changesMusic() then
				local artwork = require("beat.music.artwork")
				for _, drop in ipairs(event.paths or {}) do
					if fs.isfile(drop) and artwork.isCoverImage(drop) then
						self:act({
							type = "open",
							overlay = "cover_picker",
							kind = "album",
							id = album.id,
							path = drop
						})
						return nil
					end
				end
				self:act({ type = "toast", text = "Drop a JPEG or PNG image to change the cover", tone = "error" })
				return nil
			end
		end
		self:act({ type = "toast", text = "Drop a folder to build a library", tone = "error" })
		return nil
	end

	if event.name == "focusIn" then
		-- Back in front of the user: a field that still has the focus is one the keyboard was
		-- taken from while the app was away.
		local textInput = self.services ~= nil and self.services.textInput or nil
		if textInput ~= nil and textInput.tap ~= nil then textInput:tap() end
		return nil
	end

	if event.name == "mousePress" then
		-- A press on the search field changes layout focus without producing a message. The
		-- focus ring is drawn from that state, so ask for the frame that shows it, and wake the
		-- ticker so the search service sees the focus and builds its index while the field waits.
		local textInput = self.services ~= nil and self.services.textInput or nil
		if textInput ~= nil and textInput.tap ~= nil then textInput:tap() end
		self:refresh()
		self:wake()
		return nil
	end

	if event.name == "mediaKey" then
		local messageType = MEDIA_MESSAGES[event.action]
		if messageType ~= nil then self:act({ type = messageType }) end
		return nil
	end

	if event.name == "mediaSeek" then
		self:act({ type = "seek", seconds = event.seconds })
		return nil
	end

	if event.name ~= "keyPress" then return nil end
	local key = event.key
	local modifiers = event.modifiers or {}

	if key == "space" then
		self:act({ type = "togglePlay" })
	elseif key == "left" then
		self:act({ type = "seek", by = -5 })
	elseif key == "right" then
		self:act({ type = "seek", by = 5 })
	elseif key == "escape" then
		self:act({ type = "escape" })
	elseif key == "back" then
		self:act({ type = "systemBack" })
	elseif key == "/" or (modifiers.ctrl and key == "f") then
		self:act({ type = "openSearch" })
	elseif modifiers.ctrl and key == "o" then
		self:act({ type = "chooseFolder" })
	elseif modifiers.ctrl and key == "," then
		self:act({ type = "navigate", page = { kind = "settings" } })
	end

	self:refresh()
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
		self:bringForward(window)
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
	local services = self.serviceOrder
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
	if platform.followWindow(window) then self.services.appearance:screenChanged() end
	self:setIcon(window)
	self:setGlass(window)
	self:takeMediaKeys(window)
	self:takeBack(window)
	-- The shell always hands a view its own wonderland.Assets; the interface is only what a
	-- view may load through.
	local assets = assets --[[@as wonderland.Assets]]
	self.assets = assets
	self.services.covers:use(assets)
	return shell.view(self, window)
end

return App
