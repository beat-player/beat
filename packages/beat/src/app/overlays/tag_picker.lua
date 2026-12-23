-- The tags an item carries, one row each, over the same panel a playlist picker draws: a create
-- row leads the list, a row toggles its tag on the whole item, and an empty panel says so and
-- offers the one thing there is to do about it. Clicking the dark area dismisses it; clicking the
-- panel itself does not.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local dialog = require("beat.app.components.dialog")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@class beat.TagPickerState: beat.OverlayState
---@field kind "album"|"track"
---@field id number
---@field newTag table # The message that opens the new-tag dialog for this item

---@class beat.TagPickerStyles
---@field rowHeight number
---@field rowPadding number
---@field rowGap number
---@field name wonderland.StyleBuilder
---@field createName wonderland.StyleBuilder
---@field badge wonderland.StyleBuilder
---@field divider wonderland.StyleBuilder
---@field dividerRow wonderland.StyleBuilder
---@field checkBox wonderland.StyleBuilder
---@field emptyIcon wonderland.StyleBuilder
---@field emptyTitle wonderland.StyleBuilder
---@field emptyCopy wonderland.StyleBuilder
---@field check number # The square a row's trailing mark, or the gap where one would be, keeps

-- Every panel a picker draws shares these: the row's one height, padding and gap, the mark the
-- create row and each tag lead with, and the empty state's mark, title and copy. They are built
-- once per theme and panel width, not once per frame: the labels are boxes of their own so a long
-- name ellipsizes before it reaches the check, which is why the width is part of the key.
---@type table<beat.Theme, table<number, beat.TagPickerStyles>>
local stylesByTheme = setmetatable({}, { __mode = "k" })

---@param theme beat.Theme
---@param content number # The panel's inner width, which every box below is cut to
---@return beat.TagPickerStyles
local function pickerStyles(theme, content)
	local byContent = stylesByTheme[theme]
	if byContent == nil then
		byContent = {}
		stylesByTheme[theme] = byContent
	end
	local styles = byContent[content]
	if styles == nil then
		local rowHeight = theme:px(44)
		local rowPadding = theme:px(10)
		local rowGap = theme:px(8)
		local badgeSize = theme:px(24)
		local check = theme:px(16)
		local inner = content - rowPadding * 2
		styles = {
			rowHeight = rowHeight,
			rowPadding = rowPadding,
			rowGap = rowGap,
			-- A tag row's three boxes sit inside the row's padding with a gap between each, so the
			-- name keeps clear of the trailing check even when it is the longest word in the panel.
			name = theme:s()
				:w(math.max(theme:px(1), inner - badgeSize - check - rowGap * 2)):text(theme:type("base")):fg(theme:color("text"))
				:ellipsis(),
			createName = theme:s()
				:w(math.max(theme:px(1), inner - badgeSize - rowGap)):text(theme:type("base")):weight("semibold")
				:fg(theme:color("text")):ellipsis(),
			badge = sty()
				:size(badgeSize, badgeSize):radius(theme:radius("circle")):bg(theme:color("accent", 0.14)):row():align("center")
				:justify("center"),
			divider = sty():wrel(1.0):h(theme:stroke()):bg(theme:color("border")),
			dividerRow = sty():wrel(1.0):h(theme:px(13)):pad(theme:px(6), 0, theme:px(6), 0),
			checkBox = sty():size(check, check),
			emptyIcon = sty()
				:size(theme:px(56), theme:px(56)):radius(theme:radius("circle")):bg(theme:color("accent", 0.14)):row():align("center")
				:justify("center"),
			emptyTitle = theme:s():text(theme:type("base")):weight("bold"):fg(theme:color("text")),
			emptyCopy = theme:s():text(theme:type("sm")):fg(theme:color("muted")),
			check = check
		}
		byContent[content] = styles
	end
	return styles
end

-- The tags the panel lists, kept against the taxonomy revision: a frame asks every time and the
-- answer is the same list until a tag is made, renamed or removed.
---@type { taxonomy: beat.Taxonomy, revision: number, tags: beat.Tag[] }?
local tagsCache

---@param taxonomy beat.Taxonomy
---@return beat.Tag[]
local function visibleTags(taxonomy)
	local kept = tagsCache
	if kept == nil or kept.taxonomy ~= taxonomy or kept.revision ~= taxonomy.revision then
		kept = { taxonomy = taxonomy, revision = taxonomy.revision, tags = taxonomy:visibleTags() }
		tagsCache = kept
	end
	return kept.tags
end

-- A row's press message is the same for the life of its tag, so it is made once rather than once
-- per row per frame; the tags are held weakly so a removed tag takes its message with it.
---@type table<beat.Tag, table>
local toggleMessages = setmetatable({}, { __mode = "k" })

---@param tag beat.Tag
---@return table
local function toggleMessage(tag)
	local message = toggleMessages[tag]
	if message == nil then
		message = { type = "toggleItemTag", id = tag.id }
		toggleMessages[tag] = message
	end
	return message
end

---@class beat.TagPickerOverlay: beat.OverlaySurface
local tagPicker = { leaves = true }

---@param params { kind: "album"|"track"?, id: number? }
---@param app beat.App
function tagPicker.new(app, params)
	local kind = params.kind == "album" and "album" or "track"
	local library = app.services.library.current
	local id
	if kind == "album" then
		local album = library ~= nil and params.id ~= nil and library:album(params.id) or nil
		if album == nil then return nil end
		id = album.id
	else
		local track = params.id ~= nil and library ~= nil and library:track(params.id) or app.services.playback:current()
		if track == nil then return nil end
		id = track.id
	end
	---@type beat.TagPickerState
	return { kind = kind, id = id, newTag = { type = "open", overlay = "tag_dialog", kind = kind, id = id } }
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.TagPickerState>
---@param message beat.AnyMessage
function tagPicker.update(app, overlay, message)
	local state = overlay.state
	if message.type == "toggleItemTag" then
		if app.services.collections.taxonomy.tagById[message.id] ~= nil then
			app.services.collections:toggleItemTag(state.kind, state.id, message.id)
			app:refresh()
		end
		return true
	end
	return false
end

--- The create row, or one tag: a soft accent mark, the name, and the trailing check that says
--- whether the item already carries it. The row is the shared list row, so its hover and press
--- fill are the panel's inner width and its content sits inside that fill, on one line.
---@param app beat.App
---@param ctx beat.ui.Context
---@param tag beat.Tag?
---@param checked boolean
---@param newTag table?
---@param styles beat.TagPickerStyles
---@return wonderland.Element
local function pickerRow(app, ctx, tag, checked, newTag, styles)
	local theme = app.services.appearance.theme
	local children
	if tag == nil then
		children = {
			div()
				:style(styles.badge):children({ ui.icon(ctx, { name = "add", size = theme:px(14), colour = theme:color("text") }) }),
			text("New tag"):style(styles.createName)
		}
	else
		local trailing
		if checked then
			trailing = ui.icon(ctx, { name = "check", size = styles.check, colour = theme:color("accent") })
		else
			trailing = div():style(styles.checkBox)
		end
		children = {
			div()
				:style(styles.badge)
				:children({ ui.icon(ctx, { name = "tag", size = theme:px(13), colour = theme:color("accent") }) }),
			text(tag.name):style(styles.name),
			trailing
		}
	end
	return ui.listRow(
		ctx,
		{
			height = styles.rowHeight,
			padding = styles.rowPadding,
			gap = styles.rowGap,
			justify = "start",
			onClick = tag ~= nil and toggleMessage(tag) or newTag,
			children = children
		}
	)
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.TagPickerState>
---@param window wonderland.RenderWindow
function tagPicker.view(app, overlay, window)
	local state = overlay.state
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local tags = visibleTags(app.services.collections.taxonomy)
	local panel = dialog.new(app, window, 400, true)
	local content = panel.inner
	local styles = pickerStyles(theme, content)

	local count = #tags
	-- The tags the item carries, as a set read once per frame: a row asks whether its own id is in
	-- it, rather than an album walking every track it has for every tag in the list.
	local checkedTags = app.services.collections:itemTagSet(state.kind, state.id)
	local rows = {}
	if count > 0 then
		-- The create row leads the list, as it does in the playlist picker: making a tag is the
		-- other thing a listener comes here to do, and it costs one row to keep both answers in
		-- the same place.
		rows[#rows + 1] = pickerRow(app, ctx, nil, false, state.newTag, styles)
		rows[#rows + 1] = div():style(styles.dividerRow):children({ div():style(styles.divider) })
		for at = 1, count do
			local tag = tags[at]
			rows[#rows + 1] = pickerRow(app, ctx, tag, checkedTags[tag.id] == true, nil, styles)
		end
	end

	if count == 0 then
		local gap = theme:px(12)
		local titleHeight, copyHeight = math.floor(theme:type("base") * 1.25), math.floor(theme:type("sm") * 1.25)
		local height = theme:px(56) + titleHeight + copyHeight + theme:px(38) + gap * 3
		panel:add(
			div():style(sty():column():w(content):h(height):gap(gap):align("center")):children({
				div()
					:style(styles.emptyIcon)
					:children({ ui.icon(ctx, { name = "tag", size = theme:px(26), colour = theme:color("accent") }) }),
				text("No tags yet"):style(styles.emptyTitle),
				text(state.kind == "album" and "Create one and this album is tagged straight away." or "Create one and this track is tagged straight away."):style(styles.emptyCopy),
				dialog.button(app, ctx, "New tag", state.newTag, "primary", "add")
			}),
			height
		)
	else
		-- The create row, the line under it, and a row for each of the rest.
		local gap = theme:px(2)
		local height = (count + 1) * styles.rowHeight + theme:px(13) + (count + 1) * gap
		panel:add(div():style(sty():column():w(content):h(height):gap(gap)):children(rows), height)
	end

	return panel:view({
		title = state.kind == "album" and "Tag album" or "Tag track",
		closable = true,
		z = 121
	})
end

return tagPicker
