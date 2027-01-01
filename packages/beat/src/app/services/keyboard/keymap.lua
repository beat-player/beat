-- What the keys do. There is a list of things that can be done, and a template says which keys do each, as beat would have
-- them or as another player does. A key is written as it is typed, `n` or `?`, or with what is held, `ctrl+right`, and
-- two with a space between them are pressed after each other.
local jit = require("jit")

local keymap = {}

-- A Mac has Cmd where the others have Ctrl.
local IS_MAC = jit.os == "OSX"

---@class beat.KeyAction
---@field id string
---@field label string
---@field message beat.AnyMessage? # What it sends. Without one it is the ring's or the service's to do

---@class beat.KeyActionGroup
---@field title string
---@field actions beat.KeyAction[]

---@type beat.KeyActionGroup[]
keymap.groups = {
	{ title = "Music", actions = {
		{ id = "togglePlay", label = "Play or pause", message = { type = "togglePlay" } },
		{ id = "play", label = "Play", message = { type = "play" } },
		{ id = "stop", label = "Stop", message = { type = "stop" } },
		{ id = "next", label = "Next song", message = { type = "next" } },
		{ id = "previous", label = "Previous song", message = { type = "previous" } },
		{ id = "seekBack", label = "5 seconds back", message = { type = "seek", by = -5 } },
		{ id = "seekOn", label = "5 seconds on", message = { type = "seek", by = 5 } },
		{ id = "seekFarBack", label = "30 seconds back", message = { type = "seek", by = -30 } },
		{ id = "seekFarOn", label = "30 seconds on", message = { type = "seek", by = 30 } },
		{ id = "volumeUp", label = "Louder" },
		{ id = "volumeDown", label = "Quieter" },
		{ id = "mute", label = "Mute", message = { type = "mute" } },
		{ id = "shuffle", label = "Shuffle", message = { type = "shuffle" } },
		{ id = "repeat", label = "Repeat", message = { type = "repeat" } }
	} },
	{ title = "Go to", actions = {
		{ id = "home", label = "Home", message = { type = "navigate", page = { kind = "home" } } },
		{ id = "library", label = "Library", message = { type = "navigate", page = { kind = "library" } } },
		{ id = "playlists", label = "Playlists", message = { type = "navigate", page = { kind = "playlists" } } },
		{ id = "folders", label = "Folders", message = { type = "navigate", page = { kind = "folders" } } },
		{ id = "nowPlaying", label = "Now playing", message = { type = "open", overlay = "now_playing" } },
		{ id = "queue", label = "Queue" },
		{ id = "equalizer", label = "Equalizer", message = { type = "open", overlay = "equalizer" } },
		{ id = "skins", label = "Skins", message = { type = "navigate", page = { kind = "settings", section = "appearance" } } },
		{ id = "settings", label = "Settings", message = { type = "navigate", page = { kind = "settings" } } },
		{ id = "search", label = "Search", message = { type = "openSearch" } },
		{ id = "back", label = "Back", message = { type = "back" } },
		{ id = "forward", label = "Forward", message = { type = "forward" } },
		{ id = "sidebar", label = "Show or hide the sidebar", message = { type = "toggleSidebar" } },
		{ id = "keys", label = "All keys", message = { type = "open", overlay = "keys" } }
	} },
	{ title = "Around the page", actions = {
		{ id = "up", label = "Up" },
		{ id = "down", label = "Down" },
		{ id = "left", label = "Left" },
		{ id = "right", label = "Right" },
		{ id = "press", label = "Press it" },
		{ id = "menu", label = "Its menu" },
		{ id = "labels", label = "A letter on everything" },
		{ id = "first", label = "To the start" },
		{ id = "last", label = "To the end" },
		{ id = "halfDown", label = "Half a page down" },
		{ id = "halfUp", label = "Half a page up" },
		{ id = "remove", label = "Remove from the queue" },
		{ id = "moveUp", label = "Move up in the queue" },
		{ id = "moveDown", label = "Move down in the queue" }
	} }
}

---@type table<string, beat.KeyAction>
keymap.actions = {}
for _, group in ipairs(keymap.groups) do
	for _, action in ipairs(group.actions) do keymap.actions[action.id] = action end
end

---@class beat.KeyTemplate
---@field id string
---@field name string
---@field about string
---@field counts boolean? # A number before a key does it that often
---@field keys table<string, string[]>

---@type beat.KeyTemplate[]
keymap.templates = {
	{
		id = "beat", name = "beat", about = "Few keys alone, so a slip does nothing. The rest is with Ctrl.",
		keys = {
			togglePlay = { "space" }, next = { "ctrl+right" }, previous = { "ctrl+left" }, seekBack = { "shift+left" }, seekOn = { "shift+right" },
			seekFarBack = { "ctrl+shift+left" }, seekFarOn = { "ctrl+shift+right" }, volumeUp = { "ctrl+up" }, volumeDown = { "ctrl+down" }, mute = { IS_MAC and "ctrl+shift+m" or "ctrl+m" }, -- Cmd+M is for the window on a Mac
			shuffle = { "ctrl+s" }, ["repeat"] = { "ctrl+r" },
			home = { "ctrl+1" }, library = { "ctrl+2" }, playlists = { "ctrl+3" }, folders = { "ctrl+4" }, nowPlaying = { "ctrl+5" }, queue = { "ctrl+6" }, equalizer = { "ctrl+7" }, skins = { "ctrl+8" },
			settings = { "ctrl+," }, search = { "ctrl+f", "/" }, back = { "alt+left" }, forward = { "alt+right" }, sidebar = { "ctrl+b" }, keys = { "f1", "?" },
			labels = { "ctrl+j" }, remove = { "delete" }, moveUp = { "alt+up" }, moveDown = { "alt+down" }
		}
	},
	{
		id = "spotify", name = "Spotify", about = "As in Spotify's desktop app.",
		keys = {
			togglePlay = { "space" }, next = { "ctrl+right" }, previous = { "ctrl+left" }, seekBack = { "shift+left" }, seekOn = { "shift+right" },
			volumeUp = { "ctrl+up" }, volumeDown = { "ctrl+down" }, mute = { "m", "ctrl+shift+down" }, shuffle = { "ctrl+s" }, ["repeat"] = { "ctrl+r" },
			home = { "alt+shift+h" }, library = { "alt+shift+0" }, playlists = { "alt+shift+1" }, nowPlaying = { "alt+shift+j" }, queue = { "alt+shift+q" },
			settings = { "ctrl+,", "ctrl+p" }, search = { "ctrl+k", "ctrl+l", "ctrl+f" }, back = { "alt+left" }, forward = { "alt+right" }, sidebar = { "alt+shift+l" }, keys = { "ctrl+/", "ctrl+shift+/" },
			menu = { "alt+j" }, remove = { "delete" }
		}
	},
	{
		id = "youtube", name = "YouTube Music", about = "As in YouTube Music on the web.",
		keys = {
			togglePlay = { "space", ";" }, next = { "j", "N" }, previous = { "k", "P" }, seekBack = { "h", "shift+left" }, seekOn = { "l", "shift+right" },
			volumeUp = { "=" }, volumeDown = { "-" }, mute = { "m" }, shuffle = { "s" }, ["repeat"] = { "r" },
			home = { "g h" }, library = { "g l" }, settings = { "g ,", "ctrl+," }, queue = { "q" }, search = { "/", "ctrl+f" }, back = { "alt+left" }, forward = { "alt+right" }, keys = { "?" },
			remove = { "delete" }
		}
	},
	{
		id = "winamp", name = "Winamp", about = "Z X C V B, and the arrows for volume and seeking. Tab goes around the page, and then the arrows do. Esc gives them back.",
		keys = {
			previous = { "z" }, play = { "x" }, togglePlay = { "c", "space" }, stop = { "v" }, next = { "b" }, shuffle = { "s" }, ["repeat"] = { "r" },
			volumeUp = { "up" }, volumeDown = { "down" }, seekBack = { "left" }, seekOn = { "right" },
			search = { "j", "ctrl+f" }, queue = { "alt+e" }, equalizer = { "alt+g" }, library = { "alt+l" }, skins = { "alt+s" }, settings = { "ctrl+p", "ctrl+," }, keys = { "f1" },
			back = { "alt+left" }, forward = { "alt+right" }, remove = { "delete" }, moveUp = { "alt+up" }, moveDown = { "alt+down" }
		}
	},
	{
		id = "musicbee", name = "MusicBee", about = "As MusicBee is set up at first.",
		keys = {
			togglePlay = { "ctrl+p", "space" }, next = { "ctrl+n" }, previous = { "ctrl+b" }, stop = { "ctrl+s" }, volumeUp = { "ctrl+alt+up" }, volumeDown = { "ctrl+alt+down" }, mute = { "ctrl+alt+v" },
			search = { "ctrl+f" }, settings = { "ctrl+o", "ctrl+," }, back = { "alt+left" }, forward = { "alt+right" }, keys = { "f1", "?" }, remove = { "delete" }
		}
	},
	{
		id = "vim", name = "Vim", about = "h j k l, f for a letter on everything, and g before a place. 5j goes five down.", counts = true,
		keys = {
			left = { "h" }, down = { "j" }, up = { "k" }, right = { "l" }, press = { "o" }, menu = { "m" }, labels = { "f" }, first = { "g g" }, last = { "G" }, halfDown = { "ctrl+d" }, halfUp = { "ctrl+u" },
			remove = { "x", "delete" }, moveDown = { "J" }, moveUp = { "K" },
			togglePlay = { "p", "space" }, next = { "n" }, previous = { "N" }, seekBack = { "," }, seekOn = { "." }, seekFarBack = { "<" }, seekFarOn = { ">" },
			volumeUp = { "+", "=" }, volumeDown = { "-" }, mute = { "M" }, shuffle = { "s" }, ["repeat"] = { "r" },
			home = { "g h" }, library = { "g l" }, playlists = { "g p" }, folders = { "g f" }, nowPlaying = { "g n" }, queue = { "g q" }, equalizer = { "g e" }, skins = { "g t" }, settings = { "g s", "ctrl+," },
			search = { "/", "ctrl+f" }, back = { "H", "alt+left" }, forward = { "L", "alt+right" }, sidebar = { "b" }, keys = { "?" }
		}
	}
}

---@param id unknown
---@return beat.KeyTemplate
function keymap.template(id)
	for _, template in ipairs(keymap.templates) do
		if template.id == id then return template end
	end
	return assert(keymap.templates[1])
end

---@class beat.Keymap
---@field template beat.KeyTemplate
---@field actions table<string, string> # By key
---@field starts table<string, boolean> # Keys another one follows
---@field keys table<string, string[]> # By action
---@field isTyping boolean # No letter does anything, so one that is typed is for the search
---@field hasArrows boolean # An arrow by itself does something, until there is a ring

--- A template with what somebody changed in it.
---@param id unknown
---@param changed table<string, string[]>? # By action, all of its keys
---@return beat.Keymap
function keymap.compile(id, changed)
	local template = keymap.template(id)
	---@type beat.Keymap
	local made = { template = template, actions = {}, starts = {}, keys = {}, isTyping = true, hasArrows = false }
	for action in pairs(keymap.actions) do
		local own = changed ~= nil and changed[action] or nil
		local keys = type(own) == "table" and own or template.keys[action] or {}
		made.keys[action] = keys
		for _, key in ipairs(keys) do
			made.actions[key] = action
			local start = key:match("^(%S+) %S")
			if start ~= nil then made.starts[start] = true end
			if (start or key):find("^%w$") ~= nil then made.isTyping = false end
			if key == "left" or key == "right" or key == "up" or key == "down" then made.hasArrows = true end
		end
	end
	return made
end

local MODIFIER_KEYS = { shift = true, ctrl = true, alt = true, super = true, lock = true }

--- Whether a key is only held with others.
---@param key string
---@return boolean
function keymap.isModifier(key) return MODIFIER_KEYS[key:match("[^%-]+$") or key] == true end

--- A press as it is written here. What is typed counts and not which key it is, because a question mark is somewhere else
--- on every keyboard.
---@param event beat.AppEvent
---@return string
function keymap.written(event)
	local key, modifiers, typed = (event.key --[[@as string]]), event.modifiers, event.text
	local hasShift, hasAlt = modifiers ~= nil and modifiers.shift == true, modifiers ~= nil and modifiers.alt == true
	local hasCtrl = modifiers ~= nil and (modifiers.ctrl == true or IS_MAC and modifiers.super == true)
	if not hasCtrl and not hasAlt then
		local letter = typed ~= nil and #typed == 1 and typed:byte() > 32 and typed or #key == 1 and key or nil
		if letter ~= nil then
			-- Caps Lock is for what is written.
			if letter:find("%a") ~= nil then return hasShift and letter:upper() or letter:lower() end
			return letter
		end
	end
	return (hasCtrl and "ctrl+" or "") .. (hasAlt and "alt+" or "") .. (hasShift and "shift+" or "") .. key:lower()
end

local NAMES = {
	ctrl = IS_MAC and "Cmd" or "Ctrl", alt = IS_MAC and "Option" or "Alt", shift = "Shift", left = "←", right = "→", up = "↑", down = "↓", space = "Space", delete = "Delete", ["return"] = "Enter",
	["page-up"] = "Page Up", ["page-down"] = "Page Down", home = "Home", ["end"] = "End", insert = "Insert", backspace = "Backspace", escape = "Esc", tab = "Tab"
}

--- And as somebody reads it: `Ctrl+→`.
---@param key string
---@return string
function keymap.name(key)
	local words = {}
	for press in key:gmatch("%S+") do
		local parts = {}
		local rest = press
		while #rest > 1 do
			local held, after = rest:match("^(%l+)%+(.+)$")
			if held == nil then break end
			parts[#parts + 1], rest = NAMES[held] or held, after
		end
		-- A capital is that letter with Shift, and any other is read better as one.
		if #rest == 1 and rest:find("%u") ~= nil then parts[#parts + 1] = "Shift" end
		parts[#parts + 1] = NAMES[rest] or rest:upper()
		words[#words + 1] = table.concat(parts, "+")
	end
	return table.concat(words, " then ")
end

return keymap
