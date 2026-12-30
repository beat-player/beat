-- A new playlist: a name first, then -- only if wanted -- the tags whose songs join it by
-- themselves. Songs can always be added by hand later, so nothing past the name is required.
local wonderland = require("wonderland")
local nameDialog = require("beat.app.overlays.name_dialog")
local tagPills = require("beat.app.components.tag_pills")
local metrics = require("beat.app.components.helpers.metrics")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@class beat.PlaylistDialogState: beat.NameDialogState
---@field tagIds table<number, boolean>
---@field match "all"|"any"

---@type beat.CreatePlaylistMessage
local CREATE = { type = "createPlaylist" }

--- The All/Any choice for two or more tags, as one control split in two.
---@param app beat.App
---@param match "all"|"any"
---@param width number
---@param height number
---@return wonderland.Element
local function matchControl(app, match, width, height)
	local theme = app.services.appearance.theme
	local pad = theme:px(3)
	local inset = pad + theme:stroke("controls")
	local half = math.floor((width - inset * 2) / 2)
	local function option(label, value)
		local chosen = match == value
		return div()
			:style(
				sty()
					:w(half):h(height - inset * 2):radius(theme:radius("full", "controls")):align("center"):justify("center")
					:bg(chosen ? (theme:color("hover")) : "#00000000")
			)
			:onClick({ type = "playlistDraftMatch", value = value })
			:children(
				text(label)
					:style(theme:s():text(theme:type("sm")):weight("semibold"):fg(chosen ? (theme:color("text")) : (theme:color("muted"))))
			)
	end
	return div()
		:style(
			sty()
				:row():w(width):h(height):pad(pad):radius(theme:radius("full", "controls")):align("center")
				:border(theme:stroke("controls"), theme:color("border"))
		)
		:children({ option("Has all tags", "all"), option("Has any tag", "any") })
end

--- The tags a playlist can be filled from, under its name, and how two or more combine.
---@param app beat.App
---@param state beat.PlaylistDialogState
---@param body beat.components.Dialog
local function tagChoice(app, state, body)
	local tags = app.services.collections.taxonomy:visibleTags()
	if #tags > 0 then
		local theme = app.services.appearance.theme
		local content = body.inner
		local labelHeight = math.floor(theme:type("base") * 1.25)
		body:add(
			text("Fill from tags (optional)")
				:style(theme:s():w(content):h(labelHeight):text(theme:type("base")):weight("bold"):fg(theme:color("text"))),
			labelHeight
		)
		body:copy("Songs with these tags join it by themselves.")

		local columns = metrics.mobile(app, body.window.width) ? 2 : 3
		local tagRows = math.ceil(#tags / columns)
		body:add(
			assert(tagPills.view(app, {
				tags = tags,
				selected = state.tagIds,
				action = |tag| -> { type = "playlistDraftTag", id = tag.id },
				width = content,
				columns = columns
			})),
			tagRows * theme:px(28) + math.max(0, tagRows - 1) * theme:px(8)
		)

		-- All or any only means something once there are two tags to combine.
		local picked = 0
		for _ in pairs(state.tagIds) do picked += 1 end
		if picked >= 2 then
			local height = theme:px(38)
			body:add(matchControl(app, state.match, math.min(content, theme:px(300)), height), height)
		end
	end
	body:copy("Add songs by hand from any song's menu, too.")
end

return nameDialog.overlay({
	title = "New playlist",
	field = "playlistName",
	placeholder = "Playlist name",
	typed = "playlistDraft",
	width = 460,
	confirmLabel = "Create",
	needsName = true,
	dismiss = false,
	new = function(app)
		app:close("tag_picker")
		app:close("tag_dialog")
		app:close("playlist_picker")
		---@type beat.PlaylistDialogState
		return { draft = "", tagIds = {}, match = "all" }
	end,
	submit = || -> CREATE,
	content = tagChoice,
	update = function(app, overlay, message)
		local state = overlay.state --[[@as beat.PlaylistDialogState]]
		if message.type == "playlistDraftTag" then
			local id = message.id
			if id ~= nil then
				if state.tagIds[id] then state.tagIds[id] = nil else state.tagIds[id] = true end
				app:refresh()
			end
			return true
		elseif message.type == "playlistDraftMatch" then
			state.match = message.value == "any" ? "any" : "all"
			app:refresh()
			return true
		elseif message.type == "createPlaylist" then
			local tagIds = {}
			for id in pairs(state.tagIds) do tagIds[#tagIds + 1] = id end
			table.sort(tagIds)
			local playlist = app.services.collections:createPlaylist(state.draft, tagIds, state.match)
			if playlist == nil then
				app.services.toasts:show("Choose a playlist name", "error")
			else
				app:close(overlay)
				app.services.toasts:show("Playlist created · " .. playlist.name)
			end
			app:refresh()
			return true
		end
		return false
	end
})
