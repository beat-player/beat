-- What the skin editor has on its right: everything that can be changed of the widget that is chosen, or of the bar.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local iconGlyph = require("beat-ui.icon").glyph
local metrics = require("beat.app.components.helpers.metrics")
local measure = require("beat.app.components.helpers.measure")
local settingsList = require("beat.app.components.settings_list")
local slider = require("beat.app.components.slider")
local places = require("beat.app.components.chrome.bar_places")
local widgets = require("beat.app.services.appearance.widgets")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local options = {}

options.FIELD = "skinEditorText"

---@param action string
---@param fields table<string, unknown>?
---@return beat.CustomMessage
function options.edit(action, fields)
	local message = fields or {}
	message.type, message.custom, message.action = "barEdit", true, action
	return message --[[@as beat.CustomMessage]]
end

local edit = options.edit

---@class beat.components.SkinEditorChoice
---@field label string
---@field message beat.AnyMessage
---@field selected boolean

---@class beat.components.SkinEditorKit
---@field app beat.App
---@field ctx beat.ui.Context
---@field theme beat.Theme
---@field state beat.SkinEditorState
---@field list { element: wonderland.Element, height: number }[]
---@field most number # How wide each is

--- One of several, in as many lines as their names need.
---@param app beat.App
---@param list beat.components.SkinEditorChoice[]
---@param width number
---@return wonderland.Element
---@return number height
function options.choices(app, list, width)
	local theme = app.services.appearance.theme
	local size, tall, pad = theme:type("sm"), theme:px(28), theme:px(2)
	local plain = theme:s():text(size):weight("semibold"):fg(theme:color("muted"))
	local chosen = theme:s():text(size):weight("semibold"):fg(theme.accentInk)
	local widest = 0
	for _, choice in ipairs(list) do
		widest = math.max(widest, measure.width(app, choice.label, plain) or measure.estimate(choice.label, size, 0.6))
	end
	local room = width - pad * 2
	local columns = math.max(1, math.min(#list, math.floor(room / (widest + theme:px(10)))))
	-- Five in lines of four leaves one alone.
	local rows = math.ceil(#list / columns)
	columns = math.ceil(#list / rows)
	local cell = math.floor(room / columns)
	local lines = {} ---@type wonderland.Element[]
	for row = 1, rows do
		local cells = {} ---@type wonderland.Element[]
		for at = (row - 1) * columns + 1, math.min(row * columns, #list) do
			local choice = assert(list[at])
			local style = sty():row():w(cell):h(tall):align("center"):justify("center"):radius(theme:radius("sm", "controls"))
			if choice.selected then style:bg(theme:color("accent")) end
			local button = div():style(style):onClick(choice.message):children(text(choice.label):style(choice.selected and chosen or plain))
			if not choice.selected then
				button:hover(sty():row():w(cell):h(tall):align("center"):justify("center"):radius(theme:radius("sm", "controls")):bg(theme:color("text", 0.08)))
			end
			cells[#cells + 1] = button
		end
		lines[row] = div():style(sty():row():w(room):h(tall)):children(cells)
	end
	local height = rows * tall + pad * 2
	return div():style(sty():column():w(width):h(height):pad(pad):radius(theme:radius("sm", "controls")):bg(theme:color("text", 0.07))):children(lines), height
end

--- One more that can be changed: what it is called, and under that what it is changed with.
---@param kit beat.components.SkinEditorKit
---@param label string
---@param control wonderland.Element
---@param height number
---@param value string? # Said at the other end of the line
local function add(kit, label, control, height, value)
	local theme = kit.theme
	local words = theme:px(22)
	local style = theme:s():text(theme:type("sm")):fg(theme:color("muted"))
	local line = div():style(sty():row():w(kit.most):h(words):justify("space-between")):children(text(label):style(style))
	if value ~= nil then line:children(text(value):style(theme:s():text(theme:type("sm")):fg(theme:color("text")))) end
	kit.list[#kit.list + 1] = { element = div():style(sty():column():w(kit.most):h(words + height)):children(line, control), height = words + height }
end

---@param kit beat.components.SkinEditorKit
---@param label string
---@param key string
---@param value unknown # What it is now
---@param choices unknown[][] # What each says, and what it is kept as
local function pick(kit, label, key, value, choices)
	local list = {} ---@type beat.components.SkinEditorChoice[]
	for at, choice in ipairs(choices) do
		list[at] = { label = choice[1] --[[@as string]], message = edit("set", { key = key, value = choice[2] }), selected = value == choice[2] }
	end
	add(kit, label, options.choices(kit.app, list, kit.most))
end

---@param kit beat.components.SkinEditorKit
---@param label string
---@param key string
---@param value number
---@param least number
---@param most number
---@param make (fun(value: number): unknown)? # What it is kept as; the number itself otherwise
---@param shown string? # What is said of it
local function amount(kit, label, key, value, least, most, make, shown)
	local theme, height = kit.theme, kit.theme:px(26)
	add(kit, label, slider.view(kit.app, {
		width = kit.most,
		height = height,
		value = math.max(least, math.min(most, value)),
		min = least,
		max = most,
		instance = "skinEditor." .. key,
		onchange = function(to)
			local whole = math.floor(to + 0.5)
			local kept = whole ---@type unknown
			if make ~= nil then kept = make(whole) end
			return edit("set", { key = key, value = kept })
		end,
		trackColour = theme:color("text", 0.16),
		fillColour = theme:color("accent"),
		thumbColour = theme:color("text")
	}), height, shown or tostring(math.floor(value + 0.5)))
end

---@param kit beat.components.SkinEditorKit
---@param label string
---@param isOn boolean
---@param message beat.CustomMessage
local function switch(kit, label, isOn, message)
	local theme = kit.theme
	local height = theme:px(34)
	kit.list[#kit.list + 1] = {
		height = height,
		element = div():style(sty():row():w(kit.most):h(height):align("center"):justify("space-between")):children(
			text(label):style(theme:s():text(theme:type("sm")):fg(theme:color("muted"))),
			(settingsList.toggle(kit.app, { on = isOn, onClick = message }))
		)
	}
end

---@param value number
---@return number? # Nought is what it is without being told
local function orNothing(value) return value > 0 and value or nil end

local COLOURS = { { "Text", nil }, { "Soft", "muted" }, { "Accent", "accent" }, { "Display", "displayText" } }
local SIDES = { { "Left", nil }, { "Center", "center" }, { "Right", "end" } }

--- What can be changed of the widget that is chosen, or of the bar.
---@param kit beat.components.SkinEditorKit
function options.fill(kit)
	local app, theme, state = kit.app, kit.theme, kit.state
	local widget, layout = state.chosen, state.layout
	if widget == nil then
		local tall = metrics.playerBarHeight(theme) / theme.scale
		amount(kit, "Height", "height", tall, 48, 180)
		amount(kit, "Space at the ends", "padding", layout.padding or 24, 0, 80)
		amount(kit, "Space between", "gap", layout.gap or 10, 0, 50)
		pick(kit, "Middle", "between", layout.between == true, { { "Of the window", false }, { "Between the sides", true } })
		local isOn = false
		for _, behind in ipairs(layout.behind or {}) do isOn = isOn or behind.widget == "visualizer" end
		switch(kit, "Visualizer behind", isOn, edit("behind", { value = not isOn }))
		return
	end
	local kind = widget.widget
	local size = type(widget.size) == "number" and widget.size --[[@as number]] or nil
	local wide = type(widget.width) == "number" and widget.width --[[@as number]] or nil
	if kind == "cover" then
		amount(kit, "Size", "size", size or 40, 20, 120)
	elseif kind == "text" then
		local own = state.draft ~= nil or widget.show ~= nil and widgets.template(widget) == widget.show
		local list = {} ---@type beat.components.SkinEditorChoice[]
		for at, choice in ipairs({ { "Title", "title" }, { "Artist", "artist" }, { "Album", "album" }, { "Time", "time" } }) do
			list[at] = { label = assert(choice[1]), message = edit("set", { key = "show", value = choice[2] }), selected = not own and (widget.show or "title") == choice[2] }
		end
		list[5] = { label = "Own words", message = edit("own"), selected = own }
		add(kit, "Says", options.choices(kit.app, list, kit.most))
		if own then
			local tall = theme:px(34)
			add(kit, "{title} {artist} {album} {position} {duration}", ui.field(kit.ctx, {
				name = options.FIELD,
				value = state.draft or widget.show or "",
				placeholder = "{artist} - {title}",
				width = kit.most,
				height = tall,
				oninput = function(value) return edit("typed", { value = value }) end,
				onsubmit = function() return edit("moved") end
			}), tall)
		end
		pick(kit, "Letters", "size", widget.size or "base", { { "XS", "xs" }, { "S", "sm" }, { "M", "base" }, { "L", "lg" }, { "XL", "xl" }, { "XXL", "xxl" } })
		pick(kit, "Weight", "weight", widget.weight, { { "Normal", nil }, { "Medium", "semibold" }, { "Bold", "bold" } })
		pick(kit, "Color", "color", widget.color ~= "text" and widget.color or nil, COLOURS)
		pick(kit, "Side", "align", widget.align ~= "start" and widget.align or nil, SIDES)
		amount(kit, "Width", "width", wide or 210, 40, 600)
	elseif kind == "progress" then
		local share = type(widget.width) == "string" and tonumber((widget.width --[[@as string]]):match("^[%d%.]+")) or nil
		local isFixed = wide ~= nil
		pick(kit, "Length", "width", share ~= nil and "50%" or isFixed and 240 or nil, { { "All there is", nil }, { "Of the window", "50%" }, { "Fixed", 240 } })
		if share ~= nil then
			amount(kit, "Of the window", "width", share, 10, 100, function(value) return value .. "%" end, math.floor(share + 0.5) .. "%")
		elseif isFixed then
			amount(kit, "Width", "width", assert(wide), 120, 900)
		end
		amount(kit, "Thickness", "thickness", widget.thickness or 3, 1, 16)
		pick(kit, "Color", "color", widget.color ~= "text" and widget.color or nil, COLOURS)
		switch(kit, "Handle", widget.thumb ~= false, edit("set", { key = "thumb", value = widget.thumb == false }))
		switch(kit, "Times", widget.clocks == true, edit("set", { key = "clocks", value = widget.clocks ~= true }))
	elseif kind == "controls" then
		local has = {} ---@type table<string, true>
		for _, name in ipairs(widget.buttons or places.BUTTONS) do has[name] = true end
		local made, gap, tall = {}, theme:px(4), theme:px(34) ---@type wonderland.Element[], number, number
		local cell = math.floor((kit.most - gap * 4) / 5)
		for at, name in ipairs(places.BUTTONS) do
			local isOn = has[name] == true
			local function face(alpha) return sty():size(cell, tall):radius(theme:radius("sm", "controls")):align("center"):justify("center"):bg(theme:color(isOn and "accent" or "text", alpha)) end
			made[at] = div():style(face(isOn and 1 or 0.08)):hover(face(isOn and 0.85 or 0.16)):onClick(edit("button", { name = name })):children(
				iconGlyph(kit.ctx, name, theme:px(17), isOn and theme.accentInk or theme:color("faint"))
			)
		end
		add(kit, "Buttons", div():style(sty():row():gap(gap):w(kit.most):h(tall)):children(made), tall)
		amount(kit, "Size", "size", size or 28, 16, 60)
		amount(kit, "Play button", "playSize", widget.playSize or 38, 16, 90)
		amount(kit, "Space between", "gap", widget.gap or 10, 0, 40)
		switch(kit, "With faces", widget.keys == true, edit("set", { key = "keys", value = widget.keys ~= true or nil }))
		if widget.keys then amount(kit, "Width", "keyWidth", widget.keyWidth or size or 28, 16, 100) end
	elseif kind == "volume" then
		pick(kit, "Slider", "slider", widget.slider == "open" and "open" or nil, { { "Comes out", nil }, { "Always there", "open" } })
		amount(kit, "Size", "size", size or 30, 16, 60)
		if widget.slider == "open" then amount(kit, "Width", "width", wide or 100, 40, 300) end
	elseif kind == "open" then
		amount(kit, "Size", "size", size or 30, 16, 60)
	elseif kind == "visualizer" then
		amount(kit, "Width", "width", wide or 120, 40, 600)
		amount(kit, "Height", "height", widget.height or 32, 8, 160)
	elseif kind == "picture" then
		local tall = theme:px(34)
		add(kit, "Picture", ui.button(kit.ctx, { label = "Choose another", onClick = edit("pick"), height = tall, width = kit.most, key = "skinEditor.picture" }), tall)
		amount(kit, "Width", "width", wide or widget.height or 40, 8, 600)
		amount(kit, "Height", "height", widget.height or 40, 8, 160)
	elseif kind == "spacer" then
		amount(kit, "Width", "width", wide or 16, 2, 400)
	elseif kind == "row" or kind == "stack" then
		pick(kit, "What is in it", "widget", kind, { { "Side by side", "row" }, { "Stacked", "stack" } })
		pick(kit, "Filled", "fill", widget.fill, { { "No", nil }, { "Display", "display" }, { "Button", "button" }, { "Card", "surface" } })
		pick(kit, "Edge", "edge", widget.edge, { { "None", nil }, { "Raised", "raised" }, { "Sunken", "sunken" } })
		amount(kit, "Space around", "pad", widget.pad or 0, 0, 30, orNothing)
		amount(kit, "Space between", "gap", widget.gap or 8, 0, 40)
		amount(kit, "Width", "width", wide or 0, 0, 800, function(value) return value >= 20 and value or nil end, wide == nil and "as needed" or nil)
		if kind == "stack" then pick(kit, "Side", "align", widget.align ~= "start" and widget.align or nil, SIDES) end
	end
	amount(kit, "Move across", "x", widget.x or 0, -100, 100, function(value) return value ~= 0 and value or nil end)
	amount(kit, "Move down", "y", widget.y or 0, -60, 60, function(value) return value ~= 0 and value or nil end)
end

return options
