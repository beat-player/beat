# Writing beat plugins

beat is a LuaJIT application built with [lde](https://lde.sh). A plugin is a Lua package whose
entry module returns a plugin table. It is built into one file with `lde bundle` and loaded from
beat's config directory at startup; nothing in beat has to change for a plugin to add a service,
a page, an overlay, menu entries, a sidebar destination or a settings card.

Settings → Plugins lists built-ins and installed user plugins, switches optional built-ins on or
off, and has an **Add a plugin** card for installing a bundle from a URL, importing a `.lua` file,
dropping one onto the page, or opening the plugins folder. Installed plugins have a **Remove**
button. A running app only changes plugins by being rebuilt, so applying a switch, installing,
importing or removing restarts the app in place.

## Package layout

A plugin is an ordinary lde package with `src/init.lua` as its entry:

```text
my-plugin/
  lde.json
  src/
    init.lua
    client.lua
    pages/search.lua
  tests/
  AGENTS.md
  README.md
```

`lde.json` lists beat as a **devDependency**, not a runtime dependency:

```json
{
  "name": "my-plugin",
  "version": "0.1.0",
  "devDependencies": {
    "beat": { "git": "https://github.com/bycruz/beat" },
    "lde-test": { "git": "https://github.com/lde-org/lde" }
  }
}
```

beat is a devDependency because the host already contains `beat`, `beat-ui`, `wonderland`, `json`,
`fs`, `path`, `treble`, `threading` and the other host modules. lde finds `packages/beat` by name
in the git checkout, so `require("beat")` and the host packages type-check and resolve locally
without beat being copied into the bundle. At runtime the host's copies win over any bundled
copy: `src/app/plugin_files.lua` refuses to let a bundle replace a module beat already provides.

`src/init.lua` returns `beat.plugin{...}`:

```lua
local beat = require("beat")
local search = require("my-plugin.search")

return beat.plugin({
	name = "my-plugin",
	version = "0.1.0",
	author = "Your Name",
	description = "One line for the list of plugins",
	requires = { core = "^1.0.0", library = "^1.0.0" }, -- optional plugin version gates
	---@param handle beat.PluginHandle
	setup = function(handle)
		handle.service("my-plugin:search", search)
		handle.nav({
			id = "my-plugin:search",
			title = "My Plugin",
			icon = "search",
			page = { kind = "my-plugin:search" },
			order = 50
		})
		handle.page("my-plugin:search", "my-plugin.pages.search")
	end
})
```

`name` is required and is the prefix of every name an outside plugin registers. `version` is
`major.minor.patch`. `requires` names other plugins and version ranges (`^1.0.0`, `~1.2`, `>=1`); a
plugin whose requirement is missing or does not match is listed as "Doesn't fit" and not set up.
`setup` receives only the handle. A mistake in a built-in stops the app; a mistake in an outside
plugin is reported and its registrations are rolled back.

An outside plugin that raises later is switched off until the next start, wherever its code was
called from: a service, a page, an overlay, its settings, a menu entry, a click handler or a
canvas. beat goes on without it: its page says that it stopped working, a page or overlay it
wrapped is the original again, and the error is in `beat.log`. A notification
opens the error with its traceback and a button that copies both, and so do the plugin's page and its row
among the plugins. A service
whose `needs` names something this version of beat does not have is switched off the same way.

An outside plugin must namespace its own services, message types, pages, overlays and nav ids
with `name .. ":"` — `handle.service("my-plugin:search", ...)`, `handle.page("my-plugin:search", ...)`,
a message type `{ type = "my-plugin:done", custom = true }`. Actions, keys, listeners, interceptors,
settings, wraps and replaces are not namespaced.

### `handle.file`

`handle.file` is the absolute path of the bundle file the plugin was loaded from. It is `nil` for
built-ins and for plugins a caller passed directly to the app. A plugin can keep it to load its
own modules in a worker thread:

```lua
---@param handle beat.PluginHandle
setup = function(handle)
	local file = assert(handle.file)
	handle.service("my-plugin:work", makeService(file))
end
```

## Handle registrations

Every registration returns an undo that is used if `setup` fails partway, so registering two
things and then raising leaves nothing behind.

### `handle.service(name, module)`

A service is the plugin's state and behaviour. It is `{ needs?, new(deps), on?, step? }`; `new`
receives only the dependency names listed in `needs`, and each message type in `on` has one owner.
Built-in services available to `needs` include `http`, `toasts`, `scan`, `library`, `tasks`,
`playback`, `collections`, `settings`, `appearance`, and provided values `emit`, `messages`,
`options`, `registry`, `settingsValues`, `app`, `window`, `pointer`. Steps run on the UI ticker in
dependency order; `step` returns `(changed?, busyOrDelay?, repaint?, hiddenBusy?)`. `flush`,
`close` and `release` are called when settings are saved, the app is rebuilt, or it shuts down.

From `src/plugins/lastfm.lua`:

```lua
return beat.plugin({
	name = "lastfm",
	version = "1.0.0",
	requires = { core = "^1.0.0", playback = "^1.0.0" },
	setup = function(handle)
		handle.service("lastfm", require("my-plugin.service"))
	end
})
```

A service module is ordinary Lua, for example:

```lua
---@class my.Service
---@field toasts beat.ToastsService
local Service = {}
Service.__index = Service
Service.needs = { "toasts", "emit" }

---@param deps { toasts: beat.ToastsService, emit: fun(message: beat.AnyMessage) }
function Service.new(deps)
	return setmetatable({ toasts = deps.toasts, emit = deps.emit }, Service)
end

Service.on = {
	["my-plugin:refresh"] = function(self, message)
		self.toasts:show("refreshed")
	end
}

return Service
```

### Skins of other apps

A plugin can teach beat to add skins made for something else. It puts a format into the `themeInstall` service, under what
the names of such files end with. From then on they can be dropped, chosen and pasted as links where skins are added:

```lua
handle.service("my-plugin:skins", {
	needs = { "themeInstall" },
	new = function(deps)
		deps.themeInstall.formats.xyz = {
			-- Comes to the name of the skin's file in `folder`, or nil and why not.
			open = function(file, folder, name)
				return threading.spawn(function() ... end)
			end
		}
		return {}
	end
})
```

`beat.app.services.appearance.skin_archive` has what that takes, also in a thread: `open` reads a zip and `save` puts a skin
and its images in the folder.

### `handle.page(kind, surfaceOrModule)`

A page's surface has `new(app, page)`, optional `update(app, page, message)`, `leave(app, page)`,
`view(app, page, window): wonderland.Element`, optional `header(app, page, window)` and `key`.
`update` returns `true` when it consumed the message. A module name string is read lazily the
first time the page is shown. From `src/plugins/core.lua`:

```lua
handle.page("settings", "beat.app.pages.settings")
```

An outside plugin registers `handle.page("my-plugin:search", "my-plugin.pages.search")` and draws
with wonderland and `require("beat-ui")` components using `app:ui(window)`. A page reads its
library through `app.services.library`, sends messages with `app:act(...)`, and gets its own state
from `new`.

The search field at the top of the window looks through the library. A page can have it for itself while it is open, as the
settings do:

```lua
page.search = {
	field = "my-plugin:search", -- its name, for app:focusField
	placeholder = "Search my plugin",
	value = function(app, page) return page.state.query or "" end,
	typed = function(value) return { type = "my-plugin:typed", custom = true, value = value } end
}
```

`typed` is sent for every letter, and your page's `update` gets it. A skin can leave that field out, and a phone has none: draw one
of your own there if you can't do without it.

A skin can put things around a page, and arrange it when the page says what it is made of. `parts` has each by name, with a
`label`, an `icon`, a `view(app, page, window, width, widget, top)` and a `height` with the same arguments but the last. A part
with a `height` isn't built while it is scrolled out of sight; one without answers its height after its element. `layout` is
where they are without a skin:

```lua
page.parts = {
	list = { label = "Downloads", icon = "library", height = |app, page, window, width| -> 400, view = |app, page, window, width| -> drawList(app, width) }
}
page.layout = { items = { { widget = "part", part = "list" } } }
```

### `handle.overlay(name, surfaceOrModule)`

An overlay has `new(app, params)` (return `nil` to refuse opening), optional `update`, `view`,
`close`; optional `light`, `anchored`, `fullscreen` flags. From `src/plugins/core.lua`:

```lua
handle.overlay("accent_picker", "beat.app.overlays.accent_picker")
```

`App:open(name, params)` passes the opening message as `params`; `App:close(name)` closes it.
An outside plugin names its overlay `"my-plugin:card"`.

### `handle.action(action)`

Adds an entry to a context menu. The menu is `"album"`, `"track"`, `"artist"` or `"playlist"`; `message` is a
message table or a function `(ctx, app) -> message` evaluated when the menu opens. From
`src/plugins/metadata.lua`:

```lua
handle.action({
	menu = "album",
	title = "Edit metadata",
	icon = "edit",
	order = 60,
	quick = true,
	message = |ctx| -> { type = "open", overlay = "metadata_editor", kind = "album", id = assert(ctx.album).id }
})
```

`ctx` carries `album`, `track`, `artist` or `playlist` for the item the menu was opened on; `tone = "danger"`
styles destructive entries. `quick = true` puts it among the icons at the top of the menu instead of in
the list, and its title is shown when the pointer is on it: for the few things done all the time.

### `handle.widget(kind, definition)`

Adds a widget that a skin can put in the bars, beside the page, on a page and in the full player, like beat's own. The skin editor
offers it too. An outside plugin's is called `"my-plugin:moon"`, and that is what a skin writes:
`{ "widget": "my-plugin:moon", "size": 40 }`.

```lua
handle.widget("my-plugin:moon", {
	label = "Moon", -- in the skin editor
	icon = "star",
	height = 40, -- unless the skin says another, before the scale
	width = 40, -- in a bar; beside the page and on one it is as wide as that
	fields = { size = { 8, 200 }, width = { 8, 600 }, height = { 8, 600 }, phase = { new = true, full = true } },
	options = { { key = "size", label = "Size", least = 8, most = 200, default = 40 } },
	draw = function(app, ctx, place, key)
		return div():style(sty():w(place.width):h(place.height)):canvas(moon)
	end
})
```

`fields` says what a skin can write: a number between two others, one of some words, or a function that answers the value, or
nothing when it is wrong. `beat.app.services.appearance.widgets` has some in `checks`: `width`, `color`, `font`, `weight`, `side`
and `boolean`. `options` are what the editor shows for it: a number with `least` and `most`, `choices`, or else a switch.
`place.widget` has what the skin wrote, and `key` is another one for each place it is in. `draw` is called with every view, so keep
what you can, and let what moves be a canvas. A widget without its plugin is left out, and the skin says so.

### `handle.nav(entry)`

Adds a destination to the desktop sidebar. On phones it is listed in the **More** tab's menu
instead of adding a tab to the bottom bar, which stays the app's own five tabs (Home, Library,
Playlists, Search, More); built-in destinations keep their places. `id` must be
`name .. ":" .. suffix`, `icon` is a beat-ui glyph name (`search`, `library`, `star`, ...), and
`page` is a route-like table whose `kind` is the plugin's page. `order` places it after the
built-in destinations.

```lua
handle.nav({
	id = "my-plugin:search",
	title = "My Plugin",
	icon = "search",
	page = { kind = "my-plugin:search" },
	order = 50
})
```

### `handle.theme(definition)`

Adds a theme. The definition is what a [theme file](themes.md) says, as a table, with every key it can have:

```lua
handle.theme({
	name = "Late Autumn",
	base = "night",
	corners = "round",
	colors = { bg = "#201008", accent = "album +10" }
})
```

It is listed with the others. It can't be edited in place, but anyone can copy it and change the copy. `name`
is required and must not be one the plugin has already used.

### `handle.key(key, message)`

Sends a message when a key is pressed and no text field has the keyboard: `"v"`, or `"ctrl+m"` for one held
with Ctrl. The few keys beat always has, like Space and Esc, cannot be taken, and neither can one that another plugin has. Any
of the [others](keys.md) is yours if you ask for it, unless someone has given it to something else themselves.
With keys that have no letters, typing starts a search, and a letter you ask for can no longer be the first of one: prefer Ctrl.

What your page or panel has to click is reached with the keyboard without you doing anything. Something that only
listens to `onMouseDown`, as a list with rows to drag does, says what the keys do with its `data`:

```lua
div():data({
	press = { type = "jumpTrack", trackId = track.id },           -- Enter
	remove = { type = "queueRemove", index = index },             -- Delete
	move = function(by) return { type = "queueMove", from = index, to = index + by } end -- Alt+Up and Alt+Down
})
```

```lua
handle.key("v", { type = "my-plugin:listen", custom = true })
```

### `handle.searchButton(button)`

Puts a button into the search field, for as long as nothing is typed in it. There is only room for one.

```lua
handle.searchButton({ icon = "microphone", message = { type = "my-plugin:listen", custom = true } })
```

### Using the theme

Draw with the theme that is on rather than with colors of your own, and your plugin looks right in all of
them. It is `app.services.appearance.theme`, or `appearance` in a service's `needs`:

| | |
|---|---|
| `theme:color("surface")`, `theme:color("text", 0.5)` | A color by its [name](themes.md#colors), and how opaque |
| `theme:fill(style, "surface")` | Fills a box with a color, or with its [gradient](themes.md#gradients) if the theme has one |
| `theme.accentInk` | What to write on the accent |
| `theme:px(12)`, `theme:type("sm")` | A size, and a text size, at the theme's scale |
| `theme:space(48)` | How tall a row is, or the room between things, which follows the theme's spacing as well |
| `theme:radius("md")`, `theme:stroke()` | A corner, and a line's thickness. Name the [part](themes.md#parts-with-a-style-of-their-own) it belongs to if it is one: `theme:radius("sm", "buttons")`, `theme:stroke("cards")` |
| `theme:s()` | A text style in the theme's font |

Read it each time you draw. It is another table whenever anything about the theme changes, which can be every
track for one that is made from the cover, so don't keep it, or a color from it, between frames.

### `handle.settings(definition)`

Gives your plugin a section of its own in the settings, under beat's. People go there from the menu, or with the button in the list
of plugins. It is called `title`, with the [icon](themes.md#icons) named `icon` before it. The search in the settings finds it by that, its
description, and whatever else is in `keywords`. It can be as tall as you need. It is
put into a card; with `isBare = true` it isn't, for one that has cards of its own.

`defaults` are merged into the plugin's saved values under `settings.json`'s `plugins[name]`. `view(app, ctx)` returns a
wonderland element and `height(app, ctx)` its height; `ctx` is
`{ plugin, values, width, set(key, value) }`. `ctx.set` returns a `pluginSetting` message that saves
the JSON value and redraws the page.

```lua
handle.settings({
	title = "My plugin",
	icon = "star",
	keywords = "badges limit",
	defaults = { showBadges = true, limit = 20 },
	---@param app beat.App
	---@param ctx beat.PluginSettingsContext
	view = function(app, ctx)
		local theme = app.services.appearance.theme
		return div():style(sty():row():w(ctx.width):h(40):gap(theme:px(10)):align("center")):children({
			text("Show badges"):style(theme:s():text(theme:type("sm")):fg(theme:color("text"))),
			ui.button(app:ui(app.window), {
				label = ctx.values.showBadges == true and "On" or "Off",
				onClick = ctx.set("showBadges", not (ctx.values.showBadges == true)),
				width = theme:px(80)
			})
		})
	end,
	height = function() return 40 end
})
```

### `handle.on(kind, listener)`

Hears a message after it has been delivered, with `(message, app)`. Useful for reacting to
`libraryChanged`, `trackStarted`, a plugin's own message or any built-in message:

```lua
handle.on("libraryChanged", function(_message, app)
	local library = app.services.library.current
	if library ~= nil then app:act({ type = "toast", text = "Library updated" }) end
end)
```

### `handle.intercept(kind, interceptor)`

Sees a message before delivery as `(message, app, continue)`. Call `continue(message?)` to pass
it on (optionally replacing it) or return without calling it to cancel it. From the plugin API
tests, in the shape built-ins use for hooks:

```lua
handle.intercept("playAlbum", function(message, app, continue)
	if message.shuffle ~= true then
		app:act({ type = "playAlbum", id = message.id, shuffle = true })
		return
	end
	continue(message)
end)
```

### `handle.wrap(name, fn)` and `handle.replace(name, value)`

Change a value another plugin registered. `name` is `service:<name>`, `page:<kind>` or
`overlay:<name>`; `wrap` receives the original and returns the new value, `replace` supplies a
value without seeing the original. Both run in registration order. A wrap that raises or returns
`nil` disables the wrapping plugin and leaves the original in place. Typical uses are wrapping a
page's `view` or a service's method:

```lua
handle.wrap("page:home", function(original)
	local view = original --[[@as beat.PageSurface]]
	return {
		key = view.key,
		new = view.new,
		update = view.update,
		leave = view.leave,
		header = view.header,
		view = function(app, page, window)
			-- draw something over or beside the original element
			return view.view(app, page, window)
		end
	}
end)
```

## Messages a plugin can send

Messages are tables with a `type`; `app:act(message)` (or the `emit` dependency in a service) delivers
them through interceptors, overlays, the current page, the owning service and listeners. A plugin's
own message type uses `custom = true` so lye accepts it through `beat.AnyMessage`; the service that
owns it registers the handler in its `on` map. For example:

```lua
---@class MyPluginDoneMessage: beat.MessageFields
---@field const type "my-plugin:done"
---@field count number
-- send: app:act({ type = "my-plugin:done", count = 3, custom = true })
```

The built-in messages plugins most often send:

- **Toast** `{ type = "toast", text = "…", tone = "info" | "error" }`: a short message that slides
  in at the top right. `"error"` stays longer and is logged. `toasts:show(text, tone)` does the
  same from a service that needs `toasts`.
- **Write tags** `{ type = "writeMetadata", trackIds = { … }, changes = { … } }`: rewrites the
  files of the tracks on a worker and updates the library and queue without rescanning. `changes`
  are `title`, `artist`, `album`, `albumArtist`, `track`, `trackCount`, `disc`, `date`, `genre`,
  `comment`: `nil` leaves a field unchanged, `false` removes it, a value sets it. Supported files
  are MP3 (ID3v2), FLAC, Ogg Vorbis/Opus and MP4/M4A; WAV/RIFF and raw AAC are not writable. The
  service is `metadata`; the message needs track ids already in the library:
  `library:track(id)` / `library.tracks`. For a file that is not in the library yet, add its
  folder with `libraryAddFolder`, wait for `libraryChanged`, find the track by `track.path`, then
  send `writeMetadata` with its `id`.
- **Match on MusicBrainz** `{ type = "musicbrainz:matchAlbum", albumId = album.id, auto = true }`:
  tags one library album from MusicBrainz. With `auto = true` a high-confidence match is written at
  once, and anything less shows a toast that opens the match dialog when clicked; `auto = false`
  opens the dialog. The person can switch the plugin off, so check
  `app.registry:hasPlugin("musicbrainz")` first.
- **Add a folder to the library** `{ type = "libraryAddFolder", path = folder }`: scans one folder
  and replaces the tracks already under it while leaving the rest of the library, the queue and
  what is playing alone. It works before a library exists (it makes one using the settings' root,
  or the folder itself), shows its own progress and toast, saves the cache and emits
  `libraryChanged`. It refuses while a full scan is running. `scan:addFolder(folder)` is the same
  operation from a service that needs `scan`.
- **Full scan** `{ type = "rescan" }` or `{ type = "startScan", root = path }`: rescans the library
  root or switches to a new root. `{ type = "pickFolder", reply = "my-plugin:folder" }` asks the
  user for a folder and answers with `{ type = "my-plugin:folder", path = folder? }`.
- **Navigation** `{ type = "navigate", page = { kind = "my-plugin:search" } }`,
  `{ type = "open", overlay = "my-plugin:card", … }`, `{ type = "openURL", url = … }` is handled by
  the system service, and `{ type = "pluginSetting", plugin = name, key = key, value = value }`
  saves a plugin setting. A plugin can also emit `pluginEnabled` to switch a folder plugin on or
  off for the next start, though the list of plugins normally does that.

## Using the HTTP service

Declare `needs = { "http", ... }` on a service; the app constructs its dependencies before the
service. The shared service runs up to four transfers at once on the UI tick and hands results
back on the ticker thread. `request` returns a handle with `cancel()`; `download` writes to
`<path>.part` and moves it to `<path>` only on success, so a failed transfer leaves no partial
file where the library or loader can see it. Successful HTTP statuses are required for `http://`
and `https://`; `file://` lacks a status line and is allowed.

```lua
---@field http beat.HttpService
local Service = {}
Service.needs = { "http", "emit" }

function Service:fetch(url)
	self.http:request({
		url = url,
		headers = { ["Accept"] = "application/json" },
		---@param response beat.HttpResponse
		onDone = function(response)
			if response.error ~= nil then
				self.emit({ type = "toast", text = "Download failed: " .. response.error, tone = "error" })
				return
			end
			-- response.status, response.body
		end
	})
end

function Service:download(url, path)
	self.http:download({
		url = url,
		path = path,
		---@param received number
		---@param total number?
		onProgress = function(received, total) end,
		---@param ok boolean
		---@param err string?
		onDone = function(ok, err)
			if not ok then self.emit({ type = "toast", text = err or "download failed", tone = "error" }) end
		end
	})
end
```

Requests time out after 30 seconds and send a browser-like user agent, unless `headers` has another.
There is no rate limiter in the shared service and no custom timeout; a plugin that needs those owns its
own `fetch` batch, as `src/app/services/lastfm/client.lua` does.

## Blocking work and worker threads

Never block the UI thread: the UI ticker draws frames and delivers every message. `threading`
gives plugins `threading.spawn(fn)`, `threading.pool(count, fn)` with
`pool:run(...) -> PoolHandle?`, and `threading.channel()`. Workers are fresh Lua states with the
standard libraries, the copied `package.path` and `package.cpath`, and host modules in a compiled
build; they do **not** share the main state's `package.preload`, so a plugin's bundled modules
are not `require`-able in a worker until the worker loads the bundle itself.

That is what `handle.file` is for. In a worker, `dofile(handle.file)` runs the bundle, which puts
the plugin's own modules into that worker's `package.preload`, runs its native-library extraction
and updates `package.cpath`, and returns the plugin table. Capture `handle.file` as a string in
the worker function (upvalues are copied by value and must be strings, numbers, booleans or tables
of those):

```lua
local threading = require("threading")
local fs = require("fs")

---@param file string # handle.file
---@param folder string
---@return string[]
local function worker(file, folder)
	dofile(file)
	local client = require("my-plugin.client") -- the bundle's own module, now preloaded
	return client.scanFolder(folder)
end
```

Run it from a service:

```lua
---@field pool threading.Pool?
---@field job threading.PoolHandle?

function Service:start(file, folder)
	self.pool = self.pool or threading.pool(1, worker)
	self.job = assert(self.pool:run(file, folder))
end

function Service:step()
	local job = self.job
	if job == nil then return false end
	if not job:done() then return false, true end
	self.job = nil
	local ok, result = pcall(job.join, job)
	if not ok then self.toasts:show(tostring(result), "error") end
	-- update state and wake the page
	return true
end

function Service:close()
	if self.pool ~= nil then self.pool:close(); self.pool = nil end
end
```

A job's arguments and results are copied with `string.buffer`, so they must be plain values. For
long work, post progress through a channel or poll the pool from `step` rather than joining on
the UI thread. Prefer a worker pool sized to the work; a pool's `run` returns `nil` when all its
workers are busy.

## Native libraries in bundles

Dependencies with native code (for example an FFI library) are built per target by lde. A bundle
made with `lde bundle` embeds those `.so`/`.dll`/`.dylib` files as bytes; when the bundle runs,
its loader extracts them into a hidden `.lde-native` folder beside the bundle file and puts that
folder at the front of `package.cpath` before any module is required. Because the bundle lives in
beat's plugins folder, `.lde-native` is written beside it there too — on Android that is beat's
app-private config folder, which is where loading native libraries is allowed.

Keep these rules in mind:

- **One bundle per platform.** Native bytes are for the target they were built for. Build with
  `lde bundle --target <target>` (for example `android-aarch64` or `windows-x86-64`) and publish a
  bundle per platform alongside a pure-Lua fallback where needed.
- **Prefer an FFI C ABI over Lua C modules.** An FFI library needs only the platform's C ABI and
  works from LuaJIT without linking to Lua symbols; a Lua C module is tied to the exact LuaJIT
  version and ABI and is easier to get wrong across platforms. Load FFI libraries from the
  extracted folder (next to the bundle in `.lde-native`) rather than from system paths.
- **iOS cannot load plugin native libraries.** iOS forbids loading executable code from the app's
  writable container, so native-dependent plugins cannot run there; keep plugin features behind a
  lazy `require` and report a clear message when the platform is iOS.
- **Android loads them from the app-private plugins folder.** Install the bundle there (the
  normal plugins folder); native modules extracted anywhere else on Android are not loadable.

## Types and lye

Beat ships its type annotations in its Lua sources. With beat in `devDependencies`, lde links it
into `target/` and lye resolves `require("beat")`, host modules and their types automatically:

- `require("beat")` is `beat.PluginApi.plugin(definition: beat.PluginModule)`; `setup` receives
  `beat.PluginHandle`.
- `beat.PluginHandle` types every registration method and `file`; `beat.PageSurface`,
  `beat.OverlaySurface`, `beat.Action`, `beat.Listener`, `beat.Interceptor`,
  `beat.PluginSettingsDefinition`, `beat.PluginSettingsContext`, `beat.Service` and
  `beat.ServiceInstance` cover the rest.
- `beat.App`, `beat.Services`, `beat.PageState`, `beat.Route`, `beat.Message`, `beat.AnyMessage`
  and each message class describe app state and messages. Custom message classes extend
  `beat.MessageFields` and are passed with `custom = true`.
- `treble.audio` (including `treble.TagChanges` and `treble.audio.Inspect`), `beat-ui` props and
  wonderland elements have their own types.

Annotate callback parameters (especially `setup`'s handle) with the beat types and run `lye check`
on the package. When working against an unreleased checkout of beat, point the devDependency at
that checkout locally (for example `{"path": "/path/to/beat/packages/beat"}`) and restore the git
form before publishing. Do not hide errors with casts or `---@diagnostic`.

## Building and distributing

From the plugin package, build a single-file bundle with lde:

```sh
lde bundle                         # ./my-plugin.lua for this platform
lde bundle --outfile my-plugin.lua
lde bundle --target android-aarch64 --outfile my-plugin-android-aarch64.lua
```

The default entry is `src/init.lua` (or `bin` in `lde.json`). The bundle includes the plugin's
modules and its runtime dependencies' modules; host modules such as `beat`, `beat-ui` and
`wonderland` are still bundled by lde but are ignored by beat's loader in favour of the host's
copies. Avoid `--bytecode` unless the bundle is guaranteed to run under the same LuaJIT build as
beat: bytecode from another LuaJIT is rejected with a message saying so.

A typical release workflow builds each platform's bundle and attaches them to a GitHub Release,
for example `my-plugin.lua`, `my-plugin-android-aarch64.lua` and `my-plugin-windows-x86-64.lua`.
The release asset download URL ends in `.lua` and can be pasted directly into beat's install
field.

## Installing plugins

- **From the folder:** open Settings → Plugins → **Open folder** and drop the `.lua` bundle into
  the plugins folder (on Android the Files app opens it, on Linux it is `~/.config/beat/plugins`, on macOS `~/Library/Application
  Support/beat/plugins`, on Windows `%APPDATA%\beat\plugins`). Restart beat, or use the page's
  Restart button after a change. Every `*.lua` file directly in that folder is a plugin; files
  are loaded in file-name order. A file that raises or does not return a plugin is listed as
  Failed with its error and can be switched off by file name.
- **From a URL:** on Settings → Plugins, paste a link ending in `.lua` into **Install from URL**
  in the **Add a plugin** card and press **Install**. beat downloads it with the shared HTTP
  service (atomically through a `.part` file) into the plugins folder under the URL's file name,
  refuses names that do not end in `.lua` and names that would replace a built-in plugin (a bundle
  that declares a built-in's name under another file name is listed as Skipped and not loaded), then
  rebuilds the app the same way a restart does. A toast says whether the plugin loaded or shows
  the load error.
- **Import or drop a file:** press **Import file…** in **Add a plugin** to choose a `.lua` bundle
  with the platform's file picker, or drop a `.lua` file anywhere on the window while the Plugins
  page is open. beat copies the bundle into the plugins folder (leaving the original where it
  was) and rebuilds the app as an install from a URL does. Winit reports a file drop but no drag
  enter/move/leave events, so the page shows the "Drop to install plugin" target while the page
  is open rather than only while a file hovers the window.
- **Removing:** **Remove** on an installed plugin deletes its file from the plugins folder and
  rebuilds the app without it.

**Settings, Plugins** lists the ones somebody installed with their version, description and **Remove**, and under them beat's own
with a switch for each that it can do without. The rest are parts of beat and folded away at the end. One with settings has a
button that goes to them. A switch, like installing or removing, is applied when the app is rebuilt: a Restart button is offered,
and the row says "Needs restart" until then.

## Voice commands

A plugin can add its own to voice control. Send them once beat runs, for example from a service's first `step`:

```lua
app:act({ type = "voice:commands", custom = true, plugin = "my-plugin", commands = {
	{ id = "my-plugin:lyrics", phrases = { "show the lyrics", "lyrics of {track}" }, message = { type = "my-plugin:lyrics", custom = true } }
} })
```

The message is sent when somebody says one of the phrases. `{any}`, `{artist}`, `{album}`, `{track}` and `{playlist}` are names from the library, and arrive as `name = { kind, id, name }`. `{text}` is anything else, as `text`.
