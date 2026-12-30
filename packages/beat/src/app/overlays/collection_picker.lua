-- The panel that files one album or track into the listener's collections: a create row leads the
-- list, a row per tag or playlist does the one thing the picker is for, and an empty panel says so
-- and offers the create action instead. It stands on the bottom edge of a phone; a press beside it
-- dismisses it, a press on the panel does not. The tag and playlist pickers say what their rows
-- are and what a press does.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local dialog = require("beat.app.components.dialog")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@class beat.CollectionPickerState: beat.OverlayState
---@field kind "album"|"track"
---@field id number
---@field create table # What the create row and the empty panel's button send

---@class beat.CollectionPickerStyles
---@field rowHeight number
---@field rowPadding number
---@field rowGap number
---@field check number # The square a tag row's trailing check, or the gap where one would be, keeps
---@field badge wonderland.StyleBuilder
---@field createName wonderland.StyleBuilder
---@field tagName wonderland.StyleBuilder # Between a badge and a check
---@field checkBox wonderland.StyleBuilder
---@field playlistName wonderland.StyleBuilder # Beside a track count
---@field count wonderland.StyleBuilder
---@field divider wonderland.StyleBuilder
---@field dividerRow wonderland.StyleBuilder
---@field emptyIcon wonderland.StyleBuilder
---@field emptyTitle wonderland.StyleBuilder
---@field emptyCopy wonderland.StyleBuilder

---@class beat.CollectionPickerSpec
---@field noun string # "tag" or "playlist": the create row, and what the empty panel has none of
---@field icon string # The empty panel's mark
---@field iconColour string # Its colour token
---@field titles table<"album"|"track", string>
---@field emptyCopy table<"album"|"track", string>
---@field create fun(kind: "album"|"track", id: number): table
---@field entries fun(app: beat.App): unknown[]
--- `(app, ctx, state, entries, styles, rows)`: appends a row per entry after the create row and its line.
---@field rows function
---@field update fun(app: beat.App, overlay: beat.OverlayInstance, message: beat.AnyMessage): boolean?

local collectionPicker = {}

-- Built once per theme and panel width, not once per frame: the labels are boxes of their own so a
-- long name ellipsizes before it reaches the check or the count, which is why the width is the key.
---@type table<beat.Theme, table<number, beat.CollectionPickerStyles>>
local stylesByTheme = setmetatable({}, { __mode = "k" })

---@param theme beat.Theme
---@param content number # The panel's inner width, which every box below is cut to
---@return beat.CollectionPickerStyles
local function pickerStyles(theme, content)
	local byContent = stylesByTheme[theme]
	if byContent == nil then
		byContent = {}
		stylesByTheme[theme] = byContent
	end
	local styles = byContent[content]
	if styles == nil then
		local rowPadding = theme:px(10)
		local rowGap = theme:px(8)
		local badgeSize = theme:px(24)
		local check = theme:px(16)
		local inner = content - rowPadding * 2
		-- The count keeps a readable column even in a window narrow enough that a fixed one would
		-- leave the name nothing.
		local countWidth = math.min(theme:px(80), math.max(theme:px(44), math.floor((inner - rowGap) * 0.35)))
		styles = {
			rowHeight = theme:space(44),
			rowPadding = rowPadding,
			rowGap = rowGap,
			check = check,
			badge = sty()
				:size(badgeSize, badgeSize):radius(theme:radius("circle")):bg(theme:color("accent", 0.14)):row()
				:align("center"):justify("center"),
			createName = theme:s()
				:w(math.max(theme:px(1), inner - badgeSize - rowGap)):text(theme:type("base")):weight("semibold")
				:fg(theme:color("text")):ellipsis(),
			tagName = theme:s()
				:w(math.max(theme:px(1), inner - badgeSize - check - rowGap * 2)):text(theme:type("base"))
				:fg(theme:color("text")):ellipsis(),
			checkBox = sty():size(check, check),
			playlistName = theme:s()
				:w(math.max(theme:px(1), inner - rowGap - countWidth)):text(theme:type("base")):fg(theme:color("text"))
				:ellipsis(),
			count = theme:s():w(countWidth):text(theme:type("sm")):fg(theme:color("muted")):align("end"),
			divider = sty():wrel(1.0):h(theme:stroke("dialogs")):bg(theme:color("border")),
			dividerRow = sty():wrel(1.0):h(theme:px(13)):pad(theme:px(6), 0, theme:px(6), 0),
			emptyIcon = sty()
				:size(theme:px(56), theme:px(56)):radius(theme:radius("circle")):bg(theme:color("accent", 0.14)):row()
				:align("center"):justify("center"),
			emptyTitle = theme:s():text(theme:type("base")):weight("bold"):fg(theme:color("text")),
			emptyCopy = theme:s():text(theme:type("sm")):fg(theme:color("muted"))
		}
		byContent[content] = styles
	end
	return styles
end

--- One of the picker's rows: the panel's inner width, its content on one line inside the fill.
---@param ctx beat.ui.Context
---@param styles beat.CollectionPickerStyles
---@param onClick table
---@param justify "start"|"space-between"
---@param children wonderland.Element[]
---@return wonderland.Element
function collectionPicker.row(ctx, styles, onClick, justify, children)
	return ui.listRow(ctx, {
		height = styles.rowHeight,
		padding = styles.rowPadding,
		gap = styles.rowGap,
		justify = justify,
		onClick = onClick,
		children = children
	})
end

---@param spec beat.CollectionPickerSpec
---@return beat.OverlaySurface
function collectionPicker.overlay(spec)
	local createLabel = "New " .. spec.noun
	local emptyTitle = "No " .. spec.noun .. "s yet"

	---@type beat.OverlaySurface
	local surface = { leaves = true, update = spec.update }

	--- The album named, or the track named or else the one playing; nothing opens for an item gone.
	---@param params { kind: "album"|"track"?, id: number? }
	function surface.new(app, params)
		local kind = params.kind == "album" and "album" or "track"
		local library = app.services.library.current
		local item
		if kind == "album" then
			item = library ~= nil and params.id ~= nil and library:album(params.id) or nil
		else
			item = params.id ~= nil and library ~= nil and library:track(params.id) or app.services.playback:current()
		end
		if item == nil then return nil end
		---@type beat.CollectionPickerState
		return { kind = kind, id = item.id, create = spec.create(kind, item.id) }
	end

	function surface.view(app, overlay, window)
		local state = overlay.state --[[@as beat.CollectionPickerState]]
		local theme = app.services.appearance.theme
		local ctx = app:ui(window)
		local entries = spec.entries(app)
		local panel = dialog.new(app, window, 400, true)
		local content = panel.inner
		local styles = pickerStyles(theme, content)

		local count = #entries
		if count == 0 then
			local gap = theme:px(12)
			local titleHeight, copyHeight = math.floor(theme:type("base") * 1.25), math.floor(theme:type("sm") * 1.25)
			local height = theme:px(56) + titleHeight + copyHeight + theme:px(38) + gap * 3
			panel:add(
				div():style(sty():column():w(content):h(height):gap(gap):align("center")):children({
					div():style(styles.emptyIcon):children({
						ui.icon(ctx, { name = spec.icon, size = theme:px(26), colour = theme:color(spec.iconColour) })
					}),
					text(emptyTitle):style(styles.emptyTitle),
					text(spec.emptyCopy[state.kind]):style(styles.emptyCopy),
					dialog.button(app, ctx, createLabel, state.create, "primary", "add")
				}),
				height
			)
		else
			-- Making one is the other thing a listener comes here to do, so the create row leads.
			local rows = {
				collectionPicker.row(ctx, styles, state.create, "start", {
					div():style(styles.badge):children({
						ui.icon(ctx, { name = "add", size = theme:px(14), colour = theme:color("text") })
					}),
					text(createLabel):style(styles.createName)
				}),
				div():style(styles.dividerRow):children({ div():style(styles.divider) })
			}
			spec.rows(app, ctx, state, entries, styles, rows)
			local gap = theme:px(2)
			local height = (count + 1) * styles.rowHeight + theme:px(13) + (count + 1) * gap
			panel:add(div():style(sty():column():w(content):h(height):gap(gap)):children(rows), height)
		end

		return panel:view({ title = spec.titles[state.kind], closable = true, z = 121 })
	end

	return surface
end

return collectionPicker
