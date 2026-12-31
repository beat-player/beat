-- Arranging the player bar by hand. The bar under it is the real one, with every change on it as it is made: widgets
-- are picked and dragged there, and what is picked is changed in the panel over it. It is all kept in the skin's file.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local iconGlyph = require("beat-ui.icon").glyph
local metrics = require("beat.app.components.helpers.metrics")
local measure = require("beat.app.components.helpers.measure")
local settingsList = require("beat.app.components.settings_list")
local slider = require("beat.app.components.slider")
local places = require("beat.app.components.chrome.bar_places")
local barEdit = require("beat.app.services.appearance.bar_edit")
local widgets = require("beat.app.services.appearance.widgets")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local FIELD = "barEditorText"
local SCROLL_KEY = "barEditor"
-- How far a press has to go before it is a drag, unscaled.
local SLOP = 5
-- What is changed in one go is one step back: a slider says a new number for every pixel it is dragged.
local STEP_SECONDS = 0.8
local MOST_STEPS = 60

---@alias beat.BarEditMessage beat.CustomMessage

---@param action string
---@param fields table<string, unknown>?
---@return beat.CustomMessage
local function edit(action, fields)
	local message = fields or {}
	message.type, message.custom, message.action = "barEdit", true, action
	return message --[[@as beat.CustomMessage]]
end

local UNDO, RESET, CANCEL = edit("undo"), edit("reset"), edit("cancel")
---@type beat.DismissMessage
local DONE = { type = "dismiss" }
local REMOVE, WRAP, UNWRAP, OUTER, PICK = edit("remove"), edit("wrap"), edit("unwrap"), edit("outer"), edit("pick")
---@type beat.CustomMessage[]
local ADDS = {}
for at = 1, #barEdit.KINDS do ADDS[at] = edit("add", { kind = at }) end

---@class beat.BarEditorState: beat.OverlayState
---@field layout beat.PlayerBarLayout
---@field original beat.PlayerBarLayout?
---@field steps beat.PlayerBarLayout[] # What undoing goes back to
---@field lastKey string? # What was changed last, and when
---@field lastAt number
---@field chosen beat.Widget?
---@field over beat.Widget? # Under the pointer
---@field press { widget: beat.Widget?, x: number, y: number }?
---@field drag { widget: beat.Widget, x: number, y: number, slot: beat.BarSlot?, isOff: boolean }?
---@field spots beat.BarSpot[] # Of the last frame
---@field slop number
---@field barHeight number
---@field scrollMax number
---@field scroll fun(by: number?, to: number?): beat.Message
---@field draft string? # What is typed, while it is not something a text can say

---@class beat.BarEditorOverlay: beat.OverlaySurface
local barEditor = {}

--- Has a list for every part, so that something can be put in it.
---@param layout beat.PlayerBarLayout
---@return beat.PlayerBarLayout
local function opened(layout)
	for _, group in ipairs(widgets.GROUPS) do
		if layout[group] == nil then layout[group] = {} end
	end
	return layout
end

---@param app beat.App
---@param _params beat.OverlayParams
---@return beat.BarEditorState?
function barEditor.new(app, _params)
	local file = app.services.appearance.file
	if file == nil or file.plugin ~= nil then return nil end
	if app.services.playback:current() == nil then
		app.services.toasts:show("Play something first, so the player bar is there", "info")
		return nil
	end
	app.services.scroll:reset(SCROLL_KEY)
	---@type beat.BarEditorState
	local state = {
		scrollMax = 0,
		scroll = function() return DONE end,
		layout = opened(barEdit.copy(file.playerBar or widgets.DEFAULT)),
		original = file.playerBar,
		steps = {},
		lastAt = 0,
		spots = {},
		slop = SLOP,
		barHeight = 0
	}
	state.scroll = |by, to| -> { type = "scroll", key = SCROLL_KEY, max = state.scrollMax, by = by, to = to }
	return state
end

---@param app beat.App
---@param _overlay beat.OverlayInstance<beat.BarEditorState>
function barEditor.close(app, _overlay)
	app:focusField(nil)
end

---@param app beat.App
---@param state beat.BarEditorState
local function show(app, state)
	app:act({ type = "playerBar", value = state.layout })
	app:refresh()
end

--- Keeps what there is now, to go back to, before it is changed.
---@param state beat.BarEditorState
---@param key string? # What is about to change: the same again at once is the same step
local function remember(state, key)
	local now = wonderland.time.now()
	local isSame = key ~= nil and key == state.lastKey and now - state.lastAt < STEP_SECONDS
	state.lastKey, state.lastAt = key, now
	if isSame then return end
	state.steps[#state.steps + 1] = barEdit.copy(state.layout)
	if #state.steps > MOST_STEPS then table.remove(state.steps, 1) end
end

---@param app beat.App
---@param state beat.BarEditorState
---@param widget beat.Widget?
local function choose(app, state, widget)
	if state.chosen ~= widget then
		state.chosen, state.draft, state.lastKey = widget, nil, nil
		app.services.scroll:reset(SCROLL_KEY)
		app:focusField(nil)
	end
end

---@param app beat.App
---@param state beat.BarEditorState
---@param widget beat.Widget
local function remove(app, state, widget)
	remember(state)
	barEdit.remove(state.layout, widget)
	choose(app, state, nil)
	show(app, state)
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.BarEditorState>
---@param message beat.AnyMessage
function barEditor.update(app, overlay, message)
	if message.type ~= "barEdit" then return false end
	local state = overlay.state
	local action, chosen, layout = message.action, state.chosen, state.layout
	if action == "down" then
		local widget = message.widget --[[@as beat.Widget?]]
		choose(app, state, widget)
		state.press = { widget = widget, x = message.x --[[@as number]], y = message.y --[[@as number]] }
		app:refresh()
	elseif action == "moved" then
		app:refresh()
	elseif action == "up" then
		local drag = state.drag
		state.press, state.drag = nil, nil
		if drag ~= nil and drag.isOff then
			remove(app, state, drag.widget)
		elseif drag ~= nil and drag.slot ~= nil then
			remember(state)
			barEdit.move(layout, drag.widget, drag.slot)
			show(app, state)
		end
		app:refresh()
	elseif action == "set" then
		local key = message.key --[[@as string]]
		local of = (chosen or layout) --[[@as table<string, unknown>]]
		if of[key] == message.value then return true end
		remember(state, key)
		of[key] = message.value
		-- Only what is stacked has a side to be at.
		if key == "widget" and message.value == "row" then of.align = nil end
		show(app, state)
	elseif action == "button" and chosen ~= nil then
		-- They stay in the order they are in, and one that comes back is where it is without a skin.
		local name, list, has = message.name --[[@as string]], {}, false ---@type string, string[], boolean
		for _, known in ipairs(chosen.buttons or places.BUTTONS) do
			if known == name then has = true else list[#list + 1] = known end
		end
		if has and #list == 0 then return true end
		if not has then
			local before = 1
			for _, known in ipairs(places.BUTTONS) do
				if known == name then break end
				for at, there in ipairs(list) do
					if there == known then before = math.max(before, at + 1) end
				end
			end
			table.insert(list, before, name)
		end
		remember(state)
		chosen.buttons = list
		show(app, state)
	elseif action == "behind" then
		remember(state)
		local list, isOn = layout.behind or {}, message.value == true
		for at = #list, 1, -1 do
			if assert(list[at]).widget == "visualizer" then table.remove(list, at) end
		end
		if isOn then list[#list + 1] = { widget = "visualizer" } end
		layout.behind = list
		show(app, state)
	elseif (action == "add" or action == "wrap" or action == "picture") and barEdit.count(layout) >= widgets.MOST then
		app.services.toasts:show("There is no room for more in the player bar", "info")
	elseif action == "add" then
		local kind = assert(barEdit.KINDS[message.kind --[[@as number]]])
		if kind.make.widget == "picture" then
			app:act({ type = "picturePick", target = "bar" })
			return true
		end
		remember(state)
		local made = barEdit.copy(kind.make)
		barEdit.add(layout, made, chosen)
		choose(app, state, made)
		show(app, state)
	elseif action == "picture" then
		remember(state)
		if chosen ~= nil and chosen.widget == "picture" then
			chosen.file = message.name --[[@as string]]
		else
			local made = { widget = "picture", file = message.name --[[@as string]] } ---@type beat.Widget
			barEdit.add(layout, made, chosen)
			choose(app, state, made)
		end
		show(app, state)
	elseif action == "pick" then
		app:act({ type = "picturePick", target = "bar" })
	elseif action == "typed" and chosen ~= nil then
		local value = message.value --[[@as string]]
		state.draft = value
		if widgets.canShow(value) then
			remember(state, "show")
			chosen.show = value
			show(app, state)
		end
		app:refresh()
	elseif action == "own" and chosen ~= nil then
		remember(state)
		chosen.show = "{artist} - {title}"
		state.draft = nil
		app:focusField(FIELD, #chosen.show)
		show(app, state)
	elseif action == "remove" and chosen ~= nil then
		remove(app, state, chosen)
	elseif action == "wrap" and chosen ~= nil then
		remember(state)
		choose(app, state, barEdit.wrap(layout, chosen))
		show(app, state)
	elseif action == "unwrap" and chosen ~= nil then
		remember(state)
		barEdit.unwrap(layout, chosen)
		choose(app, state, nil)
		show(app, state)
	elseif action == "outer" and chosen ~= nil then
		local _, _, parent = barEdit.find(layout, chosen)
		if parent ~= nil then choose(app, state, parent) end
		app:refresh()
	elseif action == "undo" then
		local last = table.remove(state.steps)
		if last ~= nil then
			state.layout = last
			choose(app, state, nil)
			state.lastKey = nil
			show(app, state)
		end
	elseif action == "reset" then
		remember(state)
		state.layout = opened(barEdit.copy(widgets.DEFAULT))
		choose(app, state, nil)
		show(app, state)
	elseif action == "cancel" then
		if #state.steps > 0 then
			state.layout = barEdit.copy(state.original or widgets.DEFAULT)
			show(app, state)
		end
		app:close(overlay)
	end
	return true
end

-- One thing in the panel that can be changed: what it is, and what it is changed with.
---@class beat.BarEditorOption
---@field label string
---@field control wonderland.Element
---@field width number

---@class beat.BarEditorKit
---@field app beat.App
---@field ctx beat.ui.Context
---@field theme beat.Theme
---@field state beat.BarEditorState
---@field list beat.BarEditorOption[]
---@field most number # As wide as one can be

---@param kit beat.BarEditorKit
---@param label string
---@param key string
---@param value unknown # What it is now
---@param choices unknown[][] # What each says, and what it is kept as
local function pick(kit, label, key, value, choices)
	local options = {} ---@type beat.components.SettingsOption[]
	for at, choice in ipairs(choices) do
		options[at] = { label = choice[1] --[[@as string]], message = edit("set", { key = key, value = choice[2] }) --[[@as beat.AnyMessage]], selected = value == choice[2] }
	end
	local control, width = settingsList.segmented(kit.app, { options = options })
	if width > kit.most then control, width = settingsList.segmented(kit.app, { options = options, width = kit.most }) end
	kit.list[#kit.list + 1] = { label = label, control = control, width = width }
end

---@param kit beat.BarEditorKit
---@param label string
---@param key string
---@param value number
---@param least number
---@param most number
---@param make (fun(value: number): unknown)? # What it is kept as; the number itself otherwise
---@param shown string? # What is said of it
local function amount(kit, label, key, value, least, most, make, shown)
	local theme, height = kit.theme, kit.theme:px(24)
	local width = math.min(kit.most, theme:px(150))
	kit.list[#kit.list + 1] = {
		label = label .. "  " .. (shown or tostring(math.floor(value + 0.5))),
		width = width,
		control = div():style(sty():row():w(width):h(theme:px(settingsList.SEGMENTED_HEIGHT)):align("center")):children(slider.view(kit.app, {
			width = width,
			height = height,
			value = math.max(least, math.min(most, value)),
			min = least,
			max = most,
			instance = "barEditor." .. key,
			onchange = function(to)
				local whole = math.floor(to + 0.5)
				local kept = whole ---@type unknown
				if make ~= nil then kept = make(whole) end
				return edit("set", { key = key, value = kept })
			end,
			trackColour = theme:color("text", 0.16),
			fillColour = theme:color("accent"),
			thumbColour = theme:color("text")
		}))
	}
end

---@param kit beat.BarEditorKit
---@param label string
---@param isOn boolean
---@param message beat.CustomMessage
local function switch(kit, label, isOn, message)
	local control, width = settingsList.toggle(kit.app, { on = isOn, onClick = message })
	kit.list[#kit.list + 1] = {
		label = label,
		width = math.max(width, kit.theme:px(74)),
		control = div():style(sty():row():h(kit.theme:px(settingsList.SEGMENTED_HEIGHT)):align("center")):children(control)
	}
end

---@param value number
---@return number? # Nought is what it is without being told
local function orNothing(value) return value > 0 and value or nil end

local COLOURS = { { "Text", nil }, { "Soft", "muted" }, { "Accent", "accent" }, { "Display", "displayText" } }
local SIDES = { { "Left", nil }, { "Center", "center" }, { "Right", "end" } }

--- What can be changed of the widget that is chosen, or of the bar.
---@param kit beat.BarEditorKit
local function options(kit)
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
		local list = {} ---@type beat.components.SettingsOption[]
		for at, choice in ipairs({ { "Title", "title" }, { "Artist", "artist" }, { "Album", "album" }, { "Time", "time" } }) do
			list[at] = { label = assert(choice[1]), message = edit("set", { key = "show", value = choice[2] }), selected = not own and (widget.show or "title") == choice[2] }
		end
		list[5] = { label = "Own words", message = edit("own"), selected = own }
		local control, width = settingsList.segmented(app, { options = list })
		if width > kit.most then control, width = settingsList.segmented(app, { options = list, width = kit.most }) end
		kit.list[#kit.list + 1] = { label = "Says", control = control, width = width }
		if own then
			local room = math.min(kit.most, theme:px(280))
			kit.list[#kit.list + 1] = {
				label = "Can have {title} {artist} {album} {position} {duration}",
				width = math.max(room, math.min(kit.most, theme:px(380))),
				control = ui.field(kit.ctx, {
					name = FIELD,
					value = state.draft or widget.show or "",
					placeholder = "{artist} - {title}",
					width = room,
					height = theme:px(settingsList.SEGMENTED_HEIGHT),
					oninput = function(value) return edit("typed", { value = value }) end,
					onsubmit = function() return edit("moved") end
				})
			}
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
		local made, cell = {}, theme:px(settingsList.SEGMENTED_HEIGHT) ---@type wonderland.Element[], number
		for at, name in ipairs(places.BUTTONS) do
			local isOn = has[name] == true
			local function face(alpha) return sty():size(cell, cell):radius(theme:radius("sm", "controls")):align("center"):justify("center"):bg(theme:color(isOn and "accent" or "text", alpha)) end
			made[at] = div():style(face(isOn and 1 or 0.08)):hover(face(isOn and 0.85 or 0.16)):onClick(edit("button", { name = name })):children(
				iconGlyph(kit.ctx, name, theme:px(17), isOn and theme.accentInk or theme:color("faint"))
			)
		end
		kit.list[#kit.list + 1] = { label = "Buttons", width = cell * 5 + theme:px(4) * 4, control = div():style(sty():row():gap(theme:px(4)):h(cell)):children(made) }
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
		local width = theme:px(110)
		kit.list[#kit.list + 1] = { label = "Picture", width = width, control = ui.button(kit.ctx, { label = "Change", onClick = PICK, height = theme:px(settingsList.SEGMENTED_HEIGHT), width = width }) }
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

--- Lays what can be changed out in as many lines as it takes.
---@param theme beat.Theme
---@param list beat.BarEditorOption[]
---@param room number
---@return wonderland.Element
---@return number height
local function lines(theme, list, room)
	local gap, words = theme:px(18), theme:type("xs") + theme:px(6)
	local tall = words + theme:px(settingsList.SEGMENTED_HEIGHT)
	local rows, row, used = {}, nil, 0 ---@type wonderland.Element[], wonderland.Element?, number
	for _, option in ipairs(list) do
		if row == nil or used + option.width > room then
			row = div():style(sty():row():w(room):h(tall):gap(gap))
			rows[#rows + 1] = row
			used = 0
		end
		used = used + option.width + gap
		row:children(div():style(sty():column():w(option.width):h(tall)):children(
			div():style(sty():h(words)):children(text(option.label):style(theme:s():text(theme:type("xs")):fg(theme:color("muted")))),
			option.control
		))
	end
	local between = theme:px(10)
	local height = #rows * tall + math.max(0, #rows - 1) * between
	return div():style(sty():column():w(room):h(height):gap(between)):children(rows), height
end

--- The widgets there are to add.
---@param kit beat.BarEditorKit
---@param room number
---@return wonderland.Element
---@return number height
local function palette(kit, room)
	local ctx, theme = kit.ctx, kit.theme
	local gap, height = theme:px(6), theme:px(30)
	local columns = room >= theme:px(720) and #barEdit.KINDS or math.max(3, math.floor(room / theme:px(120)))
	local width = math.floor((room - gap * (columns - 1)) / columns)
	local rows = {} ---@type wonderland.Element[]
	for first = 1, #barEdit.KINDS, columns do
		local cells = {} ---@type wonderland.Element[]
		for at = first, math.min(first + columns - 1, #barEdit.KINDS) do
			cells[#cells + 1] = ui.button(ctx, { label = assert(barEdit.KINDS[at]).label, onClick = assert(ADDS[at]), height = height, width = width, key = "barEditor.add" .. at })
		end
		rows[#rows + 1] = div():style(sty():row():w(room):h(height):gap(gap)):children(cells)
	end
	local tall = #rows * height + (#rows - 1) * gap
	return div():style(sty():column():w(room):h(tall):gap(gap)):children(rows), tall
end

---@param app beat.App
---@param ctx beat.ui.Context
---@param state beat.BarEditorState
---@param width number # The window's
---@param most number # As tall as it can be
---@return wonderland.Element
---@return number width
---@return number height
local function panel(app, ctx, state, width, most)
	local theme = app.services.appearance.theme
	local pad, stroke = theme:px(16), theme:stroke("dialogs")
	local own = math.min(width - theme:px(32), theme:px(900))
	local inner = own - pad * 2 - stroke * 2
	local kit = { app = app, ctx = ctx, theme = theme, state = state, list = {}, most = inner } ---@type beat.BarEditorKit
	local gap, high = theme:px(12), theme:px(32)
	local chosen, drag = state.chosen, state.drag

	---@param label string
	---@param message beat.AnyMessage
	---@param size number
	---@param variant "primary"|"quiet"|nil
	local function button(label, message, size, variant)
		return ui.button(ctx, { label = label, onClick = message, height = high, width = theme:px(size), variant = variant, key = "barEditor." .. label })
	end
	local head = div():style(sty():row():w(inner):h(high):gap(theme:px(8)):align("center"))
	local isNarrow = inner < theme:px(620)
	local ends = theme:px(isNarrow and 158 or 354)
	head:children(div():style(sty():row():w(inner - ends):h(high):align("center")):children(
		text("Player bar"):style(theme:s():text(theme:type("lg")):weight("bold"):fg(theme:color("text")):ellipsis())
	))
	head:children(button("Undo", UNDO, 66, #state.steps == 0 and "quiet" or nil))
	if not isNarrow then head:children(button("Start over", RESET, 100), button("Cancel", CANCEL, 80)) end
	head:children(button("Done", DONE, 76, "primary"))

	local adding, addHeight = palette(kit, inner)
	options(kit)
	local changing, changeHeight = lines(theme, kit.list, inner)

	local title = chosen ~= nil and barEdit.name(chosen) or "The bar"
	local hint = drag ~= nil and (drag.isOff and "Let go to remove it" or "Let go to put it there")
		or chosen == nil and "Click something in the bar to change it, or drag it somewhere else" or nil
	local about = div():style(sty():row():w(inner):h(high):gap(theme:px(8)):align("center"))
	about:children(text(title):style(theme:s():text(theme:type("base")):weight("semibold"):fg(theme:color("text"))))
	if hint ~= nil then
		about:children(text(hint):style(theme:s():text(theme:type("sm")):fg(theme:color(drag ~= nil and drag.isOff and "danger" or "muted")):ellipsis()))
	elseif chosen ~= nil then
		local _, _, parent = barEdit.find(state.layout, chosen)
		about:children(div():style(sty():w(theme:px(8)):h(1)))
		about:children(button("Remove", REMOVE, 84))
		about:children(chosen.items ~= nil and button("Take box away", UNWRAP, 126) or button("Put in a box", WRAP, 112))
		if parent ~= nil then about:children(button("Select its box", OUTER, 122)) end
	end

	-- In a small window what can be changed is scrolled through.
	local around = high + gap + addHeight + gap + 1 + gap + high + gap + pad * 2 + stroke * 2
	local shown = math.max(theme:px(60), math.min(changeHeight, most - around))
	state.scrollMax = math.max(0, changeHeight - shown)
	if state.scrollMax > 0 then
		changing = div():style(sty():column():w(inner):h(shown):bar(theme:px(6), theme:px(32), theme:color("faint")))
			:scroll(math.min(app.services.scroll:offset(SCROLL_KEY), state.scrollMax)):onScroll(state.scroll):children(changing)
	end
	local height = around + shown
	local box = theme:fill(sty():w(own):h(height):column():pad(pad):gap(gap):radius(theme:radius("xl", "dialogs")), "elevated")
		:border(stroke, theme:color("border")):shadow(0, theme:px(12), theme:px(34), "#00000090")
	local made = ui.edge(div():style(box):clip(), theme:edge("dialogs")):onClick({ type = "keep" }):children(
		head, adding, div():style(sty():w(inner):h(1):bg(theme:color("border"))), about, changing
	)
	return made, own, height
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.BarEditorState>
---@param window wonderland.RenderWindow
function barEditor.view(app, overlay, window)
	local state, theme, ctx = overlay.state, app.services.appearance.theme, app:ui(window)
	local width, height = window.width, window.height
	local barHeight = metrics.playerBarHeight(theme)
	local barTop = height - metrics.bottomHeight(app, width)
	state.spots = places.of(theme, width, state.layout).spots
	state.slop, state.barHeight = theme:px(SLOP), barHeight

	-- What is around each, what is chosen, and where the one that is dragged would go.
	local soft, strong, danger = theme:color("accent", 0.35), theme:color("accent"), theme:color("danger")
	local line = math.max(1, theme:px(1))
	---@param canvas wonderland.Canvas
	local function draw(canvas)
		---@param spot { x: number, y: number, width: number, height: number }
		---@param colour string
		---@param thick number
		local function around(spot, colour, thick)
			local x, y, w, h = spot.x - 2, spot.y - 2, spot.width + 4, spot.height + 4
			canvas:rect(x, y, w, thick, colour, 0)
			canvas:rect(x, y + h - thick, w, thick, colour, 0)
			canvas:rect(x, y + thick, thick, h - thick * 2, colour, 0)
			canvas:rect(x + w - thick, y + thick, thick, h - thick * 2, colour, 0)
		end
		local drag = state.drag
		for _, spot in ipairs(state.spots) do
			local widget = spot.widget
			if widget ~= nil then
				if drag ~= nil and drag.widget == widget then
					around(spot, drag.isOff and danger or soft, line)
				elseif widget == state.chosen then
					around(spot, strong, line * 2)
				elseif widget == state.over then
					around(spot, strong, line)
				elseif widget.items == nil or widget.fill ~= nil then
					around(spot, soft, line)
				end
			end
		end
		local slot = drag ~= nil and not drag.isOff and drag.slot or nil
		if slot ~= nil then
			local thick = theme:px(3)
			canvas:rect(slot.x - thick / 2, slot.y, math.max(thick, slot.width), math.max(thick, slot.height), strong, thick / 2)
		end
	end

	-- Everything is told to this layer, which is under the panel until something is dragged over it.
	local function down(x, y)
		local at = y - barTop
		return edit("down", { x = x, y = at, widget = at >= 0 and barEdit.widgetAt(state.spots, x, at) or nil })
	end
	local function move(x, y)
		local at = y - barTop
		local press, drag = state.press, state.drag
		if press ~= nil and app.layoutPlugin ~= nil and app.layoutPlugin:pointer(window)?.pressed == false then
			-- It was let go of outside of the window.
			state.press, state.drag = nil, nil
			return edit("moved")
		end
		if drag == nil and press ~= nil and press.widget ~= nil and math.abs(x - press.x) + math.abs(at - press.y) > state.slop then
			drag = { widget = press.widget, x = x, y = at, isOff = false }
			state.drag = drag
		end
		if drag ~= nil then
			drag.x, drag.y, drag.isOff = x, at, at < -theme:px(24)
			drag.slot = barEdit.slotAt(state.spots, x, at, drag.widget)
			return edit("moved")
		end
		local over = at >= 0 and barEdit.widgetAt(state.spots, x, at) or nil
		if over == state.over then return nil end
		state.over = over
		return edit("moved")
	end
	local isHeld = state.press ~= nil
	local layer = div():style(sty():w(width):h(height):offset(0, 0):z(isHeld and 3 or 1)):blockPointer():onMouseDown(down):onMouseMove(move)
		:onMouseUp(function() return state.press ~= nil and edit("up") or nil end)
	local marks = div():style(sty():w(width):h(barHeight):offset(0, barTop):z(1)):canvas(draw)

	local shown, own, tall = panel(app, ctx, state, width, barTop - theme:px(24))
	local root = div():style(sty():fill():offset(0, 0):z(120)):blockPointer():children(
		marks,
		layer,
		div():style(sty():w(own):h(tall):offset(math.floor((width - own) / 2), barTop - tall - theme:px(12)):z(2)):children(shown)
	)
	local drag = state.drag
	if drag ~= nil then
		local label = barEdit.name(drag.widget)
		local style = theme:s():text(theme:type("sm")):weight("semibold"):fg(theme.accentInk)
		local across = math.ceil(measure.width(app, label, style) or theme:px(90)) + 1 + theme:px(20)
		-- It stays in the window, and on the other side of the pointer when there is no room.
		local left = drag.x + theme:px(12)
		if left + across > width then left = drag.x - theme:px(12) - across end
		root:children(div():style(sty():row():w(across):h(theme:px(26)):pad(0, theme:px(10), 0, theme:px(10)):align("center"):radius(theme:radius("full", "controls"))
			:bg(drag.isOff and danger or strong):offset(math.floor(left), math.floor(barTop + drag.y - theme:px(34))):z(4)):children(
			text(label):style(style)
		))
	end
	return root
end

return barEditor
