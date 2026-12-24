-- The confirmation for deleting tracks or an album. Deleting here removes the files from the disk
-- as well as the rows from the library, so the panel says where the files go, what else loses
-- them, and whether the deletion can be undone before the person confirms it.
local wonderland = require("wonderland")
local path = require("path")
local dialog = require("beat.app.components.dialog")
local format = require("beat.app.components.helpers.format")
local styles = require("beat.app.components.helpers.styles")
local Scroll = require("beat.app.services.scroll")
local duplicates = require("beat.music.duplicates")
local trash = require("beat.trash")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@type beat.CancelDeleteTracksMessage
local CANCEL = { type = "cancelDeleteTracks" }
---@type beat.ConfirmDeleteTracksMessage
local CONFIRM = { type = "confirmDeleteTracks" }

local LIST_KEY = "track_delete:files"

---@class beat.TrackDeleteState: beat.OverlayState
---@field kind "track"|"album"|"duplicates"
---@field id number
---@field trackIds number[]
---@field heading string
---@field lines string[]
---@field fileNames string[]?
---@field scrollMax number
---@field scrollHandler ((fun(by: number?, to: number?): table))?

---@class beat.TrackDeleteStyles
---@field list wonderland.StyleBuilder?
---@field fileRow wonderland.StyleBuilder
---@field fileName wonderland.StyleBuilder

---@class beat.TrackDeleteOverlay: beat.OverlaySurface
local trackDelete = {}

---@param kind "track"|"album"|"duplicates"
---@param count number
---@param destination string
---@return string
local function trashedLine(kind, count, destination)
	if count == 1 then return "Its file will be moved to " .. destination .. "." end
	local subject = kind == "duplicates" and "Their " or "Its "
	return subject .. format.count(count, "file") .. " will be moved to " .. destination .. "."
end

---@param kind "track"|"album"|"duplicates"
---@param count number
---@return string
local function deletedLine(kind, count)
	if count == 1 then return "Its file will be permanently deleted." end
	local subject = kind == "duplicates" and "Their " or "Its "
	return subject .. format.count(count, "file") .. " will be permanently deleted."
end

---@param app beat.App
---@param state beat.TrackDeleteState
local function describe(app, state)
	local library = app.services.library.current
	if library == nil then return end

	local tracks = {}
	local files = {}
	if state.kind == "duplicates" then
		local album = library:album(state.id)
		if album == nil then return end
		local drop = duplicates.find(album.tracks)
		if #drop == 0 then return end
		state.heading = "Delete " .. format.count(#drop, "duplicate track") .. " from " .. album.title .. "?"
		state.fileNames = {}
		for at, track in ipairs(drop) do
			tracks[at] = track
			files[at] = track.path
			assert(state.fileNames)[at] = path.basename(track.path)
		end
	elseif state.kind == "album" then
		local album = library:album(state.id)
		if album == nil or #album.tracks == 0 then return end
		state.heading = "Delete “" .. album.title .. "”?"
		state.fileNames = nil
		for at, track in ipairs(album.tracks) do
			tracks[at] = track
			files[at] = track.path
		end
	else
		local track = library:track(state.id)
		if track == nil then return end
		state.heading = "Delete “" .. track.title .. "”?"
		state.fileNames = nil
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
		lines[1] = trashedLine(state.kind, #files, destination)
	elseif plan.trash == 0 then
		lines[1] = deletedLine(state.kind, #files)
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
	local kind = params.kind
	if kind ~= "album" and kind ~= "duplicates" then kind = "track" end
	local id = params.id
	if type(id) ~= "number" then return nil end
	---@type beat.TrackDeleteState
	local state = {
		kind = kind,
		id = id,
		trackIds = {},
		heading = "",
		lines = {},
		fileNames = nil,
		scrollMax = 0
	}
	state.scrollHandler = function(by, to)
		return { type = "scroll", key = LIST_KEY, max = state.scrollMax, by = by, to = to }
	end
	describe(app, state)
	if #state.trackIds == 0 then return nil end
	if state.kind == "duplicates" then app.services.scroll:reset(LIST_KEY) end
	return state
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.TrackDeleteState>
---@param message beat.AnyMessage
function trackDelete.update(app, overlay, message)
	local state = overlay.state
	if message.type == "scroll" and message.key == LIST_KEY then
		app.serviceCollection:handle(message)
		app:refresh()
		return true
	elseif message.type == "confirmDeleteTracks" then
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

-- What the panel is besides its list of files: its padding, heading, words and buttons. It is only
-- used to keep the list from pushing the buttons out of a short window.
local AROUND_LIST = 300

--- The files that would go, scrolled where there are more than fit.
---@param app beat.App
---@param state beat.TrackDeleteState
---@param names string[]
---@param inner number
---@param window wonderland.RenderWindow
---@return wonderland.Element
---@return number height
local function fileList(app, state, names, inner, window)
	local theme = app.services.appearance.theme
	local count = #names
	local rowHeight = theme:px(26)
	local full = count * rowHeight
	local room = math.max(rowHeight * 2, window.height - theme:px(AROUND_LIST))
	local listHeight = math.min(full, theme:px(190), room)
	local scrollMax = math.max(0, full - listHeight)
	local listWidth = scrollMax > 0 and inner - theme:px(6) or inner
	state.scrollMax = scrollMax
	local offset = math.min(app.services.scroll:offset(LIST_KEY), scrollMax)

	local byHeight = styles.of(theme, "trackDelete", inner)
	local kept = byHeight[listHeight] --[[@as beat.TrackDeleteStyles?]]
	if kept == nil then
		kept = {
			list = sty():column():w(inner):h(listHeight):bar(theme:px(6), theme:px(32), theme:color("faint")),
			fileRow = sty():row():w(listWidth):h(rowHeight):align("center"),
			fileName = theme:s():w(listWidth):text(theme:type("sm")):fg(theme:color("text")):ellipsis()
		}
		byHeight[listHeight] = kept
	end

	local first, last, place = Scroll.slices(count, 1, rowHeight, offset, listHeight)
	---@type wonderland.Element[]
	local rows = {}
	if place > 0 then rows[1] = div():style(sty():w(listWidth):h(place)) end
	for at = first, last do
		rows[#rows + 1] = div():style(kept.fileRow):children(text(assert(names[at])):style(kept.fileName))
	end
	local bottom = full - place - (last - first + 1) * rowHeight
	if bottom > 0 then rows[#rows + 1] = div():style(sty():w(listWidth):h(bottom)) end
	return div():style(assert(kept.list)):scroll(offset):onScroll(assert(state.scrollHandler)):children(rows), listHeight
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.TrackDeleteState>
---@param window wonderland.RenderWindow
---@return wonderland.Element
function trackDelete.view(app, overlay, window)
	local state = overlay.state
	if state.heading == "" then return div() end

	local ctx = app:ui(window)
	local body = dialog.new(app, window, 420)
	for at = 1, #state.lines do body:copy(assert(state.lines[at])) end
	local names = state.fileNames
	if names ~= nil and #names > 0 then body:add(fileList(app, state, names, body.inner, window)) end

	return body:view({
		title = state.heading,
		dismiss = CANCEL,
		actions = {
			dialog.button(app, ctx, "Cancel", CANCEL),
			dialog.button(app, ctx, "Delete", CONFIRM, "danger")
		}
	})
end

return trackDelete
