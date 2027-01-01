-- The one panel every dialog is: a heading, what it is about, and its buttons along the foot. Each
-- part is added with its height and the panel is the sum of them, so nothing can hang out of the
-- bottom, and the spacing, the heading and the buttons are the same wherever the app asks something.
--
--   local body = dialog.new(app, window, 380)
--   body:field({ name = "newTag", ... })
--   body:copy("Each tag is also a smart playlist.")
--   return body:view({ title = "New tag", actions = { dialog.button(app, ctx, "Cancel", DISMISS) } })
local wonderland = require("wonderland")
local ui = require("beat-ui")
local measure = require("beat.app.components.helpers.measure")
local metrics = require("beat.app.components.helpers.metrics")
local platform = require("beat.platform")
local popup = require("beat.app.components.popup")
local scrollBar = require("beat.app.components.helpers.scroll_bar")
local styles = require("beat.app.components.helpers.styles")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@type beat.KeepMessage
local KEEP = { type = "keep" }
local DISMISS = { type = "dismiss" }

local PAD = 24
local GAP = 16
local BUTTON_HEIGHT = 38
local CLOSE_SIZE = 32

-- How many shades the dim behind a dialog comes in through: each is a style that is kept.
local DIM_STEPS = 12

-- How tall one line of copy is, and a field, which `beat-ui.field` draws at this height.
local FIELD_HEIGHT = 38

local dialog = {}

---@class beat.components.DialogProps
---@field title string
---@field actions wonderland.Element[]? # From `dialog.button`, the one that goes ahead last
---@field closable boolean? # Puts a close button beside the heading, for a dialog with nothing to confirm
---@field dismiss beat.Message|false? # What a press beside the panel sends; default closes it, false does nothing
---@field z number? # Above a dialog that opened it; default 124

---@class beat.components.Dialog
---@field app beat.App
---@field window wonderland.RenderWindow
---@field width number
---@field inner number # The room its contents have
---@field sheet boolean # Whether it stands on the bottom edge of a phone
---@field parts wonderland.Element[]
---@field height number # Of the parts and the gaps before them
---@field fields table<string, number> # Where each named field is, from the top of the first part's gap
---@field left number # What the system covers of a sheet at the sides
---@field right number
local Dialog = {}
Dialog.__index = Dialog

-- Which dialog each name was last drawn for, so one that is opened again starts at its top.
---@type table<string, beat.OverlayInstance>
local opened = setmetatable({}, { __mode = "v" })
-- The field the on-screen keyboard is up for, once its dialog was scrolled to it.
---@type string?
local typedIn

---@class beat.components.DialogStyles
---@field header wonderland.StyleBuilder
---@field title wonderland.StyleBuilder
---@field shortTitle wonderland.StyleBuilder # Beside a close button
---@field actions wonderland.StyleBuilder
---@field panels table<number, wonderland.StyleBuilder> # By height
---@field copy wonderland.StyleBuilder
---@field danger wonderland.StyleBuilder

---@param theme beat.Theme
---@param width number
---@param sheet boolean
---@param sides number # What the system covers of it beside what is in it
---@return beat.components.DialogStyles
local function stylesFor(theme, width, sheet, sides)
	local kept = styles.of(theme, sheet and "dialogSheet" or "dialog", width + sides * 65536) --[[@as beat.components.DialogStyles]]
	if kept.panels == nil then
		local inner = width - theme:px(PAD) * 2 - theme:stroke("dialogs") * 2 - sides
		kept.panels = {}
		kept.header = sty():row():w(inner):h(theme:px(CLOSE_SIZE)):align("center"):justify("space-between")
		kept.title = theme:s():w(inner):text(theme:type("lg")):weight("bold"):fg(theme:color("text")):ellipsis()
		kept.shortTitle = theme:s()
			:w(inner - theme:px(CLOSE_SIZE)):text(theme:type("lg")):weight("bold"):fg(theme:color("text")):ellipsis()
		kept.actions = sty():row():w(inner):h(theme:px(BUTTON_HEIGHT)):gap(theme:px(8)):align("center"):justify("end")
		kept.copy = theme:s():w(inner):text(theme:type("sm")):fg(theme:color("muted"))
		kept.danger = theme:s():w(inner):text(theme:type("sm")):fg(theme:color("danger"))
	end
	return kept
end

---@param app beat.App
---@param window wonderland.RenderWindow
---@param wanted number # The width it would like, unscaled; a small window gives it less
---@param sheet boolean? # On a phone, rises from the bottom edge rather than floating
---@return beat.components.Dialog
function dialog.new(app, window, wanted, sheet)
	local ctx = app:ui(window)
	local stands = sheet == true and ctx.mobile
	local width = stands and window.width or ctx:panelWidth(wanted)
	local left, right = 0, 0
	if stands then left, right = metrics.sides() end
	return setmetatable({
		app = app,
		window = window,
		width = width,
		inner = width - ctx.theme:px(PAD) * 2 - ctx:stroke("dialogs") * 2 - left - right,
		left = left,
		right = right,
		sheet = stands,
		parts = {},
		height = 0,
		fields = {}
	}, Dialog)
end

--- A part of the panel that is filled like the panel itself, for one that has two of them beside each other.
---@param width number
---@return beat.components.Dialog
function Dialog:part(width)
	return setmetatable({ app = self.app, window = self.window, width = width, inner = width, left = 0, right = 0, sheet = self.sheet, parts = {}, height = 0, fields = {} }, Dialog)
end

--- Puts two of those beside each other.
---@param one beat.components.Dialog
---@param other beat.components.Dialog
function Dialog:beside(one, other)
	local gap = self.app.services.appearance.theme:px(GAP)
	local height = math.max(one.height, other.height) - gap
	self:add(div():style(sty():row():w(self.inner):h(height):justify("space-between")):children(
		div():style(sty():column():w(one.inner):gap(gap)):children(one.parts),
		div():style(sty():column():w(other.inner):gap(gap)):children(other.parts)
	), height)
end

--- The next thing in the panel, `inner` wide at most.
---@param element wonderland.Element
---@param height number
---@param fields table<string, number>? # The fields in it by name, and how far down each is: the one that is typed in is kept above the on-screen keyboard
function Dialog:add(element, height, fields)
	if fields ~= nil then
		for name, at in pairs(fields) do self.fields[name] = self.height + self.app.services.appearance.theme:px(GAP) + at end
	end
	self.parts[#self.parts + 1] = element
	self.height += height + self.app.services.appearance.theme:px(GAP)
end

--- Words, on as many lines as they need. What a dialog says before it deletes something is the last
--- thing that should end in an ellipsis.
---@param value string
---@param tone "danger"? # Default muted
function Dialog:copy(value, tone)
	local theme = self.app.services.appearance.theme
	local kept = stylesFor(theme, self.width, self.sheet, self.left + self.right)
	local style = tone == "danger" and kept.danger or kept.copy
	local size = theme:type("sm")
	local lines = measure.wrap(self.app, value, style, size, self.inner, 6)
	local lineHeight = math.floor(size * 1.25)
	local block = div():style(sty():column():w(self.inner):h(lineHeight * #lines))
	for at = 1, #lines do
		block:children(div():style(sty():w(self.inner):h(lineHeight)):children(text(assert(lines[at])):style(style)))
	end
	self:add(block, lineHeight * #lines)
end

---@param props beat.ui.FieldProps
function Dialog:field(props)
	self:add(ui.field(self.app:ui(self.window), props), self.app.services.appearance.theme:px(FIELD_HEIGHT), { [props.name] = 0 })
end

--- One of the buttons along the foot, as wide as what it says.
---@param app beat.App
---@param ctx beat.ui.Context
---@param label string
---@param onClick beat.ui.Click
---@param variant "primary"|"secondary"|"quiet"|"danger"?
---@param icon string?
---@return wonderland.Element
function dialog.button(app, ctx, label, onClick, variant, icon)
	local theme = ctx.theme
	local style = theme:s():text(theme:type("sm")):weight("bold")
	local ink = measure.width(app, label, style) or measure.estimate(label, theme:type("sm"), 0.5)
	local width = math.ceil(ink) + theme:px(16) * 2 + (icon ~= nil and theme:px(16 + 6) or 0) + 2
	return ui.button(ctx, {
		label = label,
		onClick = onClick,
		variant = variant or "quiet",
		icon = icon,
		height = theme:px(BUTTON_HEIGHT),
		width = math.max(theme:px(88), width),
		key = "dialog." .. label
	})
end

--- Where the top of a panel in the middle goes while the on-screen keyboard is up: in the middle of
--- what that leaves, or against it, or as far up as shows the field that is typed in.
---@param height number
---@return number
function Dialog:topAbove(height)
	local theme = self.app.services.appearance.theme
	local first = metrics.insets()
	local room = self.window.height - platform.keyboard - first
	if height <= room then return first + math.floor((room - height) / 2) end
	local layout = self.app.layoutPlugin
	local focused = layout ~= nil and layout.getFocusedId ~= nil and layout:getFocusedId(self.window) or nil
	local field = focused ~= nil and self.fields[focused] or nil
	local top = first + room - height
	if field == nil then return top end
	return math.max(top, first + theme:px(GAP) - (theme:px(PAD) + theme:stroke("dialogs") + theme:px(CLOSE_SIZE) + field))
end

---@param props beat.components.DialogProps
---@return wonderland.Element
function Dialog:view(props)
	local theme = self.app.services.appearance.theme
	local ctx = self.app:ui(self.window)
	local sheet = self.sheet
	local kept = stylesFor(theme, self.width, sheet, self.left + self.right)

	local header = div():style(kept.header):children(
		text(props.title):style(props.closable and kept.shortTitle or kept.title)
	)
	if props.closable then
		header:children(ui.iconButton(ctx, { name = "close", size = theme:px(CLOSE_SIZE), onClick = DISMISS }))
	end

	local pad = theme:px(PAD)
	local height = pad * 2 + theme:stroke("dialogs") * 2 + theme:px(CLOSE_SIZE) + self.height
	if props.actions ~= nil then height += theme:px(GAP) + theme:px(BUTTON_HEIGHT) end
	-- One that is taller than the window is scrolled between its heading and its buttons.
	local room = self.window.height - (metrics.insets()) - (sheet and metrics.bottomCover() or platform.keyboard) - theme:px(sheet and 0 or 16)
	local over = height - room
	-- With hardly any left between those, what is typed in is moved into sight with all of the panel instead.
	if over > 0 and self.height - theme:px(GAP) - over >= theme:px(FIELD_HEIGHT + 20) then height = room else over = 0 end
	-- A sheet clears the gesture bar and its lower corners are pushed past the edge it stands on.
	local inset = metrics.bottomCover()
	local radius = theme:radius("xl", "dialogs")
	local under = sheet and inset + radius or 0
	local panelStyle = kept.panels[height + under]
	if panelStyle == nil then
		panelStyle = theme:fill(sty()
			:w(self.width):h(height + under):column():pad(pad, pad + self.right, pad + under, pad + self.left):gap(theme:px(GAP)):radius(radius)
			, "elevated"):border(theme:stroke("dialogs"), theme:color("border"))
			:shadow(0, theme:px(16), theme:px(42), "#00000080")
		kept.panels[height + under] = panelStyle
	end
	local panel = ui.edge(div():style(panelStyle), theme:edge("dialogs")):onClick(KEEP):children(header)
	if over > 0 then
		local name = "dialog:" .. (self.app.drawing?.name or props.title)
		local scroll = self.app.services.scroll
		if self.app.drawing ~= nil and opened[name] ~= self.app.drawing then
			opened[name] = self.app.drawing
			scroll:reset(name)
		end
		scroll:setLimit(name, over)
		-- The field that is typed in is brought into sight once, and then it is whoever scrolls that says.
		local layout = self.app.layoutPlugin
		local focused = platform.keyboard > 0 and layout ~= nil and layout.getFocusedId ~= nil and layout:getFocusedId(self.window) or nil
		local field = focused ~= nil and self.fields[focused] or nil
		local drawing = self.app.drawing
		if field == nil or drawing == nil then
			typedIn = nil
		elseif typedIn ~= focused or opened.typed ~= drawing then
			typedIn, opened.typed = focused, drawing
			local top, seen = field - theme:px(GAP), self.height - theme:px(GAP) - over
			local offset = scroll:offset(name)
			if top < offset or top + theme:px(FIELD_HEIGHT) > offset + seen then
				scroll.offsets[name], scroll.targets[name] = math.max(0, math.min(over, top + theme:px(FIELD_HEIGHT) + theme:px(10) - seen)), nil
			end
		end
		-- The bar is in the margin, so what is scrolled is as wide as it was.
		local box = sty():column():w(self.inner + pad):h(self.height - theme:px(GAP) - over):gap(theme:px(GAP)):pad(0, pad - scrollBar.width(theme, 5), 0, 0)
		panel:children(scrollBar.draw(theme, div():style(scrollBar.style(theme, box, 5, 28)):scroll(math.min(over, scroll:offset(name)))
			:onScroll(|by, to| -> { type = "scroll", key = name, by = by, to = to, max = over })):children(self.parts))
	else
		panel:children(self.parts)
	end
	if props.actions ~= nil then panel:children(div():style(kept.actions):children(props.actions)) end
	if sheet then
		panel = div():style(sty():w(self.width):h(height + inset)):children(panel)
		panel = popup.fold(self.app, panel, self.width, height + inset, "up")
	else
		local shown
		panel, shown = popup.fold(self.app, panel, self.width, height, "middle")
		if platform.keyboard > 0 then
			local left = math.floor((self.window.width - self.width) / 2)
			local top = self:topAbove(height) + math.floor((height - shown) / 2)
			panel = div():style(sty():w(self.width):h(shown):offset(left, top)):children(panel)
		end
	end

	local z = props.z or 124
	local backdrops = styles.of(theme, sheet and "dialogBackdropSheet" or "dialogBackdrop", z)
	local t, leaving = popup.progress(self.app)
	local dim = math.floor(t * DIM_STEPS + 0.5)
	local backdrop = backdrops[dim] --[[@as wonderland.StyleBuilder?]]
	if backdrop == nil then
		backdrop = sty()
			:fill():offset(0, 0):z(z):column():align("center"):justify(sheet and "end" or "center"):bg(theme:color("overlay", dim / DIM_STEPS))
		backdrops[dim] = backdrop
	end
	local element = div():style(assert(backdrop))
	-- One that is leaving is not in the way of the page any more.
	if props.dismiss ~= false and not leaving then element:onClick(props.dismiss or DISMISS) end
	return element:children(panel)
end

return dialog
