-- Every key there is, in one panel. With the letters off only what works without them is shown.
local wonderland = require("wonderland")
local dialog = require("beat.app.components.dialog")
local styles = require("beat.app.components.helpers.styles")
local scrollBar = require("beat.app.components.helpers.scroll_bar")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local LIST_KEY = "keys:list"

---@class beat.KeysOverlay.Group
---@field title string
---@field isLetters boolean? # Only with the letter keys on
---@field keys string[][]

---@type beat.KeysOverlay.Group[][]
local COLUMNS = {
	{
		{ title = "Anywhere", keys = {
			{ "Arrows", "Go to what is that way" }, { "Tab  Shift+Tab", "To the next, or the one before" }, { "Enter", "Press it" }, { "Shift+F10  Menu", "Its menu" }, { "Esc", "Close, or go back" },
			{ "Alt+Left  Alt+Right", "Back and forward" }, { "PgUp  PgDn  Home  End", "Through the page" }, { "Space", "Play or pause" }, { "Ctrl+F", "Search" }, { "Ctrl+,", "Settings" }, { "Ctrl+Shift+S", "Skin editor" }
		} },
		{ title = "Going around", isLetters = true, keys = {
			{ "h j k l", "Left, down, up, right" }, { "5 j", "Five times" }, { "f", "A label on everything; type one" }, { "o  m", "Press it, or its menu" }, { "x  J  K", "Remove or move, in the queue" }, { "gg  G", "First and last" }, { "Ctrl+D  Ctrl+U", "Half a page" }, { "/", "Search" }, { "H  L", "Back and forward" }
		} }
	},
	{
		{ title = "Music", isLetters = true, keys = {
			{ "p", "Play or pause" }, { "n  N", "Next and previous" }, { ",  .", "Five seconds back and on" }, { "<  >", "Half a minute" }, { "-  +", "Volume" }, { "M", "Mute" }, { "s  r", "Shuffle and repeat" }, { "v", "Talk to beat" }
		} },
		{ title = "Go to", isLetters = true, keys = {
			{ "g h", "Home" }, { "g l", "Library" }, { "g p", "Playlists" }, { "g f", "Folders" }, { "g n", "Now playing" }, { "g q", "Queue" }, { "g e", "Equalizer" }, { "g t", "Skins" }, { "g s", "Settings" }, { "b", "Sidebar" }, { "?", "These keys" }
		} }
	}
}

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
		local hasLetters = app.services.settings.values.letterKeys
		local wide = math.min(hasLetters and 900 or 460, math.floor((window.width - theme:px(40)) / theme.scale))
		local isPair = hasLetters and wide >= 640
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
		for _, groups in ipairs(COLUMNS) do
			local height, lines = 0, {} ---@type number, wonderland.Element[]
			for _, group in ipairs(groups) do
				if hasLetters or not group.isLetters then
					lines[#lines + 1] = div():style(kept.heading):children(text(group.title):style(kept.title))
					height += titleHeight
					for _, line in ipairs(group.keys) do
						lines[#lines + 1] = div():style(kept.row):children(text(assert(line[1])):style(kept.key), text(assert(line[2])):style(kept.what))
						height += rowHeight
					end
				end
			end
			if #lines > 0 then columns[#columns + 1] = div():style(kept.column):children(lines) end
			tallest, sum = math.max(tallest, height), sum + height
		end
		local full = isPair and tallest or sum
		local height = math.min(full, math.max(rowHeight * 4, window.height - theme:px(180)))
		state.scrollMax = math.max(0, full - height)
		local offset = math.min(app.services.scroll:offset(LIST_KEY), state.scrollMax)
		local box = sty():w(body.inner):h(height):gap(isPair and gap or 0)
		local list = div():style(scrollBar.style(theme, isPair and box:row() or box:column(), 6, 32)):scroll(offset)
			:onScroll(|by, to| -> { type = "scroll", key = LIST_KEY, max = state.scrollMax, by = by, to = to })
		body:add(scrollBar.draw(theme, list):children(columns), height)
		return body:view({ title = "Keys", closable = true })
	end
}

return keys
