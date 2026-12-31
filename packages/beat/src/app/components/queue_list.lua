-- What plays and what comes after it as one plain list, one line for each, as the players of old had it.
local wonderland = require("wonderland")
local format = require("beat.app.components.helpers.format")
local styles = require("beat.app.components.helpers.styles")
local metrics = require("beat.app.components.helpers.metrics")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local queueList = {}

---@class beat.components.QueueListStyles
---@field row wonderland.StyleBuilder
---@field hover wonderland.StyleBuilder
---@field name wonderland.StyleBuilder
---@field time wonderland.StyleBuilder
---@field currentName wonderland.StyleBuilder
---@field currentTime wonderland.StyleBuilder

---@param theme beat.Theme
---@return number
local function rowHeight(theme) return theme:type("sm") + theme:px(5) end

---@param app beat.App
---@return beat.Queue?
local function queueOf(app)
	local queue = app.services.playback.player.queue
	return queue ~= nil and queue.order[1] ~= nil and queue or nil
end

---@param theme beat.Theme
---@param width number
---@return beat.components.QueueListStyles
local function stylesOf(theme, width)
	local s = styles.of(theme, "queueList", width) --[[@as beat.components.QueueListStyles]]
	if s.row ~= nil then return s end
	local height, pad, time = rowHeight(theme), theme:px(4), theme:px(52)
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

-- What a line says, kept for as long as the song is where it is: the list is built again on every frame it is scrolled.
---@type table<beat.Track, { at: number, name: string, time: string, jump: beat.AnyMessage, menu: beat.AnyMessage }?>
local lines = setmetatable({}, { __mode = "k" })

---@param track beat.Track
---@param at number
---@return { at: number, name: string, time: string, jump: beat.AnyMessage, menu: beat.AnyMessage }
local function lineOf(track, at)
	local line = lines[track]
	if line == nil then
		line = {
			at = 0, name = "", time = format.clock(track.duration), jump = { type = "jumpTrack", trackId = track.id },
			menu = { type = "open", overlay = "menu", menu = "track", id = track.id }
		}
		lines[track] = line
	end
	if line.at ~= at then line.at, line.name = at, at .. ". " .. (track.artist ~= "" and track.artist .. " - " or "") .. track.title end
	return line
end

---@type beat.PagePart
queueList.part = {
	label = "Playlist",
	icon = "queue",
	height = function(app)
		local queue, theme = queueOf(app), app.services.appearance.theme
		return queue ~= nil and #queue.order * rowHeight(theme) or theme:px(60)
	end,
	view = function(app, _, window, width, _, top)
		local theme, queue = app.services.appearance.theme, queueOf(app)
		local s = stylesOf(theme, width)
		if queue == nil then
			return div():style(sty():row():w(width):h(theme:px(60)):pad(0, theme:px(4), 0, theme:px(4)):align("center")):children(
				text("Nothing is playing. Pick something from the library."):style(s.name)
			)
		end
		local height = rowHeight(theme)
		local scroll = app.services.scroll:offset(app.navigator:key())
		local first, last, above = app.services.scroll.slices(#queue.order, 1, height, math.max(0, scroll - top), metrics.viewportHeight(app, window.width, window.height))
		-- The lines that are in sight are at their place in a box that is as tall as all of them.
		local column = div():style(sty():column():w(width):h((last - first + 1) * height):offset(0, above))
		for at = first, last do
			local track = queue.tracks[assert(queue.order[at])]
			if track ~= nil then
				local line, isCurrent = lineOf(track, at), at == queue.position
				column:children(div():style(s.row):hover(s.hover):onClick(line.jump):onContextMenu(line.menu):children(
					text(line.name):style(isCurrent and s.currentName or s.name), text(line.time):style(isCurrent and s.currentTime or s.time)
				))
			end
		end
		return div():style(sty():w(width):h(#queue.order * height)):children(column)
	end
}

return queueList
