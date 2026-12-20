-- The confirmation for deleting tracks or an album. Deleting here removes the files from the disk
-- as well as the rows from the library, so the panel says where the files go, what else loses
-- them, and whether the deletion can be undone before the person confirms it.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local format = require("beat.app.components.helpers.format")
local styles = require("beat.app.components.helpers.styles")
local trash = require("beat.trash")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@type beat.KeepMessage
local KEEP = { type = "keep" }
---@type beat.CancelDeleteTracksMessage
local CANCEL = { type = "cancelDeleteTracks" }
---@type beat.ConfirmDeleteTracksMessage
local CONFIRM = { type = "confirmDeleteTracks" }

---@class beat.TrackDeleteState: beat.OverlayState
---@field kind "track"|"album"
---@field id number
---@field trackIds number[]
---@field heading string
---@field lines string[]

---@class beat.TrackDeleteStyles
---@field mix number
---@field width number
---@field height number
---@field backdrop wonderland.StyleBuilder
---@field panel wonderland.StyleBuilder
---@field title wonderland.StyleBuilder
---@field copy wonderland.StyleBuilder
---@field actions wonderland.StyleBuilder
---@field delete wonderland.StyleBuilder
---@field deleteHover wonderland.StyleBuilder
---@field deleteText wonderland.StyleBuilder

---@class beat.TrackDeleteOverlay: beat.OverlaySurface
local trackDelete = {}

---@param count number
---@param destination string
---@return string
local function trashedLine(count, destination)
	if count == 1 then return "Its file will be moved to " .. destination .. "." end
	return "Its " .. format.count(count, "file") .. " will be moved to " .. destination .. "."
end

---@param count number
---@return string
local function deletedLine(count)
	if count == 1 then return "Its file will be permanently deleted." end
	return "Its " .. format.count(count, "file") .. " will be permanently deleted."
end

---@param app beat.App
---@param state beat.TrackDeleteState
local function describe(app, state)
	local library = app.services.library.current
	if library == nil then return end

	local tracks = {}
	local files = {}
	if state.kind == "album" then
		local album = library:album(state.id)
		if album == nil or #album.tracks == 0 then return end
		state.heading = "Delete “" .. album.title .. "”?"
		for at, track in ipairs(album.tracks) do
			tracks[at] = track
			files[at] = track.path
		end
	else
		local track = library:track(state.id)
		if track == nil then return end
		state.heading = "Delete “" .. track.title .. "”?"
		tracks[1] = track
		files[1] = track.path
	end

	state.trackIds = {}
	for at, track in ipairs(tracks) do state.trackIds[at] = track.id end

	local plan = trash.plan(files)
	local container = trash.container()
	local destination = container == "Recycle Bin" and "the Recycle Bin" or "the trash"
	local lines = {}
	if plan.permanent == 0 then
		lines[1] = trashedLine(#files, destination)
	elseif plan.trash == 0 then
		lines[1] = deletedLine(#files)
	else
		lines[1] = format.count(plan.trash, "file")
			.. " will be moved to "
			.. destination
			.. " and "
			.. format.count(plan.permanent, "file")
			.. " will be permanently deleted."
	end
	lines[2] = "Also removed from your library, playlists and queue."
	if plan.permanent > 0 then
		lines[3] = "This cannot be undone."
	else
		local it = #files == 1 and "it" or "them"
		lines[3] = "You can restore " .. it .. " from " .. destination .. "."
	end
	state.lines = lines
end

---@param app beat.App
---@param params beat.OverlayParams
---@return beat.TrackDeleteState?
function trackDelete.new(app, params)
	local kind = params.kind == "album" and "album" or "track"
	local id = params.id
	if type(id) ~= "number" then return nil end
	---@type beat.TrackDeleteState
	local state = { kind = kind, id = id, trackIds = {}, heading = "", lines = {} }
	describe(app, state)
	if #state.trackIds == 0 then return nil end
	return state
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.TrackDeleteState>
---@param message beat.AnyMessage
function trackDelete.update(app, overlay, message)
	local state = overlay.state
	if message.type == "confirmDeleteTracks" then
		app:close(overlay)
		app.services.delete:deleteTracks(state.trackIds)
		app:refresh()
		return true
	elseif message.type == "cancelDeleteTracks" then
		app:close(overlay)
		app:refresh()
		return true
	end
	return false
end

---@param app beat.App
---@param width number
---@param height number
---@return beat.TrackDeleteStyles
local function panelStyles(app, width, height)
	local theme = app.services.appearance.theme
	local kept = styles.of(theme, "trackDelete", width) --[[@as beat.TrackDeleteStyles]]
	if kept.mix ~= theme.mix or kept.height ~= height then
		local deleteWidth = theme:px(88)
		local deleteHeight = theme:px(30)
		kept.mix, kept.width, kept.height = theme.mix, width, height
		kept.backdrop = sty():fill():offset(0, 0):z(124):column():align("center"):justify("center"):bg(theme:color("overlay"))
		kept.panel = sty()
			:w(width):h(height):column():pad(theme:px(18)):gap(theme:px(10)):radius(theme:radius("lg"))
			:bg(theme:color("elevated")):border(theme:px(1), theme:color("border"))
			:shadow(0, theme:px(16), theme:px(42), "#00000080")
		kept.title = theme:s():wrel(1.0):text(theme:type("lg")):weight("bold"):fg(theme:color("text")):ellipsis()
		kept.copy = theme:s():wrel(1.0):text(theme:type("sm")):fg(theme:color("muted")):ellipsis()
		kept.actions = sty():row():wrel(1.0):h(theme:px(32)):gap(theme:px(8)):align("center"):justify("end")
		-- The destructive action is the danger colour in its words and in its hover fill, so it
		-- reads as the one entry here that cannot be taken back from the library.
		kept.delete = sty()
			:w(deleteWidth):h(deleteHeight):radius(theme:radius("full")):row():align("center"):justify("center")
			:bg(theme:color("danger", 0.10))
		kept.deleteHover = sty()
			:w(deleteWidth):h(deleteHeight):radius(theme:radius("full")):row():align("center"):justify("center")
			:bg(theme:color("danger", 0.22))
		kept.deleteText = theme:s():text(theme:type("sm")):weight("semibold"):fg(theme:color("danger"))
	end
	return kept
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.TrackDeleteState>
---@param window wonderland.RenderWindow
---@return wonderland.Element
function trackDelete.view(app, overlay, window)
	local state = overlay.state
	if state.heading == "" then return div() end

	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local panelWidth = ctx:panelWidth(380)
	local padding = theme:px(18)
	local gap = theme:px(10)
	local lineCount = #state.lines
	local panelHeight = padding * 2 + theme:px(24) + lineCount * theme:px(18) + (lineCount + 1) * gap + theme:px(32)
	local kept = panelStyles(app, panelWidth, panelHeight)

	local rows = { text(state.heading):style(kept.title) }
	for at = 1, lineCount do
		rows[#rows + 1] = text(assert(state.lines[at])):style(kept.copy)
	end
	rows[#rows + 1] = div():style(kept.actions):children({
		ui.button(ctx, { label = "Cancel", onClick = CANCEL, height = theme:px(30), width = theme:px(80) }),
		div():style(kept.delete):hover(kept.deleteHover):onClick(CONFIRM):children(text("Delete"):style(kept.deleteText))
	})

	local panel = div():style(kept.panel):onClick(KEEP):children(rows)
	return div():style(kept.backdrop):onClick(CANCEL):children({ panel })
end

return trackDelete
