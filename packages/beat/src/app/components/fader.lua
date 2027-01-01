-- The equalizer for a skin that has it in its window: a fader for each band and for the preamp, and the curve they make.
local wonderland = require("wonderland")
local picture = require("beat-ui.picture")
local edge = require("beat-ui.edge")
local styles = require("beat.app.components.helpers.styles")
local playerBar = require("beat.app.components.chrome.player_bar")

local div, sty = wonderland.div, wonderland.sty

---@class beat.components.Fader
---@field share number # 0 at the lower end and 1 at the upper
---@field isOn boolean
---@field box wonderland.StyleBuilder
---@field thumb wonderland.StyleBuilder
---@field thumbWidth number
---@field thumbHeight number
---@field set fun(value: number): beat.AnyMessage
---@field draw fun(canvas: wonderland.Canvas)

---@param theme beat.Theme
---@param fader beat.components.Fader
---@return fun(canvas: wonderland.Canvas)
local function drawFor(theme, fader)
	local line, nub = theme:image("faderTrack"), theme:image("faderThumb")
	local rail, fill, ink = theme:color("text", 0.14), theme:color("accent"), theme:color("text")
	local faint = theme:color("faint")
	local groove, key = theme:edge("controls", "sunken"), theme:edge("controls", "raised")
	return function(canvas)
		local width, height = canvas.width, canvas.height
		local wide, tall = fader.thumbWidth, fader.thumbHeight
		local top = math.floor((1 - fader.share) * (height - tall) + 0.5)
		if line ~= nil then
			-- A picture for every step of it, from the lower end up.
			local frames = line.frames or 1
			local own, at = line.height / frames, math.floor(fader.share * (frames - 1) + 0.5)
			local across = math.min(width, math.floor(line.width * line.scale + 0.5))
			picture.part(canvas, line, 0, at * own, line.width, (at + 1) * own, math.floor((width - across) / 2), 0, across, height)
		else
			local thick = math.max(2, math.floor(width * 0.16))
			local x, middle = math.floor((width - thick) / 2), height / 2
			canvas:rect(x, 0, thick, height, rail, groove == nil and thick / 2 or 0)
			local centre = top + tall / 2
			canvas:rect(x, math.min(centre, middle), thick, math.abs(centre - middle), fader.isOn and fill or faint, 0)
			if groove ~= nil then edge.box(canvas, groove, x - 1, 0, thick + 2, height, 0, true) end
		end
		local x = math.floor((width - wide) / 2)
		if nub ~= nil then
			picture.part(canvas, nub, 0, 0, nub.width, nub.height, x, top, wide, tall)
		elseif key ~= nil then
			canvas:rect(x, top, wide, tall, theme:color("button"), 0)
			edge.box(canvas, key, x, top, wide, tall, 0, false)
		else
			canvas:rect(x, top, wide, tall, fader.isOn and ink or faint, math.min(wide, tall) / 2)
		end
	end
end

---@param theme beat.Theme
---@param band number # Nought is the preamp
---@param width number
---@param height number
---@param least number
---@param most number
---@return beat.components.Fader
local function faderOf(theme, band, width, height, least, most)
	local kept = styles.of(theme, "fader" .. band, width) --[[@as table<number, beat.components.Fader?>]]
	local fader = kept[height]
	if fader == nil then
		local nub = theme:image("faderThumb")
		local wide = nub ~= nil and math.floor(nub.width * nub.scale + 0.5) or math.min(width, theme:px(16))
		local tall = nub ~= nil and math.floor(nub.height * nub.scale + 0.5) or theme:edge("controls") ~= nil and math.floor(wide * 0.6) or wide
		local made = {
			share = 0.5, isOn = true, thumbWidth = wide, thumbHeight = tall,
			box = sty():column():w(width):h(height):align("center"), thumb = sty():size(wide, tall),
			-- Its upper end is its least for what it is drawn with, and its most for what is heard.
			set = function(value)
				value = math.floor(-value * (value < 0 and most or -least) * 2 + 0.5) / 2
				return (band == 0 and { type = "equalizerPreamp", value = value } or { type = "equalizerGain", band = band, value = value }) --[[@as beat.AnyMessage]]
			end
		} --[[@as beat.components.Fader]]
		made.draw = drawFor(theme, made)
		fader = made
		kept[height] = made
	end
	return fader
end

playerBar.draws("fader", function(app, _, place)
	local service, band = app.services.equalizer, place.widget.band or 0
	local least, most = band == 0 and service.preampMinimum or service.minimum, band == 0 and service.preampMaximum or service.maximum
	local value = band == 0 and service:preamp() or service:gains()[band] or 0
	local fader = faderOf(app.services.appearance.theme, band, place.width, place.height, least, most)
	-- Nothing is in the middle, however far it goes to each side.
	local out = value / (value > 0 and most or -least)
	fader.share, fader.isOn = (out + 1) / 2, service:isOn()
	return div():style(fader.box):slider({ value = -out, min = -1, max = 1, onchange = fader.set }):children(div():style(fader.thumb):thumb()):canvas(fader.draw)
end)

---@class beat.components.EqualizerCurve
---@field box wonderland.StyleBuilder
---@field values number[]
---@field limit number
---@field draw fun(canvas: wonderland.Canvas)

playerBar.draws("curve", function(app, _, place)
	local theme, service, widget = app.services.appearance.theme, app.services.equalizer, place.widget
	local kept = styles.of(theme, "equalizerCurve", place.width) --[[@as table<beat.Widget, beat.components.EqualizerCurve?>]]
	local curve = kept[widget]
	if curve == nil then
		local colors, one = widget.colors, theme:color(widget.color or "accent")
		local made = { box = sty():w(place.width):h(place.height), values = {}, limit = service.maximum } --[[@as beat.components.EqualizerCurve]]
		made.draw = function(canvas)
			local values, count = made.values, #made.values
			if count < 2 then return end
			-- As wide as a pixel of the skin is, and from the height of one to that of the next.
			local unit = colors ~= nil and math.max(1, canvas.height / #colors) or math.max(1.5, theme:px(2))
			local function heightAt(x)
				local at = x / canvas.width * (count - 1) + 1
				local low = math.max(1, math.min(count - 1, math.floor(at)))
				local value = assert(values[low]) + (assert(values[low + 1]) - assert(values[low])) * (at - low)
				return (1 - math.max(-1, math.min(1, value / made.limit))) / 2 * (canvas.height - unit)
			end
			local before = heightAt(0)
			for column = 0, math.floor(canvas.width / unit) - 1 do
				local y = heightAt((column + 0.5) * unit)
				if colors ~= nil then
					local from, to = math.floor(math.min(before, y) / unit + 0.5), math.floor(math.max(before, y) / unit + 0.5)
					-- The color is that of the height, whatever the curve does.
					for line = from, to do canvas:rect(column * unit, line * unit, unit, unit, assert(colors[math.min(#colors, line + 1)]), 0) end
				else
					canvas:rect(column * unit, math.min(before, y), unit, math.abs(y - before) + unit, one, 0)
				end
				before = y
			end
		end
		curve = made
		kept[widget] = made
	end
	curve.values = service:isOn() and service:curve() or curve.values
	return div():style(curve.box):canvas(curve.draw)
end)
