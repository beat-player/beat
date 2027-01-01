-- The playlist screen: the collection view with its own cover, its kind, and -- for a list that
-- can grow by hand -- the control that adds more to it. A built-in smart list is read-only.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local format = require("beat.app.components.helpers.format")
local PlaylistArt = require("beat.app.components.playlist_art")
local collection = require("beat.app.components.collection")
local collectionParts = require("beat.app.components.collection_parts")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@type beat.PageSurface
local playlistPage = {}

---@type beat.TogglePlayMessage
local TOGGLE_PLAY = { type = "togglePlay" }

--- Messages the page's own controls send, kept per playlist: the page is built again on every
--- frame of a scroll, and the same tables are handed back each time.
---@type table<beat.Playlist, beat.Message>
local playMessages = setmetatable({}, { __mode = "k" })
---@type table<beat.Playlist, beat.Message>
local addMessages = setmetatable({}, { __mode = "k" })

---@param playlist beat.Playlist
---@return beat.Message
local function playFor(playlist)
	local kept = playMessages[playlist]
	if kept == nil then
		kept = { type = "playPlaylist", id = playlist.id }
		playMessages[playlist] = kept
	end
	return kept
end

---@param playlist beat.Playlist
---@return beat.Message
local function addFor(playlist)
	local kept = addMessages[playlist]
	if kept == nil then
		kept = { type = "open", overlay = "playlist_adder", playlistId = playlist.id }
		addMessages[playlist] = kept
	end
	return kept
end

---@type table<beat.Playlist, beat.Message>
local menuMessages = setmetatable({}, { __mode = "k" })

---@param playlist beat.Playlist
---@return beat.Message
local function menuFor(playlist)
	local kept = menuMessages[playlist]
	if kept == nil then
		kept = { type = "open", overlay = "menu", menu = "playlist", id = playlist.id }
		menuMessages[playlist] = kept
	end
	return kept
end

-- What the page's shuffle button sends, one record per playlist: the page is built again every
-- frame it is scrolled, and neither the plain shuffle nor its mode menu changes with the page.
---@type table<beat.Playlist, { action: table, menu: table }>
local shuffleMessages = setmetatable({}, { __mode = "k" })

---@param playlist beat.Playlist
---@return { action: table, menu: table }
local function shuffleFor(playlist)
	local kept = shuffleMessages[playlist]
	if kept == nil then
		local id = playlist.id
		kept = {
			action = { type = "playPlaylist", id = id, shuffle = true },
			menu = { type = "open", overlay = "menu", menu = "shuffle", source = "playlist", id = id }
		}
		shuffleMessages[playlist] = kept
	end
	return kept
end

---@param page beat.PageKey
---@return string
function playlistPage.key(page)
	return "playlist:" .. tostring(page.id)
end

--- A playlist id is written down with its list, so it stays the same across launches.
---@param _app beat.App
---@param page beat.PageInstance
---@return beat.SavedPage
function playlistPage.save(_app, page)
	if type(page.id) ~= "number" then return { kind = "playlist" } end
	return { kind = "playlist", playlistId = page.id }
end

---@param app beat.App
---@param saved beat.SavedPageInput
---@return beat.Route?
function playlistPage.restore(app, saved)
	local taxonomy = app.services.collections.taxonomy
	local playlistId = saved.playlistId
	if taxonomy == nil or type(playlistId) ~= "number" then return nil end
	local playlist = taxonomy:playlist(playlistId)
	if playlist == nil then return nil end
	return { kind = "playlist", id = playlist.id }
end

--- What the page of a playlist says now, or nothing once it is deleted: a page kept in the history outlives it.
---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@return beat.components.CollectionProps?
local function propsOf(app, page, window)
	local ctx = app:ui(window)
	local playlist = app.services.collections.taxonomy:playlist(page.id --[[@as number]] )
	if playlist == nil then return nil end
	local tracks = PlaylistArt.tracks(app, playlist)
	local builtin = playlist.builtin == true
	local tagNames = {}
	for _, id in ipairs(playlist.tagIds) do
		local tag = app.services.collections.taxonomy.tagById[id]
		if tag ~= nil then tagNames[#tagNames + 1] = tag.name end
	end
	local duration = 0
	for _, track in ipairs(tracks) do duration += track.duration end

	-- A built-in list's name already says what it holds, so it has no line under it.
	local subtitle = not builtin and "Playlist" or nil
	if not builtin and playlist.autoTagId ~= nil then
		subtitle = "Auto playlist"
	elseif not builtin and playlist.smart and #tagNames > 0 then
		subtitle = "Smart playlist · " .. table.concat(tagNames, playlist.match == "any" ? " or " : " · ")
	end

	local current = app.services.playback:current()
	local queue = app.services.playback.player.queue
	local source = queue?.source
	local thisPlaylist = current ~= nil and source == "playlist:" .. tostring(playlist.id)
	local playing = app.services.playback.player:isPlaying()

	local emptyTitle = builtin and "Nothing in this list yet" or "This playlist is empty"
	local emptyCopy = builtin
		and "Play some music, or add files to your library, and this list fills itself."
		or "Use + to add albums or tracks, or right-click a track and add it here."
	local empty = div()
		:style(sty():column():wrel(1.0):h(120):align("center"):justify("center"):gap(10))
		:children(
			{
				ui.icon(
					ctx,
					{
						name = "playlists",
						size = app.services.appearance.theme:px(34),
						colour = app.services.appearance.theme:color("faint")
					}
				),
				text(emptyTitle)
					:style(
						app.services.appearance.theme:s()
							:text(app.services.appearance.theme:type("lg")):weight("bold"):fg(app.services.appearance.theme:color("text"))
					),
				text(emptyCopy)
					:style(
						app.services.appearance.theme:s()
							:text(app.services.appearance.theme:type("sm")):fg(app.services.appearance.theme:color("muted"))
					)
			}
		)

	local meta = format.count(#tracks, "track") .. (duration > 0 and (" · " .. format.duration(duration)) or "")
	if not builtin then meta = meta .. " · " .. PlaylistArt.editedLabel(playlist.updatedAt) end

	local shuffle = shuffleFor(playlist)
	-- A tag's automatic list belongs to its tag, and a built-in list is always there: neither
	-- offers deletion of its own.
	local menu = not builtin and playlist.autoTagId == nil and menuFor(playlist) or nil
	return {
		window = window,
		label = builtin ? "SMART PLAYLIST" : "PLAYLIST",
		icons = builtin ? nil : PlaylistArt.icons(app, { playlist = playlist, ui = ctx }),
		coverMenu = menu,
		cover = |size| -> PlaylistArt.view(
			app,
			{
				tracks = tracks,
				size = size,
				radius = app.services.appearance.theme:radius("lg", "covers"),
				name = playlist.name,
				ui = ctx
			}
		),
		title = playlist.name,
		subtitle = subtitle,
		meta = meta,
		playAction = thisPlaylist ? TOGGLE_PLAY : playFor(playlist),
		playIcon = playing and thisPlaylist ? "pause" : "play",
		loading = thisPlaylist and app.services.playback.player:isLoading(),
		shuffleAction = shuffle.action,
		shuffleMenu = shuffle.menu,
		addAction = builtin ? nil : addFor(playlist),
		moreAction = menu,
		tracks = tracks,
		trackAction = |track| -> { type = "playPlaylistTrack", playlistId = playlist.id, trackId = track.id },
		empty = empty
	}
end

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@return wonderland.Element
function playlistPage.view(app, page, window)
	local props = propsOf(app, page, window)
	if props == nil then
		return ui.emptyState(app:ui(window), { title = "Playlist not found", actionLabel = "Playlists", action = { type = "navigate", page = { kind = "playlists" } } })
	end
	return collection.view(app, props)
end

-- What its parts are made of in this frame.
local now ---@type beat.components.CollectionProps?

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@return boolean
function playlistPage.prepare(app, page, window)
	now = propsOf(app, page, window)
	return now ~= nil
end

playlistPage.parts = collectionParts.of(|| -> now, "There is nothing in this playlist yet.")
playlistPage.layout = { gap = 20, items = { collectionParts.head({ "label", "title", "artist", "meta", "actions" }), { widget = "part", part = "tracks" } } }

return playlistPage
