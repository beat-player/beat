-- The confirmation for deleting tracks or an album. Deleting here removes the files from the disk
-- as well as the rows from the library, so the panel says where the files go, what else loses
-- them, and whether the deletion can be undone before the person confirms it.
local wonderland = require("wonderland")
local path = require("path")
local ui = require("beat-ui")
local format = require("beat.app.components.helpers.format")
local styles = require("beat.app.components.helpers.styles")
local Scroll = require("beat.app.services.scroll")
local duplicates = require("beat.music.duplicates")
local trash = require("beat.trash")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@type beat.KeepMessage
local KEEP = { type = "keep" }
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
---@field mix number
---@field width number
---@field height number
---@field listHeight number
---@field listWidth number
---@field backdrop wonderland.StyleBuilder
---@field panel wonderland.StyleBuilder
---@field title wonderland.StyleBuilder
---@field copy wonderland.StyleBuilder
---@field actions wonderland.StyleBuilder
---@field delete wonderland.StyleBuilder
---@field deleteHover wonderland.StyleBuilder
---@field deleteText wonderland.StyleBuilder
---@field list wonderland.StyleBuilder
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
		app:toService(message)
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

---@param app beat.App
---@param width number
---@param height number
---@param listHeight number
---@param listWidth number
---@return beat.TrackDeleteStyles
local function panelStyles(app, width, height, listHeight, listWidth)
	local theme = app.services.appearance.theme
	local kept = styles.of(theme, "trackDelete", width) --[[@as beat.TrackDeleteStyles]]
	if
		kept.mix ~= theme.mix
		or kept.height ~= height
		or kept.listHeight ~= listHeight
		or kept.listWidth ~= listWidth
	then
		local deleteWidth = theme:px(88)
		local deleteHeight = theme:px(30)
		local padding = theme:px(18)
		kept.mix, kept.width, kept.height = theme.mix, width, height
		kept.listHeight, kept.listWidth = listHeight, listWidth
		kept.backdrop = sty():fill():offset(0, 0):z(124):column():align("center"):justify("center"):bg(theme:color("overlay"))
		kept.panel = sty()
			:w(width):h(height):column():pad(padding):gap(theme:px(10)):radius(theme:radius("lg"))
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
		kept.list = sty()
			:column():w(width - padding * 2):h(listHeight)
			:bar(theme:px(6), theme:px(32), theme:color("faint"))
		kept.fileRow = sty():row():w(listWidth):h(theme:px(22)):align("center")
		kept.fileName = theme:s():w(listWidth):text(theme:type("sm")):fg(theme:color("text")):ellipsis()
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
	local inner = panelWidth - padding * 2
	local lineCount = #state.lines
	local rowHeight = theme:px(22)
	local fileNames = state.fileNames
	local fileCount = fileNames ~= nil and #fileNames or 0
	local baseHeight = padding * 2
		+ theme:px(24)
		+ lineCount * theme:px(18)
		+ (lineCount + 1) * gap
		+ theme:px(32)

	local listHeight, listWidth, scrollMax, offset = 0, inner, 0, 0
	if fileCount > 0 and fileNames ~= nil then
		local full = fileCount * rowHeight
		local maxList = math.min(theme:px(180), math.max(rowHeight * 2, window.height - baseHeight - gap - theme:px(24)))
		listHeight = math.min(full, maxList)
		scrollMax = math.max(0, full - listHeight)
		local barWidth = theme:px(6)
		listWidth = scrollMax > 0 and (inner - barWidth) or inner
		offset = math.min(app.services.scroll:offset(LIST_KEY), scrollMax)
	end
	state.scrollMax = scrollMax
	local panelHeight = baseHeight + (fileCount > 0 and (listHeight + gap) or 0)
	local kept = panelStyles(app, panelWidth, panelHeight, listHeight, listWidth)

	local rows = { text(state.heading):style(kept.title) }
	for at = 1, lineCount do
		rows[#rows + 1] = text(assert(state.lines[at])):style(kept.copy)
	end
	if fileCount > 0 and fileNames ~= nil then
		local first, last, place = Scroll.slices(fileCount, 1, rowHeight, offset, listHeight)
		---@type wonderland.Element[]
		local list = {}
		if place > 0 then list[#list + 1] = div():style(sty():w(listWidth):h(place)) end
		for at = first, last do
			local name = fileNames[at]
			if name ~= nil then
				list[#list + 1] = div():style(kept.fileRow):children(text(name):style(kept.fileName))
			end
		end
		local bottom = fileCount * rowHeight - place - (last - first + 1) * rowHeight
		if bottom > 0 then list[#list + 1] = div():style(sty():w(listWidth):h(bottom)) end
		rows[#rows + 1] = div()
			:style(kept.list):scroll(offset):onScroll(assert(state.scrollHandler)):children(list)
	end
	rows[#rows + 1] = div():style(kept.actions):children({
		ui.button(ctx, { label = "Cancel", onClick = CANCEL, height = theme:px(30), width = theme:px(80) }),
		div():style(kept.delete):hover(kept.deleteHover):onClick(CONFIRM):children(text("Delete"):style(kept.deleteText))
	})

	local panel = div():style(kept.panel):onClick(KEEP):children(rows)
	return div():style(kept.backdrop):onClick(CANCEL):children({ panel })
end

return trackDelete
