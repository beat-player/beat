-- Where a track or a whole album goes: one row per playlist, with how many tracks it would hold.
-- With no playlist to offer, the panel says so and grows the first one around the item instead:
-- the listener came here to file something away, so the empty panel is the place to do it.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local dialog = require("beat.app.components.dialog")
local format = require("beat.app.components.helpers.format")
local names = require("beat.music.names")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@class beat.PlaylistPickerState: beat.OverlayState
---@field kind "album"|"track"
---@field id number

---@class beat.PlaylistPickerStyles
---@field rowHeight number
---@field rowPadding number
---@field rowGap number
---@field name wonderland.StyleBuilder
---@field createName wonderland.StyleBuilder
---@field count wonderland.StyleBuilder
---@field badge wonderland.StyleBuilder
---@field divider wonderland.StyleBuilder
---@field emptyIcon wonderland.StyleBuilder
---@field emptyTitle wonderland.StyleBuilder
---@field emptyCopy wonderland.StyleBuilder

-- Every panel a picker draws shares these: the row's one height, padding and gap, the badge the
-- create row leads with, and the empty state's mark, title and copy. They are built once per theme
-- and panel width, not once per frame: the labels are boxes of their own so a long name ellipsizes
-- before it reaches the track count, which is why the width is part of the key.
---@type table<beat.Theme, table<number, beat.PlaylistPickerStyles>>
local stylesByTheme = setmetatable({}, { __mode = "k" })

---@param theme beat.Theme
---@param content number # The panel's inner width, which every box below is cut to
---@return beat.PlaylistPickerStyles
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
		local inner = content - rowPadding * 2 - rowGap
		-- The count keeps a readable column even in a window narrow enough that a fixed one would
		-- leave the name nothing, which is how the two lines ended up drawn over one another.
		local countWidth = math.min(theme:px(80), math.max(theme:px(44), math.floor(inner * 0.35)))
		local nameWidth = math.max(theme:px(1), inner - countWidth)
		local badgeSize = theme:px(24)
		styles = {
			rowHeight = rowHeight,
			rowPadding = rowPadding,
			rowGap = rowGap,
			name = theme:s():w(nameWidth):text(theme:type("base")):fg(theme:color("text")):ellipsis(),
			createName = theme:s()
				:w(math.max(theme:px(1), inner - badgeSize)):text(theme:type("base")):weight("semibold"):fg(theme:color("text"))
				:ellipsis(),
			count = theme:s():w(countWidth):text(theme:type("sm")):fg(theme:color("muted")):align("end"),
			badge = sty()
				:size(badgeSize, badgeSize):radius(theme:radius("circle")):bg(theme:color("accent", 0.14)):row():align("center")
				:justify("center"),
			divider = sty():wrel(1.0):h(theme:stroke()):bg(theme:color("border")),
			emptyIcon = sty()
				:size(theme:px(56), theme:px(56)):radius(theme:radius("circle")):bg(theme:color("accent", 0.14)):row():align("center")
				:justify("center"),
			emptyTitle = theme:s():text(theme:type("base")):weight("bold"):fg(theme:color("text")),
			emptyCopy = theme:s():text(theme:type("sm")):fg(theme:color("muted"))
		}
		byContent[content] = styles
	end
	return styles
end

---@class beat.PlaylistPickerOverlay: beat.OverlaySurface
local playlistPicker = { leaves = true }

---@param params { kind: "album"|"track", id: number }
---@param app beat.App
function playlistPicker.new(app, params)
	if params.kind ~= "album" and params.kind ~= "track" then return nil end
	if params.id == nil then return nil end
	---@type beat.PlaylistPickerState
	return { kind = params.kind, id = params.id }
end

--- What the item is called, which is also what a playlist made for it starts out called.
---@param app beat.App
---@param state beat.PlaylistPickerState
---@return string? title
---@return beat.Album? album
---@return beat.Track? track
local function pickerItem(app, state)
	local library = app.services.library.current
	if library == nil then return nil, nil, nil end
	if state.kind == "album" then
		local album = library:album(state.id)
		return album ~= nil and album.title or nil, album, nil
	end
	local track = library:track(state.id)
	return track ~= nil and track.title or nil, nil, track
end

--- The name a new playlist starts with: the item's own, numbered if a list already has it, since a
-- playlist cannot be renamed and a bare "New playlist" would be a name it kept forever.
---@param taxonomy beat.Taxonomy
---@param title string
---@return string
local function freshPlaylistName(taxonomy, title)
	local taken = {}
	for _, playlist in ipairs(taxonomy.playlists) do
		taken[names.fold(playlist.name)] = true
	end
	if not taken[names.fold(title)] then return title end
	local suffix = 2
	while taken[names.fold(title .. " " .. suffix)] do suffix += 1 end
	return title .. " " .. suffix
end

--- A playlist holding the item the picker was opened for, saved and ready to name-check.
---@param app beat.App
---@param state beat.PlaylistPickerState
---@return beat.Playlist?
local function createPlaylistWithItem(app, state)
	local title, album, track = pickerItem(app, state)
	local name = title or "New playlist"
	if name:match("%S") == nil then name = "New playlist" end
	local taxonomy = app.services.collections.taxonomy
	local playlist = taxonomy:addPlaylist(freshPlaylistName(taxonomy, name), false, nil, nil, { manual = true })
	if playlist == nil then return nil end
	if album ~= nil then
		taxonomy:setPlaylistAlbum(playlist, album)
	elseif track ~= nil then
		taxonomy:setPlaylistTrack(playlist, names.trackKey(track), true)
	end
	return playlist
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.PlaylistPickerState>
---@param message beat.AnyMessage
function playlistPicker.update(app, overlay, message)
	local state = overlay.state
	if message.type == "addToPlaylist" then
		local playlist = app.services.collections.taxonomy:playlist(message.playlistId)
		local library = app.services.library.current
		if playlist ~= nil and library ~= nil then
			if state.kind == "album" then
				local album = library:album(state.id)
				if album ~= nil then app.services.collections.taxonomy:setPlaylistAlbum(playlist, album) end
			else
				local track = library:track(state.id)
				if track ~= nil then app.services.collections.taxonomy:setPlaylistTrack(playlist, names.trackKey(track), true) end
			end
			app.services.collections:save()
			app.services.toasts:show("Added to " .. playlist.name)
		end
		app:close(overlay)
		app:refresh()
		return true
	elseif message.type == "newPlaylistWithItem" then
		local playlist = createPlaylistWithItem(app, state)
		if playlist == nil then
			app.services.toasts:show("Could not create a playlist", "error")
		else
			app.services.collections:save()
			app.services.toasts:show("Added to " .. playlist.name)
			app:close(overlay)
		end
		app:refresh()
		return true
	end
	return false
end

--- One playlist, or the create row when `playlist` is nil: a mark, a name, and a track count.
--- The row is the shared list row, so its hover and press fill are the panel's inner width and its
--- content sits inside that fill, centred on one line; every row in the panel is the same width.
---@param app beat.App
---@param ctx beat.ui.Context
---@param playlist beat.Playlist?
---@param count number
---@param styles beat.PlaylistPickerStyles
---@return wonderland.Element
local function pickerRow(app, ctx, playlist, count, styles)
	local theme = app.services.appearance.theme
	local action = playlist ~= nil and { type = "addToPlaylist", playlistId = playlist.id } or {
		type = "newPlaylistWithItem"
	}
	local children
	if playlist == nil then
		children = {
			div()
				:style(styles.badge)
				:children({ ui.icon(ctx, { name = "add", size = theme:px(14), colour = theme:color("text") }) }),
			text("New playlist"):style(styles.createName)
		}
	else
		children = {
			text(playlist.name):style(styles.name),
			text(format.count(count, "track")):style(styles.count)
		}
	end
	return ui.listRow(
		ctx,
		{
			height = styles.rowHeight,
			padding = styles.rowPadding,
			gap = styles.rowGap,
			justify = playlist == nil and "start" or "space-between",
			onClick = action,
			children = children
		}
	)
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.PlaylistPickerState>
---@param window wonderland.RenderWindow
function playlistPicker.view(app, overlay, window)
	local state = overlay.state
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local taxonomy = app.services.collections.taxonomy
	local panel = dialog.new(app, window, 400, true)
	local content = panel.inner
	local styles = pickerStyles(theme, content)

	local count = #taxonomy.playlists
	local rows = {}
	if count > 0 then
		-- The create row leads the list: making a playlist is the other thing a listener comes here
		-- to do, and it costs one row to keep both answers in the same place.
		rows[#rows + 1] = pickerRow(app, ctx, nil, 0, styles)
		rows[#rows + 1] = div()
			:style(sty():wrel(1.0):h(theme:px(13)):pad(theme:px(6), 0, theme:px(6), 0)):children({ div():style(styles.divider) })
		for _, playlist in ipairs(taxonomy.playlists) do
			rows[#rows + 1] = pickerRow(app, ctx, playlist, #app.services.collections:playlistTracks(playlist), styles)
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
					:children({ ui.icon(ctx, { name = "playlists", size = theme:px(26), colour = theme:color("text") }) }),
				text("No playlists yet"):style(styles.emptyTitle),
				text(state.kind == "album" and "Create one and this album goes straight in." or "Create one and this track goes straight in."):style(styles.emptyCopy),
				dialog.button(app, ctx, "New playlist", { type = "newPlaylistWithItem" }, "primary", "add")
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
		title = state.kind == "album" and "Add album to playlist" or "Add track to playlist",
		closable = true,
		z = 121
	})
end

return playlistPicker
