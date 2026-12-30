-- The seek bar of the playing track: elapsed time, the slider that seeks, and the total. A bare
-- one is the slider alone, thinner, for the desktop bar.
local wonderland = require("wonderland")
local format = require("beat.app.components.helpers.format")
local slider = require("beat.app.components.slider")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local progress = {}

--- The clock at one end of the bar.
---@param styles beat.components.ProgressStyles # What the theme kept for this width
---@param value number
local function clock(styles, value)
	return div():style(styles.clock):children(text(format.clock(value)):style(styles.text))
end

--- Where the player is when the frame is drawn: what the slider follows, made once rather than
--- for every frame of the bar.
---@param app beat.App
---@param player beat.Player
local function followPlayer(app, player)
	local playback = app.services.playback
	if playback ~= nil and playback.player == player then return || -> playback:shownPosition() end
	return || -> player:position()
end

--- What dragging the bar asks for: a place in the track.
---@param seconds number
---@return table
local function seekTo(seconds)
	return { type = "seek", seconds = seconds }
end

--- How tall the bar is. The phone's clocks are set in body type so they read at arm's length, and
--- the row grows with them; the desktop keeps a caption line.
---@param theme beat.Theme
---@param mobile boolean?
---@return number
function progress.height(theme, mobile)
	return mobile and theme:px(24) or theme:px(18)
end

--- What the theme keeps for one width of the bar: the two clocks, the row they sit in, and the way
--- the slider asks the player where it is.
---@class beat.components.ProgressStyles
---@field width number
---@field height number
---@field mobile boolean
---@field bare boolean
---@field player beat.Player
---@field clock wonderland.StyleBuilder
---@field text wonderland.StyleBuilder
---@field row wonderland.StyleBuilder
---@field liveValue fun(): number

---@param value unknown
---@return value is beat.components.ProgressStyles
local function isProgressStyles(value)
	return type(value) == "table"
end

---@class beat.components.ProgressProps
---@field track beat.Track
---@field player beat.Player # The player whose position the bar follows
---@field width number # Room for both clocks and the slider together
---@field mobile boolean? # Set in body type for a phone, where the clocks are read from a distance
---@field colour string? # Of what has been played; default the text's
---@field thickness number? # Of a bare one's line, already scaled
---@field hasThumb boolean? # False for a bare one without the nub
---@field bare boolean? # Just a thin slider across the whole width, without the clocks

---@param app beat.App
---@param props beat.components.ProgressProps
---@return wonderland.Element
function progress.view(app, props)
	local theme = app.services.appearance.theme
	local track, player, width = props.track, props.player, props.width
	local mobile = props.mobile == true
	local bare = props.bare == true
	-- A bar with clocks is the only place a clock is shown, so the playback service only asks for
	-- a second's rebuild while one of these is on screen.
	if not bare then
		local playback = app.services.playback
		if playback ~= nil then playback:markClock() end
	end
	-- A track still being opened has no place and no length to show: the last snapshot's numbers
	-- describe where it will start, and the one before it describes another track. Both clocks stay
	-- at the placeholder until the first frames of this track are heard, and the slider holds at 0.
	-- A seek is not that: it keeps the heard flag and the length, so the bar jumps to the target
	-- and stays real even while the thread refills the ring there.
	local unknown = player:isLoading() and not player:hasHeard()
	local duration, position
	if unknown then
		duration, position = 0, 0
	else
		duration = track.duration > 0 and track.duration or player:duration()
		position = player:position()
	end
	local height = bare and math.max(theme:px(12), props.thickness or 0) or progress.height(theme, mobile)
	-- Room for `12:34` at body size, and the same on the desktop for its caption.
	local clockWidth = mobile and theme:px(48) or theme:px(34)
	local gap = theme:px(8)
	local trackWidth = bare and width or width - clockWidth * 2 - gap * 2

	-- The playhead is drawn across this many pixels. The player keeps it so a tick can tell
	-- whether moving on by a fraction of a second would change the pixel on screen: while it would
	-- not, the canvas is the same and no frame is asked for. It changes only when the bar does.
	player.playheadWidth = trackWidth

	-- The styles are the same for every frame of every track: they are kept on the theme rather
	-- than built again, for the width they were built for -- the one thing they depend on besides
	-- the theme. A second progress bar in the same frame (the now-playing screen's) has its own
	-- width, so it builds its own, which is what it did every frame before.
	local cache = theme:cache()
	local styles = cache.progress
	if not isProgressStyles(styles) or styles.width ~= width or styles.height ~= height or styles.mobile ~= mobile or styles.bare ~= bare
		or styles.player ~= player then
		styles = {
			width = width,
			height = height,
			mobile = mobile,
			bare = bare,
			player = player,
			clock = sty():w(clockWidth):h(height):row():align("center"):justify("center"),
			text = theme:s():text(theme:type(mobile and "md" or "xs")):fg(theme:color("faint")),
			row = sty():w(width):h(height):row():align("center"):gap(gap),
			liveValue = followPlayer(app, player)
		}
		cache.progress = styles
	end

	-- Nothing audible has a place to follow: the slider holds still at the placeholder until the
	-- track is heard, then the player's own position is what every repaint reads.
	---@type (fun(): number)?
	local liveValue = styles.liveValue
	if unknown then liveValue = nil end

	local seek = slider.view(app, {
		width = trackWidth,
		value = position,
		min = 0,
		max = duration > 0 and duration or 1,
		onchange = seekTo,
		-- The playhead moves every frame of a track while the clock beside it moves
		-- once a second, so the bar follows the player when the frame is drawn: a
		-- repaint shows where it is without laying the row out again.
		liveValue = liveValue,
		-- The bar and the now-playing screen have a slider each for the same player; the
		-- player is what says a slider is this one rather than another of the same size.
		instance = player,
		trackColour = theme:color("text", 0.12),
		fillColour = props.colour or theme:color("text"),
		thumbColour = props.colour or theme:color("text"),
		height = bare and height or nil,
		trackHeight = bare and (props.thickness or theme:px(3)) or nil,
		thumbSize = bare and (props.hasThumb == false and 0 or theme:px(10)) or nil
	})
	if bare then return div():style(styles.row):children(seek) end

	return div():style(styles.row):children({
		clock(styles, position),
		seek,
		clock(styles, duration)
	})
end

return progress
