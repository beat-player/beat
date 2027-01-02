-- A page that a skin draws all of, and answers for: one script with the whole window, for as many pages as it names.
-- It draws, and says with every frame where something can be pressed and what that does, which is one of the few things
-- here and never more. Nothing happens without a press of the listener's own.
local wonderland = require("wonderland")
local metrics = require("beat.app.components.helpers.metrics")
local searchField = require("beat.app.components.search_field")
local scriptState = require("beat.app.services.appearance.script_state")

local div, sty = wonderland.div, wonderland.sty

local stage = {}

-- How far the pointer can go between the press and letting go for it to be one.
local SLOP = 6
-- The smallest button for the settings that counts as one.
local LEAST = 20
-- Those that follow the pointer while it is held.
local SLIDES = { seek = true, volume = true }

local function go(kind) return function() return { type = "navigate", page = { kind = kind } } end end
local function plain(name) return function() return { type = name } end end

--- What can be asked for, and what it is here. Each is handed the number the script gave, and how far across it was pressed.
---@type table<string, fun(app: beat.App, value: number?, across: number): beat.AnyMessage?>
local ACTIONS = {
	toggle = plain("togglePlay"), next = plain("next"), previous = plain("previous"), shuffle = plain("shuffle"), ["repeat"] = plain("repeat"), mute = plain("mute"),
	home = go("home"), library = go("library"), playlists = go("playlists"), settings = go("settings"), search = plain("openSearch"),
	back = function(app, _, _)
		if stage.isPlayer(app) then return { type = "dismiss" } --[[@as beat.AnyMessage]] end
		if #app.navigator.history > 0 then return { type = "back" } --[[@as beat.AnyMessage]] end
		return { type = "navigate", page = { kind = "home" } } --[[@as beat.AnyMessage]]
	end,
	forward = plain("forward"),
	player = function() return { type = "open", overlay = "now_playing" } --[[@as beat.AnyMessage]] end,
	queue = function() return { type = "open", overlay = "queue" } end,
	lyrics = function(app) return app.services.lyrics ~= nil and { type = "open", overlay = "lyrics" } --[[@as beat.AnyMessage]] or nil end,
	seek = function(app, value, across)
		local track = app.services.playback:current()
		return track ~= nil and { type = "seek", seconds = math.max(0, math.min(1, value or across)) * (track.duration or 0) } or nil
	end,
	volume = function(_, value, across) return { type = "volume", value = math.max(0, math.min(1, value or across)) } end,
	album = function(app, value) return value ~= nil and app.services.library.current?.albumById[value] ~= nil and { type = "navigate", page = { kind = "album", id = value } } or nil end,
	playAlbum = function(app, value) return value ~= nil and app.services.library.current?.albumById[value] ~= nil and { type = "playAlbum", id = value } or nil end,
	play = function(app, value)
		local library = app.services.library.current
		local track = library ~= nil and value ~= nil and library:track(value) or nil
		if track == nil then return nil end
		return { type = "playTrack", trackId = track.id, albumId = track.albumId } --[[@as beat.AnyMessage]]
	end,
	jump = function(app, value)
		local queue = app.services.playback.player.queue
		local track = queue ~= nil and value ~= nil and queue.tracks[queue.order[queue.position + value]] or nil
		return track ~= nil and { type = "jumpTrack", trackId = track.id } or nil
	end
}
local MENUS = { album = "album", playAlbum = "album", play = "track" }

---@class beat.StageHeld
---@field zone beat.ScriptZone
---@field x number
---@field y number
---@field isMoved boolean

local held ---@type beat.StageHeld?
local isOver = false

--- Whether the full player is what is in front.
---@param app beat.App
---@return boolean
function stage.isPlayer(app)
	local top = app.overlays[#app.overlays]
	return top ~= nil and top.name == "now_playing"
end

--- The page of the skin's that is on the screen, or nothing where that is one of beat's.
---@param app beat.App
---@param window { width: number }?
---@return string?
function stage.of(app, window)
	local theme = app.services?.appearance?.theme
	local own = theme?.stage
	if own == nil or window == nil or metrics.mobile(app, window.width) then return nil end
	local library = app.services.library.current
	if library == nil or #library.tracks == 0 or app.services.scan:needsFolder() then return nil end
	for _, overlay in ipairs(app.overlays) do
		if overlay.name == "now_playing" then return own.pages.player and "player" or nil end
	end
	local kind = app.navigator.page.kind
	return own.pages[kind] and kind or nil
end

---@param app beat.App
---@return beat.SkinScript?
local function scriptOf(app)
	local own = app.services.appearance.theme.stage
	return own ~= nil and app.services.skinScripts.known[own.file .. "\0stage"] or nil
end

---@param app beat.App
---@return ffi.cdata*?
local function handleOf(app) return scriptOf(app)?.handle end

-- Under menus and dialogs, and over what the script draws.
local FIELD_Z = 40

--- Where the field for a search is: where the script says, and on the page of a search there always is one.
---@param app beat.App
---@param window { width: number }
---@return beat.ScriptField?
local function fieldOf(app, window)
	local said = scriptOf(app)?.field
	if said ~= nil or stage.of(app, window) ~= "search" then return said end
	local theme = app.services.appearance.theme
	local width = math.min(theme:px(360), window.width - theme:px(32))
	return { x = math.floor((window.width - width) / 2), y = theme:px(14), width = width, height = theme:px(36), hint = "", size = 0 }
end

---@return wonderland.StyleBuilder
local function wholeStyle() return sty():fill():offset(0, 0) end
local whole ---@type wonderland.StyleBuilder?

--- All of the page, or nothing where the script can't be run: then it is beat's own.
---@param app beat.App
---@param window wonderland.RenderWindow
---@return wonderland.Element?
function stage.view(app, window)
	if stage.of(app, window) == nil then return nil end
	local drawer = app.services.skinScripts:drawer(assert(app.services.appearance.theme.stage).file, "stage", 512)
	if drawer == nil then return nil end
	require("beat.app.components.spectrum_background").claim(app)
	whole = whole or wholeStyle()
	local drawn = div():style(whole):canvas(drawer)
	local field = fieldOf(app, window)
	if field == nil then return drawn end
	return div():style(whole):children(drawn, div():style(sty():w(field.width):h(field.height):offset(field.x, field.y):z(FIELD_Z)):children(
		searchField.view(app:ui(window), {
			name = "search", value = app.services.search.query, width = field.width, height = field.height, textSize = field.size,
			placeholder = field.hint ~= "" and field.hint or "Search", button = app.registry:searchButton()
		})
	))
end

--- What can be pressed at a point, the last of them on top.
---@param handle ffi.cdata*
---@param x number
---@param y number
---@return beat.ScriptZone?
local function zoneAt(handle, x, y)
	for at = scriptState.zones(handle) - 1, 0, -1 do
		local zone = scriptState.zone(handle, at)
		if x >= zone.x and y >= zone.y and x < zone.x + zone.width and y < zone.y + zone.height then return zone end
	end
	return nil
end

--- Whether the script leaves a way to the settings that can be seen and pressed.
---@param app beat.App
---@param window { width: number, height: number }
---@return boolean
function stage.hasSettings(app, window)
	local handle = handleOf(app)
	if handle == nil then return false end
	local least = LEAST * app.services.appearance.theme.scale
	for at = 0, scriptState.zones(handle) - 1 do
		local zone = scriptState.zone(handle, at)
		if zone.action == "settings" and zone.width >= least and zone.height >= least and zone.x >= 0 and zone.y >= 0 and zone.x + zone.width <= window.width and zone.y + zone.height <= window.height then return true end
	end
	return false
end

---@param app beat.App
---@param zone beat.ScriptZone
---@param x number
local function press(app, zone, x)
	local action = ACTIONS[zone.action]
	local message = action ~= nil and action(app, zone.value, (x - zone.x) / zone.width) or nil
	if message == nil then return end
	if not SLIDES[zone.action] then
		app.services.haptics:message(message)
		app.services.skinSounds:message(message)
	end
	app:act(message)
	app:refresh()
end

--- The pointer, where the page is the skin's and nothing else took it.
---@param app beat.App
---@param event beat.AppEvent
---@param window (wonderland.RenderWindow & beat.WindowCalls)?
function stage.event(app, event, window)
	local name = event.name
	if name == "mouseRelease" and stage.of(app, window) == nil then held = nil end
	if name ~= "mouseMove" and name ~= "mousePress" and name ~= "mouseRelease" and name ~= "mouseScroll" or window == nil or stage.of(app, window) == nil then return end
	local top = app.overlays[#app.overlays]
	local handle = handleOf(app)
	-- A menu, a dialog and the queue are over it.
	if handle == nil or top ~= nil and top.name ~= "now_playing" then
		held, isOver = nil, false
		return
	end
	local x, y = event.x or 0, event.y or 0
	local field = fieldOf(app, window)
	if field ~= nil and name ~= "mouseScroll" and held == nil and x >= field.x and y >= field.y and x < field.x + field.width and y < field.y + field.height then
		-- The field is over it, and has a pointer of its own.
		isOver = false
		return
	end
	if name == "mouseScroll" then
		app.services.skinScripts:scrolled((event --[[@as { dy: number? }]]).dy or 0)
		app:repaint(window)
	elseif name == "mouseMove" then
		local now = held
		if now ~= nil then
			if math.abs(x - now.x) + math.abs(y - now.y) > SLOP * app.services.appearance.theme.scale then now.isMoved = true end
			if SLIDES[now.zone.action] then press(app, now.zone, x) end
		end
		local isOn = zoneAt(handle, x, y) ~= nil
		if isOn or isOver then
			-- What is under it is one box to the screen, which has no hand for a part of that.
			if isOn and window.setCursor ~= nil then window:setCursor("hand2") elseif window.resetCursor ~= nil then window:resetCursor() end
		end
		isOver = isOn
	elseif name == "mousePress" then
		local zone = zoneAt(handle, x, y)
		held = nil
		if zone == nil then return end
		if event.button == 3 then
			local menu = MENUS[zone.action]
			if menu ~= nil and zone.value ~= nil then app:act({ type = "open", overlay = "menu", menu = menu, id = zone.value, x = x, y = y }) end
		elseif event.button == nil or event.button == 1 then
			held = { zone = zone, x = x, y = y, isMoved = false }
			if SLIDES[zone.action] then press(app, zone, x) end
		end
	elseif held ~= nil then
		local was = held --[[@as beat.StageHeld]]
		held = nil
		-- What was pressed may have moved on since: it is that one which counts, as long as the pointer stayed.
		if not was.isMoved and not SLIDES[was.zone.action] then press(app, was.zone, was.x) end
	end
end

-- What a script hears each of them called.
local KEYS = { up = "up", down = "down", left = "left", right = "right", ["page-up"] = "pageup", ["page-down"] = "pagedown", home = "home", ["end"] = "end" } ---@type table<string, string?>

--- A key, where the page is the skin's: one it can move by, and return. Everything else is for the field, or the app.
---@param app beat.App
---@param event beat.AppEvent
---@param window wonderland.RenderWindow?
---@return boolean # Whether it was for the page
function stage.key(app, event, window)
	local page, modifiers, layout = stage.of(app, window), event.modifiers, app.layoutPlugin
	if page == nil or window == nil or modifiers ~= nil and (modifiers.ctrl or modifiers.alt or modifiers.super or modifiers.shift) then return false end
	local top, handle = app.overlays[#app.overlays], handleOf(app)
	if handle == nil or top ~= nil and top.name ~= "now_playing" then return false end
	local key = (event.key or ""):lower()
	local isTyping = layout ~= nil and layout:getFocusedId(window) ~= nil
	if key == "return" then
		local zone = scriptState.enter(handle)
		if zone == nil then return false end
		press(app, zone, zone.x)
		return true
	elseif key == "escape" and page == "search" then
		if layout ~= nil then layout:setFocus(window, nil) end
		app:act({ type = "clearSearch" })
		app:act({ type = "back" })
		return true
	end
	local way = KEYS[key]
	-- Up and down leave a field of one line, and the others move in it.
	if way == nil or isTyping and key ~= "up" and key ~= "down" then return false end
	if isTyping and layout ~= nil then layout:setFocus(window, nil) end
	app.services.skinScripts.key = way
	app:repaint(window)
	return true
end

return stage
