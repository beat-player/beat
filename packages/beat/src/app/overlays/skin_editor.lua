-- The skin editor: a page of its own with what a skin can have on the left, the app as it looks in it in the middle, and
-- what can be changed on the right. Widgets are dragged into the sidebar and the bars there and around in them, and every
-- change is on it as it is made. It is all kept in the skin's file.
local fs = require("fs")
local wonderland = require("wonderland")
local paths = require("beat.paths")
local ui = require("beat-ui")
local measure = require("beat.app.components.helpers.measure")
local options = require("beat.app.components.skin_editor.options")
local preview = require("beat.app.components.skin_editor.preview")
local toolbox = require("beat.app.components.skin_editor.toolbox")
local places = require("beat.app.components.chrome.bar_places")
local sidebar = require("beat.app.components.chrome.sidebar")
local barEdit = require("beat.app.services.appearance.bar_edit")
local pageLayout = require("beat.app.components.page_layout")
local widgets = require("beat.app.services.appearance.widgets")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local OPTIONS_KEY, TOOLBOX_KEY = "skinEditor.options", "skinEditor.toolbox"
-- How far a press has to go before it is a drag, unscaled.
local SLOP = 5
-- What is changed in one go is one step back: a slider says a new number for every pixel it is dragged.
local STEP_SECONDS = 0.8
local MOST_STEPS = 60

local edit = options.edit
local BOXES = edit("boxes")
-- Parts of pages whose names are too long for most fonts.
local SHORT = { ["Just added"] = "New", ["Last played"] = "Recent", ["Playing next"] = "Next", ["Whole page"] = "All", ["Smart playlists"] = "Smart", ["Your playlists"] = "Yours", ["Top tracks"] = "Top" } ---@type table<string, string?>
local UNDO, REDO, RESET, CANCEL = edit("undo"), edit("redo"), edit("reset"), edit("cancel")
---@type beat.DismissMessage
local DONE = { type = "dismiss" }
local REMOVE, WRAP, UNWRAP, OUTER, UP = edit("remove"), edit("wrap"), edit("unwrap"), edit("outer"), edit("up")
local COPY, CUT, PASTE, ALL, NOT_TAKING = edit("copy"), edit("cut"), edit("paste"), edit("all"), edit("taking", { value = false })
---@type beat.KeepMessage
local KEEP = { type = "keep" }
local WHOLE = edit("part", { value = "skin" })

---@class beat.SkinEditorDrag
---@field widget beat.Widget # A box with all of them, where it is several
---@field group beat.Widget[]? # Those
---@field isNew boolean # Out of the toolbox, rather than from somewhere in the bar
---@field x number # In the bar
---@field y number
---@field slot beat.BarSlot?
---@field isOff boolean # Off the bar

--- What there would be if what is held was let go of where it is.
---@class beat.SkinEditorTrial
---@field widget beat.Widget # What is held
---@field list beat.Widget[]? # Where it would go; nothing for taken out
---@field index number?
---@field layouts beat.SkinLayouts
---@field shown table<beat.Widget, true?> # What it is in those

---@class beat.SkinEditorState: beat.OverlayState
---@field isBare boolean? # Only the app, without what is drawn around its widgets
---@field layouts beat.SkinLayouts # What is in each part of the window
---@field written table<beat.WidgetArea, string> # As the skin has them, to tell which have changed
---@field name string # The skin's
---@field original string # Its file as it was
---@field steps string[] # What undoing goes back to
---@field undone string[] # And what doing it again goes to
---@field sliders table<string, fun(steps: number): beat.CustomMessage?> # What a step on each that is on the right comes to
---@field slider string? # The one that was moved last, which is what the arrow keys move
---@field trial beat.SkinEditorTrial? # What there would be if it was let go of now
---@field lastKey string? # What was changed last, and when
---@field lastAt number
---@field chosen beat.Widget?
---@field picked beat.Widget[]? # Two or more that are chosen together, in their order; nothing is `chosen` then
---@field box { left: number, top: number, right: number, bottom: number }? # That is drawn around some
---@field isTaking boolean? # The other skins are listed, to take a part of the window from
---@field part string # What is changed while no widget is chosen: "skin" for all of it
---@field over beat.Widget? # Under the pointer
---@field press { widget: beat.Widget?, kind: number?, x: number?, y: number?, isBox: boolean?, isMore: boolean?, area: beat.WidgetArea?, before: beat.Widget[]? }? # A box takes what is in it to what was chosen before
---@field drag beat.SkinEditorDrag?
---@field imageFor { name: string, key: "file"|"pressed" }? # What the picture that is being picked is for, when it is a part of the skin
---@field waiting beat.BarSlot? # Where the picture that is being picked goes
---@field sceneX number # Where the small window is, as the last frame drew it
---@field sceneY number
---@field preview beat.components.SkinPreview
---@field areas beat.components.SkinArea[] # Of the last frame, from the small window's corner
---@field spots beat.BarSpot[]
---@field kinds beat.WidgetKind[]? # What is on the left, for the page it was made for
---@field kindsFor string?
---@field draft string? # What is typed, while it is not something a text can say

---@class beat.SkinEditorOverlay: beat.OverlaySurface
local skinEditor = { fullscreen = true }

--- What the skin has on a page, or what is there without one. Each is read when it is first shown.
---@param app beat.App
---@param layouts beat.SkinLayouts
---@param written table<beat.WidgetArea, string>
---@param kind string
---@param isPlain boolean? # As it is without a skin, whatever this one says
local function readPage(app, layouts, written, kind, isPlain)
	local surface = app.registry:surfaceOf(kind)
	barEdit.labels = { page = assert(pageLayout.part(surface, "page")).label }
	for name, part in pairs(surface.parts or {}) do barEdit.labels[name] = assert(part).label end
	local area = "page:" .. kind
	if layouts[area] ~= nil then return end
	local layout = barEdit.copy(not isPlain and app.services.appearance.file?.pages?.[kind] or pageLayout.default(surface))
	written[area] = widgets.write(layout)
	layouts[area] = layout
end

--- What the skin has in each part of the window, with a list for all of theirs, so that something can be put in it.
---@param app beat.App
---@param page string # The kind of the one that is shown
---@return beat.SkinLayouts
---@return table<beat.WidgetArea, string>
local function read(app, page)
	local file = app.services.appearance.file
	local layouts, written = {}, {} ---@type beat.SkinLayouts, table<beat.WidgetArea, string>
	for _, area in ipairs(widgets.ORDER) do
		local kind = widgets.kindOf(area)
		local layout = barEdit.copy(file?.[area] --[[@as beat.PlayerBarLayout?]] or kind.default)
		written[area] = widgets.write(layout)
		for _, group in ipairs(kind.groups) do
			if layout[group] == nil then layout[group] = {} end
		end
		layouts[area] = layout
	end
	readPage(app, layouts, written, page)
	return layouts, written
end

---@param app beat.App
---@param _params beat.OverlayParams
---@return beat.SkinEditorState?
function skinEditor.new(app, _params)
	local bytes, file = app.services.appearance:snapshot(), app.services.appearance.file
	if bytes == nil or file == nil then return nil end
	app.services.scroll:reset(OPTIONS_KEY)
	app.services.scroll:reset(TOOLBOX_KEY)
	local layouts, written = read(app, "home")
	---@type beat.SkinEditorState
	return {
		layouts = layouts,
		written = written,
		original = bytes,
		name = file.name,
		steps = {},
		undone = {},
		sliders = {},
		lastAt = 0,
		part = "skin",
		areas = {},
		spots = {},
		sceneX = 0,
		sceneY = 0,
		preview = preview.new(app)
	}
end

---@param app beat.App
---@param _overlay beat.OverlayInstance<beat.SkinEditorState>
function skinEditor.close(app, _overlay)
	app:focusField(nil)
end

--- Puts what was changed of the layouts into the skin.
---@param app beat.App
---@param state beat.SkinEditorState
local function show(app, state)
	for area, layout in pairs(state.layouts) do
		if layout == nil then continue end
		local text_ = widgets.write(layout)
		if text_ ~= state.written[area] then
			state.written[area] = text_
			app:act({ type = "skinLayout", area = area, value = layout })
		end
	end
	app:refresh()
end

--- Keeps the skin as it is now, to go back to, before it is changed.
---@param app beat.App
---@param state beat.SkinEditorState
---@param key string? # What is about to change: the same again at once is the same step
local function remember(app, state, key)
	local now = wonderland.time.now()
	local isSame = key ~= nil and key == state.lastKey and now - state.lastAt < STEP_SECONDS
	state.lastKey, state.lastAt = key, now
	state.undone = {}
	if isSame then return end
	local bytes = app.services.appearance:snapshot()
	if bytes == nil or bytes == state.steps[#state.steps] then return end
	state.steps[#state.steps + 1] = bytes
	if #state.steps > MOST_STEPS then table.remove(state.steps, 1) end
end

---@param app beat.App
---@param state beat.SkinEditorState
---@param widget beat.Widget?
---@param part string? # What is there instead of one
local function choose(app, state, widget, part)
	state.picked, state.isTaking = nil, nil
	if state.chosen ~= widget or part ~= nil and part ~= state.part then
		state.chosen, state.draft, state.lastKey, state.slider = widget, nil, nil, nil
		state.part = part or state.part
		app.services.scroll:reset(OPTIONS_KEY)
		app:focusField(nil)
	end
end

--- All that is chosen.
---@param state beat.SkinEditorState
---@return beat.Widget[]
local function selection(state) return state.picked or state.chosen ~= nil and { state.chosen } or {} end

--- Chooses any number of them.
---@param app beat.App
---@param state beat.SkinEditorState
---@param some beat.Widget[]
---@param part string?
local function pick(app, state, some, part)
	choose(app, state, some[2] == nil and some[1] or nil, part)
	if some[2] ~= nil then state.picked = some end
end

---@param some beat.Widget[]
---@return table<beat.Widget, boolean?>
local function setOf(some)
	local has = {} ---@type table<beat.Widget, boolean?>
	for _, widget in ipairs(some) do has[widget] = true end
	return has
end

--- Makes the skin what it was, or was again.
---@param app beat.App
---@param state beat.SkinEditorState
---@param bytes string
local function goTo(app, state, bytes)
	app.services.appearance:restore(bytes)
	state.layouts, state.written = read(app, state.preview.page.kind)
	state.lastKey = nil
	choose(app, state, nil)
	app:refresh()
end

--- Changes the layouts, unless there would be no way into the settings any more.
---@param app beat.App
---@param state beat.SkinEditorState
---@param change fun()
---@return boolean changed
local function arrange(app, state, change)
	remember(app, state)
	local before = barEdit.copy(state.layouts)
	change()
	if widgets.first(assert(state.layouts.topbarLayout), widgets.isSettings) == nil and widgets.first(assert(state.layouts.sidebarLayout), widgets.isSettings) == nil then
		state.layouts = before
		choose(app, state, nil)
		app.services.toasts:show("Settings has to stay in the top bar or the sidebar", "info")
		app:refresh()
		return false
	end
	show(app, state)
	return true
end

---@param app beat.App
---@param state beat.SkinEditorState
---@param some beat.Widget[]
local function remove(app, state, some)
	if arrange(app, state, function() barEdit.removeAll(state.layouts, some) end) then choose(app, state, nil) end
end

---@param widget beat.Widget
---@return boolean
local function isSearch(widget) return widget.widget == "search" end

---@param state beat.SkinEditorState
---@return boolean
local function hasSearch(state)
	for _, layout in pairs(state.layouts) do
		if layout ~= nil and widgets.first(layout, isSearch) ~= nil then return true end
	end
	return false
end

--- Whether there can be one more of these, and says so when not.
---@param app beat.App
---@param state beat.SkinEditorState
---@param area beat.WidgetArea
---@param widget beat.Widget
---@return boolean
local function hasRoom(app, state, area, widget)
	local said ---@type string?
	if barEdit.count(assert(state.layouts[area])) >= widgets.MOST then said = "There is no room for more in the " .. widgets.kindOf(area).label end
	if isSearch(widget) and hasSearch(state) then said = "There is a search box already" end
	if said ~= nil then app.services.toasts:show(said, "info") end
	return said == nil
end

---@param state beat.SkinEditorState
---@param list beat.Widget[]
---@return beat.WidgetArea?
local function areaOf(state, list)
	for _, spot in ipairs(state.spots) do
		if spot.items == list then return spot.area end
	end
	return nil
end

--- Puts a new one where it was let go of.
---@param app beat.App
---@param state beat.SkinEditorState
---@param widget beat.Widget
---@param slot beat.BarSlot
local function put(app, state, widget, slot)
	local area = areaOf(state, slot.list)
	if area == nil or not hasRoom(app, state, area, widget) then return end
	if widget.widget == "picture" and widget.file == nil then
		state.waiting, state.imageFor = slot, nil
		app:act({ type = "picturePick", target = "bar" })
		return
	end
	if arrange(app, state, function() barEdit.move(state.layouts, widget, slot) end) then choose(app, state, widget) end
end

--- Adds a new one beside what is chosen, or to the part of the window that is.
---@param app beat.App
---@param state beat.SkinEditorState
---@param widget beat.Widget
local function add(app, state, widget)
	local chosen, area = state.chosen, options.areaOf(state)
	if chosen ~= nil then
		local _, _, _, own = barEdit.find(state.layouts, chosen)
		area = own or area
	end
	local page = "page:" .. state.preview.page.kind
	local into = area or (widgets.hasPart(widget) or state.layouts.playerBar?.isHidden or page == "page:player") and page or "playerBar" ---@type beat.WidgetArea
	if not barEdit.fits(widget, into) then into, chosen = barEdit.fits(widget, "sidebarLayout") and "sidebarLayout" or page, nil end
	if not hasRoom(app, state, into, widget) then return end
	if arrange(app, state, function() barEdit.add(state.layouts, widget, chosen, into) end) then choose(app, state, widget) end
end

--- The part of the window that what is pasted goes to: where what is chosen is, or the page.
---@param state beat.SkinEditorState
---@return beat.WidgetArea
local function hereOf(state)
	local first = selection(state)[1]
	local _, _, _, own ---@type unknown, unknown, unknown, beat.WidgetArea?
	if first ~= nil then _, _, _, own = barEdit.find(state.layouts, first) end
	return own or options.areaOf(state) or "page:" .. state.preview.page.kind
end

---@param count number
---@return string
local function countOf(count) return count == 1 and "1 widget" or count .. " widgets" end

--- Puts them in the clipboard, as a skin's file has them.
---@param app beat.App
---@param some beat.Widget[]
---@return boolean
local function copy(app, some)
	if some[1] == nil or app.clipboard == nil then
		app.services.toasts:show(some[1] == nil and "Choose something first, or press Ctrl+A for all of it" or "There is no clipboard here", "info")
		return false
	end
	app.clipboard:setText(widgets.writeList(some, ""))
	app.services.toasts:show("Copied " .. countOf(#some), "info")
	return true
end

--- Adds what is in the clipboard after what is chosen, or at the end. What can't be there is left out.
---@param app beat.App
---@param state beat.SkinEditorState
local function paste(app, state)
	local toasts, said = app.services.toasts, app.clipboard ~= nil and app.clipboard:getText() or nil
	local found = said ~= nil and barEdit.read(said) or nil
	if found == nil then return toasts:show("There are no widgets in the clipboard", "info") end
	local area = hereOf(state)
	local page, left = widgets.pageOf(area), 0
	local surface = page ~= nil and app.registry:surfaceOf(page) or nil
	local hasOne = hasSearch(state)
	local group = area == "playerBar" and "left" or assert(widgets.kindOf(area).groups[1])
	local made = (widgets.parse({ [group] = found }, function() left += 1 end, area)?.[group] or {}) --[[@as beat.Widget[] ]]
	---@param list beat.Widget[]
	local function sort(list)
		for at = #list, 1, -1 do
			local widget = assert(list[at])
			local isGone = widget.part ~= nil and surface ~= nil and pageLayout.part(surface, widget.part) == nil or isSearch(widget) and hasOne
				or widget.file ~= nil and not fs.isfile(paths.file("themes/" .. widget.file))
			if isSearch(widget) then hasOne = true end
			if isGone then
				table.remove(list, at)
				left += 1
			elseif widget.items ~= nil then
				sort(widget.items)
				if widget.items[1] == nil then table.remove(list, at) end
			end
		end
	end
	sort(made)
	if made[1] == nil then return toasts:show("None of that fits here", "info") end
	if barEdit.count(assert(state.layouts[area])) + barEdit.countIn(made) > widgets.MOST then return toasts:show("There is no room for more in the " .. widgets.kindOf(area).label, "info") end
	local some = selection(state)
	local beside = some[#some]
	local isDone = arrange(app, state, function()
		for _, widget in ipairs(made) do
			barEdit.add(state.layouts, widget, beside, area)
			beside = widget
		end
	end)
	if not isDone then return end
	pick(app, state, made)
	if left > 0 then toasts:show("Some of it can't be here and was left out", "info") end
	app:refresh()
end

--- Has a part of the window as another skin has it.
---@param app beat.App
---@param state beat.SkinEditorState
---@param id string
local function takeFrom(app, state, id)
	local area, from = hereOf(state), app.services.appearance:fileFor(id)
	for _, source in ipairs(options.sources(app, area)) do
		if source.id == id then
			local layout = barEdit.copy(source.layout)
			for _, group in ipairs(widgets.pageOf(area) == nil and widgets.kindOf(area).groups or {}) do layout[group] = layout[group] or {} end
			if arrange(app, state, function() state.layouts[area] = layout end) and from ~= nil then app.services.appearance:takeFonts(from, barEdit.fontsOf(barEdit.all(layout), {})) end
			choose(app, state, nil)
			state.isTaking = true
		end
	end
	app:refresh()
end

--- Has a page as it is without a skin again.
---@param app beat.App
---@param state beat.SkinEditorState
---@param kind string
local function resetPage(app, state, kind)
	local area = "page:" .. kind
	app:act({ type = "skinLayout", area = area })
	state.layouts[area], state.written[area] = nil, nil
	if kind == state.preview.page.kind then readPage(app, state.layouts, state.written, kind, true) end
end

--- Everything there is to put somewhere: what every page can have, and then what the one that is shown has of its own.
---@param app beat.App
---@param state beat.SkinEditorState
---@return beat.WidgetKind[]
local function kindsOf(app, state)
	local kind = state.preview.page.kind
	if state.kinds ~= nil and state.kindsFor == kind then return state.kinds end
	local surface = app.registry:surfaceOf(kind)
	local made, names = barEdit.kinds(), {} ---@type beat.WidgetKind[], string[]
	for name in pairs(surface.parts or {}) do names[#names + 1] = name end
	table.sort(names, |one, other| -> assert(pageLayout.part(surface, one)).label < assert(pageLayout.part(surface, other)).label)
	if kind ~= "player" then names[#names + 1] = "page" end
	for _, name in ipairs(names) do
		local part = assert(pageLayout.part(surface, name))
		made[#made + 1] = { label = part.label, short = SHORT[part.label], icon = part.icon or "library", make = { widget = "part", part = name } }
	end
	if kind == "player" then made[#made + 1] = { label = "Rating", icon = "star", make = { widget = "rating" } } end
	state.kinds, state.kindsFor = made, kind
	return made
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.SkinEditorState>
---@param message beat.AnyMessage
function skinEditor.update(app, overlay, message)
	-- The page is left first: where these go would be under the editor.
	if message.type == "openSearch" or message.type == "navigate" or message.type == "chooseFolder" then return true end
	if message.type ~= "barEdit" then return false end
	local state = overlay.state
	local action, chosen = message.action, state.chosen
	if message.slider ~= nil then state.slider = message.slider --[[@as string]] elseif action == "set" or action == "style" or action == "down" or action == "imageSet" then state.slider = nil end
	if action == "down" then
		local widget, part, area = message.widget --[[@as beat.Widget?]], message.part --[[@as string]], message.area --[[@as beat.WidgetArea?]]
		local press = { widget = widget, x = message.x --[[@as number]], y = message.y --[[@as number]], area = area }
		local isMore = message.isMore == true
		local before = selection(state)
		if isMore and before[1] ~= nil then
			-- Those of another part of the window are not moved or pasted together with these.
			local _, _, _, own = barEdit.find(state.layouts, before[1])
			if own ~= area then before = {} end
		end
		if isMore then
			press.isBox, press.isMore, press.before = true, true, before
		elseif widget == nil then
			press.isBox = true
		end
		-- One of several is what all of them are held by. Which it is alone is only known when it is let go of.
		if not isMore and not (widget ~= nil and state.picked ~= nil and setOf(state.picked)[widget]) then choose(app, state, widget, part) end
		state.press = press
		app:refresh()
	elseif action == "take" then
		state.press = { kind = message.kind --[[@as number]] }
		app:refresh()
	elseif action == "moved" then
		app:refresh()
	elseif action == "up" then
		local press, drag, box = state.press, state.drag, state.box
		state.press, state.drag, state.box = nil, nil, nil
		if press ~= nil and drag == nil and box == nil and press.kind == nil then
			if press.isMore and press.widget ~= nil then
				local has = setOf(assert(press.before))
				has[press.widget] = not has[press.widget]
				pick(app, state, barEdit.picked(state.layouts, has), widgets.pageOf(press.area or "") ~= nil and "page" or press.area)
			elseif not press.isMore and state.picked ~= nil then
				choose(app, state, press.widget)
			end
		end
		if press ~= nil and drag == nil and press.kind ~= nil then
			skinEditor.update(app, overlay, edit("add", { kind = press.kind }))
		elseif drag ~= nil and drag.isNew then
			if drag.slot ~= nil and not drag.isOff then put(app, state, drag.widget, drag.slot) end
		elseif drag ~= nil and drag.isOff then
			remove(app, state, drag.group or { drag.widget })
		elseif drag ~= nil and drag.slot ~= nil then
			local slot = drag.slot
			local area = areaOf(state, slot.list)
			local some = drag.group or { drag.widget }
			local _, _, _, from = barEdit.find(state.layouts, assert(some[1]))
			if area == from or area ~= nil and barEdit.count(assert(state.layouts[area])) + barEdit.countIn(some) <= widgets.MOST then
				arrange(app, state, function() barEdit.moveAll(state.layouts, some, slot) end)
			end
		end
		app:refresh()
	elseif action == "scene" then
		-- What is chosen is on the page that goes away, or in a bar the player has none of.
		local isTaking = state.isTaking
		choose(app, state, nil, state.part)
		state.isTaking = isTaking
		preview.show(app, state.preview, message.value --[[@as string]])
		readPage(app, state.layouts, state.written, state.preview.page.kind)
		app:refresh()
	elseif action == "boxes" then
		state.isBare = not state.isBare
		app:refresh()
	elseif action == "scroll" then
		preview.scroll(app, state.preview, message.by --[[@as number]])
		app:refresh()
	elseif action == "resetPage" then
		remember(app, state)
		resetPage(app, state, state.preview.page.kind)
		choose(app, state, nil)
		app:refresh()
	elseif action == "style" then
		remember(app, state, message.key --[[@as string]])
		app:act(message.message --[[@as beat.AnyMessage]])
		app:refresh()
	elseif action == "color" or action == "font" or action == "backdrop" then
		remember(app, state)
		if action == "backdrop" then
			app:act({ type = "picturePick" })
			return true
		end
		app:act(action == "font" and { type = "open", overlay = "theme_font" } or { type = "open", overlay = "accent_picker", token = message.token, label = message.label })
	elseif action == "part" then
		choose(app, state, nil, message.value --[[@as string]])
		app:refresh()
	elseif action == "page" and chosen ~= nil then
		-- They stay in the order the app has them in.
		local has, name = {}, message.name --[[@as string]] ---@type table<string, true?>, string
		for _, page in ipairs(sidebar.pages(app)) do
			if chosen.pages == nil and page.name ~= "settings" then has[page.name] = true end
		end
		for _, page in ipairs(chosen.pages or {}) do has[page] = true end
		has[name] = message.value == true and true or nil
		local list = {} ---@type string[]
		for _, page in ipairs(sidebar.pages(app)) do
			if has[page.name] then list[#list + 1] = page.name end
		end
		if #list > 0 then arrange(app, state, function() chosen.pages = list end) end
	elseif action == "nudge" then
		local key = message.key --[[@as "x"|"y"]]
		remember(app, state, key)
		local by = message.by --[[@as number]]
		for _, widget in ipairs(selection(state)) do
			local to = math.max(-500, math.min(500, (key == "x" and widget.x or key == "y" and widget.y or 0) + by))
			widget[key] = to ~= 0 and to or nil
		end
		show(app, state)
	elseif action == "all" then
		local area = hereOf(state)
		pick(app, state, barEdit.all(assert(state.layouts[area])), widgets.pageOf(area) ~= nil and "page" or area)
		app:refresh()
	elseif action == "copy" then
		copy(app, selection(state))
	elseif action == "copyAll" then
		copy(app, barEdit.all(assert(state.layouts[hereOf(state)])))
	elseif action == "cut" then
		local some = selection(state)
		if copy(app, some) then remove(app, state, some) end
	elseif action == "paste" then
		paste(app, state)
	elseif action == "taking" then
		if message.part ~= nil then choose(app, state, nil, message.part --[[@as string]]) end
		state.isTaking = message.value == true or nil
		app.services.scroll:reset(OPTIONS_KEY)
		app:refresh()
	elseif action == "takeFrom" then
		takeFrom(app, state, message.id --[[@as string]])
	elseif action == "set" then
		local key = message.key --[[@as string]]
		local area = options.areaOf(state)
		local of = (chosen or area ~= nil and state.layouts[area] or nil) --[[@as table<string, unknown>?]]
		if of == nil or of[key] == message.value then return true end
		remember(app, state, key)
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
		remember(app, state)
		chosen.buttons = list
		show(app, state)
	elseif action == "behind" then
		remember(app, state)
		local layout = assert(state.layouts.playerBar)
		local list, isOn = layout.behind or {}, message.value == true
		for at = #list, 1, -1 do
			if assert(list[at]).widget == "visualizer" then table.remove(list, at) end
		end
		if isOn then list[#list + 1] = { widget = "visualizer" } end
		layout.behind = list
		show(app, state)
	elseif action == "add" then
		local kind = assert(kindsOf(app, state)[message.kind --[[@as number]]])
		if kind.make.widget == "picture" then
			state.waiting, state.imageFor = nil, nil
			app:act({ type = "picturePick", target = "bar" })
		else
			add(app, state, barEdit.copy(kind.make))
		end
	elseif action == "image" then
		state.imageFor = { name = message.name --[[@as string]], key = message.key --[[@as "file"|"pressed"]] }
		app:act({ type = "picturePick", target = "bar" })
	elseif action == "imageSet" then
		remember(app, state, message.name --[[@as string]] .. tostring(message.key))
		local own = barEdit.copy(app.services.appearance.file?.images?.[message.name --[[@as string]]]) --[[@as table<string, unknown>?]]
		if own ~= nil and message.key ~= nil then own[message.key --[[@as string]]] = message.value else own = nil end
		app:act({ type = "skinImage", name = message.name --[[@as string]], value = own --[[@as beat.SkinImage?]] })
		app:refresh()
	elseif action == "picture" and state.imageFor ~= nil then
		local wanted = state.imageFor
		state.imageFor = nil
		remember(app, state)
		local own = barEdit.copy(app.services.appearance.file?.images?.[wanted.name]) or { file = "" } --[[@as beat.SkinImage]]
		own[wanted.key] = message.name --[[@as string]]
		app:act({ type = "skinImage", name = wanted.name, value = own })
		app:refresh()
	elseif action == "picture" then
		local slot = state.waiting
		state.waiting = nil
		if slot == nil and chosen ~= nil and chosen.widget == "picture" then
			remember(app, state)
			chosen.file = message.name --[[@as string]]
			show(app, state)
			return true
		end
		local made = { widget = "picture", file = message.name --[[@as string]] } ---@type beat.Widget
		-- What was undone while it was picked can have taken the place with it.
		if slot ~= nil and areaOf(state, slot.list) ~= nil then put(app, state, made, slot) else add(app, state, made) end
	elseif action == "pick" then
		state.waiting, state.imageFor = nil, nil
		app:act({ type = "picturePick", target = "bar" })
	elseif action == "typed" and chosen ~= nil then
		local value = message.value --[[@as string]]
		state.draft = value
		if widgets.canShow(value) then
			remember(app, state, "show")
			chosen.show = value
			show(app, state)
		end
		app:refresh()
	elseif action == "own" and chosen ~= nil then
		remember(app, state)
		chosen.show = "{artist} - {title}"
		state.draft = nil
		app:focusField(options.FIELD, #chosen.show)
		show(app, state)
	elseif action == "remove" then
		remove(app, state, selection(state))
	elseif action == "wrap" then
		local some = selection(state)
		if some[1] == nil then return true end
		remember(app, state)
		choose(app, state, barEdit.wrap(state.layouts, some[1], some))
		show(app, state)
	elseif action == "unwrap" and chosen ~= nil then
		remember(app, state)
		barEdit.unwrap(state.layouts, chosen)
		choose(app, state, nil)
		show(app, state)
	elseif action == "outer" and chosen ~= nil then
		local _, _, parent = barEdit.find(state.layouts, chosen)
		if parent ~= nil then choose(app, state, parent) end
		app:refresh()
	elseif action == "undo" or action == "redo" then
		local from, into = state.steps, state.undone
		if action == "redo" then from, into = into, from end
		local now = app.services.appearance:snapshot()
		local last = table.remove(from)
		-- One where nothing came of it is no step.
		while last ~= nil and last == now do last = table.remove(from) end
		if last ~= nil and now ~= nil then
			into[#into + 1] = now
			goTo(app, state, last)
		end
	elseif action == "reset" then
		remember(app, state)
		for _, area in ipairs(widgets.ORDER) do
			local layout = barEdit.copy(widgets.AREAS[area].default)
			for _, group in ipairs(widgets.AREAS[area].groups) do layout[group] = layout[group] or {} end
			state.layouts[area] = layout
		end
		for kind in pairs(barEdit.copy(app.services.appearance.file?.pages or {})) do resetPage(app, state, kind) end
		choose(app, state, nil)
		show(app, state)
	elseif action == "cancel" then
		if #state.steps > 0 or #state.undone > 0 then app.services.appearance:restore(state.original) end
		app:close(overlay)
	end
	return true
end

--- What the keys do: arrows move the slider that was moved last, or what is chosen a pixel, and the rest is what they are everywhere.
---@param _app beat.App
---@param overlay beat.OverlayInstance<beat.SkinEditorState>
---@param key string
---@param modifiers winit.KeyModifiers?
---@return beat.AnyMessage?
function skinEditor.key(_app, overlay, key, modifiers)
	key = key:lower()
	if modifiers?.ctrl or modifiers?.super then
		-- What opens it from anywhere closes it as well.
		if key == "s" and modifiers?.shift then return DONE end
		if key == "z" then return edit(modifiers?.shift and "redo" or "undo") end
		if key == "a" then return ALL elseif key == "c" then return COPY elseif key == "x" then return CUT elseif key == "v" then return PASTE end
		return key == "y" and edit("redo") or nil
	end
	local state, by = overlay.state, modifiers?.shift and 10 or 1
	local isArrow = key == "left" or key == "right" or key == "up" or key == "down"
	local step = isArrow and state.slider ~= nil and state.sliders[state.slider] or nil
	if step ~= nil then return step((key == "left" or key == "down") and -by or by) or KEEP end
	if key == "h" then return BOXES end
	-- They are not for the song while something is arranged.
	if state.chosen == nil and state.picked == nil then return isArrow and KEEP or nil end
	if key == "delete" or key == "backspace" then return edit("remove") end
	if key == "left" or key == "right" then return edit("nudge", { key = "x", by = key == "left" and -by or by }) end
	if key == "up" or key == "down" then return edit("nudge", { key = "y", by = key == "up" and -by or by }) end
	return nil
end

---@param theme beat.Theme
---@param style wonderland.StyleBuilder
---@return wonderland.StyleBuilder
local function plain(theme, style)
	return theme:image("sidebar") ~= nil and style:bg(theme:color("sidebar")) or theme:fill(style, "sidebar")
end

---@param theme beat.Theme
---@param width number
---@param height number
---@return wonderland.StyleBuilder
local function panelStyle(theme, width, height)
	-- Without the picture of the sidebar, which is made for a sidebar.
	return plain(theme, sty():column():w(width):h(height))
end

-- What is at the end of it, and how wide each is at least.
---@type { label: string, message: beat.AnyMessage, width: number }[]
local BUTTONS = {
	{ label = "Hide boxes", message = BOXES, width = 96 }, { label = "Undo", message = UNDO, width = 62 }, { label = "Redo", message = REDO, width = 62 },
	{ label = "Reset layout", message = RESET, width = 108 }, { label = "Cancel", message = CANCEL, width = 78 }, { label = "Done", message = DONE, width = 74 }
}

--- The line along the top: what is edited, going back and forth, and leaving.
---@param app beat.App
---@param ctx beat.ui.Context
---@param state beat.SkinEditorState
---@param width number
---@param height number
---@param scenes number # How wide the choice of pages is
---@param picker wonderland.Element
---@param tall number
---@return wonderland.Element
local function menuBar(app, ctx, state, width, height, scenes, picker, tall)
	local theme = app.services.appearance.theme
	local pad, gap, high = theme:px(14), theme:px(6), theme:px(32)
	local used = 0
	local buttons = {} ---@type wonderland.Element[]
	---@param label string
	---@param message beat.AnyMessage
	---@param size number
	---@param variant "primary"|"quiet"|nil
	local function button(label, message, size, variant)
		local wide = ui.buttonWidth(ctx, label, false, theme:px(size))
		used = used + wide + gap
		buttons[#buttons + 1] = ui.button(ctx, { label = label, onClick = message, height = high, width = wide, variant = variant, key = "skinEditor." .. label })
	end
	used = scenes + gap
	buttons[1] = div():style(sty():w(scenes):h(tall)):children(picker)
	for _, each in ipairs(BUTTONS) do
		local message = each.message
		local isQuiet = message == UNDO and #state.steps == 0 or message == REDO and #state.undone == 0
		button(message == BOXES and state.isBare and "Show boxes" or each.label, message, each.width, message == DONE and "primary" or isQuiet and "quiet" or nil)
	end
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
	local box = div():style(plain(theme, sty():row():w(width):h(height)))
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
	local gap, close, high = theme:px(12), theme:px(5), theme:px(32)
	local half = math.floor((width - theme:px(6)) / 2)
	---@param label string
	---@param message beat.AnyMessage
	---@param own number
	local function button(label, message, own)
		return ui.button(ctx, { label = label, onClick = message, height = high, width = own, key = "skinEditor." .. label })
	end
	---@param label string
	---@param message beat.AnyMessage
	---@param other string
	---@param otherMessage beat.AnyMessage
	local function two(label, message, other, otherMessage)
		kit.list[#kit.list + 1] = { height = high, element = div():style(sty():row():w(width):h(high):gap(theme:px(6))):children(button(label, message, half), button(other, otherMessage, half)) }
	end
	local taken = state.isTaking and options.areaOf(state) or nil
	if taken ~= nil then
		kit.list[1] = { height = high, element = button("Back", NOT_TAKING, width) }
		options.taking(kit, taken)
	elseif state.picked ~= nil then
		two("Copy", COPY, "Cut", CUT)
		two("Remove", REMOVE, "Put in a box", WRAP)
	elseif chosen ~= nil then
		kit.list[1] = { height = high, element = div():style(sty():row():w(width):h(high):gap(theme:px(6))):children(
			button("Remove", REMOVE, half),
			chosen.items ~= nil and button("Take box away", UNWRAP, half) or button("Put in a box", WRAP, half)
		) }
		local _, _, parent = barEdit.find(state.layouts, chosen)
		two("Copy", COPY, "Paste after it", PASTE)
		if parent ~= nil then kit.list[#kit.list + 1] = { height = high, element = button("Select the box it is in", OUTER, width) } end
	elseif state.part ~= "skin" then
		kit.list[1] = { height = high, element = button("Whole skin", WHOLE, width) }
	end
	if taken == nil then options.fill(kit) else state.sliders = {} end
	-- Lines that open something are a list, and the rest stand apart.
	local height, elements = 0, {} ---@type number, wonderland.Element[]
	for at, option in ipairs(kit.list) do
		if at > 1 then
			local between = option.isLine and assert(kit.list[at - 1]).isLine and close or gap
			elements[#elements + 1] = div():style(sty():w(width):h(between))
			height = height + between
		end
		elements[#elements + 1] = option.element
		height = height + option.height
	end
	return div():style(sty():column():w(width):h(height)):children(elements), height
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.SkinEditorState>
---@param window wonderland.RenderWindow
function skinEditor.view(app, overlay, window)
	local state, theme, ctx = overlay.state, app.services.appearance.theme, app:ui(window)
	local width, height = window.width, window.height
	-- The pages are along the top, in as many lines as there is room for them in beside the buttons.
	local pages = {} ---@type beat.components.SkinEditorChoice[]
	for at, page in ipairs(preview.pages(app)) do
		pages[at] = { label = page.label, message = edit("scene", { value = page.kind }), selected = state.preview.page.kind == page.kind }
	end
	local taken = theme:px(14) * 2 + theme:px(6)
	for _, each in ipairs(BUTTONS) do taken += ui.buttonWidth(ctx, each.label, false, theme:px(each.width)) + theme:px(6) end
	local scenes = math.max(theme:px(120), math.min(#pages * theme:px(78), width - taken - theme:px(170)))
	local picker, pickerHeight = options.choices(app, pages, scenes)
	local top = math.max(theme:px(52), pickerHeight + theme:px(12))
	local isSmall = width < theme:px(1100)
	local leftWidth, rightWidth = theme:px(isSmall and 176 or 212), theme:px(isSmall and 232 or 288)
	local tall, pad, line = height - top, theme:px(14), theme:stroke("panels")

	-- The app is as large as fits between them.
	local margin = theme:px(20)
	local roomWidth, roomHeight = width - leftWidth - rightWidth - margin * 2, tall - margin * 2
	local factor = math.max(0.2, math.min(1, roomWidth / width, roomHeight / height))
	local ownWidth, ownHeight = math.floor(width * factor), math.floor(height * factor)
	local atX = leftWidth + margin + math.floor((roomWidth - ownWidth) / 2)
	local atY = top + margin + math.floor((roomHeight - ownHeight) / 2)
	-- What is held is drawn where it would be, and everything else as it would be then. Where it would go is still told by
	-- where things are now, or it would move away from under the pointer.
	local held = state.drag
	local trial = state.trial ---@type beat.SkinEditorTrial?
	local isTwice = held ~= nil and held.isNew and isSearch(held.widget) and hasSearch(state)
	if held == nil or isTwice or held.slot == nil and (held.isNew or not held.isOff) then
		trial = nil
	else
		local slot = not held.isOff and held.slot or nil
		local list, index ---@type beat.Widget[]?, number?
		if slot ~= nil then list, index = slot.list, slot.index end
		if trial == nil or trial.widget ~= held.widget or trial.list ~= list or trial.index ~= index then
			local tried, shown = barEdit.tried(state.layouts, held.group or { held.widget }, slot)
			trial = { widget = held.widget, list = list, index = index, layouts = tried, shown = shown }
		end
	end
	state.trial = trial
	local tried, shown ---@type beat.SkinLayouts?, table<beat.Widget, true?>?
	if trial ~= nil then tried, shown = trial.layouts, trial.shown end
	local scene, areas, spots, drawn = preview.view(app, state.preview, window, ownWidth, ownHeight, factor, state.layouts, tried)
	state.areas, state.spots, state.sceneX, state.sceneY = areas, spots, atX, atY

	-- What is around each, what is chosen, and where the one that is dragged would go.
	local soft, strong, danger = theme:color("accent", 0.4), theme:color("accent"), theme:color("danger")
	local thin = math.max(1, theme:px(1))
	local isPlaying = app.services.playback.player:isPlaying()
	local has = state.picked ~= nil and setOf(state.picked) or nil
	---@param canvas wonderland.Canvas
	local function draw(canvas)
		---@param spot { x: number, y: number, width: number, height: number }
		---@param colour string
		---@param thick number
		---@param out number
		local function around(spot, colour, thick, out)
			local x, y = math.max(0, spot.x - out), math.max(0, spot.y - out)
			local w, h = math.min(ownWidth, spot.x + spot.width + out) - x, math.min(ownHeight, spot.y + spot.height + out) - y
			canvas:rect(x, y, w, thick, colour, 0)
			canvas:rect(x, y + h - thick, w, thick, colour, 0)
			canvas:rect(x, y + thick, thick, h - thick * 2, colour, 0)
			canvas:rect(x + w - thick, y + thick, thick, h - thick * 2, colour, 0)
		end
		local drag = state.drag
		if state.isBare and drag == nil then return end
		if not isPlaying then
			for _, spot in ipairs(drawn) do
				if spot.widget?.widget == "visualizer" then toolbox.levels(canvas, spot.x, spot.y, spot.width, spot.height, soft) end
			end
		end
		for _, area in ipairs(areas) do
			if drag == nil and state.chosen == nil and has == nil and (state.part == area.name or state.part == "page" and widgets.pageOf(area.name) ~= nil) then around(area, strong, thin * 2, 0) end
		end
		for _, spot in ipairs(drawn) do
			local widget = spot.widget
			if widget ~= nil then
				if drag ~= nil then
					if shown?.[widget] then around(spot, strong, thin * 2, 2) end
				elseif widget == state.chosen or has?.[widget] then
					around(spot, strong, thin * 2, 2)
				elseif widget == state.over then
					around(spot, strong, thin, 2)
				elseif widget.items == nil or widget.fill ~= nil then
					around(spot, soft, thin, 2)
				end
			end
		end
		local box = state.box
		if box ~= nil then
			local x, y = math.max(0, box.left), math.max(0, box.top)
			canvas:rect(x, y, math.max(0, math.min(ownWidth, box.right) - x), math.max(0, math.min(ownHeight, box.bottom) - y), theme:color("accent", 0.14), 0)
			around({ x = box.left, y = box.top, width = box.right - box.left, height = box.bottom - box.top }, strong, thin, 0)
		end
	end

	---@param x number # In the small window
	---@param y number
	---@param spare number
	---@return beat.components.SkinArea?
	local function areaAt(x, y, spare)
		local found, least = nil, math.huge ---@type beat.components.SkinArea?, number
		for _, area in ipairs(areas) do
			local away = math.max(area.x - x, x - area.x - area.width, area.y - y, y - area.y - area.height)
			if away <= spare and away < least then found, least = area, away end
		end
		return found
	end

	-- What is over the app is told in its own places. While something is held the layer is over everything.
	local isHeld = state.press ~= nil
	local layerX, layerY = isHeld and 0 or leftWidth, isHeld and 0 or top
	---@param x number
	---@param y number
	---@param _width number
	---@param _height number
	---@param modifiers winit.KeyModifiers?
	local function down(x, y, _width, _height, modifiers)
		local sceneX, sceneY = x + layerX - atX, y + layerY - atY
		local isInside = sceneX >= 0 and sceneY >= 0 and sceneX <= ownWidth and sceneY <= ownHeight
		local area = areaAt(sceneX, sceneY, 0)
		local page = "page:" .. state.preview.page.kind
		return edit("down", {
			x = sceneX, y = sceneY,
			widget = barEdit.widgetAt(spots, sceneX, sceneY), isMore = modifiers?.shift == true or modifiers?.ctrl == true or modifiers?.super == true,
			area = area ~= nil and area.name or isInside and page or nil,
			part = area ~= nil and (widgets.pageOf(area.name) ~= nil and "page" or area.name) or isInside and "page" or "skin"
		})
	end
	local function move(x, y)
		local sceneX, sceneY = x + layerX - atX, y + layerY - atY
		local press, drag = state.press, state.drag
		if press ~= nil and app.layoutPlugin ~= nil and app.layoutPlugin:pointer(window)?.pressed == false then
			-- It was let go of outside of the window.
			state.press, state.drag, state.box = nil, nil, nil
			return edit("moved")
		end
		if press ~= nil and press.isBox then
			local fromX, fromY = assert(press.x), assert(press.y)
			if press.area == nil or state.box == nil and math.abs(sceneX - fromX) + math.abs(sceneY - fromY) <= theme:px(SLOP) then return nil end
			local box = { left = math.min(fromX, sceneX), top = math.min(fromY, sceneY), right = math.max(fromX, sceneX), bottom = math.max(fromY, sceneY) }
			local inside = barEdit.within(spots, press.area, box.left, box.top, box.right, box.bottom)
			for _, widget in ipairs(press.before or {}) do inside[widget] = true end
			pick(app, state, barEdit.picked(state.layouts, inside), widgets.pageOf(press.area) ~= nil and "page" or press.area)
			state.box = box
			return edit("moved")
		end
		if drag == nil and press ~= nil and (press.widget ~= nil or press.kind ~= nil) then
			if press.x == nil or press.y == nil then press.x, press.y = sceneX, sceneY end
			if math.abs(sceneX - assert(press.x)) + math.abs(sceneY - assert(press.y)) > theme:px(SLOP) then
				local widget = press.widget or barEdit.copy(assert(kindsOf(app, state)[press.kind]).make)
				local group = press.widget ~= nil and state.picked or nil
				-- Where all of them fit is where a box with them does.
				if group ~= nil then widget = { widget = "stack", items = group } end
				drag = { widget = widget, group = group, isNew = press.widget == nil, x = sceneX, y = sceneY, isOff = false }
				state.drag = drag
			end
		end
		if drag ~= nil then
			drag.x, drag.y = sceneX, sceneY
			local area = areaAt(sceneX, sceneY, theme:px(20))
			drag.isOff = area == nil
			-- Only what is in the part under it is near.
			local near = {} ---@type beat.BarSpot[]
			for _, spot in ipairs(spots) do
				if area ~= nil and spot.area == area.name then near[#near + 1] = spot end
			end
			drag.slot = barEdit.slotAt(near, sceneX, sceneY, drag.widget)
			return edit("moved")
		end
		local over = barEdit.widgetAt(spots, sceneX, sceneY)
		if over == state.over then return nil end
		state.over = over
		return edit("moved")
	end
	local layer = div():style(sty():w(isHeld and width or width - leftWidth - rightWidth):h(isHeld and height or tall):offset(layerX, layerY):z(isHeld and 360 or 310))
		:blockPointer():scroll(0):onScroll(|by| -> edit("scroll", { by = by })):onMouseDown(down):onMouseMove(move):onMouseUp(function() return state.press ~= nil and UP or nil end)

	local cards, cardsHeight = toolbox.view(app, ctx, leftWidth - line - pad * 2, kindsOf(app, state))
	local changing, changingHeight = changes(app, ctx, state, rightWidth - line - pad * 2)
	local drag = state.drag
	local hint ---@type string?
	local isBad = false
	if drag ~= nil then
		isBad = drag.isOff and not drag.isNew
		if drag.isOff then
			hint = drag.isNew and "Drop it on the page, the sidebar or one of the bars" or "Let go to remove it"
		else
			local isThere = false
			for _, spot in ipairs(drawn) do isThere = isThere or spot.widget ~= nil and shown?.[spot.widget] == true end
			hint = isTwice and "There is a search box already" or drag.slot == nil and "It doesn't fit there" or isThere and "Let go to put it there" or "There is no room to show it there"
		end
	elseif state.chosen == nil and state.picked == nil and state.part == "skin" then
		hint = "Click anything to change it, or drag widgets in from the left. Hold Shift to choose several"
	end
	local title = state.picked ~= nil and countOf(#state.picked) or state.chosen ~= nil and barEdit.name(state.chosen) or state.part == "skin" and "Skin" or assert(options.PARTS[state.part]).label
	local root = div():style(sty():fill():bg(theme:color("bg")):fg(theme:color("text")):font(theme.fontFamily)):children(
		div():style(sty():w(width - leftWidth - rightWidth):h(tall):offset(leftWidth, top):bg(theme:color("text", 0.05))),
		div():style(sty():w(ownWidth + thin * 2):h(ownHeight + thin * 2):offset(atX - thin, atY - thin):bg(theme:color("text", 0.2))),
		div():style(sty():w(ownWidth):h(ownHeight):offset(atX, atY)):clip():children(scene),
		div():style(sty():w(ownWidth):h(ownHeight):offset(atX, atY):z(300)):canvas(draw),
		layer,
		div():style(sty():w(width):h(top):offset(0, 0):z(320)):children(menuBar(app, ctx, state, width, top, scenes, picker, pickerHeight)),
		div():style(sty():w(leftWidth):h(tall):offset(0, top):z(320)):children(side(app, TOOLBOX_KEY, "Widgets", cards, cardsHeight, leftWidth, tall, true)),
		div():style(sty():w(rightWidth):h(tall):offset(width - rightWidth, top):z(320)):children(side(app, OPTIONS_KEY, title, changing, changingHeight, rightWidth, tall, false))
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
		-- Under the app where there is room for it, and over its lower end where there isn't. As many lines as its font needs
		-- between the two sides.
		local ink = isBad and "#ffffff" or theme:color("text")
		local words = theme:s():text(theme:type("sm")):weight("semibold"):fg(ink)
		local lines = measure.wrap(app, hint, words, theme:type("sm"), roomWidth - theme:px(20), 4)
		local across, line = 0, math.ceil(theme:type("sm") * 1.4)
		for _, said in ipairs(lines) do across = math.max(across, math.ceil(measure.width(app, said, words) or measure.estimate(said, theme:type("sm"), 0.6)) + 1) end
		local own, deep = across + theme:px(20), #lines * line + theme:px(10)
		local under = atY + ownHeight + theme:px(12)
		local y = under + deep <= height and under or height - deep - theme:px(4)
		local box = div():style(sty():column():w(own):h(deep):pad(theme:px(5), theme:px(10), theme:px(5), theme:px(10)):align("center"):radius(theme:radius(#lines > 1 and "md" or "full", "controls"))
			:bg(isBad and danger or theme:color("elevated")):offset(math.floor(atX + (ownWidth - own) / 2), math.floor(y)):z(305))
		for _, said in ipairs(lines) do box:children(div():style(sty():row():h(line):align("center")):children(text(said):style(words))) end
		root:children(box)
	end
	-- Its name, where it is not to be seen itself.
	if drag ~= nil and (trial == nil or drag.isOff) then
		tag(drag.group ~= nil and countOf(#drag.group) or barEdit.name(drag.widget), atX + drag.x + theme:px(14), atY + drag.y + theme:px(10), false, isBad and danger or strong, isBad and "#ffffff" or theme.accentInk, 370)
	end
	return root
end

return skinEditor
