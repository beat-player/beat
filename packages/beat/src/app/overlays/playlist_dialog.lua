-- A new playlist: a name first, then -- only if wanted -- the tags whose songs join it by
-- themselves. Songs can always be added by hand later, so nothing past the name is required.
local wonderland = require("wonderland")
local dialog = require("beat.app.components.dialog")
local tagPills = require("beat.app.components.tag_pills")
local metrics = require("beat.app.components.helpers.metrics")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@class beat.PlaylistDialogState: beat.OverlayState
---@field smart boolean
---@field name string
---@field tagIds table<number, boolean>
---@field match "all"|"any"

---@class beat.PlaylistDialogOverlay: beat.OverlaySurface
local playlistDialog = { leaves = true }

---@param params { smart: boolean? }
---@param app beat.App
function playlistDialog.new(app, params)
	app:close("tag_picker")
	app:close("tag_dialog")
	app:close("playlist_picker")
	-- The caret goes in as soon as the dialog opens, so typing the name is the next thing.
	app:focusField("playlistName")
	---@type beat.PlaylistDialogState
	return { smart = params.smart == true, name = "", tagIds = {}, match = "all" }
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.PlaylistDialogState>
function playlistDialog.close(app, overlay)
	app:focusField(nil)
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.PlaylistDialogState>
---@param message beat.AnyMessage
function playlistDialog.update(app, overlay, message)
	local state = overlay.state
	if message.type == "playlistDraft" then
		state.name = message.value or ""
		app:refresh()
		return true
	elseif message.type == "playlistDraftTag" then
		if message.id ~= nil then
			if state.tagIds[message.id] then
				state.tagIds[message.id] = nil
			else
				state.tagIds[message.id] = true
			end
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
		local playlist = app.services.collections.taxonomy:addPlaylist(
			state.name,
			#tagIds > 0,
			tagIds,
			state.match,
			{ manual = true }
		)
		if playlist == nil then
			app.services.toasts:show("Choose a playlist name", "error")
		else
			app.services.collections:save()
			app:close(overlay)
			app.services.toasts:show("Playlist created · " .. playlist.name)
		end
		app:refresh()
		return true
	end
	return false
end

--- The All/Any choice for two or more tags, as one control split in two.
---@param app beat.App
---@param match "all"|"any"
---@param width number
---@param height number
---@return wonderland.Element
local function matchControl(app, match, width, height)
	local theme = app.services.appearance.theme
	local pad = theme:px(3)
	local inset = pad + theme:stroke()
	local half = math.floor((width - inset * 2) / 2)
	local function option(label, value)
		local chosen = match == value
		return div()
			:style(
				sty()
					:w(half):h(height - inset * 2):radius(theme:radius("full")):align("center"):justify("center")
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
				:row():w(width):h(height):pad(pad):radius(theme:radius("full")):align("center")
				:border(theme:stroke(), theme:color("border"))
		)
		:children({ option("Has all tags", "all"), option("Has any tag", "any") })
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.PlaylistDialogState>
---@param window wonderland.RenderWindow
function playlistDialog.view(app, overlay, window)
	local state = overlay.state
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local tags = app.services.collections.taxonomy:visibleTags()
	local named = state.name:match("%S") ~= nil
	local body = dialog.new(app, window, 460)
	local content = body.inner
	body:field({
		name = "playlistName",
		value = state.name,
		placeholder = "Playlist name",
		oninput = |value| -> { type = "playlistDraft", value = value },
		onsubmit = || -> { type = "createPlaylist" }
	})
	if #tags > 0 then
		local labelHeight = math.floor(theme:type("base") * 1.25)
		body:add(
			text("Fill from tags (optional)")
				:style(theme:s():w(content):h(labelHeight):text(theme:type("base")):weight("bold"):fg(theme:color("text"))),
			labelHeight
		)
		body:copy("Songs with these tags join it by themselves.")

		local columns = metrics.mobile(app, window.width) ? 2 : 3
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

		local picked = 0
		for _ in pairs(state.tagIds) do picked += 1 end
		-- All or any only means something once there are two tags to combine.
		if picked >= 2 then
			local height = theme:px(38)
			body:add(matchControl(app, state.match, math.min(content, theme:px(300)), height), height)
		end
	end
	body:copy("Add songs by hand from any song's menu, too.")

	return body:view({
		title = "New playlist",
		dismiss = false,
		actions = {
			dialog.button(app, ctx, "Cancel", { type = "dismiss" }),
			-- Create is quiet until there is a name to create the playlist with.
			dialog.button(app, ctx, "Create", named and { type = "createPlaylist" } or { type = "keep" }, named and "primary" or "secondary")
		}
	})
end

return playlistDialog
