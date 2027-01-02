-- The letters a library can be gone to by, in a row: a press goes to the first artist that begins with it. They are there
-- while the library is open, and those nobody begins with are dim.
local wonderland = require("wonderland")
local details = require("beat.app.components.album_details")
local playerBar = require("beat.app.components.chrome.player_bar")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local memo = wonderland.memo

local LETTERS = { "#" } ---@type string[]
for byte = 65, 90 do LETTERS[#LETTERS + 1] = string.char(byte) end

local build = {} --[[@as { theme: beat.Theme, place: beat.BarPlace, known: table<string, number> }]]

---@return wonderland.Element
local function row()
	local theme, place = build.theme, build.place
	local made, wide = {}, place.width / #LETTERS ---@type wonderland.Element[], number
	for at, letter in ipairs(LETTERS) do
		local isThere = build.known[letter] ~= nil
		local function box() return sty():row():w(wide):h(place.height):align("center"):justify("center") end
		local one = div():style(box()):children(text(letter):style(theme:s():text(theme:type("sm")):fg(theme:color("text", isThere and 1 or 0.3))))
		if isThere then one:hover(box():bg(theme:color("text", 0.1))):onClick({ type = "libraryLetter", letter = letter }) end
		made[at] = one
	end
	return div():style(sty():row():w(place.width):h(place.height)):children(made)
end

playerBar.draws("letters", function(app, _, place, key)
	local page = app.navigator.page
	if page.kind ~= "library" or page.by ~= nil then return nil end
	local known = details.letters(app)
	if known == nil then return nil end
	local theme = app.services.appearance.theme
	local cached = theme:cache()
	local version = cached[key] --[[@as { known: unknown, place: unknown, mix: unknown }?]]
	if version == nil or version.known ~= known or version.place ~= place or version.mix ~= theme.mix then
		version = { known = known, place = place, mix = theme.mix }
		cached[key] = version
	end
	build.theme, build.place, build.known = theme, place, known
	return memo(key, version, row)
end)
