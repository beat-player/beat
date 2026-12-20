-- Deleting a playlist takes away only the list: its tracks stay in the library and the tag
-- definitions it was built from stay as they were. The panel asks first because the list cannot
-- be brought back from here.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local format = require("beat.app.components.helpers.format")
local styles = require("beat.app.components.helpers.styles")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@type beat.KeepMessage
local KEEP = { type = "keep" }
---@type beat.CancelDeletePlaylistMessage
local CANCEL = { type = "cancelDeletePlaylist" }
---@type beat.ConfirmDeletePlaylistMessage
local CONFIRM = { type = "confirmDeletePlaylist" }

---@class beat.PlaylistDeleteState: beat.OverlayState
---@field id number

---@class beat.PlaylistDeleteStyles
---@field mix number
---@field panelHeight number
---@field backdrop wonderland.StyleBuilder
---@field panel wonderland.StyleBuilder
---@field title wonderland.StyleBuilder
---@field copy wonderland.StyleBuilder
---@field actions wonderland.StyleBuilder
---@field delete wonderland.StyleBuilder
---@field deleteHover wonderland.StyleBuilder
---@field deleteText wonderland.StyleBuilder

---@class beat.PlaylistDeleteOverlay: beat.OverlaySurface
local playlistDelete = {}

---@param app beat.App
---@param params beat.OverlayParams
---@return beat.PlaylistDeleteState?
function playlistDelete.new(app, params)
	local id = params.id
	if type(id) ~= "number" then return nil end
	local playlist = app.services.collections.taxonomy:playlist(id)
	if playlist == nil or playlist.builtin or playlist.autoTagId ~= nil then return nil end
	return { id = playlist.id }
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.PlaylistDeleteState>
---@param message beat.AnyMessage
function playlistDelete.update(app, overlay, message)
	local state = overlay.state
	if message.type == "confirmDeletePlaylist" then
		app:close(overlay)
		app.services.collections:deletePlaylist(state.id)
		app:refresh()
		return true
	elseif message.type == "cancelDeletePlaylist" then
		app:close(overlay)
		app:refresh()
		return true
	end
	return false
end

---@param app beat.App
---@param ctx beat.ui.Context
---@param width number
---@return beat.PlaylistDeleteStyles
local function panelStyles(app, ctx, width)
	local theme = app.services.appearance.theme
	local panelHeight = theme:px(154)
	local kept = styles.of(theme, "playlistDelete", width) --[[@as beat.PlaylistDeleteStyles]]
	if kept.mix ~= theme.mix or kept.panelHeight ~= panelHeight then
		local deleteButton = theme:px(88)
		local deleteHeight = theme:px(30)
		kept.mix, kept.panelHeight = theme.mix, panelHeight
		kept.backdrop = sty():fill():offset(0, 0):z(124):column():align("center"):justify("center"):bg(theme:color("overlay"))
		kept.panel = sty()
			:w(width):h(panelHeight):column():pad(theme:px(18)):gap(theme:px(10)):radius(theme:radius("lg"))
			:bg(theme:color("elevated")):border(theme:px(1), theme:color("border"))
			:shadow(0, theme:px(16), theme:px(42), "#00000080")
		kept.title = theme:s():wrel(1.0):text(theme:type("lg")):weight("bold"):fg(theme:color("text")):ellipsis()
		kept.copy = theme:s():wrel(1.0):text(theme:type("sm")):fg(theme:color("muted")):ellipsis()
		kept.actions = sty():row():wrel(1.0):h(theme:px(32)):gap(theme:px(8)):align("center"):justify("end")
		kept.delete = sty()
			:w(deleteButton):h(deleteHeight):radius(theme:radius("full")):align("center"):justify("center")
			:bg(theme:color("danger"))
		kept.deleteHover = sty()
			:w(deleteButton):h(deleteHeight):radius(theme:radius("full")):align("center"):justify("center")
			:bg(theme:color("danger")):bright(1.08)
		kept.deleteText = theme:s():text(theme:type("sm")):weight("semibold"):fg(theme:color("bg"))
	end
	return kept
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.PlaylistDeleteState>
---@param window wonderland.RenderWindow
---@return wonderland.Element?
function playlistDelete.view(app, overlay, window)
	local state = overlay.state
	local playlist = app.services.collections.taxonomy:playlist(state.id)
	if playlist == nil then return nil end

	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local panelWidth = ctx:panelWidth(380)
	local kept = panelStyles(app, ctx, panelWidth)
	local tracks = app.services.collections:playlistTracks(playlist)

	local panel = div():style(kept.panel):onClick(KEEP):children({
		text("Delete “" .. playlist.name .. "”?"):style(kept.title),
		text("It holds " .. format.count(#tracks, "track") .. ". Its tracks stay in your library."):style(kept.copy),
		text("This cannot be undone."):style(kept.copy),
		div():style(kept.actions):children({
			ui.button(ctx, { label = "Cancel", onClick = CANCEL, height = theme:px(30), width = theme:px(80) }),
			div():style(kept.delete):hover(kept.deleteHover):onClick(CONFIRM):children(text("Delete"):style(kept.deleteText))
		})
	})

	return div():style(kept.backdrop):onClick(CANCEL):children({ panel })
end

return playlistDelete
