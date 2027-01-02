-- Editing the tags and the cover of a track, or the ones an album's tracks share. The dialog keeps a draft of
-- each field; saving sends only the fields that differ from what the library showed, so a field
-- left alone is never rewritten from the library's idea of it (a title made from a file name, an
-- album artist filled in from the artist). An emptied field removes the tag. The writing itself is
-- the metadata service's.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local path = require("path")
local winit = require("winit")
local artwork = require("beat.music.artwork")
local platform = require("beat.platform")
local cover = require("beat.app.components.cover")
local dialog = require("beat.app.components.dialog")
local styleCache = require("beat.app.components.helpers.styles")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@alias beat.MetadataFieldKey "title"|"artist"|"album"|"albumArtist"|"track"|"disc"|"date"|"genre"

---@class beat.MetadataField
---@field key beat.MetadataFieldKey # The treble.TagChanges field it writes
---@field label string
---@field icon string # A glyph name from beat-ui's icon component
---@field number boolean? # Written as a whole number

-- Each field leads with the mark of what it holds: a note for the title, a person for the artist,
-- a disc for the album, a group for the album artist, a numbered list for the track and disc, a
-- calendar for the year and a tag for the genre.
---@type beat.MetadataField[]
local TRACK_FIELDS = {
	{ key = "title", label = "Title", icon = "musicalNote" },
	{ key = "artist", label = "Artist", icon = "person" },
	{ key = "album", label = "Album", icon = "disc" },
	{ key = "albumArtist", label = "Album artist", icon = "people" },
	{ key = "track", label = "Track", icon = "listNumber", number = true },
	{ key = "disc", label = "Disc", icon = "listNumber", number = true },
	{ key = "date", label = "Year", icon = "calendar" },
	{ key = "genre", label = "Genre", icon = "tag" }
}

---@type beat.MetadataField[]
local ALBUM_FIELDS = {
	{ key = "album", label = "Album", icon = "disc" },
	{ key = "albumArtist", label = "Album artist", icon = "people" },
	{ key = "date", label = "Year", icon = "calendar" },
	{ key = "genre", label = "Genre", icon = "tag" }
}

-- The glyph column every field row leads with, the same square and the same muted colour as a
-- menu's rows. It is one size for the theme and the dialog redraws while it is open, so the box
-- is made once per theme rather than once per row and frame.
local ICON_SIZE = 16

---@type table<beat.Theme, wonderland.StyleBuilder>
local iconBoxes = setmetatable({}, { __mode = "k" })

---@param theme beat.Theme
---@return wonderland.StyleBuilder
local function iconBox(theme)
	local box = iconBoxes[theme]
	if box == nil then
		local size = theme:px(ICON_SIZE)
		box = sty():size(size, size):row():align("center"):justify("center")
		iconBoxes[theme] = box
	end
	return box
end

---@param ctx beat.ui.Context
---@param theme beat.Theme
---@param name string
---@return wonderland.Element
local function iconColumn(ctx, theme, name)
	return div():style(iconBox(theme)):children(ui.icon(ctx, {
		name = name,
		size = theme:px(ICON_SIZE),
		colour = theme:color("muted")
	}))
end

-- Each field's focus name, made once rather than per frame.
---@type table<beat.MetadataFieldKey, string>
local FOCUS = {
	title = "metadata:title",
	artist = "metadata:artist",
	album = "metadata:album",
	albumArtist = "metadata:albumArtist",
	track = "metadata:track",
	disc = "metadata:disc",
	date = "metadata:date",
	genre = "metadata:genre"
}

---@class beat.MetadataEditorState: beat.OverlayState
---@field kind "track"|"album"
---@field heading string
---@field trackIds number[]
---@field fields beat.MetadataField[]
---@field initial table<string, string>
---@field draft table<string, string>
---@field album beat.Album? # Whose cover is shown until another is chosen
---@field cover string? # The image that was chosen for it
---@field coverError string?
---@field preview { path: string, size: number, assets: wonderland.Assets, asset: wonderland.Asset? }? # That image, while it is shown
---@field rewriteLabel string? # The line under an album's fields, made with the dialog

---@param value unknown
---@return string
local function shown(value)
	if value == nil then return "" end
	return tostring(value)
end

--- The value the tracks share, or "" when they differ. There is at least one track.
---@param tracks beat.Track[]
---@param key string
---@return string
local function shared(tracks, key)
	local firstTrack = tracks[1]
	if firstTrack == nil then return "" end
	local first = shown(firstTrack[key])
	for at = 2, #tracks do
		if shown(tracks[at][key]) ~= first then return "" end
	end
	return first
end

--- Takes an image for the cover, or says what is wrong with it.
---@param state beat.MetadataEditorState
---@param file string
local function choose(state, file)
	if artwork.isCoverImage(file) then
		state.cover, state.coverError = file, nil
	else
		state.coverError = "Choose a JPEG or PNG image"
	end
end

---@param state beat.MetadataEditorState
local function dropPreview(state)
	local kept = state.preview
	state.preview = nil
	if kept ~= nil and kept.asset ~= nil then kept.assets:release(kept.asset) end
end

--- The chosen image at the size it is shown, made once.
---@param app beat.App
---@param state beat.MetadataEditorState
---@param size number
---@return wonderland.Asset?
local function previewOf(app, state, size)
	local file, assets, kept = state.cover, app.assets, state.preview
	if file == nil or assets == nil then return nil end
	if kept ~= nil and kept.path == file and kept.size == size and kept.assets == assets then return kept.asset end
	dropPreview(state)
	kept = { path = file, size = size, assets = assets }
	state.preview = kept
	local decoded = artwork.load(file)
	if decoded == nil then return nil end
	local fitted = artwork.fit(decoded, size)
	decoded:close()
	local isDone, uploaded = pcall(assets.upload, assets, fitted)
	if isDone then kept.asset = uploaded --[[@as wonderland.Asset]] else fitted:close() end
	return kept.asset
end

---@class beat.MetadataEditorOverlay: beat.OverlaySurface
local editor = { leaves = true }

---@param app beat.App
---@param params { kind: string?, id: number?, path: string? }
---@return beat.MetadataEditorState?
function editor.new(app, params)
	local library = app.services.library.current
	if library == nil or params.id == nil then return nil end

	---@type beat.MetadataEditorState
	local state
	if params.kind == "track" then
		local track = library:track(params.id)
		if track == nil then return nil end
		state = {
			kind = "track",
			heading = "Edit track",
			album = library:album(track.albumId),
			trackIds = { track.id },
			fields = TRACK_FIELDS,
			initial = {
				title = track.title,
				artist = track.artist,
				album = track.album,
				albumArtist = track.albumArtist,
				track = shown(track.number),
				disc = shown(track.disc),
				date = shown(track.year),
				genre = shown(track.genre)
			},
			draft = {}
		}
	elseif params.kind == "album" then
		local album = library:album(params.id)
		if album == nil or #album.tracks == 0 then return nil end
		local ids = {}
		for at, track in ipairs(album.tracks) do ids[at] = track.id end
		state = {
			kind = "album",
			heading = "Edit album",
			album = album,
			trackIds = ids,
			fields = ALBUM_FIELDS,
			initial = {
				album = album.title,
				albumArtist = album.artist,
				date = shown(album.year),
				genre = shared(album.tracks, "genre")
			},
			draft = {},
			rewriteLabel = #ids .. (#ids == 1 and " track" or " tracks") .. " will be rewritten."
		}
	else
		return nil
	end

	if type(params.path) == "string" then choose(state, params.path) end
	for key, value in pairs(state.initial) do state.draft[key] = value end
	local firstField = state.fields[1]
	if firstField ~= nil then
		local first = firstField.key
		local draftValue = state.draft[first]
		if draftValue ~= nil then app:focusField(FOCUS[first], #draftValue) end
	end
	return state
end

---@param app beat.App
---@param _overlay beat.OverlayInstance<beat.MetadataEditorState>
function editor.close(app, _overlay)
	app:focusField(nil)
end

---@param _app beat.App
---@param overlay beat.OverlayInstance<beat.MetadataEditorState>
function editor.gone(_app, overlay) dropPreview(overlay.state) end

--- The fields that changed, as tag changes; nil and the reason when one cannot be written.
---@param state beat.MetadataEditorState
---@return treble.TagChanges? changes
---@return string? err
local function changesOf(state)
	local changes = {}
	for _, field in ipairs(state.fields) do
		local key = field.key
		local value = (state.draft[key] or ""):match("^%s*(.-)%s*$")
		if value ~= state.initial[key] then
			if value == "" then
				changes[key] = false
			elseif field.number then
				local number = tonumber(value)
				if number == nil or number < 0 or number % 1 ~= 0 then return nil, field.label .. " must be a whole number" end
				changes[key] = number
			else
				changes[key] = value
			end
		end
	end
	if state.cover ~= nil then changes.cover = state.cover end
	return changes
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.MetadataEditorState>
local function save(app, overlay)
	local state = overlay.state
	local changes, err = changesOf(state)
	if changes == nil then
		app.services.toasts:show(err or "These tags can't be written", "error")
		return
	end
	app:close(overlay)
	if next(changes) ~= nil then app:act({ type = "writeMetadata", trackIds = state.trackIds, changes = changes }) end
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.MetadataEditorState>
---@param message beat.AnyMessage
function editor.update(app, overlay, message)
	if message.type == "metadataDraft" then
		overlay.state.draft[message.field] = message.value or ""
		app:refresh()
	elseif message.type == "coverPicked" then
		if type(message.path) == "string" and message.path ~= "" then
			choose(overlay.state, message.path)
			app:refresh()
		end
	elseif message.type == "metadataSave" then
		save(app, overlay)
	elseif message.type == "metadataCancel" then
		app:close(overlay)
	else
		return false
	end
	return true
end

---@type beat.CoverPickMessage
local PICK = { type = "coverPick" }
local COVER_SIZE = 84

--- The cover as it is, or as it will be, and the way to another one.
---@param app beat.App
---@param ctx beat.ui.Context
---@param state beat.MetadataEditorState
---@param width number
---@return wonderland.Element
---@return number height
local function coverRow(app, ctx, state, width)
	local theme = ctx.theme
	local side, gap, radius = theme:px(COVER_SIZE), theme:px(16), theme:radius("md", "covers")
	local picture ---@type wonderland.Element
	local asset = previewOf(app, state, side)
	if asset ~= nil then
		picture = div():style(sty():size(side, side):radius(radius):image(asset.texture, asset.uv))
	elseif state.cover == nil and state.album ~= nil then
		picture = cover.view(app, { album = state.album, size = side, radius = radius })
	else
		picture = div():style(sty():size(side, side):radius(radius):row():align("center"):justify("center"):bg(theme:color("surface"))):children(
			ui.icon(ctx, { name = "disc", size = theme:px(32), colour = theme:color("muted") })
		)
	end
	local says = state.coverError or state.cover ~= nil and path.basename(state.cover) or "Cover"
	local tone = state.coverError ~= nil and "danger" or state.cover ~= nil and "text" or "muted"
	local beside = div():style(sty():column():w(width - side - gap):gap(theme:px(10))):children(
		text(says):style(theme:s():w(width - side - gap):text(theme:type("sm")):fg(theme:color(tone)):ellipsis())
	)
	local picker = winit.FileDialog
	if not (platform.android and (picker == nil or picker.pickFile == nil)) then
		beside:children(dialog.button(app, ctx, "Choose image…", PICK, "secondary", "folder"))
	end
	return div():style(sty():row():w(width):h(side):gap(gap):align("center")):children(picture, beside), side
end

local SAVE = { type = "metadataSave" }
local CANCEL = { type = "metadataCancel" }

-- One draft handler per field, and one submit for the form: the dialog is built again on every
-- keystroke, and a closure per field per frame is one the trace compiler closes each time.
---@type table<string, fun(value: string): table>
local inputHandlers = {}

---@param key string
---@return fun(value: string): table
local function inputFor(key)
	local handler = inputHandlers[key]
	if handler == nil then
		handler = |value| -> { type = "metadataDraft", field = key, value = value }
		inputHandlers[key] = handler
	end
	return handler
end

---@return table
local function submitSave()
	return SAVE
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.MetadataEditorState>
---@param window wonderland.RenderWindow
---@return wonderland.Element
function editor.view(app, overlay, window)
	local state = overlay.state
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local body = dialog.new(app, window, 460)
	local inner = body.inner
	local rowHeight, rowGap = theme:px(38), theme:px(8)
	local rowsHeight = #state.fields * (rowHeight + rowGap) - rowGap
	local gap = theme:px(12)
	local labelWidth = theme:px(104)
	local fieldWidth = inner - theme:px(ICON_SIZE) - labelWidth - gap * 2

	local kept = styleCache.of(theme, "metadataEditor", inner) --[[@as { row: wonderland.StyleBuilder?, label: wonderland.StyleBuilder }]]
	if kept.row == nil then
		kept.row = sty():row():w(inner):h(rowHeight):gap(gap):align("center")
		kept.label = theme:s():w(labelWidth):text(theme:type("sm")):fg(theme:color("muted")):ellipsis()
	end

	local rows, places = {}, {}
	for at = 1, #state.fields do
		local field = state.fields[at]
		local key = field.key
		places[assert(FOCUS[key])] = (at - 1) * (rowHeight + rowGap)
		rows[at] = div():style(assert(kept.row)):children({
			iconColumn(ctx, theme, field.icon),
			text(field.label):style(kept.label),
			ui.field(ctx, {
				name = FOCUS[key],
				value = state.draft[key] or "",
				placeholder = state.kind == "album" and key == "genre" and state.initial.genre == "" and "Mixed" or "",
				width = fieldWidth,
				oninput = inputFor(key),
				onsubmit = submitSave
			})
		})
	end
	body:add(coverRow(app, ctx, state, inner))
	body:add(div():style(sty():column():w(inner):h(rowsHeight):gap(rowGap)):children(rows), rowsHeight, places)
	if state.rewriteLabel ~= nil then body:copy(state.rewriteLabel) end

	return body:view({
		title = state.heading,
		-- A press that misses a field must not throw away what was typed in the others.
		dismiss = false,
		z = 132,
		actions = {
			dialog.button(app, ctx, "Cancel", CANCEL),
			dialog.button(app, ctx, "Save", SAVE, "primary")
		}
	})
end

return editor
