-- Tracks as one plain list, one line for each, as the players of old had them.
local wonderland = require("wonderland")
local format = require("beat.app.components.helpers.format")
local styles = require("beat.app.components.helpers.styles")
local metrics = require("beat.app.components.helpers.metrics")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local trackLines = {}

---@class beat.components.TrackLinesStyles
---@field row wonderland.StyleBuilder
---@field hover wonderland.StyleBuilder
---@field name wonderland.StyleBuilder
---@field time wonderland.StyleBuilder
---@field currentName wonderland.StyleBuilder
---@field currentTime wonderland.StyleBuilder

---@param theme beat.Theme
---@return number
function trackLines.height(theme) return theme:type("sm") + theme:px(5) end

---@param theme beat.Theme
---@param width number
---@return beat.components.TrackLinesStyles
local function stylesOf(theme, width)
	local s = styles.of(theme, "trackLines", width) --[[@as beat.components.TrackLinesStyles]]
	if s.row ~= nil then return s end
	local height, pad, time = trackLines.height(theme), theme:px(4), theme:px(52)
	local function box() return sty():row():w(width):h(height):pad(0, pad, 0, pad):align("center"):justify("space-between") end
	---@param token string
	---@param room number
	local function ink(token, room) return theme:s():w(room):text(theme:type("sm")):fg(theme:color(token)):ellipsis() end
	s.row, s.hover = box(), box():bg(theme:color("hover"))
	local playing = theme.colors.playing ~= nil and "playing" or "accent"
	s.name, s.time = ink("text", width - pad * 2 - time), theme:s():text(theme:type("sm")):fg(theme:color("text"))
	s.currentName, s.currentTime = ink(playing, width - pad * 2 - time), theme:s():text(theme:type("sm")):fg(theme:color(playing))
	return s
end

---@class beat.components.TrackLine
---@field at number
---@field name string
---@field time string
---@field menu beat.AnyMessage

-- What a line says, kept for as long as the song is where it is: the list is built again on every frame it is scrolled.
---@type table<beat.Track, beat.components.TrackLine?>
local lines = setmetatable({}, { __mode = "k" })

---@param track beat.Track
---@param at number
---@return beat.components.TrackLine
local function lineOf(track, at)
	local line = lines[track]
	if line == nil then
		line = { at = 0, name = "", time = format.clock(track.duration), menu = { type = "open", overlay = "menu", menu = "track", id = track.id } }
		lines[track] = line
	end
	if line.at ~= at then line.at, line.name = at, at .. ". " .. (track.artist ~= "" and track.artist .. " - " or "") .. track.title end
	return line
end

--- One line of words in place of a list that is empty.
---@param app beat.App
---@param width number
---@param said string
---@return wonderland.Element
function trackLines.empty(app, width, said)
	local theme = app.services.appearance.theme
	return div():style(sty():row():w(width):h(theme:px(60)):pad(0, theme:px(4), 0, theme:px(4)):align("center")):children(text(said):style(stylesOf(theme, width).name))
end

--- Those of a list that are in sight, in a box as tall as all of them.
---@param app beat.App
---@param window wonderland.RenderWindow
---@param width number
---@param top number # Where on the page the first is
---@param count number
---@param trackAt fun(at: number): beat.Track?
---@param messageOf fun(track: beat.Track, at: number): beat.AnyMessage
---@param isCurrent fun(track: beat.Track, at: number): boolean
---@return wonderland.Element
function trackLines.view(app, window, width, top, count, trackAt, messageOf, isCurrent)
	local theme = app.services.appearance.theme
	local s, height = stylesOf(theme, width), trackLines.height(theme)
	local scroll = app.services.scroll:offset(app.navigator:key())
	local first, last, above = app.services.scroll.slices(count, 1, height, math.max(0, scroll - top), metrics.viewportHeight(app, window.width, window.height))
	local column = div():style(sty():column():w(width):h((last - first + 1) * height):offset(0, above))
	for at = first, last do
		local track = trackAt(at)
		if track ~= nil then
			local line, isOn = lineOf(track, at), isCurrent(track, at)
			column:children(div():style(s.row):hover(s.hover):onClick(messageOf(track, at)):onContextMenu(line.menu):children(
				text(line.name):style(isOn and s.currentName or s.name), text(line.time):style(isOn and s.currentTime or s.time)
			))
		end
	end
	return div():style(sty():w(width):h(count * height)):children(column)
end

return trackLines
