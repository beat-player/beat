-- The equalizer: the shape the bands make, drawn as one response curve whose points are the bands
-- themselves and are dragged up and down, the presets as chips under it, and the preamp and an
-- imported profile at the foot. On a phone it is a sheet at the bottom of the screen, within reach
-- of a thumb; on a desktop a dialog. Which presets exist, what they hold, what the preamp and a profile mean and
-- what changing one does is the equalizer service's; this file draws them and sends what was
-- clicked.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local metrics = require("beat.app.components.helpers.metrics")
local dialog = require("beat.app.components.dialog")
local slider = require("beat.app.components.slider")
local popup = require("beat.app.components.popup")
local styleCache = require("beat.app.components.helpers.styles")
local platform = require("beat.platform")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

-- What moving one band asks for, one handler per band rather than one per point per frame. A slider
-- that runs down has its least value at the top, where a band has its most, so the two are negated.
---@type table<number, fun(value: number): table>
local gainHandlers = {}

---@param band number
---@return fun(value: number): table
local function gainHandler(band)
	local handler = gainHandlers[band]
	if handler == nil then
		handler = value -> { type = "equalizerGain", band = band, value = -value }
		gainHandlers[band] = handler
	end
	return handler
end

-- The preamp fader lands on half-decibel steps: it is a level correction, not a band's shape, and
-- a value read back as "+3.5 dB" is what someone will compare against their headphones' spec.
---@param value number?
local function preampHandler(value)
	return { type = "equalizerPreamp", value = math.floor((value or 0) * 2 + 0.5) / 2 }
end

---@class beat.EqualizerOverlayState: beat.OverlayState
---@field importOpen boolean # Whether the two import choices are showing under the button

--- A dialog rather than a menu: the action messages the preset chips and faders send are the
--- equalizer service's to answer, so the panel must stay open while they pass through it.
---@class beat.EqualizerOverlay: beat.OverlaySurface
local equalizer = { leaves = true }

-- The motion key the import menu unfolds from. One menu is on the screen at a time, so the clock
-- key is a constant rather than one per opening.
local IMPORT_KEY = "equalizerImport"

-- The panel's fixed messages: the same tables every frame the panel is drawn, rather than new ones
-- for each press it could send.
local NEW_PRESET = { type = "newEqualizerPreset" }
local POWER = { type = "equalizerPower" }
local TOGGLE_IMPORT = { type = "toggleEqualizerImport" }
local CLEAR_PROFILE = { type = "equalizerClearProfile" }
---@type beat.ImportEqualizerProfileMessage
local IMPORT_FILE = { type = "equalizerImportFile" }
---@type beat.ClipboardEqualizerProfileMessage
local IMPORT_PASTE = { type = "equalizerPasteProfile" }
local KEEP = { type = "keep" }

--- One choice in the import menu: a glyph, its label, and the message it sends.
---@class beat.EqualizerImportEntry
---@field icon string
---@field label string
---@field action beat.Message

---@type beat.EqualizerImportEntry[]
local IMPORT_ENTRIES = platform.android and {
	{ icon = "edit", label = "Paste from clipboard", action = IMPORT_PASTE }
} or {
	{ icon = "folder", label = "Choose file…", action = IMPORT_FILE },
	{ icon = "edit", label = "Paste from clipboard", action = IMPORT_PASTE }
}

---@return beat.EqualizerOverlayState
function equalizer.new()
	return { importOpen = false }
end

---@param app beat.App
---@param _overlay beat.OverlayInstance
function equalizer.close(app, _overlay)
	app:focusField(nil)
end

--- The button that opened the panel closes it rather than opening a second one. Preset actions
--- are messages the equalizer service answers; the panel does not know what they mean. The import
--- choices are this panel's own: the paste trigger reads the clipboard here, because the service
--- never sees the app's clipboard.
---@param app beat.App
---@param overlay beat.OverlayInstance<beat.EqualizerOverlayState>
---@param message beat.AnyMessage
function equalizer.update(app, overlay, message)
	local state = overlay.state

	if message.type == "toggleEqualizer" then
		app:close(overlay)
		return true
	end

	if message.type == "toggleEqualizerImport" then
		state.importOpen = not state.importOpen
		if state.importOpen then popup.open(app, IMPORT_KEY) end
		app:refresh()
		return true
	end

	if message.type == "equalizerPasteProfile" then
		local clipboard = app.clipboard
		local copied = clipboard ~= nil and clipboard:getText() or ""
		state.importOpen = false
		-- Queued through the app rather than called on the service: the equalizer's message is the
		-- same one a paste from a file picker's text would send, so the two arrive by one road.
		app:act({ type = "equalizerImportText", text = copied })
		app:refresh()
		return true
	end

	-- A profile arriving or leaving closes the choices, and the service answers the message below.
	if message.type == "equalizerImportFile" or message.type == "equalizerClearProfile" then
		if state.importOpen then
			state.importOpen = false
			app:refresh()
		end
		return false
	end

	-- Any other press inside the panel -- a preset, a fader, the backdrop -- puts the choices away
	-- before it does what it was for. `keep` is a press on the panel's own surface, which does
	-- nothing and so closes nothing.
	if state.importOpen and message.type ~= "keep" then
		state.importOpen = false
		app:refresh()
	end
	return false
end

--- The three builders a preset chip is: its resting fill, its hover fill and its label. They depend
--- on whether the chip is the selected shape and on the size it was measured at; the panel rebuilds
--- its chips on every frame, so each set is made once per theme and size.
---@class beat.EqualizerChipStyles
---@field base wonderland.StyleBuilder
---@field hover wonderland.StyleBuilder
---@field label wonderland.StyleBuilder
---@field save wonderland.StyleBuilder

---@param theme beat.Theme
---@param selected boolean
---@param width number
---@param height number
---@return beat.EqualizerChipStyles
local function chipStyles(theme, selected, width, height)
	local byHeight = styleCache.of(theme, selected and "equalizerChipOn" or "equalizerChipOff", width)
	local record = byHeight[height] --[[@as beat.EqualizerChipStyles?]]
	if record ~= nil then return record end

	local radius = theme:radius("full", "controls")
	local border = selected and theme:color("accent", 0.7) or theme:color("border")
	record = {
		base = sty()
			:row():w(width):h(height):gap(theme:px(4)):align("center"):justify("center"):radius(radius)
			:bg(selected and theme:color("accent", 0.14) or theme:color("surface")):border(theme:stroke("controls"), border),
		hover = sty()
			:row():w(width):h(height):gap(theme:px(4)):align("center"):justify("center"):radius(radius)
			:bg(selected and theme:color("accent", 0.18) or theme:color("hover")):border(theme:stroke("controls"), border),
		label = theme:s()
			:text(theme:type("sm")):weight("semibold"):fg(selected and theme:color("accent") or theme:color("text")):ellipsis(),
		save = theme:s():text(theme:type("sm")):weight("semibold"):fg(theme:color("muted"))
	}
	byHeight[height] = record
	return record
end

-- A chip's press is the same message for the life of its preset, and a custom chip's double press
-- opens the dialog that names it: both are made once rather than once per frame.
---@type table<beat.EqualizerPreset, table>
local chipClicks = setmetatable({}, { __mode = "k" })
---@type table<beat.EqualizerPreset, table>
local chipEdits = setmetatable({}, { __mode = "k" })

---@param preset beat.EqualizerPreset
---@return table
local function chipClick(preset)
	local message = chipClicks[preset]
	if message == nil then
		message = { type = "equalizerPreset", id = preset.id }
		chipClicks[preset] = message
	end
	return message
end

---@param preset beat.EqualizerPreset
---@return table
local function chipEdit(preset)
	local message = chipEdits[preset]
	if message == nil then
		message = { type = "editEqualizerPreset", name = preset.id }
		chipEdits[preset] = message
	end
	return message
end

---@param app beat.App
---@param preset beat.EqualizerPreset
---@param width number
---@param height number
local function equalizerChip(app, preset, width, height)
	local theme = app.services.appearance.theme
	local selected = app.services.equalizer:selected() == preset.id
	local styles = chipStyles(theme, selected, width, height)
	local chip = div()
		:style(styles.base):hover(styles.hover):onClick(chipClick(preset)):children(text(preset.name):style(styles.label))
	if preset.custom then chip:onDoubleClick(chipEdit(preset)) end
	return chip
end

-- What the stage's canvas reads when it is drawn: the record is kept for one theme and size and only
-- the values are written again, so a drag makes no closure.
---@class beat.EqualizerStage
---@field values number[] # dB at places evenly across it
---@field gains number[]
---@field limit number # The largest gain either way
---@field bands number
---@field thumb number
---@field grid string
---@field zero string
---@field wash string
---@field line string
---@field dot string
---@field weight number
---@field draw fun(canvas: wonderland.Canvas)

--- The bank's response and a point for each band. Each band has a column of its own,
--- and the curve is stretched to pass over the middle of all of them.
---@param stage beat.EqualizerStage
---@return fun(canvas: wonderland.Canvas)
local function stageDraw(stage)
	return function(canvas)
		local width, height = canvas.width, canvas.height
		local middle = height / 2
		local reach = middle - stage.thumb / 2
		local values, limit, bands = stage.values, stage.limit, stage.bands
		local count = #values

		canvas:rect(0, math.floor(middle - reach / 2), width, 1, stage.grid)
		canvas:rect(0, math.floor(middle + reach / 2), width, 1, stage.grid)
		canvas:rect(0, math.floor(middle), width, 1, stage.zero)
		for band = 1, bands do
			canvas:rect(math.floor((band - 0.5) / bands * width), 0, 1, height, stage.grid)
		end

		if count >= 2 then
			local lastX, lastY = 0, middle - math.max(-1, math.min(1, values[1] / limit)) * reach
			for at = 2, count do
				local x = (at - 1) / (count - 1) * width
				local y = middle - math.max(-1, math.min(1, values[at] / limit)) * reach
				canvas:rect(lastX, math.min(y, middle), x - lastX, math.abs(y - middle), stage.wash)
				canvas:line(lastX, lastY, x, y, stage.weight, stage.line)
				lastX, lastY = x, y
			end
			-- The response is only sampled as far as anyone hears; past it the line runs on level.
			canvas:rect(lastX, math.min(lastY, middle), width - lastX, math.abs(lastY - middle), stage.wash)
			canvas:line(lastX, lastY, width, lastY, stage.weight, stage.line)
		end

		local size = stage.thumb
		for band = 1, bands do
			local x = (band - 0.5) / bands * width
			local y = middle - math.max(-1, math.min(1, (stage.gains[band] or 0) / limit)) * reach
			canvas:rect(math.floor(x - size / 2 + 0.5), math.floor(y - size / 2 + 0.5), size, size, stage.dot, size / 2)
		end
	end
end

---@class beat.EqualizerStageStyles
---@field box wonderland.StyleBuilder
---@field column wonderland.StyleBuilder
---@field thumb wonderland.StyleBuilder
---@field labels wonderland.StyleBuilder
---@field labelsHeight number
---@field label wonderland.StyleBuilder
---@field frequency wonderland.StyleBuilder
---@field gain wonderland.StyleBuilder
---@field stage beat.EqualizerStage

---@param theme beat.Theme
---@param service beat.EqualizerService
---@param content number
---@param height number
---@param thumb number
---@return beat.EqualizerStageStyles
local function stageStyles(theme, service, content, height, thumb)
	local byHeight = styleCache.of(theme, "equalizerStage", content)
	local record = byHeight[height] --[[@as beat.EqualizerStageStyles?]]
	if record ~= nil then return record end

	local bands = #service.frequencies
	local column = math.floor(content / bands)
	local labelsHeight = theme:type("sm") * 2 + theme:px(4)
	---@type beat.EqualizerStage
	local stage = {
		values = {},
		gains = {},
		limit = service.maximum,
		bands = bands,
		thumb = thumb,
		grid = theme:color("text", 0.07),
		zero = theme:color("text", 0.18),
		wash = theme:color("accent", 0.14),
		line = theme:color("accent"),
		dot = theme:color("text"),
		weight = math.max(1.5, theme:px(2)),
		draw = nil --[[@as fun(canvas: wonderland.Canvas)]]
	}
	stage.draw = stageDraw(stage)
	record = {
		box = sty():row():w(content):h(height):radius(theme:radius("md", "fields")):bg(theme:color("bg", 0.6)),
		column = sty():column():w(column):h(height):align("center"),
		thumb = sty():size(thumb, thumb),
		labelsHeight = labelsHeight,
		labels = sty():row():w(content):h(labelsHeight),
		label = sty():column():w(column):h(labelsHeight):align("center"):gap(theme:px(4)),
		frequency = theme:s():text(theme:type("sm")):fg(theme:color("muted")),
		gain = theme:s():text(theme:type("sm")):weight("bold"):fg(theme:color("text")),
		stage = stage
	}
	byHeight[height] = record
	return record
end

-- The dB label a fader shows, by gain in tenths: the same string for the same tenth, so a drag
-- does not format one per frame. The gains and the preamp are clamped to a bounded range.
---@type table<number, string>
local dbLabels = {}

---@param value number
---@return string label
---@return boolean zero
local function dbText(value)
	local tenths = math.floor(value * 10 + 0.5)
	local label = dbLabels[tenths]
	if label == nil then
		label = tenths == 0 and "0 dB" or string.format("%+.1f dB", tenths / 10)
		dbLabels[tenths] = label
	end
	return label, tenths == 0
end

-- The same under a band, where there is room for no more than the number.
---@type table<number, string?>
local gainLabels = {}

---@param value number
---@return string
local function gainText(value)
	local tenths = math.floor(value * 10 + 0.5)
	local label = gainLabels[tenths]
	if label == nil then
		label = tenths == 0 and "0" or (tenths % 10 == 0 or math.abs(tenths) >= 100) and ("%+d"):format(math.floor(tenths / 10 + 0.5)) or ("%+.1f"):format(tenths / 10)
		gainLabels[tenths] = label
	end
	return label
end

--- The preamp's row and its slider's props, kept for one width and height. The value is the one field written on each frame; everything else a slider reads is
--- fixed for that layout.
---@class beat.EqualizerFaderStyles
---@field rowHeight number
---@field thumbSize number
---@field sliderWidth number
---@field trackColour string
---@field fillColour string
---@field thumbColour string
---@field trackHeight number
---@field row wonderland.StyleBuilder
---@field label wonderland.StyleBuilder
---@field value wonderland.StyleBuilder
---@field zeroValue wonderland.StyleBuilder
---@field preamp table?

---@param theme beat.Theme
---@param content number
---@param rowHeight number
---@param thumbSize number
---@return beat.EqualizerFaderStyles
local function faderStyles(theme, content, rowHeight, thumbSize)
	local byHeight = styleCache.of(theme, "equalizerFaders", content)
	local record = byHeight[rowHeight] --[[@as beat.EqualizerFaderStyles?]]
	if record ~= nil and record.thumbSize == thumbSize then return record end

	local labelWidth = theme:px(64)
	local valueWidth = theme:px(64)
	record = {
		rowHeight = rowHeight,
		thumbSize = thumbSize,
		sliderWidth = content - labelWidth - valueWidth - theme:px(12) * 2,
		trackColour = theme:color("text", 0.1),
		fillColour = theme:color("accent"),
		thumbColour = theme:color("text"),
		trackHeight = theme:px(4),
		row = sty():row():w(content):h(rowHeight):gap(theme:px(12)):align("center"),
		label = theme:s():w(labelWidth):text(theme:type("sm")):weight("medium"):fg(theme:color("muted")):ellipsis(),
		value = theme:s():w(valueWidth):text(theme:type("sm")):weight("semibold"):fg(theme:color("text")),
		zeroValue = theme:s():w(valueWidth):text(theme:type("sm")):weight("semibold"):fg(theme:color("faint")),
		preamp = nil
	}
	byHeight[rowHeight] = record
	return record
end

---@param app beat.App
---@param fader beat.EqualizerFaderStyles
---@param opts table # The slider's own props, kept for this fader
---@param label string
---@param valueText string
---@param zero boolean
---@return wonderland.Element
local function faderRow(app, fader, opts, label, valueText, zero)
	return div():style(fader.row):children({
		text(label):style(fader.label),
		slider.view(app, opts),
		text(valueText):style(zero and fader.zeroValue or fader.value)
	})
end

--- The shapes one import choice is drawn with, for its width and height.
---@class beat.EqualizerImportStyles
---@field base wonderland.StyleBuilder
---@field hover wonderland.StyleBuilder
---@field label wonderland.StyleBuilder
---@field row wonderland.StyleBuilder

---@param theme beat.Theme
---@param width number
---@param height number
---@return beat.EqualizerImportStyles
local function importEntryStyles(theme, width, height)
	local byHeight = styleCache.of(theme, "equalizerImportEntry", width)
	local record = byHeight[height] --[[@as beat.EqualizerImportStyles?]]
	if record ~= nil then return record end

	local radius = theme:radius("sm", "fields")
	record = {
		base = sty()
			:row():w(width):h(height):pad(0, theme:px(10), 0, theme:px(10)):gap(theme:px(8)):align("center"):radius(radius)
			:bg(theme:color("elevated")),
		hover = sty()
			:row():w(width):h(height):pad(0, theme:px(10), 0, theme:px(10)):gap(theme:px(8)):align("center"):radius(radius)
			:bg(theme:color("hover")),
		label = theme:s():wrel(1.0):text(theme:type("sm")):weight("medium"):fg(theme:color("text")):ellipsis(),
		row = sty():row():wrel(1.0):h(height):gap(theme:px(8)):align("center")
	}
	byHeight[height] = record
	return record
end

--- A row in the import choices: the same glyph column and hover the app's menus use.
---@param app beat.App
---@param ctx beat.ui.Context
---@param icon string
---@param label string
---@param action beat.Message
---@param width number
---@param height number
---@return wonderland.Element
local function importEntry(app, ctx, icon, label, action, width, height)
	local theme = app.services.appearance.theme
	local styles = importEntryStyles(theme, width, height)
	return div():style(styles.base):hover(styles.hover):onClick(action):children({
		ui.icon(ctx, { name = icon, size = theme:px(16), colour = theme:color("muted") }),
		text(label):style(styles.label)
	})
end

--- The chip the imported profile's name sits in, and the close that drops it. Its builder and the
--- label's width depend only on the room the chip was given.
---@class beat.EqualizerProfileStyles
---@field base wonderland.StyleBuilder
---@field label wonderland.StyleBuilder
---@field closeSize number

---@param theme beat.Theme
---@param width number
---@param height number
---@return beat.EqualizerProfileStyles
local function profileChipStyles(theme, width, height)
	local byHeight = styleCache.of(theme, "equalizerProfileChip", width)
	local record = byHeight[height] --[[@as beat.EqualizerProfileStyles?]]
	if record ~= nil then return record end

	local closeSize = height - theme:px(6)
	local labelWidth = math.max(theme:px(24), width - theme:px(14) - closeSize - theme:px(4))
	record = {
		closeSize = closeSize,
		base = sty()
			:row():w(width):h(height):pad(0, theme:px(4), 0, theme:px(10)):gap(theme:px(4)):align("center")
			:radius(theme:radius("full", "controls")):bg(theme:color("accent", 0.1)):border(theme:stroke("controls"), theme:color("accent", 0.5)),
		label = theme:s():w(labelWidth):text(theme:type("sm")):weight("semibold"):fg(theme:color("accent")):ellipsis()
	}
	byHeight[height] = record
	return record
end

--- The imported profile's name in a chip with the close that drops it, so the panel says what is
--- playing underneath the faders without a second page.
---@param app beat.App
---@param ctx beat.ui.Context
---@param name string
---@param width number
---@param height number
---@return wonderland.Element
local function profileChip(app, ctx, name, width, height)
	local theme = app.services.appearance.theme
	local styles = profileChipStyles(theme, width, height)
	return div():style(styles.base):children({
		text(name):style(styles.label),
		ui.iconButton(ctx, { name = "close", size = styles.closeSize, onClick = CLEAR_PROFILE })
	})
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.EqualizerOverlayState>
---@param window wonderland.RenderWindow
---@return wonderland.Element
function equalizer.view(app, overlay, window)
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local service = app.services.equalizer
	local state = overlay.state
	local sheet = ctx.mobile
	local panel = dialog.new(app, window, 600, true)
	-- On a phone on its side the faders are beside the rest: they can't be scrolled, as they are what a finger moves.
	local isLandscape = metrics.landscape(app, window.width)
	local gutter = theme:px(20)
	local body = isLandscape and panel:part(math.floor((panel.inner - gutter) * 0.54)) or panel
	local content = body.inner
	if not service:isOn() then
		local tall = theme:px(38)
		body:add(ui.button(ctx, { label = "The equalizer is off. Turn it on", onClick = POWER, height = tall, width = content }), tall)
	end

	-- The stage: the curve, and a column over each band that is dragged up and down.
	local stageHeight = theme:px(window.height < theme:px(600) and 120 or (sheet and 220 or 190))
	local thumb = theme:px(sheet and 22 or 16)
	if isLandscape then
		stageHeight = math.max(theme:px(120), math.min(theme:px(260), window.height - (metrics.insets()) - metrics.bottomCover() - theme:px(24 * 2 + 32 + 16 * 2 + 8) - theme:type("sm") * 2 - body.height))
	end
	local kept = stageStyles(theme, service, content, stageHeight, thumb)
	local gains = service:gains()
	kept.stage.values, kept.stage.gains = service:curve(), gains
	local columns, labels = {}, {}
	for band = 1, #service.frequencies do
		local gain = gains[band] or 0
		columns[band] = div():style(kept.column):slider({
			value = -gain,
			min = -service.maximum,
			max = -service.minimum,
			onchange = gainHandler(band)
		}):children(div():style(kept.thumb):thumb())
		labels[band] = div():style(kept.label):children(
			text(service.labels[band] or ""):style(kept.frequency),
			text((gainText(gain))):style(kept.gain)
		)
	end
	body:add(div():style(kept.box):clip():canvas(kept.stage.draw):children(columns), stageHeight)
	body:add(div():style(kept.labels):children(labels), kept.labelsHeight)

	local faderPart = body
	if isLandscape then
		body = panel:part(panel.inner - gutter - content)
		content = body.inner
	end

	-- The presets wrap in rows of equal chips, and the last chip saves the bands as a new one.
	local presets = service:presets()
	local chipHeight = theme:px(isLandscape and 34 or sheet and 38 or 34)
	local chipGap = theme:px(8)
	local perRow = math.max(3, math.min(5, math.floor((content + chipGap) / (theme:px(100) + chipGap))))
	local chipWidth = math.floor((content - chipGap * (perRow - 1)) / perRow)
	local cells = {}
	for at = 1, #presets do cells[at] = equalizerChip(app, presets[at], chipWidth, chipHeight) end
	local saveStyles = chipStyles(theme, false, chipWidth, chipHeight)
	cells[#cells + 1] = div():style(saveStyles.base):hover(saveStyles.hover):onClick(NEW_PRESET):children({
		ui.icon(ctx, { name = "add", size = theme:px(14), colour = theme:color("muted") }),
		text("Save"):style(saveStyles.save)
	})
	local rowCount = math.ceil(#cells / perRow)
	local presetsHeight = rowCount * chipHeight + (rowCount - 1) * chipGap
	local rowSlot = styleCache.of(theme, "equalizerPresets", content)
	if rowSlot.row == nil then rowSlot.row = sty():row():w(content):h(chipHeight):gap(chipGap) end
	if rowSlot[rowCount] == nil then rowSlot[rowCount] = sty():column():w(content):h(presetsHeight):gap(chipGap) end
	local rows = {}
	for row = 1, rowCount do
		local rowChildren = {}
		for column = 1, perRow do rowChildren[column] = cells[(row - 1) * perRow + column] end
		rows[row] = div():style(rowSlot.row --[[@as wonderland.StyleBuilder]]):children(rowChildren)
	end
	body:add(div():style(rowSlot[rowCount] --[[@as wonderland.StyleBuilder]]):children(rows), presetsHeight)

	-- The foot: the preamp, which corrects the level of everything above it, and the profile under
	-- the bands. They share a line where there is room for both.
	local importWidth = theme:px(164)
	local beside = not sheet
	local faderWidth = beside and content - importWidth - theme:px(16) or content
	local rowHeight = theme:px(38)
	local faders = faderStyles(theme, faderWidth, rowHeight, thumb)
	local preampRange = service.preampMaximum - service.preampMinimum
	local preampOpts = faders.preamp
	if preampOpts == nil then
		preampOpts = {
			width = faders.sliderWidth,
			height = rowHeight,
			value = 0,
			min = service.preampMinimum,
			max = service.preampMaximum,
			origin = preampRange ~= 0 and (0 - service.preampMinimum) / preampRange or 0,
			onchange = preampHandler,
			instance = "preamp",
			trackColour = faders.trackColour,
			fillColour = faders.fillColour,
			thumbColour = faders.thumbColour,
			trackHeight = faders.trackHeight,
			thumbSize = thumb
		}
		faders.preamp = preampOpts
	end
	preampOpts.value = service:preamp()
	local preampText, preampZero = dbText(preampOpts.value)
	local preamp = faderRow(app, faders, preampOpts, "Preamp", preampText, preampZero)
	local import = ui.button(ctx, {
		label = "Import profile",
		icon = "folder",
		onClick = TOGGLE_IMPORT,
		height = rowHeight,
		width = importWidth
	})
	local footSlot = styleCache.of(theme, "equalizerFoot", content)
	if footSlot.row == nil then
		footSlot.row = sty():row():w(content):h(rowHeight):gap(theme:px(16)):align("center")
	end
	local footStyle = footSlot.row --[[@as wonderland.StyleBuilder]]
	-- The button stays after an import so another profile can replace it; the chip's close is the way
	-- back.
	local profile = service:profile()
	if beside then
		body:add(div():style(footStyle):children(preamp, import), rowHeight)
		if profile ~= nil then body:add(profileChip(app, ctx, profile.name, content, chipHeight), chipHeight) end
	else
		body:add(preamp, rowHeight)
		local foot = div():style(footStyle):children(import)
		if profile ~= nil then
			foot:children(profileChip(app, ctx, profile.name, content - importWidth - theme:px(16), chipHeight))
		end
		body:add(foot, rowHeight)
	end

	-- The two ways a profile arrives, unfolded under the button that asks for one. A phone has the
	-- clipboard but not a system file dialog in this build, so only the paste is offered there.
	-- The menu gets a box of its own in the panel: the reveal clips the menu to how far it has
	-- come out, and the panel grows to hold it.
	if state.importOpen then
		local entryHeight = theme:px(38)
		local menuPadding = theme:px(6)
		local menuGap = theme:px(2)
		local entryCount = #IMPORT_ENTRIES
		local menuHeight = menuPadding * 2 + entryCount * entryHeight + (entryCount - 1) * menuGap
		local menuRows = {}
		for at = 1, entryCount do
			local entry = IMPORT_ENTRIES[at]
			menuRows[at] = importEntry(app, ctx, entry.icon, entry.label, entry.action, content - menuPadding * 2, entryHeight)
		end
		local menuSlot = styleCache.of(theme, "equalizerMenu", content)
		if menuSlot.menu == nil then
			menuSlot.menu = sty()
				:column():w(content):h(menuHeight):pad(menuPadding - theme:stroke("menus")):gap(menuGap):radius(theme:radius("md", "menus"))
				:bg(theme:color("surface")):border(theme:stroke("menus"), theme:color("border"))
			menuSlot.box = sty():w(content):h(menuHeight)
		end
		local menu = div():style(menuSlot.menu --[[@as wonderland.StyleBuilder]]):onClick(KEEP):children(menuRows)
		body:add(
			div():style(menuSlot.box --[[@as wonderland.StyleBuilder]]):children({
				popup.view(app, {
					key = IMPORT_KEY,
					panel = menu,
					x = 0,
					y = 0,
					width = content,
					height = menuHeight,
					grows = "down"
				})
			}),
			menuHeight
		)
	end

	if isLandscape then panel:beside(faderPart, body) end
	return panel:view({ title = "Equalizer", closable = true, z = 130 })
end

return equalizer
