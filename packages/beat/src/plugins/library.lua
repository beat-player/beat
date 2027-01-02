-- The library the app browses: what a scan found, the covers and search built on it, every screen
-- that lists it, and the menu entries that start or queue what is on one of those screens.
local beat = require("beat")
local platform = require("beat.platform")
local library = require("beat.app.services.library")
local covers = require("beat.app.services.covers")
local scan = require("beat.app.services.scan")
local search = require("beat.app.services.search")
local delete = require("beat.app.services.delete")
local duplicates = require("beat.music.duplicates")
local openActions = require("beat.plugins.open_actions")

-- Pages and overlays are named by module, not read here: one is read when it is first shown.
local homePage = "beat.app.pages.home"
local libraryPage = "beat.app.pages.library"
local foldersPage = "beat.app.pages.folders"
local searchPage = "beat.app.pages.search"
local searchAllPage = "beat.app.pages.search_all"
local artistPage = "beat.app.pages.artist"
local albumPage = "beat.app.pages.album"

local sortMenu = "beat.app.overlays.sort_menu"
local coverView = "beat.app.overlays.cover_view"
local trackDelete = "beat.app.overlays.track_delete"

return beat.plugin({ name = "library", version = "1.0.0", author = "beat", description = "Browsing, covers, search and album pages", requires = { core = "^1.0.0", tasks = "^1.0.0" }, setup = function(handle)
	handle.service("library", library)
	handle.service("covers", covers)
	handle.service("artistPictures", require("beat.app.services.artist_pictures"))
	handle.service("imagePick", require("beat.app.services.image_pick"))
	handle.service("scan", scan)
	handle.service("search", search)
	handle.service("skinPreviews", require("beat.app.services.appearance.skin_previews"))
	handle.service("delete", delete)

	handle.page("home", homePage)
	handle.page("library", libraryPage)
	handle.page("folders", foldersPage)
	handle.page("search", searchPage)
	handle.page("searchAll", searchAllPage)
	handle.page("artist", artistPage)
	handle.page("album", albumPage)

	handle.overlay("sort_menu", sortMenu)
	handle.overlay("cover_view", coverView)
	handle.overlay("track_delete", trackDelete)
	handle.overlay("artist_picture", "beat.app.overlays.artist_picture")

	openActions(handle, "playlist_picker", "playlists", 20, "Add to playlist", nil, nil, true)

	handle.action({ menu = "album", title = "Play album", icon = "play", order = 10, quick = true, message = |ctx| -> { type = "playAlbum", id = assert(ctx.album).id, restart = true } })
	handle.action({ menu = "album", title = "Play next", icon = "next", order = 30, message = |ctx| -> { type = "queueAlbum", id = assert(ctx.album).id, next = true } })
	handle.action({ menu = "album", title = "Add to queue", icon = "queue", order = 40, message = |ctx| -> { type = "queueAlbum", id = assert(ctx.album).id } })
	handle.action({ menu = "album", title = "Delete duplicates", icon = "close", order = 70, tone = "danger", when = |ctx| -> platform.changesMusic() and ctx.album ~= nil and #duplicates.find(ctx.album.tracks) > 0, message = |ctx| -> { type = "deleteDuplicates", id = assert(ctx.album).id } })
	handle.action({ menu = "album", title = "Delete album", icon = "close", order = 90, tone = "danger", when = platform.changesMusic, message = |ctx| -> { type = "deleteAlbum", id = assert(ctx.album).id } })

	handle.action({ menu = "track", title = "Play now", icon = "play", order = 10, quick = true, message = |ctx| -> { type = "playTrack", trackId = assert(ctx.track).id, restart = true } })
	handle.action({ menu = "track", title = "Add to queue", icon = "queue", order = 40, message = |ctx| -> { type = "queueTrack", id = assert(ctx.track).id } })
	handle.action({ menu = "track", title = "Delete track", icon = "close", order = 90, tone = "danger", when = platform.changesMusic, message = |ctx| -> { type = "deleteTrack", id = assert(ctx.track).id } })

	handle.action({ menu = "artist", title = "Play all", icon = "play", order = 10, message = |ctx| -> { type = "playArtist", id = assert(ctx.artist).id } })
	handle.action({ menu = "artist", title = "Change picture…", icon = "person", order = 60, message = |ctx| -> { type = "open", overlay = "artist_picture", id = assert(ctx.artist).id } })
end })
