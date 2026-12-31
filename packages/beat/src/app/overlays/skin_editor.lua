-- The skin editor: a page of its own with what a skin can have on the left, the app as it looks in it in the middle, and
-- what can be changed on the right. Widgets are dragged into the player bar there and around in it, and every change is
-- on it as it is made. It is all kept in the skin's file.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local measure = require("beat.app.components.helpers.measure")
local options = require("beat.app.components.skin_editor.options")
local preview = require("beat.app.components.skin_editor.preview")
local toolbox = require("beat.app.components.skin_editor.toolbox")
local places = require("beat.app.components.chrome.bar_places")
local barEdit = require("beat.app.services.appearance.bar_edit")
local widgets = require("beat.app.services.appearance.widgets")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local OPTIONS_KEY, TOOLBOX_KEY = "skinEditor.options", "skinEditor.toolbox"
-- How far a press has to go before it is a drag, unscaled.
local SLOP = 5
-- What is changed in one go is one step back: a slider says a new number for every pixel it is dragged.
local STEP_SECONDS = 0.8
local MOST_STEPS = 60

local edit = options.edit
local UNDO, REDO, RESET, CANCEL = edit("undo"), edit("redo"), edit("reset"), edit("cancel")
---@type beat.DismissMessage
local DONE = { type = "dismiss" }
local REMOVE, WRAP, UNWRAP, OUTER, UP = edit("remove"), edit("wrap"), edit("unwrap"), edit("outer"), edit("up")

---@class beat.SkinEditorDrag
---@field widget beat.Widget
---@field isNew boolean # Out of the toolbox, rather than from somewhere in the bar
---@field x number # In the bar
---@field y number
---@field slot beat.BarSlot?
---@field isOff boolean # Off the bar

---@class beat.SkinEditorState: beat.OverlayState
---@field layout beat.PlayerBarLayout
---@field name string # The skin's
---@field original beat.PlayerBarLayout?
---@field steps beat.PlayerBarLayout[] # What undoing goes back to
---@field undone beat.PlayerBarLayout[] # And what doing it again goes to
---@field lastKey string? # What was changed last, and when
---@field lastAt number
---@field chosen beat.Widget?
---@field over beat.Widget? # Under the pointer
---@field press { widget: beat.Widget?, kind: number?, x: number?, y: number? }?
---@field drag beat.SkinEditorDrag?
---@field waiting beat.BarSlot? # Where the picture that is being picked goes
---@field barX number # Where the bar is in the window, as the last frame drew it
---@field barY number
---@field preview beat.components.SkinPreview
---@field spots beat.BarSpot[] # Of the last frame
---@field draft string? # What is typed, while it is not something a text can say

---@class beat.SkinEditorOverlay: beat.OverlaySurface
local skinEditor = { fullscreen = true }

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
---@return beat.SkinEditorState?
function skinEditor.new(app, _params)
	local file = app.services.appearance.file
	if file == nil or file.plugin ~= nil then return nil end
	if app.services.playback:current() == nil then
		app.services.toasts:show("Play something first, so the player bar is there", "info")
		return nil
	end
	app.services.scroll:reset(OPTIONS_KEY)
	app.services.scroll:reset(TOOLBOX_KEY)
	---@type beat.SkinEditorState
	local state = {
		layout = opened(barEdit.copy(file.playerBar or widgets.DEFAULT)),
		original = file.playerBar,
		name = file.name,
		steps = {},
		undone = {},
		lastAt = 0,
		spots = {},
		barX = 0,
		barY = 0,
		preview = preview.new(app)
	}
	return state
end

---@param app beat.App
---@param _overlay beat.OverlayInstance<beat.SkinEditorState>
function skinEditor.close(app, _overlay)
	app:focusField(nil)
end

---@param app beat.App
---@param state beat.SkinEditorState
local function show(app, state)
	app:act({ type = "playerBar", value = state.layout })
	app:refresh()
end

--- Keeps what there is now, to go back to, before it is changed.
---@param state beat.SkinEditorState
---@param key string? # What is about to change: the same again at once is the same step
local function remember(state, key)
	local now = wonderland.time.now()
	local isSame = key ~= nil and key == state.lastKey and now - state.lastAt < STEP_SECONDS
	state.lastKey, state.lastAt = key, now
	state.undone = {}
	if isSame then return end
	state.steps[#state.steps + 1] = barEdit.copy(state.layout)
	if #state.steps > MOST_STEPS then table.remove(state.steps, 1) end
end

---@param app beat.App
---@param state beat.SkinEditorState
---@param widget beat.Widget?
local function choose(app, state, widget)
	if state.chosen ~= widget then
		state.chosen, state.draft, state.lastKey = widget, nil, nil
		app.services.scroll:reset(OPTIONS_KEY)
		app:focusField(nil)
	end
end

---@param app beat.App
---@param state beat.SkinEditorState
---@param widget beat.Widget
local function remove(app, state, widget)
	remember(state)
	barEdit.remove(state.layout, widget)
	choose(app, state, nil)
	show(app, state)
end

--- Puts a new one where it was let go of.
---@param app beat.App
---@param state beat.SkinEditorState
---@param widget beat.Widget
---@param slot beat.BarSlot
local function put(app, state, widget, slot)
	if barEdit.count(state.layout) >= widgets.MOST then
		app.services.toasts:show("There is no room for more in the player bar", "info")
	elseif widget.widget == "picture" and widget.file == nil then
		state.waiting = slot
		app:act({ type = "picturePick", target = "bar" })
	else
		remember(state)
		barEdit.move(state.layout, widget, slot)
		choose(app, state, widget)
		show(app, state)
	end
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.SkinEditorState>
---@param message beat.AnyMessage
function skinEditor.update(app, overlay, message)
	-- The page is left first: where these go would be under the editor.
	if message.type == "openSearch" or message.type == "navigate" or message.type == "chooseFolder" then return true end
	if message.type ~= "barEdit" then return false end
	local state = overlay.state
	local action, chosen, layout = message.action, state.chosen, state.layout
	if action == "down" then
		local widget = message.widget --[[@as beat.Widget?]]
		choose(app, state, widget)
		state.press = { widget = widget, x = message.x --[[@as number]], y = message.y --[[@as number]] }
		app:refresh()
	elseif action == "take" then
		state.press = { kind = message.kind --[[@as number]] }
		app:refresh()
	elseif action == "moved" then
		app:refresh()
	elseif action == "up" then
		local press, drag = state.press, state.drag
		state.press, state.drag = nil, nil
		if press ~= nil and drag == nil and press.kind ~= nil then
			skinEditor.update(app, overlay, edit("add", { kind = press.kind }))
		elseif drag ~= nil and drag.isNew then
			if drag.slot ~= nil and not drag.isOff then put(app, state, drag.widget, drag.slot) end
		elseif drag ~= nil and drag.isOff then
			remove(app, state, drag.widget)
		elseif drag ~= nil and drag.slot ~= nil then
			remember(state)
			barEdit.move(layout, drag.widget, drag.slot)
			show(app, state)
		end
		app:refresh()
	elseif action == "scene" then
		preview.show(app, state.preview, message.value --[[@as string]])
		app:refresh()
	elseif action == "nudge" and chosen ~= nil then
		local key = message.key --[[@as "x"|"y"]]
		remember(state, key)
		local by = message.by --[[@as number]]
		local to = math.max(-500, math.min(500, (key == "x" and chosen.x or key == "y" and chosen.y or 0) + by))
		chosen[key] = to ~= 0 and to or nil
		show(app, state)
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
			state.waiting = nil
			app:act({ type = "picturePick", target = "bar" })
			return true
		end
		remember(state)
		local made = barEdit.copy(kind.make)
		barEdit.add(layout, made, chosen)
		choose(app, state, made)
		show(app, state)
	elseif action == "picture" then
		local slot = state.waiting
		state.waiting = nil
		if slot == nil and chosen ~= nil and chosen.widget == "picture" then
			remember(state)
			chosen.file = message.name --[[@as string]]
			show(app, state)
			return true
		end
		local made = { widget = "picture", file = message.name --[[@as string]] } ---@type beat.Widget
		-- What was undone while it was picked can have taken the place with it.
		local isThere = false
		for _, spot in ipairs(state.spots) do isThere = isThere or slot ~= nil and spot.items == slot.list end
		if slot ~= nil and isThere then return put(app, state, made, slot) or true end
		remember(state)
		barEdit.add(layout, made, chosen)
		choose(app, state, made)
		show(app, state)
	elseif action == "pick" then
		state.waiting = nil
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
		app:focusField(options.FIELD, #chosen.show)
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
	elseif action == "undo" or action == "redo" then
		local from, into = state.steps, state.undone
		if action == "redo" then from, into = into, from end
		local last = table.remove(from)
		if last ~= nil then
			into[#into + 1] = layout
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
		if #state.steps > 0 or #state.undone > 0 then
			state.layout = barEdit.copy(state.original or widgets.DEFAULT)
			show(app, state)
		end
		app:close(overlay)
	end
	return true
end

--- What the keys do: arrows move what is chosen a pixel, and the rest is what they are everywhere.
---@param _app beat.App
---@param overlay beat.OverlayInstance<beat.SkinEditorState>
---@param key string
---@param modifiers winit.KeyModifiers?
---@return beat.AnyMessage?
function skinEditor.key(_app, overlay, key, modifiers)
	if modifiers?.ctrl then
		if key == "z" then return edit(modifiers?.shift and "redo" or "undo") end
		return key == "y" and edit("redo") or nil
	end
	if overlay.state.chosen == nil then return nil end
	if key == "delete" or key == "backspace" then return edit("remove") end
	local by = modifiers?.shift and 10 or 1
	if key == "left" or key == "right" then return edit("nudge", { key = "x", by = key == "left" and -by or by }) end
	if key == "up" or key == "down" then return edit("nudge", { key = "y", by = key == "up" and -by or by }) end
	return nil
end

---@param theme beat.Theme
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function panelStyle(theme, width, height)
	return theme:fill(sty():column():w(width):h(height), "sidebar")
end

--- The line along the top: what is edited, going back and forth, and leaving.
---@param app beat.App
---@param ctx beat.ui.Context
---@param state beat.SkinEditorState
---@param width number
---@param height number
---@return wonderland.Element
local function menuBar(app, ctx, state, width, height)
	local theme = app.services.appearance.theme
	local pad, gap, high = theme:px(14), theme:px(6), theme:px(32)
	local used = 0
	local buttons = {} ---@type wonderland.Element[]
	---@param label string
	---@param message beat.AnyMessage
	---@param size number
	---@param variant "primary"|"quiet"|nil
	local function button(label, message, size, variant)
		used = used + theme:px(size) + gap
		buttons[#buttons + 1] = ui.button(ctx, { label = label, onClick = message, height = high, width = theme:px(size), variant = variant, key = "skinEditor." .. label })
	end
	local scenes = theme:px(150)
	used = scenes + gap
	local picker, tall = options.choices(app, {
		{ label = "Home", message = edit("scene", { value = "home" }), selected = state.preview.page.kind == "home" },
		{ label = "Library", message = edit("scene", { value = "library" }), selected = state.preview.page.kind == "library" }
	}, scenes)
	buttons[1] = div():style(sty():w(scenes):h(tall)):children(picker)
	button("Undo", UNDO, 62, #state.steps == 0 and "quiet" or nil)
	button("Redo", REDO, 62, #state.undone == 0 and "quiet" or nil)
	button("Start over", RESET, 98)
	button("Cancel", CANCEL, 78)
	button("Done", DONE, 74, "primary")
	local line = theme:stroke("panels")
	local title = div():style(sty():row():w(math.max(0, width - pad * 2 - used)):h(high):gap(theme:px(10)):align("center")):clip():children(
		text("Skin editor"):style(theme:s():text(theme:type("base")):weight("bold"):fg(theme:color("text"))),
		text(state.name):style(theme:s():text(theme:type("sm")):fg(theme:color("muted")):ellipsis())
	)
	return div():style(panelStyle(theme, width, height)):children(
		div():style(sty():row():w(width):h(height - line):pad(0, pad, 0, pad):gap(gap):align("center")):children(title):children(buttons),
		div():style(sty():w(width):h(line):bg(theme:color("border")))
	)
end

--- A side of the editor: what it is called, and what is in it, which scrolls where there isn't room.
---@param app beat.App
---@param key string
---@param title string
---@param content wonderland.Element
---@param contentHeight number
---@param width number
---@param height number
---@param isLeft boolean
---@return wonderland.Element
local function side(app, key, title, content, contentHeight, width, height, isLeft)
	local theme = app.services.appearance.theme
	local line, pad, head = theme:stroke("panels"), theme:px(14), theme:px(44)
	local room = height - head
	local most = math.max(0, contentHeight + pad - room)
	local offset = math.min(app.services.scroll:offset(key), most)
	local own = width - line
	local rule = div():style(sty():w(line):h(height):bg(theme:color("border")))
	local column = div():style(sty():column():w(own):h(height)):children(
		div():style(sty():row():w(own):h(head):pad(0, pad, 0, pad):align("center")):children(
			text(title):style(theme:s():text(theme:type("base")):weight("semibold"):fg(theme:color("text")):ellipsis())
		),
		div():style(sty():column():w(own):h(room):pad(0, 0, 0, pad):bar(theme:px(5), theme:px(32), theme:color("faint"))):scroll(offset)
			:onScroll(|by, to| -> { type = "scroll", key = key, max = most, by = by, to = to }):children(content)
	)
	local box = div():style(theme:fill(sty():row():w(width):h(height), "sidebar"))
	if isLeft then return box:children(column, rule) end
	return box:children(rule, column)
end

--- What is on the right.
---@param app beat.App
---@param ctx beat.ui.Context
---@param state beat.SkinEditorState
---@param width number
---@return wonderland.Element
---@return number height
local function changes(app, ctx, state, width)
	local theme, chosen = app.services.appearance.theme, state.chosen
	local kit = { app = app, ctx = ctx, theme = theme, state = state, list = {}, most = width } ---@type beat.components.SkinEditorKit
	local gap, high = theme:px(12), theme:px(32)
	if chosen ~= nil then
		local half = math.floor((width - theme:px(6)) / 2)
		---@param label string
		---@param message beat.AnyMessage
		---@param own number
		local function button(label, message, own)
			return ui.button(ctx, { label = label, onClick = message, height = high, width = own, key = "skinEditor." .. label })
		end
		kit.list[1] = { height = high, element = div():style(sty():row():w(width):h(high):gap(theme:px(6))):children(
			button("Remove", REMOVE, half),
			chosen.items ~= nil and button("Take box away", UNWRAP, half) or button("Put in a box", WRAP, half)
		) }
		local _, _, parent = barEdit.find(state.layout, chosen)
		if parent ~= nil then kit.list[2] = { height = high, element = button("Select the box it is in", OUTER, width) } end
	end
	options.fill(kit)
	local height = -gap
	local elements = {} ---@type wonderland.Element[]
	for at, option in ipairs(kit.list) do
		elements[at] = option.element
		height = height + option.height + gap
	end
	return div():style(sty():column():w(width):h(height):gap(gap)):children(elements), height
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.SkinEditorState>
---@param window wonderland.RenderWindow
function skinEditor.view(app, overlay, window)
	local state, theme, ctx = overlay.state, app.services.appearance.theme, app:ui(window)
	local width, height = window.width, window.height
	local top = theme:px(52)
	local leftWidth, rightWidth = theme:px(width < theme:px(1100) and 168 or 212), theme:px(width < theme:px(1100) and 232 or 288)
	local tall, pad, line = height - top, theme:px(14), theme:stroke("panels")

	-- The app is as large as fits between them.
	local margin = theme:px(20)
	local roomWidth, roomHeight = width - leftWidth - rightWidth - margin * 2, tall - margin * 2
	local factor = math.max(0.2, math.min(1, roomWidth / width, roomHeight / height))
	local ownWidth, ownHeight = math.floor(width * factor), math.floor(height * factor)
	local atX = leftWidth + margin + math.floor((roomWidth - ownWidth) / 2)
	local atY = top + margin + math.floor((roomHeight - ownHeight) / 2)
	local scene, small = preview.view(app, state.preview, window, ownWidth, ownHeight, factor)
	local bar = places.of(small, ownWidth, state.layout)
	state.spots = bar.spots
	local barY = atY + ownHeight - bar.height
	state.barX, state.barY = atX, barY

	-- What is around each, what is chosen, and where the one that is dragged would go.
	local soft, strong, danger = theme:color("accent", 0.4), theme:color("accent"), theme:color("danger")
	local thin = math.max(1, theme:px(1))
	---@param canvas wonderland.Canvas
	local function draw(canvas)
		---@param spot beat.BarSpot
		---@param colour string
		---@param thick number
		local function around(spot, colour, thick)
			local x, y = math.max(0, spot.x - 2), math.max(0, spot.y - 2)
			local w, h = math.min(ownWidth, spot.x + spot.width + 2) - x, math.min(bar.height, spot.y + spot.height + 2) - y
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
					around(spot, drag.isOff and danger or soft, thin)
				elseif widget == state.chosen then
					around(spot, strong, thin * 2)
				elseif widget == state.over then
					around(spot, strong, thin)
				elseif widget.items == nil or widget.fill ~= nil then
					around(spot, soft, thin)
				end
			end
		end
		local slot = drag ~= nil and not drag.isOff and drag.slot or nil
		if slot ~= nil then
			local thick = theme:px(3)
			canvas:rect(slot.x - thick / 2, slot.y, math.max(thick, slot.width), math.max(thick, slot.height), strong, thick / 2)
		end
	end

	-- What is over the bar is told in the bar's own places. While something is held the layer is over everything.
	local isHeld = state.press ~= nil
	local layerX, layerY = isHeld and 0 or leftWidth, isHeld and 0 or top
	local function down(x, y)
		local barX, at = x + layerX - atX, y + layerY - barY
		return edit("down", { x = barX, y = at, widget = barEdit.widgetAt(state.spots, barX, at) })
	end
	local function move(x, y)
		local barX, at = x + layerX - atX, y + layerY - barY
		local press, drag = state.press, state.drag
		if press ~= nil and app.layoutPlugin ~= nil and app.layoutPlugin:pointer(window)?.pressed == false then
			-- It was let go of outside of the window.
			state.press, state.drag = nil, nil
			return edit("moved")
		end
		if drag == nil and press ~= nil and (press.widget ~= nil or press.kind ~= nil) then
			if press.x == nil or press.y == nil then press.x, press.y = barX, at end
			if math.abs(barX - assert(press.x)) + math.abs(at - assert(press.y)) > theme:px(SLOP) then
				local widget = press.widget or barEdit.copy(assert(barEdit.KINDS[press.kind]).make)
				drag = { widget = widget, isNew = press.widget == nil, x = barX, y = at, isOff = false }
				state.drag = drag
			end
		end
		if drag ~= nil then
			local spare = theme:px(24)
			drag.x, drag.y = barX, at
			drag.isOff = at < -spare or at > bar.height + spare or barX < -spare or barX > ownWidth + spare
			drag.slot = not drag.isOff and barEdit.slotAt(state.spots, barX, at, drag.widget) or nil
			return edit("moved")
		end
		local over = barEdit.widgetAt(state.spots, barX, at)
		if over == state.over then return nil end
		state.over = over
		return edit("moved")
	end
	local layer = div():style(sty():w(isHeld and width or width - leftWidth - rightWidth):h(isHeld and height or tall):offset(layerX, layerY):z(isHeld and 700 or 600))
		:blockPointer():onMouseDown(down):onMouseMove(move):onMouseUp(function() return state.press ~= nil and UP or nil end)

	local cards, cardsHeight = toolbox.view(app, ctx, leftWidth - line - pad * 2)
	local changing, changingHeight = changes(app, ctx, state, rightWidth - line - pad * 2)
	local drag = state.drag
	local hint = drag ~= nil and (drag.isOff and (drag.isNew and "Drop it on the player bar" or "Let go to remove it") or "Let go to put it there")
		or state.chosen == nil and "Drag something into the player bar, or click what is in it" or nil
	local root = div():style(sty():fill():bg(theme:color("bg")):fg(theme:color("text")):font(theme.fontFamily)):children(
		div():style(sty():w(width - leftWidth - rightWidth):h(tall):offset(leftWidth, top):bg(theme:color("text", 0.05))),
		div():style(sty():w(ownWidth + thin * 2):h(ownHeight + thin * 2):offset(atX - thin, atY - thin):bg(theme:color("text", 0.2))),
		div():style(sty():w(ownWidth):h(ownHeight):offset(atX, atY)):clip():children(scene),
		div():style(sty():w(ownWidth):h(bar.height):offset(atX, barY):z(590)):canvas(draw),
		layer,
		div():style(sty():w(width):h(top):offset(0, 0):z(620)):children(menuBar(app, ctx, state, width, top)),
		div():style(sty():w(leftWidth):h(tall):offset(0, top):z(620)):children(side(app, TOOLBOX_KEY, "Widgets", cards, cardsHeight, leftWidth, tall, true)),
		div():style(sty():w(rightWidth):h(tall):offset(width - rightWidth, top):z(620)):children(
			side(app, OPTIONS_KEY, state.chosen ~= nil and barEdit.name(state.chosen) or "Player bar", changing, changingHeight, rightWidth, tall, false)
		)
	)

	---@param label string
	---@param x number # Its left edge, or its middle
	---@param y number
	---@param isMiddle boolean
	---@param colour string
	---@param ink string
	---@param z number
	local function tag(label, x, y, isMiddle, colour, ink, z)
		local style = theme:s():text(theme:type("sm")):weight("semibold"):fg(ink)
		local across = math.ceil(measure.width(app, label, style) or theme:px(90)) + 1 + theme:px(20)
		local from = isMiddle and x - across / 2 or math.min(x, width - across)
		root:children(div():style(sty():row():w(across):h(theme:px(28)):pad(0, theme:px(10), 0, theme:px(10)):align("center"):radius(theme:radius("full", "controls"))
			:bg(colour):offset(math.floor(from), math.floor(y)):z(z)):children(text(label):style(style)))
	end
	if hint ~= nil then
		tag(hint, atX + ownWidth / 2, barY - theme:px(42), true, drag ~= nil and drag.isOff and not drag.isNew and danger or theme:color("elevated"),
			drag ~= nil and drag.isOff and not drag.isNew and theme.accentInk or theme:color("text"), 595)
	end
	if drag ~= nil then
		tag(barEdit.name(drag.widget), atX + drag.x + theme:px(14), barY + drag.y + theme:px(10), false, strong, theme.accentInk, 710)
	end
	return root
end

return skinEditor
