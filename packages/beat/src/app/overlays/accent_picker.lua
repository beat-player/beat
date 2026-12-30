-- The color picker: a square of every shade of one hue and a bar of hues under it, both dragged, a
-- box for a colour's code, and the presets. A color can also be made from the cover that is playing, or
-- from the accent, a shade lighter or darker, and then it is shown with a few other covers as well: what
-- is being picked is not one color but what every album will come to. The app is drawn in it, in small,
-- before it is taken.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local dialog = require("beat.app.components.dialog")
local styles = require("beat.app.components.helpers.styles")
local settingsList = require("beat.app.components.settings_list")
local themePicture = require("beat.app.components.theme_picture")
local cover = require("beat.app.components.cover")
local tone = require("beat.app.services.appearance.tone")
local gradient = require("beat.app.services.appearance.gradient")
local themeModule = require("beat.app.services.appearance.theme")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

-- In unscaled pixels: the dialog, the preview, the square, the bar, a preset, and the room between
-- the presets.
local WIDTH = 408
local PREVIEW_HEIGHT = 112
local SQUARE_HEIGHT = 150
-- Of a color that may be a gradient, whose editor has to fit as well.
local LOW_SQUARE_HEIGHT = 104
local STOPS_HEIGHT = 34
local HUE_HEIGHT = 22
local SWATCH_SIZE = 30
local SWATCH_GAP = 8
local CODE_WIDTH = 112
local FIELD_HEIGHT = 38

local CODE_FIELD = { accentCode = 0 }

--- The colour a hue, saturation and brightness name, as the hex a style or a canvas draws.
---@param hue number # From nought to one
---@param saturation number
---@param value number
---@return string
local function hsvColour(hue, saturation, value)
	local at = hue * 6
	local index = math.floor(at) % 6
	local fraction = at - math.floor(at)
	local p = value * (1 - saturation)
	local q = value * (1 - fraction * saturation)
	local t = value * (1 - (1 - fraction) * saturation)
	local r, g, b
	if index == 0 then
		r, g, b = value, t, p
	elseif index == 1 then
		r, g, b = q, value, p
	elseif index == 2 then
		r, g, b = p, value, t
	elseif index == 3 then
		r, g, b = p, q, value
	elseif index == 4 then
		r, g, b = t, p, value
	else
		r, g, b = value, p, q
	end
	return string.format("#%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

--- Where a hex colour sits in the colour wheel, so the picker opens on the accent the app shows.
--- A colour it cannot read is the picker's default: a soft violet that reads on both themes.
---@param colour string
---@return number, number, number
local function rgbToHsv(colour)
	local hex = colour:match("^#(%x%x%x%x%x%x)$")
	if hex == nil then
		return 0.72, 0.55, 1
	end

	local r = (tonumber(hex:sub(1, 2), 16) or 0) / 255
	local g = (tonumber(hex:sub(3, 4), 16) or 0) / 255
	local b = (tonumber(hex:sub(5, 6), 16) or 0) / 255
	local maximum = math.max(r, g, b)
	local minimum = math.min(r, g, b)
	local delta = maximum - minimum
	local hue = 0
	if delta > 0 then
		if maximum == r then
			hue = ((g - b) / delta) % 6
		elseif maximum == g then
			hue = (b - r) / delta + 2
		else
			hue = (r - g) / delta + 4
		end
		hue = hue / 6
		if hue < 0 then
			hue = hue + 1
		end
	end

	local saturation = maximum > 0 ? delta / maximum : 0
	return hue, saturation, maximum
end

---@param value number
local function clamp01(value)
	return math.max(0, math.min(1, value))
end

--- The code typed into the box as a colour, or nothing until it is one: with or without the hash,
--- and in the short form where a digit stands for two.
---@param value string
---@return string?
local function codeColour(value)
	local digits = value:match("^%s*#?(%x+)%s*$")
	if digits == nil then return nil end
	if #digits == 3 then digits = digits:gsub("%x", "%0%0") end
	return #digits == 6 and "#" .. digits:lower() or nil
end

---@class beat.AccentPickerState: beat.OverlayState
---@field token string? # The color of the theme that is being picked, when it is not the accent
---@field label string? # What that is called
---@field alpha number? # How much of it there is, in hundredths, which stays as it was
---@field source string # "color", or what it is made from: "album" or "accent"
---@field shift number # How much lighter than that, or darker below nought
---@field samples beat.Album[] # A few other albums, to see it with
---@field h number # Hue, from nought to one
---@field s number # Saturation, from nought to one
---@field v number # Brightness, from nought to one
---@field stops beat.GradientStop[]? # When it is a gradient: what is picked is one of these
---@field chosen number # Which
---@field draft string
---@field code string # What is in the box, which is not a colour until the last digit of it is typed

---@class beat.AccentPickerOverlay: beat.OverlaySurface
local accentPicker = { leaves = true }

-- How many other albums a color is shown with.
local SAMPLES = 5

--- A few albums from across the library, whose covers have a color to take.
---@param app beat.App
---@return beat.Album[]
local function samplesFor(app)
	local library = app.services.library.current
	local track = app.services.playback:current()
	local found = {}
	if library == nil then return found end
	local albums = library.albums
	local step = math.max(1, math.floor(#albums / SAMPLES))
	for first = 1, step do
		for at = first, #albums, step do
			local album = assert(albums[at])
			if album.coverCache ~= nil and album.id ~= track?.albumId then found[#found + 1] = album end
			if #found == SAMPLES then return found end
		end
	end
	return found
end

---@param state beat.AccentPickerState
---@return beat.Tone
local function picked(state)
	return {
		base = state.source == "color" and state.draft or state.source,
		shift = state.source == "color" and 0 or state.shift,
		alpha = state.alpha ~= nil and state.alpha < 99.5 and state.alpha or nil
	}
end

--- Picks one of the colors of a gradient to change it.
---@param app beat.App
---@param state beat.AccentPickerState
---@param index number
local function choose(app, state, index)
	local stop = assert(state.stops)[index]
	if stop == nil then return end
	local made = stop.tone
	state.chosen, state.alpha = index, made.alpha
	state.source = (made.base == "album" or made.base == "accent") and made.base or "color"
	state.shift = made.shift
	local colour = tone.colour(made, app.services.appearance:pickedColour("album"), app.services.appearance.theme.accentColour):sub(1, 7)
	local h, s, v = rgbToHsv(colour)
	if s > 0 then state.h = h end
	state.s, state.v, state.draft, state.code = s, v, colour, colour
	if state.source == "color" then state.shift = 0 end
end

--- Opens on the accent the settings hold now, as it was picked rather than as this theme draws it.
---@param app beat.App
function accentPicker.new(app, params)
	local appearance = app.services.appearance
	local token = type(params.token) == "string" and params.token or nil
	local whole = token ~= nil and (appearance.theme.colors[token] or appearance.theme.colors.bg) or appearance:pickedColour(appearance:accentChoice())
	local said = token == nil and appearance:accentChoice() or token ~= nil and appearance.file?.said[token] or nil
	local made = tone.parse(said)
	local alpha = made ~= nil and made.alpha or nil
	if alpha == nil and #whole == 9 then alpha = (tonumber(whole:sub(8, 9), 16) or 255) / 2.55 end
	local colour = whole:sub(1, 7)
	local h, s, v = rgbToHsv(colour)
	local stops = token ~= nil and gradient.parse(appearance.file?.said[token]) or nil
	---@type beat.AccentPickerState
	local state = {
		stops = nil,
		chosen = 1,
		h = h,
		s = s,
		v = v,
		draft = colour,
		code = colour,
		token = token,
		label = type(params.label) == "string" and params.label or nil,
		alpha = alpha,
		source = made ~= nil and (made.base == "album" or made.base == "accent") and made.base or "color",
		shift = made ~= nil and made.shift or token ~= nil and -60 or 0,
		samples = samplesFor(app)
	}
	if stops ~= nil then
		state.stops = stops
		choose(app, state, 1)
	end
	return state
end

--- What is picked, as a theme says it.
---@param state beat.AccentPickerState
---@return string
local function said(state)
	if state.stops ~= nil then return gradient.write(state.stops) end
	return tone.write(picked(state))
end

--- What was picked goes into the gradient it is a part of.
---@param state beat.AccentPickerState
local function keep(state)
	local stop = state.stops ~= nil and state.stops[state.chosen] or nil
	if stop ~= nil then stop.tone = picked(state) end
end

--- Makes one color several, or several one.
---@param app beat.App
---@param state beat.AccentPickerState
---@param kind "solid"|"smooth"|"glossy"
local function turn(app, state, kind)
	if kind == "solid" then
		state.stops = nil
		return
	end
	-- Both are made around the color in the middle of what there is.
	local base = picked(state)
	if state.stops ~= nil then base = assert(state.stops[math.ceil(#state.stops / 2)]).tone end
	local isAcross = state.stops ~= nil and gradient.isAcross(state.stops)
	state.stops = gradient.from(base, kind)
	gradient.setAcross(state.stops, isAcross)
	choose(app, state, 1)
end

---@param app beat.App
---@param state beat.AccentPickerState
local function addStop(app, state)
	local stops = state.stops
	if stops == nil or #stops >= gradient.MOST then return end
	-- Between the one that is picked and the next.
	local at = math.min(state.chosen, #stops - 1)
	local before, after = assert(stops[at]), assert(stops[at + 1])
	table.insert(stops, at + 1, { tone = { base = before.tone.base, shift = before.tone.shift, alpha = before.tone.alpha }, at = (before.at + after.at) / 2 })
	choose(app, state, at + 1)
end

--- Moves the square and the bar to a colour. One with no hue leaves the bar where it was, so a grey
--- on the way to somewhere else does not send the square back to red.
---@param state beat.AccentPickerState
---@param colour string
local function moveTo(state, colour)
	local h, s, v = rgbToHsv(colour)
	if s > 0 then state.h = h end
	state.s, state.v, state.draft = s, v, colour
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.AccentPickerState>
---@param message beat.AnyMessage
function accentPicker.update(app, overlay, message)
	local state = overlay.state
	if message.type == "gradientKind" then
		turn(app, state, message.kind)
		app:refresh()
	elseif message.type == "gradientStop" then
		local stops = state.stops
		if stops == nil then return true end
		-- The nearest one is taken, and moved as far as those beside it.
		local at = clamp01(message.at)
		if message.grab then
			local nearest = 1
			for index, stop in ipairs(stops) do
				if math.abs(stop.at - at) < math.abs(assert(stops[nearest]).at - at) - 0.001 then nearest = index end
			end
			if nearest ~= state.chosen then choose(app, state, nearest) end
		end
		local index = state.chosen
		if index > 1 and index < #stops then assert(stops[index]).at = math.max(assert(stops[index - 1]).at, math.min(assert(stops[index + 1]).at, math.floor(at * 50 + 0.5) / 50)) end
		app:refresh()
	elseif message.type == "gradientTurn" then
		if state.stops ~= nil then gradient.setAcross(state.stops, not gradient.isAcross(state.stops)) end
		app:refresh()
	elseif message.type == "gradientAdd" then
		addStop(app, state)
		app:refresh()
	elseif message.type == "gradientRemove" then
		if state.stops ~= nil and #state.stops > 2 then
			table.remove(state.stops, state.chosen)
			assert(state.stops[1]).at, assert(state.stops[#state.stops]).at = 0, 1
			choose(app, state, math.min(state.chosen, #state.stops))
		end
		app:refresh()
	elseif message.type == "pickHsv" then
		local h, s, v = message.h, message.s, message.v
		if type(h) == "number" then state.h = clamp01(h) end
		if type(s) == "number" then state.s = clamp01(s) end
		if type(v) == "number" then state.v = clamp01(v) end
		state.draft = hsvColour(state.h, state.s, state.v)
		state.code = state.draft
		keep(state)
		app:refresh()
	elseif message.type == "pickAccent" then
		local value = message.value
		if type(value) == "string" then
			state.code = value
			local colour = codeColour(value)
			if colour ~= nil then
				moveTo(state, colour)
				keep(state)
			end
			app:refresh()
		end
	elseif message.type == "pickTone" then
		if message.source ~= nil then state.source = message.source end
		if message.shift ~= nil then state.shift = message.shift end
		keep(state)
		app:refresh()
	elseif message.type == "confirmAccent" then
		if state.token ~= nil then
			app:act({ type = "themeColor", token = state.token, value = said(state) })
			app:close(overlay)
			return true
		end
		-- A preset is kept by its name, which is what says it is the one chosen in the settings.
		local value = said(state)
		for _, name in ipairs(app.services.appearance:accents()) do
			if app.services.appearance:pickedColour(name) == value then value = name end
		end
		app:act({ type = "accent", name = value })
		app:close(overlay)
	else
		return false
	end
	return true
end

-- What the picker's canvases draw from, written when the picker is built and read when it is drawn:
-- there is one picker, and it is built again for every move of a drag.
---@class beat.AccentPickerDraw
---@field h number
---@field s number
---@field v number
---@field draft string
---@field accent string # The draft as the theme draws it
---@field ink string
---@field track string
---@field scale number
---@field base string # What a tone is made from
---@field shift number
---@field stops beat.GradientColour[]?
---@field chosen number
local drawing = { h = 0, s = 0, v = 0, draft = "", accent = "", ink = "", track = "", scale = 1, base = "", shift = 0, chosen = 1 } --[[@as beat.AccentPickerDraw]]

---@type wonderland.Color
local shade = { r = 0, g = 0, b = 0, a = 1 }

--- One channel of a full, bright hue: how much red, green or blue there is in it.
---@param hue number
---@param offset number # Where in the wheel the channel is fullest
---@return number
local function hueChannel(hue, offset)
	local away = math.abs((hue + offset) * 6 % 6 - 3)
	return math.max(0, math.min(1, away - 1))
end

--- How far in from its side a rounded box starts, at a place along the other side.
---@param at number
---@param length number
---@param radius number
---@return number
local function roundedInset(at, length, radius)
	local away = at < radius and radius - at or at > length - radius and at - (length - radius) or 0
	return away > 0 and radius - math.sqrt(math.max(0, radius * radius - away * away)) or 0
end

--- The ring a colour is held by: the colour in white, in a line dark enough to find on white.
---@param canvas wonderland.Canvas
---@param x number
---@param y number
---@param size number
---@param colour string|wonderland.Color
local function drawHandle(canvas, x, y, size, colour)
	local edge, ring = drawing.scale, drawing.scale * 3
	canvas:rect(x - size / 2 - edge, y - size / 2 - edge, size + edge * 2, size + edge * 2, "#00000059", size / 2 + edge)
	canvas:rect(x - size / 2, y - size / 2, size, size, "#ffffff", size / 2)
	canvas:rect(x - size / 2 + ring, y - size / 2 + ring, size - ring * 2, size - ring * 2, colour, size / 2 - ring)
end

--- The square: white to the hue across, and black over it going down, which is every shade there is
--- of it. Two passes of strips rather than a grid of cells, so it is as smooth as the screen.
---@param canvas wonderland.Canvas
local function drawSquare(canvas)
	local width, height = canvas.width, canvas.height
	local radius = 10 * drawing.scale
	local r, g, b = hueChannel(drawing.h, 0), hueChannel(drawing.h, 2 / 3), hueChannel(drawing.h, 1 / 3)

	shade.a = 1
	for x = 0, width - 1 do
		local share = x / math.max(1, width - 1)
		local inset = roundedInset(x + 0.5, width, radius)
		shade.r, shade.g, shade.b = 1 + (r - 1) * share, 1 + (g - 1) * share, 1 + (b - 1) * share
		canvas:rect(x, inset, 1, height - inset * 2, shade, 0)
	end
	shade.r, shade.g, shade.b = 0, 0, 0
	for y = 0, height - 1 do
		local inset = roundedInset(y + 0.5, height, radius)
		shade.a = y / math.max(1, height - 1)
		canvas:rect(inset, y, width - inset * 2, 1, shade, 0)
	end

	drawHandle(canvas, drawing.s * width, (1 - drawing.v) * height, 24 * drawing.scale, drawing.draft)
end

--- The bar of hues, round at its ends. The handle stays inside it, so the ends are reached.
---@param canvas wonderland.Canvas
local function drawHues(canvas)
	local width, height = canvas.width, canvas.height
	local travel = width - height
	shade.a = 1
	for x = 0, width - 1 do
		local hue = clamp01((x - height / 2) / travel)
		local inset = roundedInset(x + 0.5, width, height / 2)
		shade.r, shade.g, shade.b = hueChannel(hue, 0), hueChannel(hue, 2 / 3), hueChannel(hue, 1 / 3)
		canvas:rect(x, inset, 1, height - inset * 2, shade, 0)
	end
	shade.r, shade.g, shade.b = hueChannel(drawing.h, 0), hueChannel(drawing.h, 2 / 3), hueChannel(drawing.h, 1 / 3)
	drawHandle(canvas, height / 2 + drawing.h * travel, height / 2, height + 4 * drawing.scale, shade)
end

--- Every tone of a color, from black through itself to white, with the one that is picked held.
---@param canvas wonderland.Canvas
local function drawShades(canvas)
	local width, height = canvas.width, canvas.height
	local travel = width - height
	for x = 0, width - 1, 2 do
		local inset = roundedInset(x + 1, width, height / 2)
		local shift = (clamp01((x - height / 2) / travel) * 2 - 1) * 100
		canvas:rect(x, inset, 2, height - inset * 2, tone.shifted(drawing.base, shift), 0)
	end
	local at = height / 2 + (drawing.shift / 100 + 1) / 2 * travel
	drawHandle(canvas, at, height / 2, height + 4 * drawing.scale, tone.shifted(drawing.base, drawing.shift))
end

--- A gradient from left to right, which is from top to bottom where it is used, with its colors to be held.
---@param canvas wonderland.Canvas
local function drawStops(canvas)
	local colours = drawing.stops
	if colours == nil then return end
	local width, height = canvas.width, canvas.height
	local travel, size = width - height, height * 0.72
	for x = 0, width - 1, 2 do
		local inset = roundedInset(x + 1, width, height / 2)
		local r, g, b = gradient.colourAt(colours, clamp01((x + 1 - height / 2) / travel))
		shade.r, shade.g, shade.b, shade.a = r / 255, g / 255, b / 255, 1
		canvas:rect(x, inset, 2, height - inset * 2, shade, 0)
	end
	-- Two in one place, as an edge is, are drawn beside each other.
	for round = 1, 2 do
		for index, colour in ipairs(colours) do
			if (index == drawing.chosen) == (round == 2) then
				local x = height / 2 + colour.at * travel
				local before, after = colours[index - 1], colours[index + 1]
				if before ~= nil and colour.at - before.at < 0.04 then x = x + size * 0.45 elseif after ~= nil and after.at - colour.at < 0.04 then x = x - size * 0.45 end
				shade.r, shade.g, shade.b, shade.a = colour.r / 255, colour.g / 255, colour.b / 255, 1
				drawHandle(canvas, x, height / 2, index == drawing.chosen and height + 2 * drawing.scale or size, shade)
			end
		end
	end
end

--- The gradient on a box as it is used.
---@param canvas wonderland.Canvas
local function drawFilled(canvas)
	local colours = drawing.stops
	if colours == nil then return end
	local width, height = canvas.width, canvas.height
	local isAcross = gradient.isAcross(colours)
	local length = isAcross and width or height
	for at = 0, length - 1 do
		local inset = roundedInset(at + 0.5, length, 6 * drawing.scale)
		local r, g, b = gradient.colourAt(colours, (at + 0.5) / length)
		shade.r, shade.g, shade.b, shade.a = r / 255, g / 255, b / 255, 1
		if isAcross then canvas:rect(at, inset, 1, height - inset * 2, shade, 0) else canvas:rect(inset, at, width - inset * 2, 1, shade, 0) end
	end
end

local stopsHeld = 0

---@param x number
---@param _y number
---@param width number
---@param height number
local function dragStop(x, _y, width, height)
	-- A press takes one, and what follows at once moves the same.
	local now = wonderland.time.now()
	local isNew = now - stopsHeld > 0.35
	stopsHeld = now
	return { type = "gradientStop", custom = true, at = clamp01((x - height / 2) / (width - height)), grab = isNew }
end

---@param x number
---@param y number
---@param width number
---@param height number
local function dragSquare(x, y, width, height)
	return { type = "pickHsv", s = x / width, v = 1 - y / height }
end

---@param x number
---@param _y number
---@param width number
---@param height number
local function dragHue(x, _y, width, height)
	return { type = "pickHsv", h = clamp01((x - height / 2) / (width - height)) }
end

---@param x number
---@param _y number
---@param width number
---@param height number
local function dragShade(x, _y, width, height)
	local shift = math.floor((clamp01((x - height / 2) / (width - height)) * 2 - 1) * 100 + 0.5)
	-- As it is, is one place on the bar and the one most asked for: near it is on it.
	return { type = "pickTone", shift = math.abs(shift) <= 3 and 0 or shift }
end

local SOURCES = { { "color", "Any color" }, { "album", "Cover" }, { "accent", "Accent" } }

---@param value string
local function typeCode(value)
	return { type = "pickAccent", value = value }
end

local function submitCode()
	return { type = "confirmAccent" }
end

---@class beat.AccentPickerStyles
---@field strong wonderland.StyleBuilder
---@field name wonderland.StyleBuilder
---@field aside wonderland.StyleBuilder # Beside the picture
---@field square wonderland.StyleBuilder
---@field lowSquare wonderland.StyleBuilder
---@field hues wonderland.StyleBuilder
---@field codes wonderland.StyleBuilder
---@field swatches wonderland.StyleBuilder?
---@field swatch table<string, wonderland.StyleBuilder>
---@field pick table<string, table>
---@field note wonderland.StyleBuilder

---@param theme beat.Theme
---@param inner number
---@return beat.AccentPickerStyles
local function pickerStyles(theme, inner)
	local kept = styles.of(theme, "accentPicker", inner) --[[@as beat.AccentPickerStyles]]
	if kept.strong == nil then
		local beside = inner - math.floor(theme:px(PREVIEW_HEIGHT) / 0.62) - theme:px(16)
		kept.strong = theme:s():w(inner):text(theme:type("sm")):weight("semibold"):fg(theme:color("text")):ellipsis()
		kept.name = theme:s():w(beside):text(theme:type("sm")):weight("semibold"):fg(theme:color("text")):ellipsis()
		kept.aside = theme:s():w(beside):text(theme:type("xs")):fg(theme:color("muted")):ellipsis()
		kept.square = sty():w(inner):h(theme:px(SQUARE_HEIGHT))
		kept.lowSquare = sty():w(inner):h(theme:px(LOW_SQUARE_HEIGHT))
		kept.hues = sty():w(inner):h(theme:px(HUE_HEIGHT))
		kept.codes = sty():row():w(inner):h(theme:px(FIELD_HEIGHT)):align("center"):justify("space-between")
		kept.swatch, kept.pick = {}, {}
		kept.note = theme:s():w(inner):text(theme:type("sm")):fg(theme:color("muted")):ellipsis()
	end
	return kept
end

--- The square, the bar and the box a color is picked with.
---@param app beat.App
---@param ctx beat.ui.Context
---@param body beat.components.Dialog
---@param state beat.AccentPickerState
---@param kept beat.AccentPickerStyles
---@param inner number
local function addColor(app, ctx, body, state, kept, inner)
	local appearance = app.services.appearance
	local theme = appearance.theme
	local names = appearance:accents()
	-- On a phone they are as big as the box beside them leaves room for.
	local room = inner - theme:px(CODE_WIDTH) - theme:px(12) - (#names - 1) * theme:px(SWATCH_GAP)
	local size = math.min(theme:px(SWATCH_SIZE), math.floor(room / #names))
	if kept.swatches == nil then
		kept.swatches = sty()
			:row():w(#names * size + (#names - 1) * theme:px(SWATCH_GAP)):h(theme:px(FIELD_HEIGHT)):gap(theme:px(SWATCH_GAP))
			:align("center")
	end
	local swatches = div():style(kept.swatches)
	for _, name in ipairs(names) do
		local colour = appearance:pickedColour(name)
		local style, pick = kept.swatch[name], kept.pick[name]
		if style == nil or pick == nil then
			style = sty():size(size, size):radius(theme:radius("circle")):bg(colour):align("center"):justify("center")
			pick = typeCode(colour)
			kept.swatch[name], kept.pick[name] = style, pick
		end
		local swatch = div():style(style):onClick(pick)
		if colour == state.draft then
			swatch:children(ui.icon(ctx, { name = "check", size = theme:px(15), colour = "#0a0c08" }))
		end
		swatches:children(swatch)
	end

	local isLow = state.token ~= nil and themeModule.isFill(state.token)
	body:add(div():style(isLow and kept.lowSquare or kept.square):canvas(drawSquare):onDrag(dragSquare), theme:px(isLow and LOW_SQUARE_HEIGHT or SQUARE_HEIGHT))
	body:add(div():style(kept.hues):canvas(drawHues):onDrag(dragHue), theme:px(HUE_HEIGHT))
	body:add(
		div():style(kept.codes):children(
			ui.field(ctx, {
				name = "accentCode",
				value = state.code,
				placeholder = "#c9f45b",
				oninput = typeCode,
				onsubmit = submitCode,
				width = theme:px(CODE_WIDTH)
			}),
			swatches
		),
		theme:px(FIELD_HEIGHT),
		CODE_FIELD
	)
end

--- How much lighter or darker than what it is made from, and what that comes to with other covers, or
--- other accents. It is as tall as what a color is picked with, so going between them moves nothing else.
---@param app beat.App
---@param body beat.components.Dialog
---@param state beat.AccentPickerState
---@param kept beat.AccentPickerStyles
---@param inner number
local function addTone(app, body, state, kept, inner)
	local appearance = app.services.appearance
	local theme = appearance.theme
	local line = math.ceil(theme:type("sm") * 1.3)
	local bar = theme:px(HUE_HEIGHT + 4)
	local height = theme:px(SQUARE_HEIGHT) + theme:px(HUE_HEIGHT) + theme:px(FIELD_HEIGHT) + theme:px(16) * 2
	---@param words string
	---@param style wonderland.StyleBuilder?
	local function caption(words, style)
		return div():style(sty():w(inner):h(line)):children(text(words):style(style or kept.note))
	end

	-- What it comes to stands under what it comes from.
	local gap = theme:px(8)
	local size = math.floor((inner - gap * (SAMPLES - 1)) / SAMPLES)
	local swatch = theme:px(28)
	local samples = div():style(sty():row():w(inner):h(size + swatch):gap(gap))
	---@param top wonderland.Element
	---@param base string
	local function sample(top, base)
		samples:children(div():style(sty():column():w(size):h(size + swatch)):children(
			top,
			div():style(sty():size(size, swatch):bg(tone.shifted(base, state.shift)))
		))
	end
	local fromAlbum = state.source == "album"
	if fromAlbum then
		for _, album in ipairs(state.samples) do
			local colour = app.services.covers:colourOf(album)
			sample(cover.view(app, { album = album, size = size, radius = 0 }), colour?.accent or "#808080")
		end
	else
		for at, name in ipairs(appearance:accents()) do
			if at > SAMPLES then break end
			local colour = appearance:pickedColour(name)
			sample(div():style(sty():size(size, size):bg(colour)), colour)
		end
	end

	local shift = math.floor(state.shift + 0.5)
	local shade = shift == 0 and "As it is" or math.abs(shift) .. "% " .. (shift < 0 and "darker" or "lighter")
	local shown = not fromAlbum or #state.samples > 0
	body:add(
		div():style(sty():column():w(inner):h(height):gap(theme:px(8))):children(
			caption(shade, kept.strong),
			div():style(sty():w(inner):h(bar)):canvas(drawShades):onDrag(dragShade),
			div():style(sty():w(inner):h(theme:px(6))),
			caption(not shown and "" or fromAlbum and "With other covers" or "With other accents"),
			samples
		),
		height
	)
end

--- Whether it is one color or several, and which of them is being picked.
---@param app beat.App
---@param ctx beat.ui.Context
---@param body beat.components.Dialog
---@param state beat.AccentPickerState
---@param inner number
local function addStops(app, ctx, body, state, inner)
	local theme = app.services.appearance.theme
	local stops = state.stops
	local KINDS = { { "solid", "One color" }, { "smooth", "Gradient" }, { "glossy", "Glossy" } }
	-- Glossy is a gradient with an edge in it.
	local kind = "solid"
	if stops ~= nil then
		kind = "smooth"
		for index = 2, #stops do
			if assert(stops[index]).at - assert(stops[index - 1]).at < 0.05 then kind = "glossy" end
		end
	end
	local options = {}
	for at, known in ipairs(KINDS) do
		options[at] = { label = assert(known[2]), message = { type = "gradientKind", custom = true, kind = known[1] } --[[@as beat.Message]], selected = kind == known[1] }
	end
	body:add((settingsList.segmented(app, { options = options, width = inner })), theme:px(settingsList.SEGMENTED_HEIGHT))
	if stops == nil then return end
	local height, gap = theme:px(STOPS_HEIGHT), theme:px(4)
	local bar = inner - (height + gap) * 2 - gap
	body:add(div():style(sty():row():w(inner):h(height):gap(gap):align("center")):children(
		div():style(sty():w(bar):h(theme:px(HUE_HEIGHT + 2))):canvas(drawStops):onDrag(dragStop),
		ui.iconButton(ctx, { name = "add", size = height, onClick = { type = "gradientAdd", custom = true }, active = #stops < gradient.MOST }),
		ui.iconButton(ctx, { name = "close", size = height, onClick = { type = "gradientRemove", custom = true }, active = #stops > 2 })
	), height)
end

--- The app in small, wearing it, and beside that where it comes from and what it is.
---@param app beat.App
---@param ctx beat.ui.Context
---@param state beat.AccentPickerState
---@param kept beat.AccentPickerStyles
---@param inner number
---@return wonderland.Element
local function preview(app, ctx, state, kept, inner)
	local appearance = app.services.appearance
	local theme = appearance.theme
	local height = theme:px(PREVIEW_HEIGHT)
	local width = math.floor(height / 0.62)
	local gap = theme:px(16)
	local side = inner - width - gap

	-- Everything made from the accent goes with it, as it will.
	local palette = {}
	for token, value in pairs(theme.colors) do palette[token] = value end
	if state.token ~= nil then
		palette[state.token] = drawing.stops ~= nil and gradient.average(drawing.stops):sub(1, 7) or drawing.draft
	else
		for token, made in pairs(appearance.file?.tones or {}) do
			if made.base == "accent" then palette[token] = tone.colour(made, "#000000", drawing.accent) end
		end
	end
	local look = {
		palette = palette,
		accent = state.token == nil and drawing.accent or theme.accentColour,
		corners = theme.corners,
		border = theme.border
	}

	local size = theme:px(44)
	local mark = div():style(sty():size(size, size):radius(theme:radius("circle")):bg(drawing.draft):border(theme:px(2), theme:color("text", 0.2)))
	local turnButton ---@type wonderland.Element?
	local top, words, note = mark, drawing.draft, "Always this color"
	if state.source ~= "color" then
		local from ---@type wonderland.Element?
		if state.source == "album" then
			local library, track = app.services.library.current, app.services.playback:current()
			local album = track ~= nil and library ~= nil and library:album(track.albumId) or nil
			if album ~= nil then from = cover.view(app, { album = album, size = size, radius = theme:radius("sm", "covers") }) end
			words = album ~= nil and "This cover" or "Nothing is playing"
			note = "Follows the album"
		else
			words, note = "Your accent", "Follows the accent"
		end
		if from == nil then
			from = div():style(sty():size(size, size):radius(theme:radius("sm")):bg(drawing.base))
		end
		top = div():style(sty():row():w(side):h(size):gap(theme:px(8)):align("center")):children(
			from,
			ui.icon(ctx, { name = "chevronRight", size = theme:px(18), colour = theme:color("muted") }),
			mark
		)
	end
	if state.stops ~= nil then
		top = div():style(sty():w(side):h(size)):canvas(drawFilled)
		words = "Color " .. state.chosen .. " of " .. #state.stops
		turnButton = ui.button(ctx, { label = gradient.isAcross(state.stops) and "Left to right" or "Top to bottom", onClick = { type = "gradientTurn", custom = true }, height = theme:px(28), width = math.min(side, theme:px(130)) })
	end
	return div():style(sty():row():w(inner):h(height):gap(gap):align("center")):children(
		div():style(sty():size(width, height):radius(width * 0.05):border(math.max(1, theme:px(1)), theme:color("text", 0.18)))
			:canvas(themePicture.painter(look)),
		div():style(sty():column():w(side):gap(theme:px(4))):children(
			top,
			div():style(sty():h(theme:px(4))),
			text(words):style(kept.name),
			turnButton or text(note):style(kept.aside)
		)
	)
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.AccentPickerState>
---@param window wonderland.RenderWindow
---@return wonderland.Element
function accentPicker.view(app, overlay, window)
	local state = overlay.state
	local appearance = app.services.appearance
	local theme = appearance.theme
	local ctx = app:ui(window)
	local body = dialog.new(app, window, WIDTH)
	local inner = body.inner
	local kept = pickerStyles(theme, inner)

	drawing.h, drawing.s, drawing.v, drawing.draft = state.h, state.s, state.v, state.draft
	-- A tone is shown with the cover that is playing now.
	if state.source ~= "color" then
		drawing.base = state.source == "album" and appearance:pickedColour("album") or theme.accentColour
		drawing.shift = state.shift
		drawing.draft = tone.shifted(drawing.base, state.shift)
	end
	drawing.accent, drawing.ink = appearance:accentColour(drawing.draft), appearance:accentInk(drawing.draft)
	drawing.stops, drawing.chosen = state.stops ~= nil and gradient.colours(state.stops, appearance:pickedColour("album"), theme.accentColour) or nil, state.chosen
	drawing.track, drawing.scale = theme:color("text", 0.12), theme.scale

	body:add(preview(app, ctx, state, kept, inner), theme:px(PREVIEW_HEIGHT))
	local isFill = state.token ~= nil and themeModule.isFill(state.token)
	if isFill then addStops(app, ctx, body, state, inner) end
	local sources = {}
	for at = 1, state.token ~= nil and 3 or 2 do
		local source = assert(SOURCES[at])
		sources[at] = { label = assert(source[2]), message = { type = "pickTone", source = assert(source[1]) }, selected = state.source == source[1] }
	end
	local segmentHeight = theme:px(settingsList.SEGMENTED_HEIGHT)
	body:add((settingsList.segmented(app, { options = sources, width = inner })), segmentHeight)
	if state.source == "color" then
		addColor(app, ctx, body, state, kept, inner)
	else
		addTone(app, body, state, kept, inner)
	end
	if isFill then
		return body:view({
			title = state.label or "",
			z = 110,
			dismiss = false,
			actions = {
				dialog.button(app, ctx, "Cancel", { type = "dismiss" }),
				dialog.button(app, ctx, "Use color", { type = "confirmAccent" }, "primary")
			}
		})
	end
	-- The line is there whatever it says, so the panel does not jump while a colour is dragged.
	local adjusted = drawing.accent ~= drawing.draft
	local note = state.token ~= nil and "Changes this skin only" or adjusted and "Adjusted on this skin so it stays visible" or "Shown as this skin draws it"
	body:add(text(note):style(kept.note), theme:type("sm"))

	return body:view({
		title = state.label or "Accent color",
		z = 110,
		dismiss = false,
		actions = {
			dialog.button(app, ctx, "Cancel", { type = "dismiss" }),
			dialog.button(app, ctx, "Use color", { type = "confirmAccent" }, "primary")
		}
	})
end

return accentPicker
