-- What a press looks like: a circle that grows from where it landed and fades away, drawn inside
-- the rounded box of the control it was pressed on. A finger gets the full mark and a mouse the
-- same mark at half the ink, so a touch screen and a desk feel like one app without a pointer
-- leaving a bright smear behind it every time it clicks.
--
-- The animation is one record per control, not one per frame: a component calls `attach` while it
-- builds, which teaches the control to tell the ripple about a press and, while a ripple is
-- running, hands it a draw. The circle is drawn in slices of two rows of pixels, each cut to the
-- control's box and its rounded corners, which is what keeps it inside a row that has been pressed
-- at its edge and what keeps a frame's quads in the hundreds rather than the thousands.
--
-- Nothing here ticks. The app's ripple service is what asks `advance`, which frees the ripples that
-- are over and says whether any is still moving; until it does, a press is a slot that is there and
-- a draw that keeps reading the clock. Every slot is made up front: a press allocates nothing.
--
-- With reduced motion on, the circle is replaced by the control's own box lit for a moment and
-- faded: the same press, without anything moving across the screen.
local wonderland = require("wonderland")
local edge = require("beat-ui.edge")
local time = wonderland.time

local ripple = {}

-- How long the circle takes to reach the farthest corner of its control, and how long it takes to
-- fade once the press is over. A tap is a full expand and then a fade; a hold stays full until it
-- is let go of, because the fade starts when the press ends.
local EXPAND = 0.32
local FADE = 0.18

-- The reduced-motion highlight: it holds for a moment and then fades out.
local FLAT_HOLD = 0.1
local FLAT_FADE = 0.16
-- Where the lit control is the look that was chosen it has to be seen on its own.
local GLOW_ALPHA = 0.22
-- One that is pushed in is darker, for as long as it is held and long enough to be seen for a quick one.
local SINK_ALPHA = 0.28
local SINK_LEAST, SINK_MOST = 0.09, 10

-- How much of the foreground a press lays over what is under it. A finger hides its own mark, so it
-- can be twice as strong as the one a mouse leaves.
local TOUCH_ALPHA = 0.12
local MOUSE_ALPHA = 0.06

-- The most ripples that can be running at once. More than one finger cannot press more than a few
-- controls before the first is over, and a slot reused after its ripple has run out costs nothing.
local SLOT_COUNT = 6

--- Whether the listener asked for less motion. The ripple service keeps this in step with the
--- setting; a screen with no service -- a test, a preview -- shows the full ripple.
---@type boolean
ripple.reduced = false

--- What a press looks like: a circle that grows, the control lit for a moment or pushed in while it is held, or nothing.
---@type "ripple"|"glow"|"sink"|"none"
ripple.look = "ripple"

---@class beat.ui.RippleSlot
---@field free boolean
---@field record beat.ui.RippleRecord?
---@field x number # Where the press landed, in the control's own box
---@field y number
---@field width number # The control's box when it was pressed: a draw of another box is not it
---@field height number
---@field start number
---@field fadeAt number # When the fade begins, and when it ends
---@field endAt number
---@field radius number # How far the farthest corner is from the press, which is as big as it gets
---@field alpha number
---@field sunk boolean # Pushed in
---@field flat boolean # Reduced motion: the box lit rather than a circle growing

--- The key a control gives its press: a name of its own, or the place in the frame the element
--- took when the component gave none.
---@alias beat.ui.RippleKey string|number

--- What a control keeps for its press: the mark it draws, its colour, and the slot it is using.
--- Each handler is made once with the record, not per frame, so attaching a press allocates nothing.
---@class beat.ui.RippleRecord
---@field key beat.ui.RippleKey # The control's key: a number of its own when the component gave none
---@field edge beat.ui.Edge? # What the control has around it, which is drawn with the mark
---@field colour string? # What it was last told to draw in
---@field tint wonderland.Color # That colour, with alpha written per frame
---@field slot beat.ui.RippleSlot?
---@field press fun(x: number, y: number, width: number, height: number, touch: boolean): unknown? # A press at a place in the control's box
---@field release fun(): unknown? # The press is over
---@field draw (fun(canvas: wonderland.Canvas): unknown)? # Draws a running mark

-- The slots, made once: a press writes into one rather than making a table the frame has to collect.
---@type beat.ui.RippleSlot[]
local slots = {}
for at = 1, SLOT_COUNT do
	slots[at] = {
		free = true,
		record = nil,
		x = 0,
		y = 0,
		width = 0,
		height = 0,
		start = 0,
		fadeAt = 0,
		endAt = 0,
		radius = 0,
		alpha = 0,
		sunk = false,
		flat = false
	}
end

local activeCount = 0

--- A number that moves every time a mark starts or ends, so a ticker can tell a frame that has to
--- build the screen again -- the frame a mark's draw is attached on, or the one it is taken off --
--- from the frames in between, which only have to draw what the canvas draws.
---@type number
ripple.generation = 0

-- How many places a screen's record of a press reaches ahead. A page that grows by a row -- the
-- covers arriving, a scan filling the list -- asks for one new place per frame, and a record made
-- inside the loop that built the row is a function creation the compiler stops that trace for. The
-- first place with no record of its own brings the next places with it, and the reach doubles so a
-- screen of many places is a handful of batches rather than one for every few rows.
local PLACE_BATCH = 32
local placeReach = PLACE_BATCH

-- One record per control, kept while the app runs: a component asks for the same key on every
-- frame, and a record made again for each frame would be the closures behind it made again too.
---@type table<beat.ui.RippleKey, beat.ui.RippleRecord>
local records = {}

--- One channel of a hex colour, as the fraction a canvas packs. It is a function of its own rather
--- than a closure the parse makes: a closure made inside a call the frame reaches closes an upvalue,
--- which is a trace that cannot be compiled.
---@param hex string
---@param index number
---@param step number
---@return number
local function channel(hex, index, step)
	local byte = tonumber(hex:sub(index * step + 1, index * step + step), 16) or 0
	if step == 1 then return byte / 15 end
	return byte / 255
end

--- The four channels a colour string names, in the table the record keeps. A record is drawn in the
--- colour its component last gave it, so a theme change is a parse of the new colour rather than a
--- string built for every frame of the animation.
---@param record beat.ui.RippleRecord
---@param colour string
local function tint(record, colour)
	if record.colour == colour then return end
	record.colour = colour

	local red, green, blue, alpha = 1, 1, 1, 1
	local hex = colour:match("^#(%x+)$")

	if hex ~= nil then
		local length = #hex
		local step = length <= 3 and 1 or 2

		red, green, blue = channel(hex, 0, step), channel(hex, 1, step), channel(hex, 2, step)
		if length == 4 or length == 8 then alpha = channel(hex, 3, step) end
	end

	local channels = record.tint
	channels.r, channels.g, channels.b, channels.a = red, green, blue, alpha
end

--- The corners of a control's box, as round as its style said but never rounder than half its
--- shortest side: a pill and a circle are the same rounded box at that limit.
---@param canvas wonderland.Canvas
---@return number
local function cornerRadius(canvas)
	local radius = canvas.boxRadius
	local limit = canvas.boxWidth * 0.5
	local tall = canvas.boxHeight * 0.5
	if tall < limit then limit = tall end
	if radius > limit then radius = limit end
	if radius < 0 then return 0 end
	return radius
end

--- How far a rounded box is cut in on one row: its sides are straight down the middle and bow in
--- towards the corners, which is what a circle drawn in slices has to be cut to as well.
---@param by number # The box's top, in the room's coordinates
---@param height number
---@param radius number
---@param y number
---@return number
local function roundedInset(by, height, radius, y)
	if radius <= 0 then return 0 end

	local from, to = by + radius, by + height - radius
	local away

	if y < from then
		away = from - y
	elseif y > to then
		away = y - to
	else
		return 0
	end

	if away >= radius then return radius end

	local inside = radius * radius - away * away
	if inside < 0 then inside = 0 end
	return radius - math.sqrt(inside)
end

--- Draws the mark of one record's running ripple: a circle grown from where the press landed, or,
--- with reduced motion on, the control's own box lit for a moment. Both are cut to the control's
--- box and its rounded corners.
---@param record beat.ui.RippleRecord
---@param canvas wonderland.Canvas
local function draw(record, canvas)
	local slot, look = record.slot, record.edge
	local isSunk = slot ~= nil and not slot.free and slot.sunk and time.now() < slot.endAt
	if look ~= nil then
		edge.box(canvas, look, canvas.boxX, canvas.boxY, canvas.boxWidth, canvas.boxHeight, canvas.boxRadius, look.isSunken ~= isSunk)
	end
	if slot == nil or slot.free then return end

	local now = time.now()
	if now >= slot.endAt then return end

	-- A control that was rebuilt with a different box is not the one that was pressed: the same
	-- place in the screen has been taken by something else, and a mark of its own is not this one.
	local boxWidth, boxHeight = canvas.boxWidth, canvas.boxHeight
	if math.abs(boxWidth - slot.width) > 1 or math.abs(boxHeight - slot.height) > 1 then return end

	local fade
	if now <= slot.fadeAt then
		fade = 1
	else
		fade = 1 - (now - slot.fadeAt) / (slot.flat and FLAT_FADE or FADE)
		if fade <= 0 then return end
	end

	local channels = record.tint
	channels.a = slot.alpha * fade

	local boxX, boxY = canvas.boxX, canvas.boxY
	if slot.sunk then
		if look?.pressed ~= nil then return end
		channels.r, channels.g, channels.b, channels.a = 0, 0, 0, slot.alpha
		canvas:rect(boxX, boxY, boxWidth, boxHeight, channels, cornerRadius(canvas))
		-- The next one may be drawn in its own color again.
		record.colour = nil
		return
	end
	if slot.flat then
		canvas:rect(boxX, boxY, boxWidth, boxHeight, channels, cornerRadius(canvas))
		return
	end

	local progress = (now - slot.start) / EXPAND
	if progress >= 1 then
		progress = 1
	elseif progress < 0 then
		progress = 0
	end

	-- Ease out: the mark is most of the way across in the first half of the time it takes to fill.
	local left = 1 - progress
	local radius = slot.radius * (1 - left * left * left)
	if radius <= 0 then return end

	local originX, originY = slot.x + boxX, slot.y + boxY
	local radius2 = radius * radius
	local round = cornerRadius(canvas)
	local alpha = channels.a
	local topY, bottomY = originY - radius, originY + radius

	-- One slice for each band of two rows the mark reaches, and none outside the box it is drawn in:
	-- the circle is the span of each band, and the box takes what is outside its rounded sides away.
	-- A band the top or the bottom of the circle cuts through is drawn at the share of it the circle
	-- covers, so a circle growing at low opacity does not read as a staircase; the two ends of a band
	-- keep to whole pixels, because at the ink of a press a pixel of edge is not a thing the eye
	-- finds, and a band of two rows is half the quads a row of them costs.
	local BAND = 2
	local first = math.floor(topY - boxY)
	if first < 0 then first = 0 end
	local last = math.ceil(bottomY - boxY)
	if last > boxHeight then last = boxHeight end

	for row = first, last - 1, BAND do
		local band = last - row
		if band > BAND then band = BAND end
		local y = boxY + row
		local middle = y + band * 0.5
		local dy = middle - originY
		local inside = radius2 - dy * dy

		if inside > 0 then
			-- How much of this band the circle crosses: all of it but the first and the last.
			local coverage = band
			if y < topY then coverage = coverage - (topY - y) end
			if y + band > bottomY then coverage = coverage - (y + band - bottomY) end
			if coverage > band then coverage = band end
			if coverage > 0 then coverage = coverage / band end

			local half = math.sqrt(inside)
			local inset = roundedInset(boxY, boxHeight, round, middle)
			local spanLeft, spanRight = boxX + inset, boxX + boxWidth - inset

			if coverage > 0 and spanRight - spanLeft >= 1 then
				local from, to = originX - half, originX + half
				if from < spanLeft then from = spanLeft end
				if to > spanRight then to = spanRight end

				if to > from then
					-- The pixels the span touches, kept inside the rounded box the band is cut to.
					local firstPixel = math.max(math.floor(from), math.ceil(spanLeft))
					local lastPixel = math.min(math.ceil(to) - 1, math.floor(spanRight) - 1)

					if lastPixel >= firstPixel then
						local share = coverage
						-- Thinner than the pixel it is in: a share of that one.
						if to - from < 1 then share = share * (to - from) end

						channels.a = alpha * share
						canvas:rect(firstPixel, y, lastPixel - firstPixel + 1, band, channels, 0)
					end
				end
			end
		end
	end
end

--- The slot a press belongs in: the one the record already has, a free one, or the one nearest its
--- end, so a press with every slot running still shows something.
---@param record beat.ui.RippleRecord
---@return beat.ui.RippleSlot?
local function takeSlot(record)
	local running = record.slot
	if running ~= nil and not running.free then return running end
	record.slot = nil

	local oldest = nil
	for _, slot in ipairs(slots) do
		if slot.free then
			slot.free = false
			slot.record = record
			record.slot = slot
			activeCount = activeCount + 1
			return slot
		end
		if oldest == nil or slot.endAt < oldest.endAt then oldest = slot end
	end

	if oldest == nil then return nil end

	-- Every slot is running: the one that ends first makes way, and the mark it was drawing stops.
	local replaced = oldest.record
	if replaced ~= nil and replaced.slot == oldest then replaced.slot = nil end
	oldest.record = record
	record.slot = oldest

	return oldest
end

---@param slot beat.ui.RippleSlot
local function free(slot)
	if slot.free then return end

	local record = slot.record
	if record ~= nil and record.slot == slot then record.slot = nil end

	slot.free = true
	slot.record = nil
	if activeCount > 0 then activeCount = activeCount - 1 end
	ripple.generation = ripple.generation + 1
end

--- A press on the control `key` names, at a place in its box. `touch` says a finger made it, which
--- is the stronger mark; `at` is the moment, for a caller stepping the animation itself.
---@param key beat.ui.RippleKey
---@param x number
---@param y number
---@param width number
---@param height number
---@param touch boolean
---@param at number? # Default the clock's now
---@return beat.ui.RippleSlot?
function ripple.press(key, x, y, width, height, touch, at)
	local record = records[key]
	if record == nil or ripple.look == "none" then return nil end

	local slot = takeSlot(record)
	if slot == nil then return nil end

	local now = at or time.now()
	local isGlow = ripple.look == "glow"
	-- A picture of it held is what a press looks like.
	local isSunk = ripple.look == "sink" or record.edge?.pressed ~= nil
	local flat = ripple.reduced or isGlow

	slot.x, slot.y = x, y
	slot.width, slot.height = width, height
	slot.start = now
	slot.sunk = isSunk
	slot.alpha = isSunk and SINK_ALPHA or isGlow and GLOW_ALPHA or touch and TOUCH_ALPHA or MOUSE_ALPHA
	slot.flat = flat

	-- The farthest corner is what the circle has to reach to cover the whole control.
	local dx = x > width - x and x or width - x
	local dy = y > height - y and y or height - y
	slot.radius = math.sqrt(dx * dx + dy * dy) + 1

	if isSunk then
		slot.fadeAt, slot.endAt = now + SINK_MOST, now + SINK_MOST
	elseif flat then
		slot.fadeAt = now + FLAT_HOLD
		slot.endAt = slot.fadeAt + FLAT_FADE
	else
		slot.fadeAt = now + EXPAND
		slot.endAt = slot.fadeAt + FADE
	end

	ripple.generation = ripple.generation + 1

	return slot
end

--- The press on `key` is over: the mark fades from where it has got to, and a mark that is still
--- growing finishes growing first, so a tap is one movement rather than a cut.
---@param key beat.ui.RippleKey
---@param at number?
function ripple.release(key, at)
	local record = records[key]
	if record == nil then return end

	local slot = record.slot
	if slot == nil or slot.free then return end
	if slot.sunk then
		slot.endAt = math.max(at or time.now(), slot.start + SINK_LEAST)
		slot.fadeAt = slot.endAt
		return
	end
	if slot.flat then return end

	local now = at or time.now()
	if now > slot.fadeAt then
		slot.fadeAt = now
		slot.endAt = now + FADE
	end
end

--- Frees the ripples that are over. Answers how many are still running, and whether any slot was
--- freed -- a frame owes a rebuild when one was, because the draw of the mark that ended goes with
--- the control.
---@param now number
---@return number active
---@return boolean changed
function ripple.advance(now)
	local active, changed = 0, false

	for _, slot in ipairs(slots) do
		if not slot.free then
			if now >= slot.endAt then
				free(slot)
				changed = true
			else
				active = active + 1
			end
		end
	end

	activeCount = active
	return active, changed
end

--- Whether anything is still moving. It is what `advance` last answered, so a caller that never
--- advances hears nothing.
---@return boolean
function ripple.busy()
	return activeCount > 0
end

--- Ends the ripples that belong to where the app was rather than to a control: the ones a component
--- gave no key of its own, which are held by the place they had in the screen. A page or an overlay
--- arriving puts other controls in those places, and a mark that went on there would be drawn on
--- something nobody pressed.
---
--- The record of a place is kept while the screen keeps its shape: it is the handler the control's
--- element was handed, and a record made again for the next frame is a handler made again. A place
--- is an index into the frame's elements, so the records a page leaves are one per element of the
--- widest screen it drew, and a screen rebuilt keeps handing back the same ones.
--- A running mark never survives this: it is freed here, so what the kept record draws is nothing.
---@return number cleared
function ripple.clearVolatile()
	local cleared = 0

	for _, slot in ipairs(slots) do
		if not slot.free and slot.record ~= nil and type(slot.record.key) == "number" then
			free(slot)
			cleared = cleared + 1
		end
	end

	return cleared
end

--- Ends every ripple, and forgets the controls that were drawing them: what a test does between
--- cases, and what a screen built again wants.
function ripple.reset()
	for _, slot in ipairs(slots) do free(slot) end
	activeCount = 0
	records = {}
	placeReach = PLACE_BATCH
	ripple.reduced, ripple.look = false, "ripple"
	ripple.generation = ripple.generation + 1
end

--- Whether `key` has a ripple running, and where the press that made it landed.
---@param key beat.ui.RippleKey
---@return beat.ui.RippleSlot?
function ripple.slot(key)
	local record = records[key]
	if record == nil then return nil end
	return record.slot
end

--- A record for one control. It is made the first time the control is attached and kept from then
--- on, and its three handlers are made with it rather than by the view: a closure made inside the
--- view is a trace the compiler leaves the frame for, and attaching a kept record allocates nothing.
---@param key beat.ui.RippleKey
---@return beat.ui.RippleRecord
local function newRecord(key)
	---@type beat.ui.RippleRecord
	local record = {
		key = key,
		colour = nil,
		tint = { r = 1, g = 1, b = 1, a = 1 },
		slot = nil,
		press = function(x, y, width, height, touch) return ripple.press(key, x, y, width, height, touch) end,
		release = function() return ripple.release(key) end,
		draw = nil
	}
	record.draw = function(canvas) return draw(record, canvas) end
	return record
end

--- Makes the records for `placeReach` places from `first` up. Called for the first place a screen
--- asks for that has no record, which is where the places the next frames will want begin.
---@param first number
local function newPlaces(first)
	for index = first, first + placeReach - 1 do
		if records[index] == nil then records[index] = newRecord(index) end
	end
	if placeReach < 1024 then placeReach = placeReach + placeReach end
end

--- Teaches a control to show a press: a key that is the same on every frame, the colour the mark is
--- drawn in, and the canvas that draws it while there is one. The key may be left out, and then it
--- is the element's place in the screen, which is right for a control that is not part of a list.
---@param element wonderland.Element
---@param key beat.ui.RippleKey? # A string for a control that keeps its identity across frames; default its place in the frame
---@param colour string # The mark's colour at full strength; the press's ink is this at a share of its alpha
---@param look beat.ui.Edge? # What the control has around it
---@return wonderland.Element
function ripple.attach(element, key, colour, look)
	if key == nil then key = element.index end

	local record = records[key]
	if record == nil then
		if type(key) == "number" then
			local fresh = newRecord(key)
			records[key] = fresh
			newPlaces(key)
			record = fresh
		else
			record = newRecord(key)
			records[key] = record
		end
	end

	tint(record, colour)
	record.edge = look
	element:onPress(record.press)
	element:onPressEnd(record.release)

	local slot = record.slot
	if slot ~= nil and slot.endAt <= time.now() then
		free(slot)
		slot = nil
	end
	if slot ~= nil and record.draw ~= nil then element:canvas(record.draw) else edge.attach(element, look) end

	return element
end

return ripple
