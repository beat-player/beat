-- The album screen: its cover, its details and its track table. The artist's name opens the
-- artist's page.
local fs = require("fs")
local platform = require("beat.platform")
local ui = require("beat-ui")
local artwork = require("beat.music.artwork")
local format = require("beat.app.components.helpers.format")
local cover = require("beat.app.components.cover")
local collection = require("beat.app.components.collection")
local collectionParts = require("beat.app.components.collection_parts")

---@type beat.PageSurface
local albumPage = {}

--- The message a press on the current album's play control sends; the same table every frame.
local TOGGLE_PLAY = { type = "togglePlay" }

--- What a track's row sends when it is clicked, one per track: an album page builds its rows
--- again on every scroll step, and a message the row never changes can be sent again.
---@type table<beat.Track, table>
local trackActions = setmetatable({}, { __mode = "k" })

---@param track beat.Track
---@return table
local function trackAction(track)
	local message = trackActions[track]
	if message == nil then
		message = { type = "playTrack", trackId = track.id, albumId = track.albumId }
		trackActions[track] = message
	end
	return message
end

--- The number a row shows: the track's own, or its place when the library gave it none.
---@param track beat.Track
---@param at number
---@return number
local function trackIndex(track, at)
	return track.number or at
end

--- The things a page for one album sends and draws that do not depend on what is playing now: the
--- cover it opens, the menu under a right-click, the artist's page, the two ways of playing it and
--- the ratings. Kept per album, because a page is built again every frame it is scrolled.
---@class beat.pages.AlbumUi
---@field openCover beat.OpenMessage
---@field coverMenu beat.OpenMessage # Open the album's menu where the pointer is
---@field subtitleAction beat.NavigateMessage
---@field playAction beat.PlayAlbumMessage
---@field shuffleAction beat.PlayAlbumMessage
---@field shuffleMenu beat.OpenMessage # The same modes, started on this album
---@field rate fun(stars: number): beat.Message
---@field cover fun(size: number): wonderland.Element
---@field trackAction fun(track: beat.Track, at: number): beat.Message
---@field trackIndex fun(track: beat.Track, at: number): number
---@field meta string? # The line under the title, kept with the track list it counts
---@field metaTracks beat.Track[]?
---@field metaCount number?
---@field metaLast beat.Track?
---@field metaYear number?
---@field props table

---@type table<beat.Album, beat.pages.AlbumUi>
local albumUi = setmetatable({}, { __mode = "k" })

--- The line under an album's title, rebuilt only when the tracks it counts have changed. A folder
--- added to the library mutates the album in place -- the track list is replaced and the length
--- summed from it -- so the record's own words would otherwise keep the first scan's count and
--- length. The list, its length and its last track are the fingerprint: adding a track changes
--- the length, and a folder scanned again replaces the list even when the count comes out equal.
---@param kept beat.pages.AlbumUi
---@param album beat.Album
---@return string
local function metaFor(kept, album)
	local tracks = album.tracks
	local count = #tracks
	if
		kept.meta == nil
		or kept.metaTracks ~= tracks
		or kept.metaCount ~= count
		or kept.metaLast ~= tracks[count]
		or kept.metaYear ~= album.year
	then
		kept.metaTracks, kept.metaCount, kept.metaLast = tracks, count, tracks[count]
		kept.metaYear = album.year
		kept.meta = (album.year and (album.year .. " · ") or "")
			.. format.count(count, "track")
			.. " · "
			.. format.duration(album.duration)
	end
	return assert(kept.meta)
end

--- The things one album's page sends and draws, made the first time the album is shown. It is
--- kept apart from the lookup that follows so the frames after the first only read the record:
--- a function declared in the lookup itself is one the trace compiler gives up on, however often
--- the record is already there.
---@param app beat.App
---@param album beat.Album
---@return beat.pages.AlbumUi
local function buildUi(app, album)
	local id = album.id
	local artistId = album.artistId
	local openCover = { type = "open", overlay = "cover_view", id = id }
	local coverMenu = { type = "open", overlay = "menu", menu = "album", id = id }
	local subtitleAction = { type = "navigate", page = { kind = "artist", id = artistId } }
	local playAction = { type = "playAlbum", id = id }
	local shuffleAction = { type = "playAlbum", id = id, shuffle = true }
	local shuffleMenu = { type = "open", overlay = "menu", menu = "shuffle", source = "album", id = id }
	local coverFor = |size| -> cover
		.view(
			app,
			{
				album = album,
				size = size,
				radius = app.services.appearance.theme:radius("lg", "covers"),
				glow = true,
				sheen = true
			}
		)
	---@param stars number
	---@return beat.Message
	local function rate(stars)
		return { type = "rateAlbum", id = id, stars = stars }
	end
	---@type beat.pages.AlbumUi
	return {
		openCover = openCover,
		coverMenu = coverMenu,
		subtitleAction = subtitleAction,
		playAction = playAction,
		shuffleAction = shuffleAction,
		shuffleMenu = shuffleMenu,
		rate = rate,
		cover = coverFor,
		trackAction = trackAction,
		trackIndex = trackIndex,
		props = {
			window = nil,
			label = nil,
			cover = coverFor,
			coverAction = openCover,
			coverMenu = coverMenu,
			moreAction = coverMenu,
			title = album.title,
			subtitle = album.artist,
			subtitleAction = subtitleAction,
			meta = nil,
			playAction = playAction,
			playIcon = "play",
			ratings = nil,
			phoneHero = true,
			shuffleAction = shuffleAction,
			shuffleMenu = shuffleMenu,
			rating = nil,
			onRate = nil,
			tracks = album.tracks,
			trackAction = trackAction,
			trackIndex = trackIndex
		}
	}
end

---@param app beat.App
---@param album beat.Album
---@return beat.pages.AlbumUi
local function uiFor(app, album)
	local found = albumUi[album]
	if found ~= nil then return found end
	found = buildUi(app, album)
	albumUi[album] = found
	return found
end

--- Two album pages are different pages even with the same cover: the scroll and the back
--- stack tell them apart by this, not by the kind.
---@param page beat.PageKey
---@return string
function albumPage.key(page)
	return "album:" .. tostring(page.id)
end

--- Written down by the key the library files the album under, which survives a rescan; the id is
--- only the order that scan found it in. An album a later scan dropped has nothing to reopen, and
--- is written down as home.
---@param app beat.App
---@param page beat.PageInstance
---@return beat.SavedPage
function albumPage.save(app, page)
	local library = app.services.library.current
	local album = library ~= nil ? (library:album(page.id --[[@as number]] )) : nil
	if album == nil then return { kind = "home" } end
	return { kind = "album", albumKey = album.key }
end

---@param app beat.App
---@param saved beat.SavedPageInput
---@return beat.Route?
function albumPage.restore(app, saved)
	local library = app.services.library.current
	local albumKey = saved.albumKey
	if library == nil or type(albumKey) ~= "string" then return nil end
	local album = library:findAlbum(albumKey)
	if album == nil then return nil end
	return { kind = "album", id = album.id }
end

--- The album a page shows, while the library still has it.
---@param app beat.App
---@param page beat.PageInstance
---@return beat.Album?
local function shownAlbum(app, page)
	if type(page.id) ~= "number" then return nil end
	local library = app.services.library.current
	return library ~= nil ? (library:album(page.id)) : nil
end

local COVER_DROP = { icon = "disc", title = "Drop to set cover", copy = "Release to use it as the album's cover" }

---@param app beat.App
---@param page beat.PageInstance
---@return beat.DropHint?
function albumPage.dropHint(app, page)
	return platform.changesMusic() and shownAlbum(app, page) ~= nil and COVER_DROP or nil
end

--- An image dropped on an album is offered as its cover.
---@param app beat.App
---@param page beat.PageInstance
---@param paths string[]
---@return boolean
function albumPage.drop(app, page, paths)
	local album = shownAlbum(app, page)
	if album == nil or not platform.changesMusic() then return false end
	for _, path in ipairs(paths) do
		if fs.isfile(path) and artwork.isCoverImage(path) then
			-- One that is being edited keeps what was typed.
			if app:overlay("metadata_editor") ~= nil then
				app:act({ type = "coverPicked", path = path })
			else
				app:act({ type = "open", overlay = "metadata_editor", kind = "album", id = album.id, path = path })
			end
			return true
		end
	end
	app:act({ type = "toast", text = "Drop a JPEG or PNG image to change the cover", tone = "error" })
	return true
end

--- Space, or the bar's play, with nothing queued: on an album page that means this album, which
--- only the page knows. With a queue it is the player's pause, and goes on to playback.
---@param app beat.App
---@param page beat.PageInstance
---@param message beat.AnyMessage
function albumPage.update(app, page, message)
	if message.type ~= "togglePlay" or app.services.playback.player.queue ~= nil then return false end
	local id = assert(page.id)
	local library = app.services.library.current
	local album = library ~= nil ? (library:album(id)) : nil
	if album == nil then return false end
	app.services.playback.player:playAlbum(album)
	app:refresh()
	return true
end

--- What the page of an album says now, or nothing once the library doesn't have it: a page kept in the history outlives the
--- scan that made it.
---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@return beat.components.CollectionProps?
local function propsOf(app, page, window)
	local album = shownAlbum(app, page)
	if album == nil then return nil end
	local current = app.services.playback:current()
	local thisAlbum = current?.albumId == album.id
	local playing = app.services.playback.player:isPlaying()
	local ratings = app.registry:hasPlugin("ratings")
	local kept = uiFor(app, album)
	local props = kept.props

	-- The record outlives the scan that filled it: a folder added to the library mutates this
	-- album's track list and length, and the ratings plugin can be switched between frames. So
	-- everything that comes from the album or the registry is written from what it says now; the
	-- record only keeps what those values were, so the frame allocates nothing unless they moved.
	props.window = window
	props.title = album.title
	props.subtitle = album.artist
	props.meta = metaFor(kept, album)
	props.tracks = album.tracks
	props.ratings = ratings
	props.onRate = ratings and kept.rate or nil
	props.playAction = thisAlbum and TOGGLE_PLAY or kept.playAction
	props.playIcon = playing and thisAlbum and "pause" or "play"
	props.loading = thisAlbum and app.services.playback.player:isLoading()
	props.rating = ratings and app.services.collections.taxonomy:albumRating(album.key) or nil
	return props --[[@as beat.components.CollectionProps]]
end

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@return wonderland.Element
function albumPage.view(app, page, window)
	local props = propsOf(app, page, window)
	if props == nil then
		return ui.emptyState(app:ui(window), {
			title = "Album not found",
			copy = "The scan no longer has it.",
			actionLabel = "Library",
			action = { type = "navigate", page = { kind = "library" } }
		})
	end
	return collection.view(app, props)
end

-- What its parts are made of in this frame.
local now ---@type beat.components.CollectionProps?

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@return boolean
function albumPage.prepare(app, page, window)
	now = propsOf(app, page, window)
	return now ~= nil
end

albumPage.parts = collectionParts.of(|| -> now, "There is nothing on it.")
albumPage.layout = { gap = 20, items = { collectionParts.head({ "title", "artist", "meta", "actions" }), { widget = "part", part = "tracks" } } }

return albumPage
