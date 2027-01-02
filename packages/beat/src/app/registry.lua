-- What plugins add to the app, and what the app asks for it: services, pages, overlays, menu
-- entries, message listeners and interceptors. A registration remembers the plugin that made it,
-- so an outside plugin that cannot load takes its own registrations back, and one that fails later
-- can be switched off without touching anyone else's.
--
-- `wrap` and `replace` are how a plugin changes what another plugin registered. A wrap sees the
-- value it is changing and returns a new one; a replace ignores it. Both are kept in the order
-- they were registered and applied when the value is asked for, so a page is never frozen into
-- whichever plugin happened to look at it first.
local path = require("path")
local Log = require("beat.log")
local ServiceCollection = require("beat.app.service_collection")
local widgets = require("beat.app.services.appearance.widgets")
local pluginGuard = require("beat.app.plugin_guard")
local icon = require("beat-ui.icon")

--- What a page keeps while it is showing and while it waits in the history. Each page module
--- declares its own state class, and `new` returns it.
---@class beat.PageState

--- A page of the app, found by its route kind rather than by a module name. `S` is the state the
--- page module declares; the navigator's page and its history hold one without naming it.
---@class beat.PageInstance<S: beat.PageState = beat.PageState>
---@field kind string
---@field section string? # Which part of it somebody went to
---@field id number?
---@field category "albums"|"artists"|"tracks"?
---@field by "genre"|"year"|"recent"? # Which of its albums the library shows
---@field value (string|number)?
---@field state S

--- What picks the one page of a kind: the kind itself, and the id or category that tells two
--- pages of it apart. A route and the page it becomes both have these.
---@class beat.PageKey
---@field kind string
---@field id number?
---@field category "albums"|"artists"|"tracks"?
---@field by "genre"|"year"|"recent"?
---@field value (string|number)?

--- A page written down for the next launch. It is not a route: an album or artist is named by
--- what the library files it under -- a key or a name that survives a rescan -- rather than the
--- id the page was built with, which is only the order that scan found things in.
---@class beat.SavedPage
---@field kind string
---@field category "albums"|"artists"|"tracks"?
---@field albumKey string?
---@field artistName string?
---@field playlistId number?
---@field by "genre"|"year"|"recent"?
---@field value (string|number)?

--- A page as the settings file wrote it down: its fields are whatever JSON decoded, so each is
--- unknown until the page's `restore` reads it.
---@class beat.SavedPageInput
---@field kind string
---@field category unknown
---@field albumKey unknown
---@field artistName unknown
---@field playlistId unknown
---@field by unknown
---@field value unknown

--- What the window shows while files are dragged over a page that takes them.
---@class beat.DropHint
---@field icon string
---@field title string
---@field copy string

--- What a page module answers. Besides drawing and messages: `save` is what the next launch reopens
--- the page from, its kind alone when absent; `restore` is the route a saved page reopens, nil when
--- it no longer resolves, and a page without one is not reopened; `drop` is true when it took the
--- files dropped on the window; `dropHint` is what the window says while files are dragged over it.
--- A part of a page, which a skin can have anywhere on it. One that says how tall it is is not made while it is scrolled
--- out of sight; one that doesn't is made to know.
---@class beat.PagePart
---@field label string # What the skin editor calls it
---@field icon string?
---@field options string[]? # What can be said of it
---@field height (fun(app: beat.App, page: beat.PageInstance, window: wonderland.RenderWindow, width: number, widget: beat.Widget): number)? # Nought when it has nothing to show
---@field view fun(app: beat.App, page: beat.PageInstance, window: wonderland.RenderWindow, width: number, widget: beat.Widget, top: number): wonderland.Element?, number? # `top` is where on the page it is; it answers how tall it is too when it has no `height`

--- What a page does with the search field at the top of the window.
---@class beat.PageSearch
---@field field string # What the field is called while it is this page's
---@field placeholder string
---@field value fun(app: beat.App, page: beat.PageInstance): string
---@field typed fun(value: string): beat.AnyMessage

---@class beat.PageSurface
---@field key (fun(page: beat.PageKey): string)? # Which page this is, for scroll and for not navigating to itself; the kind when absent
---@field new (fun(app: beat.App, page: beat.PageInstance): beat.PageState?)? # The state a page starts with
---@field update (fun(app: beat.App, page: beat.PageInstance, message: beat.AnyMessage): boolean?)? # True when the message was this page's
---@field leave (fun(app: beat.App, page: beat.PageInstance))? # What the page drops when it is left
---@field save (fun(app: beat.App, page: beat.PageInstance): beat.SavedPage)?
---@field restore (fun(app: beat.App, saved: beat.SavedPageInput): beat.Route?)?
---@field drop (fun(app: beat.App, page: beat.PageInstance, paths: string[]): boolean?)?
---@field dropHint (fun(app: beat.App, page: beat.PageInstance): beat.DropHint?)?
---@field view fun(app: beat.App, page: beat.PageInstance, window: wonderland.RenderWindow): wonderland.Element
---@field again (fun(app: beat.App, page: beat.PageInstance, route: beat.Route))? # Somebody goes to it who is on it already, maybe to another part of it
---@field search beat.PageSearch? # What the search field looks through while this page is open; the library otherwise
---@field prepare (fun(app: beat.App, page: beat.PageInstance, window: wonderland.RenderWindow): boolean)? # Before its parts are asked for anything in a frame; false where it has only something to say
---@field parts table<string, beat.PagePart?>? # What it is made of, for a skin that has those somewhere else
---@field layout beat.PlayerBarLayout? # Where they are without a skin
---@field needsLibrary boolean? # Without any music it says so, whatever a skin has on it
---@field header (fun(app: beat.App, page: beat.PageInstance, window: wonderland.RenderWindow): wonderland.Element?, number)? # What stays put above the page's scrolling body, and its height; nil scrolls the whole page

--- What an overlay keeps while it is open. Each overlay declares its own state class and `new`
--- returns it; the registry only carries it.
---@class beat.OverlayState

--- What a screen passes an overlay when it opens it: the message that asked, or the values a
--- test opens it with. The fields every overlay may use are named; an overlay's own extra values
--- are kept as unknown, because only that overlay says what they hold.
---@class beat.OverlayParams
---@field [string] unknown?
---@field type string?

--- An overlay on the stack above the page. `S` is the state its module declares.
---@class beat.OverlayInstance<S: beat.OverlayState = beat.OverlayState>
---@field name string
---@field state S
---@field key string? # The motion key of how far out it is
---@field leaving boolean? # Closed, and still drawn while it goes

--- What each built-in overlay keeps, by the name it is opened with. A plugin's own namespaced
--- overlay has its own state and is read through `beat.OverlayState` (see the overload on
--- `App:overlay`).
---@class beat.OverlayStates
---@field accent_picker beat.AccentPickerState
---@field artist_picture beat.ArtistPictureState
---@field backup_restore beat.BackupRestoreState
---@field confirm_leave beat.OverlayState
---@field confirm_action beat.ConfirmActionState
---@field cover_view beat.CoverViewState
---@field debug beat.OverlayState
---@field equalizer beat.EqualizerOverlayState
---@field equalizer_rename beat.EqualizerRenameState
---@field menu beat.MenuState
---@field metadata_editor beat.MetadataEditorState
---@field mobile_menu beat.OverlayState
---@field more beat.MoreState
---@field lyrics beat.LyricsState
---@field now_playing beat.NowPlayingState
---@field playlist_adder beat.PlaylistAdderState
---@field playlist_delete beat.PlaylistDeleteState
---@field playlist_dialog beat.PlaylistDialogState
---@field crash beat.CrashState
---@field playlist_picker beat.CollectionPickerState
---@field queue beat.QueueState
---@field sort_menu beat.OverlayState
---@field tag_delete beat.TagDeleteState
---@field tag_dialog beat.TagDialogState
---@field tag_picker beat.CollectionPickerState
---@field tasks beat.TasksPanelState
---@field theme_rename beat.ThemeRenameState
---@field theme_font beat.ThemeFontState
---@field theme_part beat.ThemePartState
---@field track_delete beat.TrackDeleteState
---@field update beat.UpdateOverlayState
---@field volume beat.VolumeState

---@class beat.OverlaySurface
---@field light boolean? # Closes on any message it does not handle itself: menus and popovers. A dialog is not light.
---@field anchored boolean? # Drawn by the screen that opened it, at the button that opened it, rather than by the shell
---@field fullscreen boolean? # Is the screen while it is open: the page and the shell around it are not drawn
---@field leaves boolean? # Folds away when it closes: its view is drawn for a moment after `close`, from the state it was left with
---@field opens number? # How long it takes to come out, in seconds, when not a panel's time
---@field closes number? # And to go
---@field ease "outCubic"|"outQuint"? # The curve it comes out on
---@field new fun(app: beat.App, params: beat.OverlayParams): beat.OverlayState? # The overlay's state, or nil to refuse to open
---@field update (fun(app: beat.App, overlay: beat.OverlayInstance<beat.OverlayState>, message: beat.AnyMessage): boolean?)? # True when the message was this overlay's
---@field view (fun(app: beat.App, overlay: beat.OverlayInstance<beat.OverlayState>, window: wonderland.RenderWindow): wonderland.Element?)?
---@field key (fun(app: beat.App, overlay: beat.OverlayInstance<beat.OverlayState>, key: string, modifiers: winit.KeyModifiers?): beat.AnyMessage?)? # What a key does while it is the top one, before what the key does everywhere
---@field close (fun(app: beat.App, overlay: beat.OverlayInstance<beat.OverlayState>))? # What closing it undoes: a focused field, a draft
---@field gone (fun(app: beat.App, overlay: beat.OverlayInstance<beat.OverlayState>))? # What it still drew with until it had left, given back

--- What a context-menu action is made for. A menu sets the one field it was opened on — an album,
--- a track, a playlist, an artist — and a callback reads that field; the menu name says which one is there.
---@class beat.MenuContext
---@field [string] unknown?
---@field album beat.Album?
---@field track beat.Track?
---@field playlist beat.Playlist?
---@field artist beat.Artist?

--- A destination in the sidebar and the phone's tabs, after the built-in ones. Its page is
--- route-like rather than a `beat.Route`: a plugin names a kind of its own (`bandcamp:search`).
---@class beat.NavEntry
---@field id string # The plugin's name and the entry's own: `bandcamp:search`
---@field title string
---@field icon string # A glyph name from beat-ui's icon component, or one the plugin registered with `icon`
---@field page beat.PageKey
---@field order number?

--- A destination as the registry keeps it, with the plugin that made it and its place in the order.
---@class beat.NavRegistration: beat.NavEntry
---@field order number
---@field plugin beat.Plugin
---@field index number

--- One entry of a context menu. The message may be made when the menu opens, so it can name the
--- album or track the menu is for.
---@class beat.Action
---@field menu string
---@field title string
---@field icon string? # A glyph name from beat-ui's icon component, drawn beside the title
---@field order number?
---@field tone string? # A colour name from the theme; `danger` is the one built-in menus use
---@field quick boolean? # Among the icons at the top of the menu, with the title over it under the pointer
---@field when (fun(ctx: beat.MenuContext, app: beat.App): boolean?)?
---@field message beat.AnyMessage|fun(ctx: beat.MenuContext, app: beat.App): beat.AnyMessage?

--- An action as the registry keeps it: the entry it was, the plugin that made it, and where it
--- sits in registration order.
---@class beat.ActionEntry
---@field menu string
---@field title string
---@field icon string?
---@field order number
---@field tone string?
---@field quick boolean
---@field when (fun(ctx: table, app: beat.App): boolean?)?
---@field message beat.AnyMessage|fun(ctx: table, app: beat.App): beat.AnyMessage?
---@field plugin beat.Plugin
---@field index number

--- What a menu shows for one action: the title, glyph and tone of it, and the message its row
--- sends, built when the menu opens. A menu adds an entry of its own in the same shape.
---@class beat.MenuAction
---@field title string
---@field icon string?
---@field message beat.AnyMessage
---@field tone string?
---@field quick boolean? # Shown as an icon at the top

--- An action of a menu as it is built: the registration, its message and its place.
---@class beat.MenuActionSlot
---@field entry beat.ActionEntry
---@field index number
---@field message beat.AnyMessage
---@field order number

--- One change a plugin asked for: a wrap sees the value it changes, a replace does not.
---@class beat.Wrap
---@field kind "wrap"
---@field fn fun(original: unknown): unknown
---@field plugin beat.Plugin

---@class beat.Replace
---@field kind "replace"
---@field value unknown
---@field plugin beat.Plugin

---@alias beat.Mod beat.Wrap|beat.Replace

--- A message listener: what a plugin's `on` gets after the message is delivered.
---@alias beat.Listener fun(message: beat.AnyMessage, app: beat.App)

--- An interceptor: it sees the message first and calls `continue` to pass it on.
---@alias beat.Interceptor fun(message: beat.AnyMessage, app: beat.App, continue: fun(message: beat.AnyMessage?))

--- One listener or interceptor, and the plugin it belongs to.
---@class beat.ListenerEntry
---@field fn beat.Listener
---@field plugin beat.Plugin

---@class beat.InterceptorEntry
---@field fn beat.Interceptor
---@field plugin beat.Plugin

--- A plugin while it is loaded, and what the plugins page shows about it. Built-in plugins are
--- not protected: their mistakes are the app's.
---@class beat.Plugin
---@field name string
---@field version string
---@field author string? # The person or project the plugin declared
---@field description string? # The plugin's own one line about what it adds
---@field builtin boolean
---@field required boolean? # A built-in the app cannot run without; it has no switch in Settings
---@field disabled boolean
---@field source string # "built-in", or the file outside plugins were read from
---@field file string? # The plugins-folder file, when this plugin came from one
---@field state "loaded"|"off"|"failed"|"doesn't fit"|"switched off"
---@field reason string? # Why it is not loaded, or why it was switched off
---@field trace string? # That with where it was raised

--- What a plugin module declares before it is loaded. `setup` is handed the handle that records
--- everything it registers, so a plugin that cannot finish is taken back out of the app whole.
---@class beat.PluginModule
---@field name string
---@field version string
---@field author string? # Who made it; the plugins page shows it beside the version
---@field description string? # What it adds, in one line; the plugins page shows it
---@field requires table<string, string>? # Plugin name to the version it needs
---@field setup fun(handle: beat.PluginHandle)

--- What a plugin's settings view is given: the plugin it belongs to, the values it has now with
--- its defaults filled in, the room it has, and the message that changes one value. `set` returns
--- the message so a control can use it for a click or a field's `oninput`.
---@class beat.PluginSettingsContext
---@field plugin string
---@field values table<string, unknown>
---@field width number # The inner width the view can use, in the same pixels as a window's width
---@field set fun(key: string, value: unknown): beat.AnyMessage

--- A plugin's own section of the settings: its name there, the values it starts with, and the view
--- and height of what is in it. The height is in the same pixels as `width`.
---@class beat.PluginSettingsDefinition
---@field title string?
---@field icon string? # Before its name among the settings
---@field keywords string? # Other words it is found by there
---@field isBare boolean? # It has cards of its own, so it isn't put into one
---@field defaults table<string, unknown>
---@field view fun(app: beat.App, ctx: beat.PluginSettingsContext): wonderland.Element
---@field height fun(app: beat.App, ctx: beat.PluginSettingsContext): number

--- One plugin's settings as the registry keeps them.
---@class beat.PluginSettings
---@field plugin beat.Plugin
---@field title string
---@field icon string
---@field keywords string
---@field isBare boolean
---@field defaults table<string, unknown>
---@field view fun(app: beat.App, ctx: beat.PluginSettingsContext): wonderland.Element
---@field height fun(app: beat.App, ctx: beat.PluginSettingsContext): number
---@field index number

--- What a plugin registers through: one function per kind of registration, each answering the
--- undo that takes it out again.
--- A theme as a plugin gives it, which is what the file of one says.
---@class beat.ThemeDefinition
---@field name string
---@field tags string[]?
---@field base "night"|"day"?
---@field colors table<string, string>?
---@field corners "square"|"soft"|"round"|number?
---@field border number?
---@field scale number?
---@field sidebar number?
---@field roundArtists boolean?
---@field trackArtists boolean?
---@field compactLists boolean?
---@field mobile boolean?
---@field icons string?
---@field iconTint boolean?
---@field playButtons boolean?
---@field press "ripple"|"glow"|"sink"|"none"?
---@field playerBar table<string, unknown>?
---@field font string?

--- A plugin's own icon: one glyph of a TrueType face the plugin carries, drawn in the theme's
--- colour like beat's own icons.
---@class beat.IconDefinition
---@field face string # The face's bytes
---@field codepoint integer # The glyph's codepoint in that face

---@class beat.ThemeEntry
---@field id string
---@field name string
---@field definition beat.ThemeDefinition
---@field plugin beat.Plugin

---@class beat.KeyEntry
---@field message beat.AnyMessage
---@field plugin beat.Plugin

---@class beat.PluginHandle
---@field file string? # The bundle file the plugin was loaded from, when it came from the plugins folder; nil for a built-in
---@field settings fun(definition: beat.PluginSettingsDefinition)
---@field service fun(name: string, module: beat.Service)
---@field page fun(kind: string, surface: beat.PageSurface|string) # A surface, or the module name it is read from when first shown
---@field overlay fun(name: string, surface: beat.OverlaySurface|string)
---@field action fun(action: beat.Action)
---@field widget fun(kind: string, definition: beat.WidgetDefinition)
---@field nav fun(entry: beat.NavEntry)
---@field searchButton fun(button: beat.SearchButton) # In the search field while it is empty. There is room for one
---@field icon fun(name: string, definition: beat.IconDefinition) # A glyph of the plugin's own face, drawn wherever an icon name is taken
---@field theme fun(definition: beat.ThemeDefinition) # What a theme file says, as a table
---@field key fun(key: string, message: beat.AnyMessage) # A key while no text field has the keyboard: `v`, or `ctrl+m`
---@field on fun(kind: string, listener: beat.Listener)
---@field intercept fun(kind: string, interceptor: beat.Interceptor)
---@field wrap fun(name: string, fn: fun(original: unknown): unknown)
---@field replace fun(name: string, value: unknown)

---@class beat.Registration<V>
---@field value V
---@field plugin beat.Plugin
---@field handles string[]?
---@field index number?

---@class beat.Registry
---@field app beat.App
---@field plugins beat.Plugin[]
---@field pluginsByName table<string, beat.Plugin> # The loaded plugins, by name, so asking is a lookup
---@field services table<string, beat.Registration<beat.Service>>
---@field pages table<string, beat.Registration<beat.PageSurface|string>>
---@field overlays table<string, beat.Registration<beat.OverlaySurface|string>>
---@field modsByField table<string, table<string, beat.Mod[]>> # By `page:home`, `overlay:queue`, `service:playback`
---@field navCache beat.NavEntry[]? # The sidebar's entries, sorted, until a registration or a plugin changes
---@field settingsCache beat.PluginSettings[]? # The settings cards, until a registration or a plugin changes
---@field disableFn fun(plugin: beat.Plugin, reason: string) # What `applyMod` is handed, made once
---@field handled table<string, beat.Registration> # The service that answers each message type
---@field actionsList beat.ActionEntry[] # In registration order; sorted when a menu asks
---@field navList beat.NavRegistration[] # Sidebar entries in registration order; sorted when a sidebar asks
---@field settingsList beat.PluginSettings[] # In registration order, which is the card order
---@field settingsByName table<string, beat.PluginSettings>
---@field themesList beat.ThemeEntry[]
---@field keys table<string, beat.KeyEntry> # By key, with `ctrl+` before one that is held with it
---@field private searchEntry { icon: string, message: beat.AnyMessage, plugin: beat.Plugin }?
---@field listeners table<string, beat.ListenerEntry[]>
---@field interceptors table<string, beat.InterceptorEntry[]>
---@field reports { text: string, crashed: string? }[] # Problems found before the toasts service could be told
---@field toasts beat.ToastsService?
local Registry = {}
Registry.__index = Registry

---@type table<string, string>
local KINDS = { service = "services", page = "pages", overlay = "overlays" }

---@param app beat.App
---@return beat.Registry
function Registry.new(app)
	---@type beat.Registry
	local registry
	---@param plugin beat.Plugin
	---@param reason string
	local function disable(plugin, reason) registry:disable(plugin, reason) end
	widgets.clearAdded()
	registry = setmetatable({
		app = app,
		plugins = {},
		pluginsByName = {},
		services = {},
		pages = {},
		overlays = {},
		modsByField = { services = {}, pages = {}, overlays = {} },
		handled = {},
		actionsList = {},
		navList = {},
		themesList = {},
		keys = {},
		settingsList = {},
		settingsByName = {},
		listeners = {},
		interceptors = {},
		reports = {},
		toasts = nil,
		-- The one closure a resolve hands `applyMod`, made here rather than per stored mod of every
		-- frame: a page or an overlay is looked up while the frame is being built.
		disableFn = disable
	}, Registry)
	return registry
end

--- Whether a plugin of this name is loaded and on. A screen whose part exists only because of a
--- plugin asks this before drawing it: a plugin switched off in Settings is not loaded at all,
--- so there is nothing to draw and no message for its controls to send.
---@param name string
---@return boolean
function Registry:hasPlugin(name)
	local plugin = self.pluginsByName[name]
	return plugin ~= nil and not plugin.disabled
end

--- The outside plugin a file of the plugins folder loaded.
---@param file string # Its name
---@return beat.Plugin?
function Registry:pluginOf(file)
	for _, plugin in ipairs(self.plugins) do
		if plugin.file ~= nil and path.basename(plugin.file) == file then return plugin end
	end
	return nil
end

---@param text string
---@param crashed string? # The plugin whose crash can be read, when it is about one
function Registry:report(text, crashed)
	if self.toasts ~= nil then
		self.toasts:show(text, "error", crashed ~= nil and { type = "open", overlay = "crash", name = crashed } or nil)
		return
	end
	self.reports[#self.reports + 1] = { text = text, crashed = crashed }
end

--- The services are built; from now on a problem can be shown rather than only written down.
---@param services beat.Services
function Registry:attach(services)
	self.toasts = services.toasts
	local reports = self.reports
	self.reports = {}
	for _, report in ipairs(reports) do
		if self.toasts ~= nil then
			self:report(report.text, report.crashed)
		else
			Log.write("error", report.text)
		end
	end
end

--- A plugin that raised is not called again. It is reported once; the app carries on with the
--- registrations it already has, because taking a running service out from under the app would
--- fail harder than the mistake did.
---@param plugin beat.Plugin
---@param err string # The failure, as text: what a pcall hands back is stringified at the call
function Registry:disable(plugin, err)
	if plugin.builtin then error(err, 0) end
	if plugin.disabled then return end
	plugin.disabled = true
	plugin.state = "switched off"
	plugin.reason, plugin.trace = pluginGuard.reasonOf(err)
	if plugin.trace ~= nil then Log.write("error", "in plugin " .. plugin.name .. ": " .. plugin.trace) end
	-- A destination or a settings card of a plugin that is off is not there any more.
	self.navCache, self.settingsCache = nil, nil
	self:report("Plugin " .. plugin.name .. " crashed and was switched off", plugin.name)
end

---@param kind string
---@param name string
---@param plugin beat.Plugin
local function namespace(plugin, kind, name)
	if plugin.builtin then return end
	local prefix = plugin.name .. ":"
	if name:sub(1, #prefix) ~= prefix then
		error("a plugin's " .. kind .. " must be named " .. prefix .. "...: " .. name, 0)
	end
end

--- Why a value is not a page surface, or nil when it is one.
---@param value unknown
---@return string?
local function pageProblem(value)
	if type(value) ~= "table" then return "a page must be a table" end
	if type(value.view) ~= "function" then return "a page needs view(app, page, window)" end
	return nil
end

--- Whether a value is a page surface.
---@param value unknown
---@return value is beat.PageSurface
local function pageShape(value)
	if type(value) ~= "table" then return false end
	return type(value.view) == "function"
end

--- Checks a module loaded by name, returning the page surface or why it is not one.
---@param value unknown
---@return beat.PageSurface? surface
---@return string? reason
local function checkedPage(value)
	if not pageShape(value) then return nil, pageProblem(value) end
	return value
end

--- Why a value is not an overlay surface, or nil when it is one.
---@param value unknown
---@return string?
local function overlayProblem(value)
	if type(value) ~= "table" then return "an overlay must be a table" end
	if type(value.new) ~= "function" then return "an overlay needs new(app, params)" end
	return nil
end

--- Whether a value is an overlay surface.
---@param value unknown
---@return value is beat.OverlaySurface
local function overlayShape(value)
	if type(value) ~= "table" then return false end
	return type(value.new) == "function"
end

--- Checks a module loaded by name, returning the overlay surface or why it is not one.
---@param value unknown
---@return beat.OverlaySurface? surface
---@return string? reason
local function checkedOverlay(value)
	if not overlayShape(value) then return nil, overlayProblem(value) end
	return value
end

---@param value unknown
---@return boolean
---@return string?
local function serviceShape(value)
	if type(value) ~= "table" then return false, "a service must be a table" end
	if type(value.new) ~= "function" then return false, "a service needs new(deps)" end
	local needs = value.needs
	if needs ~= nil and type(needs) ~= "table" then return false, "a service's needs must be a list" end
	local on = value.on
	if on ~= nil then
		if type(on) ~= "table" then return false, "a service's on must be a table of handlers" end
		for kind, handle in pairs(on) do
			if type(kind) ~= "string" then return false, "a service's on must be keyed by message type" end
			if type(handle) ~= "function" then return false, "the handler for " .. kind .. " must be a function" end
		end
	end
	return true
end

---@type beat.ServiceLifecycle[]
local LIFECYCLE = { "flush", "discard", "close", "release" }

--- The module a service is built from, with its per-frame step and its handlers guarded when an
--- outside plugin owns it. The step's guard goes on the instance after it is made, not on a copy
--- of the module: a service's methods are usually found through the metatable its `new` put on
--- the instance, and a copy would never be called. Handlers are the module's own, so they are
--- guarded where they are declared.
---@param self beat.Registry
---@param module beat.Service
---@param plugin beat.Plugin
local function guardService(self, module, plugin)
	if plugin.builtin then return module end
	-- What the collection asks a module for, and nothing else: the plugin's own fields are not
	-- the app's to copy, and the guard is about the calls the plugin wrote.
	---@type table<string, beat.Handler>
	local on = {}
	for kind, handle in pairs(ServiceCollection.handlers(module)) do
		on[kind] = function(service, message)
			if plugin.disabled then return end
			local ok, err = xpcall(handle, pluginGuard.traced, service, message)
			if not ok then self:disable(plugin, tostring(err)) end
		end
	end
	---@param ... unknown
	---@return beat.ServiceInstance?
	local function guardedNew(...)
		if plugin.disabled then return {} end
		local built, instance = xpcall(module.new, pluginGuard.traced, ...)
		if not built or instance == nil then
			self:disable(plugin, built and "a service was not made" or tostring(instance))
			return {}
		end

		-- Closing the app writes what every service holds: one that cannot is not in the way of the rest.
		for _, name in ipairs(LIFECYCLE) do
			local call = instance[name] or module[name]
			if call ~= nil then
				instance[name] = function(service)
					local ok, err = xpcall(call, pluginGuard.traced, service)
					if not ok then self:disable(plugin, tostring(err)) end
				end
			end
		end

		local step = instance.step or module.step
		if step ~= nil then
			instance.step = function(service, now)
				if plugin.disabled then return nil, false end
				-- Every value the tick reads is passed on: a plugin that only moved what a canvas
				-- draws (a spinner turning) asks for a repaint, not a rebuild of the whole view.
				local ok, changed, busy, repaint, hidden = xpcall(step, pluginGuard.traced, service, now)
				if not ok then
					self:disable(plugin, tostring(changed))
					return nil, false
				end
				return changed, busy, repaint, hidden
			end
		end

		return instance
	end

	---@param reason string
	local function unmet(reason) self:disable(plugin, reason) end

	---@type beat.Service
	local guarded = { needs = module.needs, on = on, new = guardedNew, unmet = unmet }
	return guarded
end

---@param name string
---@param module beat.Service
---@param plugin beat.Plugin
---@return fun() undo
function Registry:addService(name, module, plugin)
	namespace(plugin, "service", name)
	local ok, err = serviceShape(module)
	if not ok then error(err, 0) end
	if self.services[name] ~= nil then error("service " .. name .. " is registered twice", 0) end

	-- Sorted, so a type two services claim is reported the same way every time. The shape check
	-- above has made sure every key is a string.
	---@type string[]
	local handles = {}
	for kind in pairs(module.on or {}) do
		handles[#handles + 1] = kind
	end
	table.sort(handles)
	for _, kind in ipairs(handles) do
		namespace(plugin, "message type", kind)
		if self.handled[kind] ~= nil then error("message type " .. kind .. " is already handled", 0) end
	end

	local registration = { value = guardService(self, module, plugin), plugin = plugin, handles = handles }
	self.services[name] = registration
	for _, kind in ipairs(handles) do self.handled[kind] = registration end

	return function()
		if self.services[name] == registration then self.services[name] = nil end
		for _, kind in ipairs(handles) do
			if self.handled[kind] == registration then self.handled[kind] = nil end
		end
	end
end

---@param kind string
---@param surface beat.PageSurface|string
---@param plugin beat.Plugin
---@return fun() undo
function Registry:addPage(kind, surface, plugin)
	namespace(plugin, "page", kind)
	-- A module name defers reading the page until it is first asked for; a table is checked now.
	if type(surface) ~= "string" then
		if not pageShape(surface) then error(pageProblem(surface), 0) end
		if not plugin.builtin then surface = pluginGuard.page(surface, plugin, self.disableFn) end
	end
	if self.pages[kind] ~= nil then error("page " .. kind .. " is registered twice", 0) end

	---@type beat.Registration<beat.PageSurface|string>
	local registration = { value = surface, plugin = plugin }
	self.pages[kind] = registration
	return function()
		if self.pages[kind] == registration then self.pages[kind] = nil end
	end
end

---@param name string
---@param surface beat.OverlaySurface|string
---@param plugin beat.Plugin
---@return fun() undo
function Registry:addOverlay(name, surface, plugin)
	namespace(plugin, "overlay", name)
	if type(surface) ~= "string" then
		if not overlayShape(surface) then error(overlayProblem(surface), 0) end
		if not plugin.builtin then surface = pluginGuard.overlay(surface, plugin, self.disableFn) end
	end
	if self.overlays[name] ~= nil then error("overlay " .. name .. " is registered twice", 0) end

	---@type beat.Registration<beat.OverlaySurface|string>
	local registration = { value = surface, plugin = plugin }
	self.overlays[name] = registration
	return function()
		if self.overlays[name] == registration then self.overlays[name] = nil end
	end
end

--- A widget a skin can put anywhere.
---@param kind string
---@param definition beat.WidgetDefinition
---@param plugin beat.Plugin
---@return fun() undo
function Registry:addWidget(kind, definition, plugin)
	namespace(plugin, "widget", kind)
	if type(definition) ~= "table" then error("a widget must be a table", 0) end
	if type(definition.label) ~= "string" then error("a widget needs a label", 0) end
	if type(definition.height) ~= "number" then error("a widget needs a height", 0) end
	if type(definition.draw) ~= "function" then error("a widget needs draw(app, ctx, place, key)", 0) end
	local draw = definition.draw
	local own = setmetatable({ icon = definition.icon or "add" }, { __index = definition }) --[[@as beat.WidgetDefinition]]
	if not plugin.builtin then
		own.draw = function(app, ctx, place, key)
			if plugin.disabled then return nil end
			local ok, made = xpcall(draw, pluginGuard.traced, app, ctx, place, key)
			if ok then return made end
			self:disable(plugin, tostring(made))
			return nil
		end
	end
	return widgets.add(kind, own)
end

---@param action beat.Action
---@param plugin beat.Plugin
---@return fun() undo
function Registry:addAction(action, plugin)
	if type(action) ~= "table" then error("an action must be a table", 0) end
	if type(action.menu) ~= "string" then error("an action needs a menu", 0) end
	if type(action.title) ~= "string" then error("an action needs a title", 0) end
	if action.icon ~= nil and type(action.icon) ~= "string" then error("an action's icon must be a glyph name", 0) end
	if action.order ~= nil and type(action.order) ~= "number" then error("an action's order must be a number", 0) end
	if action.tone ~= nil and type(action.tone) ~= "string" then error("an action's tone must be a theme colour", 0) end
	if action.quick and action.icon == nil then error("a quick action needs an icon", 0) end
	if action.when ~= nil and type(action.when) ~= "function" then error("an action's when must be a function", 0) end
	if type(action.message) ~= "table" and type(action.message) ~= "function" then
		error("an action needs a message or a function that makes one", 0)
	end

	local entry = {
		menu = action.menu,
		title = action.title,
		icon = action.icon,
		order = action.order or 100,
		tone = action.tone,
		quick = action.quick == true,
		when = action.when,
		message = action.message,
		plugin = plugin,
		index = #self.actionsList + 1
	}
	self.actionsList[#self.actionsList + 1] = entry

	return function()
		for at, candidate in ipairs(self.actionsList) do
			if candidate == entry then
				table.remove(self.actionsList, at)
				return
			end
		end
	end
end

---@param definition beat.ThemeDefinition
---@param plugin beat.Plugin
---@return fun() undo
function Registry:addTheme(definition, plugin)
	if type(definition) ~= "table" then error("a theme must be a table", 0) end
	if type(definition.name) ~= "string" or not definition.name:match("%w") then error("a theme needs a name", 0) end
	local id = "plugin:" .. plugin.name .. ":" .. definition.name:lower():gsub("[^%w]+", "-")
	for _, entry in ipairs(self.themesList) do
		if entry.id == id then error("theme " .. definition.name .. " is registered twice", 0) end
	end
	---@type beat.ThemeEntry
	local entry = { id = id, name = definition.name, definition = definition, plugin = plugin }
	self.themesList[#self.themesList + 1] = entry
	return function()
		for at, candidate in ipairs(self.themesList) do
			if candidate == entry then
				table.remove(self.themesList, at)
				return
			end
		end
	end
end

---@param key string
---@param message beat.AnyMessage
---@param plugin beat.Plugin
---@return fun() undo
function Registry:addKey(key, message, plugin)
	if type(key) ~= "string" or key == "" then error("a key needs a name", 0) end
	if type(message) ~= "table" or type(message.type) ~= "string" then error("a key needs a message", 0) end
	if self.keys[key] ~= nil then error("key " .. key .. " is registered twice", 0) end
	self.keys[key] = { message = message, plugin = plugin }
	return function() self.keys[key] = nil end
end

--- What a plugin made of a key. The app's own keys come first, so this is only asked for others.
---@param key string
---@param ctrl boolean
---@return beat.AnyMessage?
function Registry:keyMessage(key, ctrl)
	local entry = self.keys[ctrl ? "ctrl+" .. key : key]
	if entry == nil or entry.plugin.disabled then return nil end
	return entry.message
end

--- Whether a plugin that is not one of beat's own has this key.
---@param key string
---@return boolean
function Registry:hasOwnKey(key)
	local entry = self.keys[key]
	return entry ~= nil and not entry.plugin.disabled and not entry.plugin.builtin
end

---@class beat.SearchButton
---@field icon string
---@field message beat.AnyMessage

---@param button beat.SearchButton
---@param plugin beat.Plugin
---@return fun() undo
function Registry:addSearchButton(button, plugin)
	if type(button) ~= "table" or type(button.icon) ~= "string" then error("a search button needs an icon", 0) end
	if type(button.message) ~= "table" or type(button.message.type) ~= "string" then error("a search button needs a message", 0) end
	if self.searchEntry ~= nil then error("there is a search button already", 0) end
	self.searchEntry = { icon = button.icon, message = button.message, plugin = plugin }
	return function() self.searchEntry = nil end
end

--- The button in the search field, if a plugin has one.
---@return beat.SearchButton?
function Registry:searchButton()
	local entry = self.searchEntry
	return entry ~= nil and not entry.plugin.disabled and entry or nil
end

---@param name string
---@param definition beat.IconDefinition
---@param plugin beat.Plugin
---@return fun() undo
function Registry:addIcon(name, definition, plugin)
	if type(name) ~= "string" then error("an icon needs a name", 0) end
	if type(definition) ~= "table" then error("an icon must be a table", 0) end
	if type(definition.face) ~= "string" then error("an icon needs a face", 0) end
	if type(definition.codepoint) ~= "number" then error("an icon needs a codepoint", 0) end
	namespace(plugin, "icon", name)
	return icon.add(name, definition.face, definition.codepoint)
end

--- The themes plugins came with, in the order they came.
---@return beat.ThemeEntry[]
function Registry:themes()
	return self.themesList
end

---@param entry beat.NavEntry
---@param plugin beat.Plugin
---@return fun() undo
function Registry:addNav(entry, plugin)
	if type(entry) ~= "table" then error("a nav entry must be a table", 0) end
	if type(entry.id) ~= "string" then error("a nav entry needs an id", 0) end
	if type(entry.title) ~= "string" then error("a nav entry needs a title", 0) end
	if type(entry.icon) ~= "string" then error("a nav entry needs an icon", 0) end
	if type(entry.page) ~= "table" or type(entry.page.kind) ~= "string" then
		error("a nav entry needs a page route", 0)
	end
	if entry.order ~= nil and type(entry.order) ~= "number" then
		error("a nav entry's order must be a number", 0)
	end
	namespace(plugin, "nav", entry.id)

	for _, candidate in ipairs(self.navList) do
		if candidate.id == entry.id then error("nav entry " .. entry.id .. " is registered twice", 0) end
	end

	local registration = {
		id = entry.id,
		title = entry.title,
		icon = entry.icon,
		page = entry.page,
		order = entry.order or 100,
		plugin = plugin,
		index = #self.navList + 1
	}
	self.navList[#self.navList + 1] = registration
	self.navCache = nil

	return function()
		for at, candidate in ipairs(self.navList) do
			if candidate == registration then
				table.remove(self.navList, at)
				self.navCache = nil
				return
			end
		end
	end
end

--- The section of the settings a plugin asks for. A plugin has one; a second call
--- is a mistake rather than a second card. The registration is remembered with the plugin so a
--- failed setup takes the card back with everything else it registered.
---@param definition beat.PluginSettingsDefinition
---@param plugin beat.Plugin
---@return fun() undo
function Registry:addSettings(definition, plugin)
	if type(definition) ~= "table" then error("settings must be a table", 0) end
	if type(definition.defaults) ~= "table" then error("settings need defaults", 0) end
	if type(definition.view) ~= "function" then error("settings need view(app, ctx)", 0) end
	if type(definition.height) ~= "function" then error("settings need height(app, ctx)", 0) end
	if definition.title ~= nil and type(definition.title) ~= "string" then
		error("settings title must be a string", 0)
	end
	if self.settingsByName[plugin.name] ~= nil then
		error("plugin " .. plugin.name .. " registered settings twice", 0)
	end

	local view, height = definition.view, definition.height
	if not plugin.builtin then
		view = pluginGuard.setting(view, plugin, self.disableFn, pluginGuard.nothing)
		height = pluginGuard.setting(height, plugin, self.disableFn, || -> 0)
	end

	---@type beat.PluginSettings
	local entry = {
		plugin = plugin,
		title = definition.title or plugin.name,
		icon = type(definition.icon) == "string" and definition.icon or "viewGrid",
		keywords = type(definition.keywords) == "string" and definition.keywords or "",
		isBare = definition.isBare == true,
		defaults = definition.defaults,
		view = view,
		height = height,
		index = #self.settingsList + 1
	}
	self.settingsList[#self.settingsList + 1] = entry
	self.settingsByName[plugin.name] = entry
	self.settingsCache = nil

	return function()
		if self.settingsByName[plugin.name] == entry then self.settingsByName[plugin.name] = nil end
		for at, candidate in ipairs(self.settingsList) do
			if candidate == entry then
				table.remove(self.settingsList, at)
				self.settingsCache = nil
				return
			end
		end
	end
end

--- The sections of plugins in the settings, in the order their plugins registered them. A plugin
--- that has been switched off is not there: its hooks are not called any more.
---@return beat.PluginSettings[]
function Registry:settings()
	local cached = self.settingsCache
	if cached ~= nil then return cached end

	local list = {}
	for _, entry in ipairs(self.settingsList) do
		if not entry.plugin.disabled then list[#list + 1] = entry end
	end
	self.settingsCache = list
	return list
end

---@param kind string
---@param listener beat.Listener
---@param plugin beat.Plugin
---@return fun() undo
function Registry:addListener(kind, listener, plugin)
	if type(listener) ~= "function" then error("on needs a function", 0) end
	local list = self.listeners[kind]
	if list == nil then
		list = {}
		self.listeners[kind] = list
	end
	local entry = { fn = listener, plugin = plugin }
	list[#list + 1] = entry
	return function()
		for at, candidate in ipairs(list) do
			if candidate == entry then
				table.remove(list, at)
				return
			end
		end
	end
end

---@param kind string
---@param interceptor beat.Interceptor
---@param plugin beat.Plugin
---@return fun() undo
function Registry:addInterceptor(kind, interceptor, plugin)
	if type(interceptor) ~= "function" then error("intercept needs a function", 0) end
	local list = self.interceptors[kind]
	if list == nil then
		list = {}
		self.interceptors[kind] = list
	end
	local entry = { fn = interceptor, plugin = plugin }
	list[#list + 1] = entry
	return function()
		for at, candidate in ipairs(list) do
			if candidate == entry then
				table.remove(list, at)
				return
			end
		end
	end
end

---@param name string
---@return string
---@return string
local function splitName(name)
	local kind, target = name:match("^(%a+):(.+)$")
	local field = kind ~= nil and KINDS[kind] or nil
	if field == nil or target == nil then error("wrap and replace name a service:, page: or overlay:, not " .. tostring(name), 0) end
	return field, target
end

---@param name string
---@param fn fun(original: unknown): unknown
---@param plugin beat.Plugin
---@return fun() undo
function Registry:addWrap(name, fn, plugin)
	if type(fn) ~= "function" then error("wrap needs a function", 0) end
	local field, target = splitName(name)
	---@type table<string, table<string, beat.Registration<unknown>>>
	local tables = { services = self.services, pages = self.pages, overlays = self.overlays }
	local table_ = tables[field]
	if table_ == nil or table_[target] == nil then error("nothing is registered as " .. name, 0) end

	local mod = { kind = "wrap", fn = fn, plugin = plugin }
	local byName = self.modsByField[field]
	if byName == nil then error("unknown registration field " .. field, 0) end
	local list = byName[target]
	if list == nil then
		list = {}
		byName[target] = list
	end
	list[#list + 1] = mod

	return function()
		for at, candidate in ipairs(list) do
			if candidate == mod then
				table.remove(list, at)
				return
			end
		end
	end
end

---@param name string
---@param value unknown
---@param plugin beat.Plugin
---@return fun() undo
function Registry:addReplace(name, value, plugin)
	if value == nil then error("replace needs a value", 0) end
	local field, target = splitName(name)
	---@type table<string, table<string, beat.Registration<unknown>>>
	local tables = { services = self.services, pages = self.pages, overlays = self.overlays }
	local table_ = tables[field]
	if table_ == nil or table_[target] == nil then error("nothing is registered as " .. name, 0) end

	local mod = { kind = "replace", value = value, plugin = plugin }
	local byName = self.modsByField[field]
	if byName == nil then error("unknown registration field " .. field, 0) end
	local list = byName[target]
	if list == nil then
		list = {}
		byName[target] = list
	end
	list[#list + 1] = mod

	return function()
		for at, candidate in ipairs(list) do
			if candidate == mod then
				table.remove(list, at)
				return
			end
		end
	end
end

--- One plugin's change to a registered value: a replace ignores what was there, a wrap sees it.
---@generic T
---@param mod beat.Mod
---@param value T
---@param disable fun(plugin: beat.Plugin, reason: string)
---@param name string
---@param guard function? # `pluginGuard.page` or `pluginGuard.overlay`: of the kind the value is
---@return T
local function applyMod(mod, value, disable, name, guard)
	if mod.kind == "replace" then
		if guard == nil or mod.plugin.builtin then return mod.value end
		return guard(mod.value, mod.plugin, disable, value)
	end
	if mod.plugin.builtin then return mod.fn(value) end
	local ok, wrapped = xpcall(mod.fn, pluginGuard.traced, value)
	if not ok then
		disable(mod.plugin, tostring(wrapped))
	elseif wrapped == nil then
		disable(mod.plugin, "wrap returned nothing for " .. name)
	elseif guard == nil or wrapped == value then
		return wrapped
	else
		return guard(wrapped, mod.plugin, disable, value)
	end
	return value
end

-- Services are guarded where they are registered.
local GUARDS = { pages = pluginGuard.page, overlays = pluginGuard.overlay }

--- The mods registered for one value, applied over it in registration order.
---@generic T
---@param self beat.Registry
---@param field "services"|"pages"|"overlays"
---@param name string
---@param value T
---@return T
local function applyMods(self, field, name, value)
	local byName = self.modsByField[field]
	if byName == nil then return value end
	local list = byName[name]
	if list ~= nil then
		local disable = self.disableFn
		for _, mod in ipairs(list) do
			if not mod.plugin.disabled then
				value = applyMod(mod, value, disable, name, GUARDS[field])
			end
		end
	end
	return value
end

--- A surface registered by module name, read. An outside plugin's that cannot be read switches the
--- plugin off and is answered for, like one that raises.
---@generic T
---@param self beat.Registry
---@param plugin beat.Plugin
---@param name string
---@param check fun(value: unknown): T?, string?
---@param guard fun(surface: T, plugin: beat.Plugin, disable: fun(plugin: beat.Plugin, reason: string)): T
---@return T
local function readSurface(self, plugin, name, check, guard)
	if plugin.builtin then
		local module, problem = check(require(name))
		if module == nil then error(problem, 0) end
		return module
	end
	local ok, value = xpcall(require, pluginGuard.traced, name)
	local module, problem = nil, value
	if ok then module, problem = check(value) end
	if module == nil then
		self:disable(plugin, tostring(problem))
		module = {} --[[@as T]]
	end
	return guard(module, plugin, self.disableFn)
end

--- The page surface registered as `kind`, read from its module name on the first ask, with the
--- wraps and replacements plugins asked for.
---@param self beat.Registry
---@param kind string
---@return beat.PageSurface?
local function resolvePage(self, kind)
	local registration = self.pages[kind]
	if registration == nil then return nil end
	local value = registration.value
	-- A page registered by module name is read the first time something asks for it, so a launch
	-- does not compile every screen the app can open.
	if type(value) == "string" then
		value = readSurface(self, registration.plugin, value, checkedPage, pluginGuard.page)
		registration.value = value
	end
	return applyMods(self, "pages", kind, value)
end

--- The overlay surface registered as `name`, read from its module name on the first ask, with the
--- wraps and replacements plugins asked for.
---@param self beat.Registry
---@param name string
---@return beat.OverlaySurface?
local function resolveOverlay(self, name)
	local registration = self.overlays[name]
	if registration == nil then return nil end
	local value = registration.value
	if type(value) == "string" then
		value = readSurface(self, registration.plugin, value, checkedOverlay, pluginGuard.overlay)
		registration.value = value
	end
	return applyMods(self, "overlays", name, value)
end

--- The service module registered as `name`, with the wraps and replacements plugins asked for.
---@param self beat.Registry
---@param name string
---@return beat.Service?
local function resolveService(self, name)
	local registration = self.services[name]
	if registration == nil then return nil end
	return applyMods(self, "services", name, registration.value)
end

--- Whether a page is registered for a kind: a saved page whose plugin is gone has none.
---@param kind string
---@return boolean
function Registry:hasPage(kind)
	return self.pages[kind] ~= nil
end

--- Whether a page is one of beat's own.
---@param kind string
---@return boolean
function Registry:isBuiltInPage(kind)
	local registration = self.pages[kind]
	return registration ~= nil and registration.plugin.builtin
end

---@param kind string
---@return beat.PageSurface
function Registry:page(kind)
	local surface = resolvePage(self, kind)
	if surface == nil then error("no page is registered for " .. tostring(kind), 2) end
	return surface
end

--- The same for what a skin can arrange: a page, or the full player, which is over all of them.
---@param kind string
---@return beat.PageSurface
function Registry:surfaceOf(kind)
	if kind == "player" then return require("beat.app.overlays.now_playing").page end
	return self:page(kind)
end

---@param name string
---@return beat.OverlaySurface
function Registry:overlay(name)
	local surface = resolveOverlay(self, name)
	if surface == nil then error("no overlay is registered as " .. tostring(name), 2) end
	return surface
end

--- Every service, resolved with the wraps and replacements plugins asked for, ready for
--- `ServiceCollection` to work out the order they are made in.
---@return table<string, beat.Service>
function Registry:serviceModules()
	local services = {}
	for name in pairs(self.services) do
		local service = resolveService(self, name)
		if service ~= nil then services[name] = service end
	end
	return services
end

--- One entry ahead of another: by the order it asked for, then by when it was registered. It is
--- one function for every list a registry sorts, so a menu opening does not make a comparator.
---@param a { order: number, index: number }
---@param b { order: number, index: number }
---@return boolean
local function byOrder(a, b)
	if a.order ~= b.order then return a.order < b.order end
	return a.index < b.index
end

--- The entries a menu shows, in order. An entry whose plugin has been switched off, or whose
--- `when` says no, is not there.
---@param menu string
---@param ctx beat.MenuContext
---@return beat.MenuAction[]
function Registry:actions(menu, ctx)
	---@type beat.MenuActionSlot[]
	local shown = {}
	for _, entry in ipairs(self.actionsList) do
		if entry.menu == menu and not entry.plugin.disabled then
			local visible = true
			if entry.when ~= nil then
				if entry.plugin.builtin then
					visible = entry.when(ctx, self.app) == true
				else
					local ok, result = xpcall(entry.when, pluginGuard.traced, ctx, self.app)
					if not ok then
						self:disable(entry.plugin, tostring(result))
						visible = false
					else
						visible = result == true
					end
				end
			end

			if visible then
				local message = entry.message
				if type(message) == "function" then
					if entry.plugin.builtin then
						message = message(ctx, self.app)
					else
						local ok, result = xpcall(message, pluginGuard.traced, ctx, self.app)
						if not ok then
							self:disable(entry.plugin, tostring(result))
							message = nil
						else
							message = result
						end
					end
				end
				if type(message) == "table" then
					shown[#shown + 1] = { entry = entry, message = message, order = entry.order, index = entry.index }
				end
			end
		end
	end

	table.sort(shown, byOrder)

	---@type beat.MenuAction[]
	local actions = {}
	for at = 1, #shown do
		local item = shown[at]
		actions[at] = {
			title = item.entry.title,
			icon = item.entry.icon,
			message = item.message,
			tone = item.entry.tone,
			quick = item.entry.quick
		}
	end
	return actions
end

--- The destinations a sidebar shows after the built-in ones, in the order they asked for. An
--- entry whose plugin has been switched off is not there.
---@return beat.NavEntry[]
function Registry:nav()
	local cached = self.navCache
	if cached ~= nil then return cached end

	---@type beat.NavRegistration[]
	local entries = {}
	for _, entry in ipairs(self.navList) do
		if not entry.plugin.disabled then entries[#entries + 1] = entry end
	end
	table.sort(entries, byOrder)
	self.navCache = entries
	return entries
end

--- The runners for a message's interceptors, from `at` down the list. It is a module-level function
--- rather than one made per message, so a message with no interceptors costs a table lookup and no
--- closure of its own.
---@param self beat.Registry
---@param list beat.InterceptorEntry[]
---@param message beat.AnyMessage
---@param app beat.App
---@param at number
---@param current beat.AnyMessage
---@return boolean proceed
---@return beat.AnyMessage message
local function runInterceptors(self, list, message, app, at, current)
	while at <= #list do
		local entry = list[at]
		if entry.plugin.disabled then
			at += 1
		else
			local proceeded, result, delivered = false, true, current
			---@param next beat.AnyMessage?
			---@return boolean proceed
			---@return beat.AnyMessage message
			local function proceed(next)
				if proceeded then return result, delivered end
				proceeded = true
				result, delivered = runInterceptors(self, list, message, app, at + 1, next or current)
				return result, delivered
			end

			if entry.plugin.builtin then
				entry.fn(current, app, proceed)
			else
				local ok, err = xpcall(entry.fn, pluginGuard.traced, current, app, proceed)
				if not ok then
					self:disable(entry.plugin, tostring(err))
					if not proceeded then
						proceeded = true
						result, delivered = runInterceptors(self, list, message, app, at + 1, current)
					end
				end
			end

			if not proceeded then return false, current end
			return result, delivered
		end
	end
	return true, current
end

--- Runs the interceptors for a message before it is delivered. `continue` is how one passes the
--- message on, possibly changed; not calling it cancels the message for everything below.
---@param message beat.AnyMessage
---@param app beat.App
---@return boolean proceed
---@return beat.AnyMessage message
function Registry:intercept(message, app)
	local list = self.interceptors[message.type]
	if list == nil then return true, message end
	return runInterceptors(self, list, message, app, 1, message)
end

--- Calls the listeners for a message after it has been delivered.
---@param message beat.AnyMessage
---@param app beat.App
function Registry:notify(message, app)
	local list = self.listeners[message.type]
	if list == nil then return end
	for _, entry in ipairs(list) do
		if not entry.plugin.disabled then
			if entry.plugin.builtin then
				entry.fn(message, app)
			else
				local ok, err = xpcall(entry.fn, pluginGuard.traced, message, app)
				if not ok then self:disable(entry.plugin, tostring(err)) end
			end
		end
	end
end

return Registry
