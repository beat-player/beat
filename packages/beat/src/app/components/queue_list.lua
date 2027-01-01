-- What plays and what comes after it.
local trackLines = require("beat.app.components.track_lines")

local queueList = {}

---@param app beat.App
---@return beat.Queue?
local function queueOf(app)
	local queue = app.services.playback.player.queue
	return queue ~= nil and queue.order[1] ~= nil and queue or nil
end

-- What a press on a song sends, once for each.
---@type table<beat.Track, beat.AnyMessage?>
local jumps = setmetatable({}, { __mode = "k" })

---@param track beat.Track
---@return beat.AnyMessage
local function jumpOf(track)
	local jump = jumps[track]
	if jump == nil then
		jump = { type = "jumpTrack", trackId = track.id }
		jumps[track] = jump
	end
	return jump
end

local shown ---@type beat.Queue

---@param at number
---@return beat.Track?
local function trackAt(at) return shown.tracks[assert(shown.order[at])] end

---@param _ beat.Track
---@param at number
---@return boolean
local function isCurrent(_, at) return at == shown.position end

---@type beat.PagePart
queueList.part = {
	label = "Playing next",
	icon = "queue",
	height = function(app)
		local queue, theme = queueOf(app), app.services.appearance.theme
		return queue ~= nil and #queue.order * trackLines.height(theme) or theme:px(60)
	end,
	view = function(app, _, window, width, _, top)
		local queue = queueOf(app)
		if queue == nil then return trackLines.empty(app, width, "Nothing is playing. Pick something from the library.") end
		shown = queue
		return trackLines.view(app, window, width, top, #queue.order, trackAt, jumpOf, isCurrent)
	end
}

return queueList
