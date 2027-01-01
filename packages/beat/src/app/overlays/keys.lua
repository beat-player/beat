-- Every key there is, in one panel: what the template that is on has, and what is always there.
local wonderland = require("wonderland")
local dialog = require("beat.app.components.dialog")
local styles = require("beat.app.components.helpers.styles")
local scrollBar = require("beat.app.components.helpers.scroll_bar")
local keymap = require("beat.app.services.keyboard.keymap")
local ui = require("beat-ui")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local LIST_KEY = "keys:list"
---@type beat.NavigateMessage
local CHANGE = { type = "navigate", page = { kind = "settings", section = "plugin:keyboard" } }

---@class beat.KeysOverlay.Group
---@field title string
---@field keys string[][]

---@type beat.KeysOverlay.Group
local ALWAYS = { title = "Always", keys = {
	{ "Enter", "Search" }, 	{ "Tab, Shift+Tab", "To the next, or the one before" }, { "Arrows", "To what is that way" }, { "Enter on something", "Press it" }, { "Shift+F10, Menu", "Its menu" }, { "Esc", "Close, or go back" }, { "Page Up, Page Down", "Through the page" }, { "Home, End", "To its start or end" }
} }

-- What the panel shows, until the keys are others.
local shown ---@type { map: beat.Keymap, groups: beat.KeysOverlay.Group[] }?

---@param map beat.Keymap
---@return beat.KeysOverlay.Group[]
local function groupsOf(map)
	local known = shown
	if known ~= nil and known.map == map then return known.groups end
	local always = ALWAYS
	if map.isTyping then
		always = { title = ALWAYS.title, keys = { { "Any letter", "Search for it" } } }
		for _, line in ipairs(ALWAYS.keys) do always.keys[#always.keys + 1] = line end
	end
	local groups = { always } ---@type beat.KeysOverlay.Group[]
	for _, group in ipairs(keymap.groups) do
		local lines = {} ---@type string[][]
		for _, action in ipairs(group.actions) do
			local names = {} ---@type string[]
			for at, key in ipairs(map.keys[action.id] or {}) do names[at] = keymap.name(key) end
			if #names > 0 then lines[#lines + 1] = { table.concat(names, ", "), action.label } end
		end
		if #lines > 0 then groups[#groups + 1] = { title = group.title, keys = lines } end
	end
	shown = { map = map, groups = groups }
	return groups
end

---@class beat.KeysOverlay.Styles
---@field title wonderland.StyleBuilder?
---@field heading wonderland.StyleBuilder
---@field row wonderland.StyleBuilder
---@field key wonderland.StyleBuilder
---@field what wonderland.StyleBuilder
---@field column wonderland.StyleBuilder

---@class beat.KeysState: beat.OverlayState
---@field scrollMax number

---@type beat.OverlaySurface
local keys = {
	leaves = true,
	new = function(app)
		app.services.scroll:reset(LIST_KEY)
		---@type beat.KeysState
		local state = { scrollMax = 0 }
		return state
	end,
	update = function(app, _overlay, message)
		-- The same key puts it away.
		if message.type == "open" and message.overlay == "keys" then
			app:act({ type = "dismiss" })
			return true
		end
		if message.type ~= "scroll" or message.key ~= LIST_KEY then return false end
		app.serviceCollection:handle(message)
		app:refresh()
		return true
	end,
	view = function(app, overlay, window)
		local theme = app.services.appearance.theme
		local state = overlay.state --[[@as beat.KeysState]]
		local map = assert(app.services.keyboard).map
		local groups = groupsOf(map)
		local wide = math.min(900, math.floor((window.width - theme:px(40)) / theme.scale))
		local isPair = wide >= 640
		local body = dialog.new(app, window, wide, false)
		local gap, rowHeight, titleHeight = theme:px(24), theme:px(24), theme:px(32)
		local inner = body.inner - scrollBar.width(theme, 6)
		local across = isPair and math.floor((inner - gap) / 2) or inner
		local kept = styles.of(theme, "keysOverlay", across) --[[@as beat.KeysOverlay.Styles]]
		if kept.title == nil then
			local keyWidth = math.floor(across * 0.44)
			kept.heading = sty():row():w(across):h(titleHeight):align("end"):pad(0, 0, theme:px(4), 0)
			kept.title = theme:s():w(across):text(theme:type("sm")):weight("bold"):fg(theme:color("accent"))
			kept.row = sty():row():w(across):h(rowHeight):align("center")
			kept.key = theme:s():w(keyWidth):text(theme:type("sm")):weight("semibold"):fg(theme:color("text")):ellipsis()
			kept.what = theme:s():w(across - keyWidth):text(theme:type("sm")):fg(theme:color("muted")):ellipsis()
			kept.column = sty():column():w(across)
		end
		local columns, tallest, sum = {}, 0, 0 ---@type wonderland.Element[], number, number
		local whole = 0
		for _, group in ipairs(groups) do whole += titleHeight + #group.keys * rowHeight end
		local at = 1
		for _ = 1, isPair and 2 or 1 do
			local tall, lines = 0, {} ---@type number, wonderland.Element[]
			-- The first has about half of them.
			while groups[at] ~= nil and (#columns > 0 or not isPair or tall == 0 or tall + #assert(groups[at]).keys * rowHeight / 2 < whole / 2) do
				local group = assert(groups[at])
				lines[#lines + 1] = div():style(kept.heading):children(text(group.title):style(kept.title))
				for _, line in ipairs(group.keys) do lines[#lines + 1] = div():style(kept.row):children(text(assert(line[1])):style(kept.key), text(assert(line[2])):style(kept.what)) end
				tall += titleHeight + #group.keys * rowHeight
				at += 1
			end
			columns[#columns + 1] = div():style(kept.column):children(lines)
			tallest, sum = math.max(tallest, tall), sum + tall
		end
		local full = isPair and tallest or sum
		local height = math.min(full, math.max(rowHeight * 4, window.height - theme:px(230)))
		state.scrollMax = math.max(0, full - height)
		local offset = math.min(app.services.scroll:offset(LIST_KEY), state.scrollMax)
		local box = sty():w(body.inner):h(height):gap(isPair and gap or 0)
		local list = div():style(scrollBar.style(theme, isPair and box:row() or box:column(), 6, 32)):scroll(offset)
			:onScroll(|by, to| -> { type = "scroll", key = LIST_KEY, max = state.scrollMax, by = by, to = to })
		body:add(scrollBar.draw(theme, list):children(columns), height)
		local ctx = app:ui(window)
		return body:view({ title = "Keys: " .. map.template.name, closable = true, actions = { ui.button(ctx, { label = "Change them", onClick = CHANGE, width = ui.buttonWidth(ctx, "Change them", false, theme:px(150)), key = "keys.change" }) } })
	end
}

return keys
