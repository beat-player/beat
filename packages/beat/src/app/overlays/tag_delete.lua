-- The one destructive tag action asks first: a tag that has never been put on a track goes
-- straight away, but one that has is also what its automatic playlist is built from. The
-- dialog says how many tracks are involved before anything is removed.
local dialog = require("beat.app.components.dialog")
local format = require("beat.app.components.helpers.format")


---@class beat.TagDeleteState: beat.OverlayState
---@field id number

---@class beat.TagDeleteOverlay: beat.OverlaySurface
local tagDelete = { leaves = true }

---@param params { id: number }
---@param app beat.App
function tagDelete.new(app, params)
	local tag = params.id ~= nil and app.services.collections.taxonomy.tagById[params.id] or nil
	if tag == nil then return nil end
	---@type beat.TagDeleteState
	return { id = tag.id }
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.TagDeleteState>
---@param message beat.AnyMessage
function tagDelete.update(app, overlay, message)
	local state = overlay.state
	if message.type == "confirmDeleteTag" then
		-- The page that asked clears what it was keeping about the tag: its row's hover and the
		-- name field if it was being edited. The search service drops the tag from its filter
		-- when collections announce the change.
		local page = app.page
		if page?.kind == "playlists" then
			page = app:currentPage()
			if page.state.tagEditId == state.id then
				page.state.tagEditId = nil
				page.state.tagEditDraft = ""
				app:focusField(nil)
			end
			if page.state.hoverTagId == state.id then page.state.hoverTagId = nil end
		end
		app.services.collections:deleteTag(state.id)
		app:close(overlay)
		app:refresh()
		return true
	elseif message.type == "cancelDeleteTag" then
		app:close(overlay)
		app:refresh()
		return true
	end
	return false
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.TagDeleteState>
---@param window wonderland.RenderWindow
function tagDelete.view(app, overlay, window)
	local state = overlay.state
	local tag = app.services.collections.taxonomy.tagById[state.id]
	if tag == nil then return nil end

	local ctx = app:ui(window)
	local body = dialog.new(app, window, 400)
	body:copy("It is used on " .. format.count(tag.count, "track") .. ". Its automatic playlist will be deleted too.")
	return body:view({
		title = "Delete “" .. tag.name .. "”?",
		dismiss = { type = "cancelDeleteTag" },
		actions = {
			dialog.button(app, ctx, "Cancel", { type = "cancelDeleteTag" }),
			dialog.button(app, ctx, "Delete", { type = "confirmDeleteTag" }, "danger")
		}
	})
end

return tagDelete
