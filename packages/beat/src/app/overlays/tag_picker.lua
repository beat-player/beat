-- The tags an item carries: a row per tag toggles it on the whole item, with a check where the item
-- already carries it.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local collectionPicker = require("beat.app.overlays.collection_picker")

local div, text = wonderland.div, wonderland.text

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

return collectionPicker.overlay({
	noun = "tag",
	icon = "tag",
	iconColour = "accent",
	titles = { album = "Tag album", track = "Tag track" },
	emptyCopy = {
		album = "Create one and this album is tagged straight away.",
		track = "Create one and this track is tagged straight away."
	},
	create = |kind, id| -> { type = "open", overlay = "tag_dialog", kind = kind, id = id },
	entries = |app| -> app.services.collections.taxonomy:visibleTags(),
	---@param tags beat.Tag[]
	rows = function(app, ctx, state, tags, styles, rows)
		local theme = app.services.appearance.theme
		-- Read once per frame: a row asks whether its own id is in it, rather than an album walking
		-- every track it has for every tag in the list.
		local checked = app.services.collections:itemTagSet(state.kind, state.id)
		for at = 1, #tags do
			local tag = tags[at]
			local trailing
			if checked[tag.id] == true then
				trailing = ui.icon(ctx, { name = "check", size = styles.check, colour = theme:color("accent") })
			else
				trailing = div():style(styles.checkBox)
			end
			rows[#rows + 1] = collectionPicker.row(ctx, styles, toggleMessage(tag), "start", {
				div():style(styles.badge):children({
					ui.icon(ctx, { name = "tag", size = theme:px(13), colour = theme:color("accent") })
				}),
				text(tag.name):style(styles.tagName),
				trailing
			})
		end
	end,
	update = function(app, overlay, message)
		if message.type ~= "toggleItemTag" then return false end
		local state = overlay.state --[[@as beat.CollectionPickerState]]
		if app.services.collections.taxonomy.tagById[message.id] ~= nil then
			app.services.collections:toggleItemTag(state.kind, state.id, message.id)
			app:refresh()
		end
		return true
	end
})
