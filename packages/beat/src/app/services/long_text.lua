-- Names that don't fit, moving sideways in their box for a skin that wants that: to the end of the name, a rest there,
-- and back. It is only as often as somebody would read it, so most of the time nothing moves, and nothing is done.
local wonderland = require("wonderland")
local measure = require("beat.app.components.helpers.measure")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local time = wonderland.time

-- How long it stands at its start and at its end, in seconds, and how far it goes in one, before the scale.
local REST, REST_BETWEEN, SPEED = 2, 12, 34
-- It goes in whole pixels, and a screen is not built more often than this for it.
local STEP = 1 / 40
-- One that was not drawn for this long is gone.
local FORGET = 1

---@class beat.LongText.Name
---@field start number
---@field over number # How much of it does not fit
---@field seen number # When it was last asked for
---@field offset number

---@class beat.LongTextService: beat.Service
---@field appearance beat.AppearanceService
---@field motion beat.MotionService
---@field settings beat.SettingsService
---@field names table<string, beat.LongText.Name>
---@field count number # Of those
---@field moves number # Goes up with every step, for what is kept from one frame to the next
local LongText = {}
LongText.__index = LongText
LongText.needs = { "appearance", "motion", "settings" }

---@param deps { appearance: beat.AppearanceService, motion: beat.MotionService, settings: beat.SettingsService }
---@return beat.LongTextService
function LongText.new(deps)
	return setmetatable({ appearance = deps.appearance, motion = deps.motion, settings = deps.settings, names = {}, count = 0, moves = 0 }, LongText)
end

---@return boolean
function LongText:isOn() return self.appearance.theme.scrollText and not self.motion.clock.reduce and self.settings.values.batteryProfile ~= "saver" end

--- How far along one is, and when it moves again.
---@private
---@param name beat.LongText.Name
---@param now number
---@return number offset
---@return number wait
function LongText:at(name, now)
	local speed = SPEED * self.appearance.theme.scale
	local way = name.over / speed
	local past = (now - name.start) % (REST + way * 2 + REST + REST_BETWEEN)
	if past < REST then return 0, REST - past end
	if past < REST + way then return math.floor((past - REST) * speed), STEP end
	if past < REST * 2 + way then return name.over, REST * 2 + way - past end
	if past < REST * 2 + way * 2 then return math.ceil(name.over - (past - REST * 2 - way) * speed), STEP end
	return 0, REST * 2 + way * 2 + REST_BETWEEN - past + REST
end

---@param now number
---@return boolean changed
---@return number|boolean wait
function LongText:step(now)
	if self.count == 0 then return false, false end
	local isOn, hasMoved, wait = self:isOn(), false, math.huge
	for value, name in pairs(self.names) do
		if not isOn or now - name.seen > FORGET and name.offset == 0 and now - name.start > REST + FORGET then
			self.names[value] = nil
			self.count -= 1
			hasMoved = hasMoved or name.offset > 0
		else
			local offset, rest = self:at(name, now)
			if offset ~= name.offset then name.offset, hasMoved = offset, true end
			wait = math.min(wait, rest)
		end
	end
	if hasMoved then self.moves += 1 end
	return hasMoved, wait ~= math.huge and wait or false
end

-- A style without the end that is cut off, by the one it is made from, and the boxes.
---@type table<wonderland.StyleBuilder, wonderland.StyleBuilder>
local whole = setmetatable({}, { __mode = "k" })
---@type table<number, wonderland.StyleBuilder>
local moved, boxes = {}, {}

---@param style wonderland.StyleBuilder
---@return wonderland.StyleBuilder
local function wholeOf(style)
	local made = whole[style]
	if made == nil then
		made = sty()
		for key, value in pairs(style.values) do
			if key ~= "width" and key ~= "ellipsis" then made.values[key] = value end
		end
		whole[style] = made
	end
	return made
end

--- How far along a line is that is wider than its room, for one that is drawn in some way of its own.
---@param app beat.App
---@param value string
---@param over number # How much of it doesn't fit
---@return number? offset # None where such lines stay as they are
function LongText.offset(app, value, over)
	local self = app.services.longText
	if over <= 0 or self == nil or not self:isOn() then return nil end
	local now = time.now()
	local name = self.names[value]
	if name == nil or math.abs(name.over - over) > 1 then
		if name == nil then self.count += 1 end
		name = { start = now, over = over, seen = now, offset = 0 }
		self.names[value] = name
		app:wake()
	end
	name.seen = now
	return name.offset
end

--- A line in the room there is for it: cut off at its end, or moving.
---@param app beat.App
---@param value string
---@param style wonderland.StyleBuilder # With that width, and cut off
---@param width number
---@param hover wonderland.StyleBuilder?
---@return wonderland.Element
function LongText.view(app, value, style, width, hover)
	local self = app.services.longText
	local theme = app.services.appearance.theme
	if theme.scrollText and self ~= nil and self:isOn() then
		local free = wholeOf(style)
		local offset = LongText.offset(app, value, math.ceil((measure.width(app, value, free) or 0) - width))
		if offset ~= nil then
			local box, way = boxes[width], moved[offset]
			if box == nil then
				box = sty():w(width)
				boxes[width] = box
			end
			if way == nil then
				way = sty():offset(-offset, 0)
				moved[offset] = way
			end
			local line = text(value):style(free)
			if hover ~= nil then line:hover(wholeOf(hover)) end
			return div():style(box):clip():children(div():style(way):children(line))
		end
	end
	local line = text(value):style(style)
	if hover ~= nil then line:hover(hover) end
	return line
end

return LongText
