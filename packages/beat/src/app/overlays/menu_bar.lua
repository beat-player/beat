-- What opens under a menu bar. With one open, moving along the bar opens the others, as do the arrow keys, which also go
-- through what is in it.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local popup = require("beat.app.components.popup")
local menuTitles = require("beat.app.components.helpers.menu_titles")
local metrics = require("beat.app.components.helpers.metrics")
local version = require("beat.version")
local platform = require("beat.platform")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

--- One line of a menu, or a line between others when it says nothing.
---@class beat.MenuBarEntry
---@field label string?
---@field message beat.AnyMessage? # Without one there is nothing to do, and it is dim
---@field keys string? # The keys that do the same
---@field isOn boolean?
---@field opens string? # Another menu, beside it

---@class beat.MenuBarState: beat.OverlayState
---@field titles beat.MenuTitle[]
---@field menu string # Which is open
---@field entries beat.MenuBarEntry[]
---@field at number? # The line the pointer or the arrow keys are on
---@field sub string? # Which is open beside that line
---@field subEntries beat.MenuBarEntry[]?
---@field subAt number? # And the line in it
---@field x number # Of the bar
---@field y number
---@field height number

local LINE = {} ---@type beat.MenuBarEntry
local GITHUB = "https://github.com/bycruz/beat"
-- And how wide one is that only has others in it.
local SHORT = 150
local WIDTH, ROW, BREAK, PAD = 240, 24, 9, 3

---@param kind string
---@return beat.AnyMessage
local function go(kind) return { type = "navigate", page = { kind = kind } } end

---@param at number
---@param by number
local function louder(at, by) return { type = "volume", value = math.max(0, math.min(1, at + by)) } end

-- What is in each of them as things are now.
---@type table<string, fun(app: beat.App): beat.MenuBarEntry[]>
local MENUS = {
	---@param app beat.App
	---@return beat.MenuBarEntry[]
	file = function(app)
		local entries = {
			{ label = "Open folder…", keys = "Ctrl+O", message = { type = "chooseFolder" } },
			{ label = "Look for new music", message = app.services.settings.values.root ~= nil and { type = "rescan" } or nil },
			LINE,
			{ label = "New playlist…", message = { type = "open", overlay = "playlist_dialog" } }
		}
		if not platform.web then
			entries[#entries + 1] = LINE
			entries[#entries + 1] = { label = "Exit", message = { type = "leave" } }
		end
		return entries
	end,
	---@param app beat.App
	---@return beat.MenuBarEntry[]
	view = function(app)
		local values, kind = app.services.settings.values, app.navigator.page.kind
		---@type beat.MenuBarEntry[]
		local entries = {
			{ label = "Home", message = go("home"), isOn = kind == "home" },
			{ label = "Library", message = go("library"), isOn = kind == "library" },
			{ label = "Playlists", message = go("playlists"), isOn = kind == "playlists" },
			LINE,
			{ label = "Sidebar", message = { type = "toggleSidebar" }, isOn = not values.sidebarCollapsed },
			{ label = "Full player", message = app.services.playback:current() ~= nil and { type = "open", overlay = "now_playing" } or nil }
		}
		-- A skin that says what is in the library shows it its own way.
		if app.services.appearance.theme.pages?.library == nil then
			table.insert(entries, 5, { label = "Library as a list", message = { type = "libraryView", value = "list" }, isOn = values.view == "list" })
			table.insert(entries, 6, { label = "Library as covers", message = { type = "libraryView", value = "grid" }, isOn = values.view ~= "list" })
			table.insert(entries, 7, LINE)
		end
		return entries
	end,
	---@param app beat.App
	---@return beat.MenuBarEntry[]
	play = function(app)
		local playback, values = app.services.playback, app.services.settings.values
		local player, isThere = playback.player, playback:current() ~= nil
		local queue = player.queue
		---@param message beat.AnyMessage
		local function some(message) return isThere and message or nil end
		---@type beat.MenuBarEntry[]
		local entries = {
			{ label = player:isPlaying() and "Pause" or "Play", keys = "Space", message = some({ type = "togglePlay" }) },
			{ label = "Stop", message = some({ type = "stop" }) },
			{ label = "Previous", message = some({ type = "previous" }) },
			{ label = "Next", message = some({ type = "next" }) },
			LINE,
			{ label = "Shuffle", message = { type = "shuffle" }, isOn = queue ~= nil and queue.shuffleMode ~= "off" },
			{ label = "Repeat", message = { type = "repeat" }, isOn = queue ~= nil and queue.repeatMode ~= "off" },
			LINE,
			{ label = "Louder", message = values.volume < 1 and louder(values.volume, 0.1) or nil },
			{ label = "Quieter", message = values.volume > 0 and louder(values.volume, -0.1) or nil },
			{ label = "Mute", message = { type = "mute" }, isOn = values.isMuted == true }
		}
		return entries
	end,
	---@param _ beat.App
	---@return beat.MenuBarEntry[]
	tools = function(_)
		return {
			{ label = "Search", keys = "Ctrl+F", message = { type = "openSearch" } },
			LINE,
			{ label = "Skins", message = { type = "navigate", page = { kind = "settings", section = "appearance" } } },
			{ label = "Edit this skin", keys = "Ctrl+Shift+S", message = { type = "editSkin" } },
			{ label = "beat's own look", keys = "Ctrl+Shift+D", message = { type = "safeLook" } },
			{ label = "Plugins", message = { type = "navigate", page = { kind = "settings", section = "plugins" } } },
			LINE,
			{ label = "Settings", keys = "Ctrl+,", message = go("settings") }
		}
	end,
	---@param _ beat.App
	---@return beat.MenuBarEntry[]
	help = function(_)
		return {
			{ label = "beat on GitHub", message = { type = "openURL", url = GITHUB } },
			{ label = "Report a problem", message = { type = "openURL", url = GITHUB .. "/issues" } },
			LINE,
			{ label = "beat " .. version }
		}
	end
}

-- The others in one, for a skin with room for a single name.
---@return beat.MenuBarEntry[]
function MENUS.beat()
	return { { label = "File", opens = "file" }, { label = "View", opens = "view" }, { label = "Controls", opens = "play" }, { label = "Tools", opens = "tools" }, { label = "Help", opens = "help" } }
end

---@class beat.MenuBarOverlay: beat.OverlaySurface
local menuBar = { light = true, leaves = true }

---@param app beat.App
---@param params beat.OverlayParams
---@return beat.MenuBarState?
function menuBar.new(app, params)
	local menu, x, y, height = params.menu, params.x, params.y, params.height
	local make = type(menu) == "string" and MENUS[menu] or nil
	if make == nil or type(x) ~= "number" or type(y) ~= "number" or type(height) ~= "number" then return nil end
	-- Where the bar is in the window, which the part of it that has the bar doesn't say.
	local window, theme = app.window, app.services.appearance.theme
	if window ~= nil and params.area == "topbarLayout" then x = x + metrics.topbarPlace(app, window.width) end
	if window ~= nil and params.area == "playerBar" then y = y + window.height - metrics.playerBarHeight(theme) end
	local titles = menuTitles.of(theme, type(params.menus) == "table" and params.menus --[[@as string[] ]] or nil)
	return { titles = titles, menu = menu --[[@as string]], entries = make(app), x = x, y = y, height = height }
end

--- Goes to a line, and opens what is beside it.
---@param app beat.App
---@param state beat.MenuBarState
---@param at number?
---@param isSub boolean? # In the menu beside the first
local function goTo(app, state, at, isSub)
	if isSub then
		if state.subAt == at then return end
		state.subAt = at
	else
		local opens = at ~= nil and state.entries[at]?.opens or nil
		if state.at == at and state.sub == opens and state.subAt == nil then return end
		if state.sub ~= opens then state.sub, state.subEntries = opens, opens ~= nil and assert(MENUS[opens])(app) or nil end
		state.at, state.subAt = at, nil
	end
	app:refresh()
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.MenuBarState>
---@param message beat.AnyMessage
---@return boolean
function menuBar.update(app, overlay, message)
	local state = overlay.state
	if message.type == "menuBarTurn" then
		local menu = message.menu --[[@as string]]
		if menu ~= state.menu then
			state.menu, state.entries = menu, assert(MENUS[menu])(app)
			state.at, state.sub, state.subEntries, state.subAt = nil, nil, nil, nil
			app:refresh()
		end
		return true
	end
	if message.type == "menuBarAt" then
		goTo(app, state, message.at --[[@as number?]], message.isSub == true)
		return true
	end
	return false
end

---@param entry beat.MenuBarEntry?
---@return boolean
local function isThere(entry) return entry ~= nil and (entry.message ~= nil or entry.opens ~= nil) end

--- What a key does while a menu is open.
---@param _ beat.App
---@param overlay beat.OverlayInstance<beat.MenuBarState>
---@param key string
---@return beat.AnyMessage?
function menuBar.key(_, overlay, key)
	local state = overlay.state
	local isSub, entries, own = false, state.entries, state.at ---@type boolean, beat.MenuBarEntry[], number?
	if state.subAt ~= nil and state.subEntries ~= nil then isSub, entries, own = true, state.subEntries, state.subAt end
	if key == "right" and not isSub and state.subEntries ~= nil then return { type = "menuBarAt", custom = true, at = 1, isSub = true } end
	if key == "left" and isSub then return { type = "menuBarAt", custom = true, at = state.at } end
	if (key == "left" or key == "right") and #state.titles > 1 then
		local count, at = #state.titles, 1
		for index, title in ipairs(state.titles) do
			if title.id == state.menu then at = index end
		end
		at = (at - 1 + (key == "right" and 1 or -1)) % count + 1
		return { type = "menuBarTurn", custom = true, menu = assert(state.titles[at]).id }
	end
	if key == "up" or key == "down" then
		local count, step = #entries, key == "down" and 1 or -1
		local at = own or key == "down" and 0 or count + 1
		for _ = 1, count do
			at = (at - 1 + step) % count + 1
			if isThere(entries[at]) then return { type = "menuBarAt", custom = true, at = at, isSub = isSub } end
		end
	end
	if (key == "enter" or key == "return" or key == "space") and own ~= nil then
		local entry = entries[own]
		if entry?.opens ~= nil then return { type = "menuBarAt", custom = true, at = 1, isSub = true } end
		return entry?.message
	end
	return nil
end

---@param theme beat.Theme
---@param x number
---@param y number
---@param width number
---@param height number
local function placed(theme, x, y, width, height)
	return sty():row():gap(theme:px(6)):w(width):h(height):offset(x, y):align("center"):justify("center"):radius(theme:radius("sm", "rows"))
end

---@param theme beat.Theme
---@param entries beat.MenuBarEntry[]
---@return number
local function heightOf(theme, entries)
	local height = theme:px(PAD) * 2
	for _, entry in ipairs(entries) do height = height + (entry.label ~= nil and theme:space(ROW) or theme:px(BREAK)) end
	return height
end

--- One menu: its lines, and the one that is gone to in another color.
---@param app beat.App
---@param ctx beat.ui.Context
---@param entries beat.MenuBarEntry[]
---@param own number?
---@param isSub boolean
---@param width number
---@return wonderland.Element
local function panelOf(app, ctx, entries, own, isSub, width)
	local theme = app.services.appearance.theme
	local row, line, pad, stroke = theme:space(ROW), theme:px(BREAK), theme:px(PAD), theme:stroke("menus")
	local inner, check, inset = width - pad * 2, theme:px(26), theme:px(8)
	---@param token string
	---@param room number?
	local function ink(token, room)
		local style = theme:s():text(theme:type("sm")):fg(theme:color(token)):ellipsis()
		return room ~= nil and style:w(room) or style
	end
	local rows = {} ---@type wonderland.Element[]
	for at, entry in ipairs(entries) do
		if entry.label == nil then
			rows[at] = div():style(sty():row():w(inner):h(line):pad(0, 0, 0, check):align("center")):children(div():style(sty():w(inner - check):h(math.max(1, theme:px(1))):bg(theme:color("border"))))
		else
			local canGo = isThere(entry)
			local box = sty():row():w(inner):h(row):pad(0, inset, 0, 0):align("center"):radius(theme:radius("sm", "rows"))
			local keysWidth = entry.keys ~= nil and theme:px(92) or entry.opens ~= nil and theme:px(14) or 0
			local mark = div():style(sty():row():w(check):h(row):align("center"):justify("center"))
			if entry.isOn then mark:children(ui.icon(ctx, { name = "check", size = theme:px(14), colour = theme:color("text") })) end
			local made = div():style(at == own and canGo and theme:fill(box, theme.colors.menuHover ~= nil and "menuHover" or "hover") or box):children(
				mark, text(entry.label):style(ink(canGo and "text" or "faint", inner - check - inset - keysWidth))
			)
			if entry.keys ~= nil then
				made:children(div():style(sty():row():w(keysWidth):h(row):align("center"):justify("end")):children(text(entry.keys):style(theme:s():text(theme:type("sm")):fg(theme:color("muted")))))
			elseif entry.opens ~= nil then
				made:children(ui.icon(ctx, { name = "chevronRight", size = theme:px(14), colour = theme:color("text") }))
			end
			made:onMouseMove(|| -> { type = "menuBarAt", custom = true, at = canGo and at or nil, isSub = isSub })
			made:onClick(entry.message or { type = "keep" })
			rows[at] = made
		end
	end
	return ui.edge(div():style(theme:fill(sty():column():w(width):h(heightOf(theme, entries)):pad(pad - stroke):radius(theme:radius("sm", "menus")), "menu")
		:border(stroke, theme:color("border")):shadow(0, theme:px(6), theme:px(18), "#00000070")), theme:edge("menus"))
		:onClick({ type = "keep" }):children(rows)
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.MenuBarState>
---@param window wonderland.RenderWindow
---@return wonderland.Element
function menuBar.view(app, overlay, window)
	local state, theme = overlay.state, app.services.appearance.theme
	local ctx = app:ui(window)
	local width = theme:px(state.menu == "beat" and SHORT or WIDTH)
	local height = heightOf(theme, state.entries)
	local own ---@type beat.MenuTitle?
	for _, title in ipairs(state.titles) do
		if title.id == state.menu then own = title end
	end
	-- Under its name, or over it from a bar at the bottom.
	local isUp = state.y + state.height + height > window.height
	local x = math.max(0, math.min(state.x + (own?.x or 0), window.width - width))
	local y = isUp and math.max(0, state.y - height) or state.y + state.height
	-- What is in it stays where it is while more of it is seen, from the name on.
	local fold, shown = popup.fold(app, panelOf(app, ctx, state.entries, state.at, false, width), width, height, isUp and "down" or "up")

	local _, isLeaving = popup.progress(app)
	local frame = div():style(sty():fill():offset(0, 0):z(120))
	if not isLeaving then
		frame:blockPointer():onClick({ type = "dismiss" })
		-- The names again, over what keeps the pointer from everything else.
		for _, title in ipairs(state.titles) do
			local style = placed(theme, state.x + title.x, state.y, title.width, state.height)
			local made = div():style(title == own and theme:fill(style, "active") or style)
			if title == own then
				made:children(text(title.label):style(menuTitles.style(theme, title)))
				if title.hasArrow then made:children(ui.icon(ctx, { name = "chevronDown", size = theme:px(menuTitles.ARROW), colour = theme:color("text") })) end
			else
				made:onMouseMove(|| -> { type = "menuBarTurn", custom = true, menu = title.id })
			end
			frame:children(made)
		end
	end
	frame:children(div():style(sty():w(width):h(shown):offset(x, isUp and y + height - shown or y)):children(fold))
	local sub = state.subEntries
	if sub ~= nil and not isLeaving then
		local wide, tall, top = theme:px(WIDTH), heightOf(theme, sub), y
		for at = 1, (state.at or 1) - 1 do top = top + (assert(state.entries[at]).label ~= nil and theme:space(ROW) or theme:px(BREAK)) end
		-- On the other side where there is no room on this one.
		local left = x + width - theme:stroke("menus")
		if left + wide > window.width then left = math.max(0, x - wide) end
		frame:children(div():style(sty():w(wide):h(tall):offset(left, math.max(0, math.min(top, window.height - tall)))):children(panelOf(app, ctx, sub, state.subAt, true, wide)))
	end
	return frame
end

return menuBar
