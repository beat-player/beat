-- Tags and playlists: the listener's own organisation of a library that scanning may replace
-- under it. They are keyed by a track key -- a fingerprint of the audio where the scan has one --
-- and saved beside settings rather than in the scan cache, so a rescan keeps them; this is the one
-- place that writes them, and everything that shows them hears about a change here rather than
-- being told to redraw.
local names = require("beat.music.names")
local Taxonomy = require("beat.app.services.collections.taxonomy")
local Signal = require("beat.app.signal")
local time = require("wonderland.time")

-- Each track start bumps a play count and each rating a star, and both land in tags.json. A run of
-- them -- skipping through an album, tapping a few stars -- rewrites the whole file each time, so
-- the write waits until the hand has been still for a moment; a structural edit (a tag, a playlist)
-- still writes at once, because the listener watches for its result.
local SAVE_DELAY = 2

---@class beat.CollectionsService: beat.Service
---@field on table<string, fun(self: beat.ServiceInstance, message: beat.Message): unknown>?
---@field app beat.App? # The app whose page and history may name a playlist being deleted
---@field taxonomy beat.Taxonomy
---@field library beat.LibraryService
---@field toasts beat.ToastsService
---@field changed beat.Signal<nil> # Fired after tags or playlists changed and were written
---@field playlistDeleted beat.Signal<number> # Fired after a playlist and its hidden tag are gone, so the queue can drop its source
---@field dirtyAt number? # When the deferred tags.json write is due; nil when disk has the current taxonomy
---@field playlistTracksCache table<beat.Playlist, beat.CollectionsService.PlaylistTracksEntry> # By the playlist itself: its id is a number, and a table keyed by both the positive ids and the built-in lists' negative ones is mixed, which the trace compiler will not index
---@field recentPlaylistsCache beat.CollectionsService.RecentPlaylistsEntry?
---@field itemTagsCache table<beat.Album|beat.Track, beat.CollectionsService.ItemTagsEntry> # By the item: the tags it carries, so a picker asks once
---@field playlistKeysCache table<beat.Playlist, beat.CollectionsService.PlaylistKeysEntry> # By the playlist: the track keys it holds
---@field recordListen fun(self: beat.CollectionsService, track: beat.Track, playlistId: number?, at: number?) # Counts a track start for last.fm and recently played
local Collections = {}
Collections.__index = Collections
Collections.needs = { "library", "toasts", "options", "app" }

--- One playlist's tracks as they were when the taxonomy and library last changed. The array is
--- the cache's own and every caller gets the same one, so a caller only reads it: playback's
--- queue copies what it is started with.
---@class beat.CollectionsService.PlaylistTracksEntry
---@field tracks beat.Track[]
---@field taxonomy beat.Taxonomy
---@field revision number
---@field library beat.Library
---@field version number

--- The recent order as it was at one taxonomy revision.
---@class beat.CollectionsService.RecentPlaylistsEntry
---@field list beat.Playlist[]
---@field taxonomy beat.Taxonomy
---@field revision number

--- The tags an item carries at one taxonomy revision. An album's set is the intersection of its
--- tracks' tags, which is what its check means.
---@class beat.CollectionsService.ItemTagsEntry
---@field tags table<number, boolean>
---@field taxonomy beat.Taxonomy
---@field revision number
---@field library beat.Library
---@field version number

--- The track keys a playlist holds at one taxonomy revision: its hidden tag's members, read as a
--- set so a row asks whether its track is in it rather than walking the tag map.
---@class beat.CollectionsService.PlaylistKeysEntry
---@field keys table<string, boolean>
---@field taxonomy beat.Taxonomy
---@field revision number

-- Answers a frame reads rather than new empty tables: an item with no tags and a playlist holding
-- nothing. Callers only read them.
local NO_TAGS = {}

--- Drops everything derived from the library and the taxonomy, so no cached array keeps old tracks
--- alive.
---@param self beat.CollectionsService
local function forgetDerived(self)
	self.playlistTracksCache = {}
	self.recentPlaylistsCache = nil
	self.itemTagsCache = setmetatable({}, { __mode = "k" })
	self.playlistKeysCache = setmetatable({}, { __mode = "k" })
end

---@param deps { library: beat.LibraryService, toasts: beat.ToastsService, app: beat.App?, options: { taxonomy: beat.Taxonomy? }? }
---@return beat.CollectionsService
function Collections.new(deps)
	local reused = deps.options ~= nil and deps.options.taxonomy or nil
	local self = setmetatable({
		app = deps.app,
		taxonomy = reused or Taxonomy.load(),
		library = deps.library,
		toasts = deps.toasts,
		changed = Signal.new(),
		playlistDeleted = Signal.new(),
		dirtyAt = nil
	}, Collections)
	forgetDerived(self)

	-- The cache loaded at start is a library the tags from a version-1 file can be claimed against
	-- before anything draws. A scan starts from an empty library and its tracks arrive one at a
	-- time, so adoption waits for its end (`finished`) rather than writing tags.json per track; a
	-- library replacing the old one is adopted at once in case it came with tracks already.
	self:adopt(deps.library.current)
	---@param library beat.Library
	local function adoptLibrary(library) self:adopt(library) end
	deps.library.replaced:connect(adoptLibrary)
	deps.library.finished:connect(adoptLibrary)

	return self
end

--- Files the version-1 entries whose path this library holds under their track's key, and writes
--- the taxonomy when that moved anything: an adoption that was not saved would be done again on the
--- next launch.
---@param library beat.Library?
function Collections:adopt(library)
	if library == nil then return end
	-- A library being replaced drops what was derived from the old one even where the taxonomy did
	-- not move.
	forgetDerived(self)
	if self.taxonomy:adopt(library) then self:save() end
end

--- Writes the taxonomy. The document is encoded here, where it is small, and written by the file
--- worker, so the toggle that asked for it does not hold the frame drawing its check; listeners are
--- told as the write is queued, and `Taxonomy.load` reads what the queue will leave.
function Collections:save()
	self.dirtyAt = nil
	local ok = self.taxonomy:save()
	if not ok then
		self.toasts:show("Could not save tags", "error")
		return
	end
	self.changed:fire()
end

--- A change that can wait: a play count or a rating, which come in runs. The write happens in
--- `step` once the last of them is `SAVE_DELAY` old.
function Collections:saveLater()
	self.dirtyAt = time.now() + SAVE_DELAY
end

---@param now number
---@return boolean changed
---@return boolean|number busy
function Collections:step(now)
	local dirtyAt = self.dirtyAt
	if dirtyAt == nil then return false, false end
	if now >= dirtyAt then
		self:save()
		return false, false
	end
	return false, dirtyAt - now
end

--- The window is closing: a change still settling is queued now rather than lost. The app gives
--- the file worker a moment to write it before the process ends.
function Collections:flush()
	if self.dirtyAt ~= nil then self:save() end
end

--- A restored backup replaced tags.json: a play count still settling belongs to the tags it
--- replaced, and must not be written over the restored ones when the service is closed.
function Collections:discard()
	self.dirtyAt = nil
end

-- The app is being set up again: the taxonomy in memory may be the only thing that has the last
-- play counts, so it is written before the service is dropped.
function Collections:close()
	self:flush()
end

--- Whether an item of the library is an album: its tracks are stored on it.
---@param value beat.Album|beat.Track
---@return value is beat.Album
local function isAlbumItem(value)
	return type((value --[[@as beat.Album]]).tracks) == "table"
end

--- Whether an item of the library is a track: it is filed under an album id.
---@param value beat.Album|beat.Track
---@return value is beat.Track
local function isTrackItem(value)
	return type((value --[[@as beat.Track]]).albumId) == "number"
end

--- The album or track a picker or a menu names, in the library showing.
---@param kind "track"|"album"|string
---@param id number
---@return beat.Album|beat.Track|nil
function Collections:item(kind, id)
	local library = self.library.current
	if library == nil then return nil end
	if kind == "album" then return library:album(id) end
	return library:track(id)
end

--- The tags an item carries, as a set read from the taxonomy once per revision: an album's set is
--- every tag all of its tracks carry, so the picker's row check is one lookup rather than a walk of
--- the album for every tag it lists. The sets are derived state, so they are kept until the
--- taxonomy or the library changes and are not written anywhere.
---@param kind "track"|"album"|string
---@param id number
---@return table<number, boolean>
function Collections:itemTagSet(kind, id)
	local library = self.library.current
	local item = self:item(kind, id)
	if library == nil or item == nil then return NO_TAGS end

	local taxonomy = self.taxonomy
	local entry = self.itemTagsCache[item]
	if
		entry ~= nil
		and entry.taxonomy == taxonomy
		and entry.revision == taxonomy.revision
		and entry.library == library
		and entry.version == library.version
	then
		return entry.tags
	end

	local tags = {}
	local byKey = taxonomy.byKey
	if kind == "album" then
		if not isAlbumItem(item) then return NO_TAGS end
		local tracks = item.tracks
		local count = #tracks
		if count > 0 then
			local firstTrack = tracks[1]
			local first = firstTrack ~= nil and byKey[names.trackKey(firstTrack)] or nil
			if first ~= nil then
				for tagId in pairs(first) do tags[tagId] = true end
				for at = 2, count do
					local set = byKey[names.trackKey(tracks[at])]
					if set == nil then
						tags = {}
						break
					end
					for tagId in pairs(tags) do
						if set[tagId] ~= true then tags[tagId] = nil end
					end
					if next(tags) == nil then break end
				end
			end
		end
	else
		if not isTrackItem(item) then return NO_TAGS end
		local set = byKey[names.trackKey(item)]
		if set ~= nil then
			for tagId in pairs(set) do tags[tagId] = true end
		end
	end

	entry = {
		tags = tags,
		taxonomy = taxonomy,
		revision = taxonomy.revision,
		library = library,
		version = library.version
	}
	self.itemTagsCache[item] = entry
	return tags
end

--- The track keys a playlist holds, as a set, built once per taxonomy revision: a windowed list
--- asks for the same membership on every frame, and an album asks about each of its tracks. The
--- hidden tag is the manual membership, so the keys are read from the tag map rather than from the
--- library. The set is the cache's own, so a caller only reads it.
---@param playlist beat.Playlist
---@return table<string, boolean>
function Collections:playlistKeySet(playlist)
	local taxonomy = self.taxonomy
	local entry = self.playlistKeysCache[playlist]
	if entry ~= nil and entry.taxonomy == taxonomy and entry.revision == taxonomy.revision then
		return entry.keys
	end

	local keys = {}
	local hidden = playlist.hiddenTagId
	if hidden ~= nil then
		for key, set in pairs(taxonomy.byKey) do
			if set[hidden] == true then keys[key] = true end
		end
	end
	entry = { keys = keys, taxonomy = taxonomy, revision = taxonomy.revision }
	self.playlistKeysCache[playlist] = entry
	return keys
end

--- Whether an item carries a tag. An album carries it when every track on it does: that is what
--- the picker's check means for an album, and a toggle takes away exactly what the check promised.
---@param kind "track"|"album"|string
---@param id number
---@param tagId number
---@return boolean
function Collections:itemHasTag(kind, id, tagId)
	return self:itemTagSet(kind, id)[tagId] == true
end

--- Puts a tag on every track an item is, or takes it off every one. An album whose tracks do not
--- all carry it gains it on all of them; one that does loses it on all. The caller writes, because
--- a create and the tagging it came with are one change to disk.
---@param kind "track"|"album"|string
---@param id number
---@param tagId number
---@param on boolean
---@return number changed # How many tracks the tag was put on or taken off
function Collections:setItemTag(kind, id, tagId, on)
	local taxonomy = self.taxonomy
	local item = self:item(kind, id)
	if item == nil or taxonomy.tagById[tagId] == nil then return 0 end
	local changed = 0
	local tracks = isAlbumItem(item) and item.tracks or { item }
	for at = 1, #tracks do
		local key = names.trackKey(tracks[at])
		if taxonomy:isTagged(key, tagId) ~= on then
			taxonomy:setTag(key, tagId, on)
			changed += 1
		end
	end
	return changed
end

--- Turns a tag on or off for the whole item, in one press. Saved at once, because the listener
--- watches the check appear in the row they just pressed.
---@param kind "track"|"album"|string
---@param id number
---@param tagId number
---@return boolean on # Whether the item carries it now
function Collections:toggleItemTag(kind, id, tagId)
	local on = not self:itemHasTag(kind, id, tagId)
	self:setItemTag(kind, id, tagId, on)
	self:save()
	return on
end

--- Makes a tag and, when the picker it was made in was for an item, puts it on that item in the
--- same step: the listener named a tag from a track or album, so the tag starts on it rather than
--- waiting to be pressed a second time. Saved once either way.
---@param name string
---@param kind "track"|"album"|string?
---@param id number?
---@return beat.Tag? tag
---@return boolean applied
function Collections:createTag(name, kind, id)
	local tag = self.taxonomy:addTag(name)
	if tag == nil then return nil, false end
	local applied = kind ~= nil and id ~= nil and self:setItemTag(kind, id, tag.id, true) > 0
	self:save()
	return tag, applied
end

--- Renames a visible tag and its automatic playlist; nil when the name is empty or taken.
---@param tagId number
---@param name string
---@return beat.Tag?
function Collections:renameTag(tagId, name)
	local tag = self.taxonomy:renameTag(tagId, name)
	if tag ~= nil then self:save() end
	return tag
end

--- A playlist the listener made: by hand, and from tags as well when any are given.
---@param name string
---@param tagIds number[]
---@param match "all"|"any"
---@return beat.Playlist? # Nil when the name is empty
function Collections:createPlaylist(name, tagIds, match)
	local playlist = self.taxonomy:addPlaylist(name, #tagIds > 0, tagIds, match, { manual = true })
	if playlist ~= nil then self:save() end
	return playlist
end

--- A playlist holding one album or track, named after it. A playlist cannot be renamed and a bare
--- "New playlist" would be a name it kept forever, so the item's own name is numbered when a list
--- already has it.
---@param item beat.Album|beat.Track
---@return beat.Playlist?
function Collections:createPlaylistWith(item)
	local title = item.title
	if title == nil or title:match("%S") == nil then title = "New playlist" end
	local taken = {}
	for _, playlist in ipairs(self.taxonomy.playlists) do taken[names.fold(playlist.name)] = true end
	local name = title
	local suffix = 2
	while taken[names.fold(name)] do
		name = title .. " " .. suffix
		suffix += 1
	end
	local playlist = self.taxonomy:addPlaylist(name, false, nil, nil, { manual = true })
	if playlist ~= nil then self:setPlaylistItem(playlist, item, true) end
	return playlist
end

--- Puts an album's tracks or one track into a playlist by hand, or takes them out, and writes.
---@param playlist beat.Playlist
---@param item beat.Album|beat.Track
---@param on boolean
function Collections:setPlaylistItem(playlist, item, on)
	if isAlbumItem(item) then
		self.taxonomy:setPlaylistAlbum(playlist, item, on)
	elseif isTrackItem(item) then
		self.taxonomy:setPlaylistTrack(playlist, names.trackKey(item), on)
	end
	self:save()
end

--- A playlist the listener may delete: one they made, not a built-in list or a tag's own.
---@param playlistId number
---@return beat.Playlist?
function Collections:deletablePlaylist(playlistId)
	local playlist = self.taxonomy:playlist(playlistId)
	if playlist == nil or playlist.builtin or playlist.autoTagId ~= nil then return nil end
	return playlist
end

---@param self beat.CollectionsService
---@param playlist beat.Playlist
local function forgetPlaylistCaches(self, playlist)
	self.playlistTracksCache[playlist] = nil
	self.playlistKeysCache[playlist] = nil
	self.recentPlaylistsCache = nil
end

--- Removes a tag and its automatic playlist. The caller draws the frame; a used tag comes here
--- only after the confirmation dialog, because its removal takes tracks out of a playlist.
---@param tagId number
function Collections:deleteTag(tagId)
	local tag = self.taxonomy.tagById[tagId]
	if tag == nil then return end
	---@type beat.Playlist[]
	local removed = {}
	for _, playlist in ipairs(self.taxonomy.playlists) do
		if playlist.autoTagId == tagId then removed[#removed + 1] = playlist end
	end
	self.taxonomy:removeTag(tagId)
	for _, playlist in ipairs(removed) do forgetPlaylistCaches(self, playlist) end
	self:save()
	for _, playlist in ipairs(removed) do self.playlistDeleted:fire(playlist.id) end
	self.toasts:show("Tag deleted · " .. tag.name)
end

--- Removes a playlist and the hidden tag that holds its hand-added tracks. The tag definitions
--- themselves are untouched; a tag's automatic playlist is removed with its tag instead. The
--- write is immediate, the queue drops the deleted list's source label, and an open page for the
--- list leaves for the playlists screen.
---@param playlistId number
function Collections:deletePlaylist(playlistId)
	local playlist = self:deletablePlaylist(playlistId)
	if playlist == nil then return end
	self.taxonomy:removePlaylist(playlistId)
	forgetPlaylistCaches(self, playlist)
	self:save()
	self.playlistDeleted:fire(playlistId)
	self.toasts:show("Playlist deleted · " .. playlist.name)
	-- The list's page would otherwise have nowhere to navigate and no list to draw.
	local app = self.app
	if app ~= nil then app.navigator:forget("playlist", { [playlistId] = true }, { kind = "playlists" }) end
end

--- Takes one row out of a manual playlist. `index` names the track the page listed; a manual
--- playlist is a set of track keys, so that track's key is what leaves. A smart list is its tag
--- rules and a built-in is computed from the library, so neither accepts a hand removal. The
--- write is immediate, because the listener watches the row go and may undo it.
---@param playlistId number
---@param index number
---@return beat.Track? removed
function Collections:removePlaylistTrack(playlistId, index)
	local playlist = self.taxonomy:playlist(playlistId)
	if playlist == nil or playlist.builtin or playlist.smart or not playlist.manual then return nil end
	local track = self:playlistTracks(playlist)[index]
	if track == nil then return nil end
	self:setPlaylistItem(playlist, track, false)
	self.toasts:show("Removed from " .. playlist.name)
	return track
end

--- Puts a removed track back, which is what the toast's undo sends. A manual playlist lists its
--- tracks in library order, so the key it left by returns to the same row without one stored. The
--- message also carries that row's index for an undo control to name it; the row is where the
--- track's place in the library puts it, not a second order to keep in step.
---@param playlistId number
---@param trackId number
---@return beat.Track? restored
function Collections:restorePlaylistTrack(playlistId, trackId)
	local playlist = self.taxonomy:playlist(playlistId)
	local library = self.library.current
	local track = library ~= nil and library:track(trackId) or nil
	if playlist == nil or track == nil or playlist.builtin or playlist.smart or not playlist.manual then return nil end
	self:setPlaylistItem(playlist, track, true)
	return track
end

--- Drops the tag assignments, playlists' hidden membership, ratings and play counts of tracks
--- whose files are gone. The library has already dropped the tracks, so what is left here is the
--- saved side of them; the write is immediate because the playlist rows change with it.
---@param keys string[]
function Collections:forgetTracks(keys)
	if #keys == 0 then return end
	local changed = false
	for _, key in ipairs(keys) do
		if self.taxonomy:forgetTrack(key) then changed = true end
	end
	if not changed then return end
	forgetDerived(self)
	self:save()
end

--- Whether a service instance is this service: the fields its handlers read.
---@param value unknown
---@return value is beat.CollectionsService
local function isCollectionsService(value)
	if type(value) ~= "table" then return false end
	return type(value.library) == "table" and type(value.taxonomy) == "table"
end

Collections.on = {
	--- The playlist menu's one entry asks first. The menu is light and closes as this message
	--- passes; the confirmation overlay the app opens next is the one that removes the list.
	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	deletePlaylist = function(self, message)
		if not isCollectionsService(self) then return end
		if message.type ~= "deletePlaylist" then return end
		local playlist = self:deletablePlaylist(message.id)
		if playlist == nil then return end
		local app = self.app
		if app ~= nil then
			app:open("playlist_delete", { id = playlist.id })
		else
			self:deletePlaylist(playlist.id)
		end
	end,
	--- A row's own menu entry names the playlist and the row it was opened on, so exactly the
	--- occurrence the listener pointed at leaves.
	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	playlistRemove = function(self, message)
		if not isCollectionsService(self) then return end
		if message.type ~= "playlistRemove" then return end
		self:removePlaylistTrack(message.playlist, message.index)
	end,
	--- The undo half of the same entry. A toast action would send this; the toast service has no
	--- actions yet, so nothing in the screen sends it today.
	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	playlistRestore = function(self, message)
		if not isCollectionsService(self) then return end
		if message.type ~= "playlistRestore" then return end
		self:restorePlaylistTrack(message.playlist, message.id)
	end,
	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	rateTrack = function(self, message)
		if not isCollectionsService(self) then return end
		if message.type ~= "rateTrack" then return end
		local library = self.library.current
		local track = library ~= nil and library:track(message.id) or nil
		if track then
			self.taxonomy:setRating(names.trackKey(track), message.stars)
			self:saveLater()
		end
	end,
	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	rateAlbum = function(self, message)
		if not isCollectionsService(self) then return end
		if message.type ~= "rateAlbum" then return end
		local library = self.library.current
		local album = library ~= nil and library:album(message.id) or nil
		if album then
			self.taxonomy:setAlbumRating(album.key, message.stars)
			self:saveLater()
		end
	end
}

--- The tracks a playlist holds, in library order. Built from the library showing: a track it does
--- not hold cannot be played, so it is not here either. The walk is kept until the taxonomy or the
--- library changes (the sidebar asks on every frame); the array is shared, so callers only read it.
---@param playlist beat.Playlist
---@return beat.Track[]
function Collections:playlistTracks(playlist)
	local library = self.library.current
	if library == nil then return {} end

	local taxonomy = self.taxonomy
	local entry = self.playlistTracksCache[playlist]
	if entry == nil or entry.taxonomy ~= taxonomy or entry.revision ~= taxonomy.revision or entry.library ~= library or entry.version ~= library.version then
		entry = {
			tracks = taxonomy:playlistTracks(playlist, library),
			taxonomy = taxonomy,
			revision = taxonomy.revision,
			library = library,
			version = library.version
		}
		self.playlistTracksCache[playlist] = entry
	end

	return entry.tracks
end

--- A playlist and the numbers its order is made of, so the sort never folds a name again.
---@class beat.CollectionsService.RecentPlaylistOrder
---@field playlist beat.Playlist
---@field last number
---@field edited number
---@field name string

---@param a beat.CollectionsService.RecentPlaylistOrder
---@param b beat.CollectionsService.RecentPlaylistOrder
local function recentPlaylistOrder(a, b)
	if a.last ~= b.last then return a.last > b.last end
	if a.edited ~= b.edited then return a.edited > b.edited end
	return a.name < b.name
end

--- Playlists a sidebar shortcut can show, most recently played first. Plays are what order
--- them; a playlist never played but recently edited still beats an older one, and the name
--- breaks the remaining ties so the order does not wander between frames. Sorted once per
--- taxonomy revision rather than once per frame.
---@param limit number?
---@return beat.Playlist[]
function Collections:recentPlaylists(limit)
	local taxonomy = self.taxonomy
	local cache = self.recentPlaylistsCache
	if cache == nil or cache.taxonomy ~= taxonomy or cache.revision ~= taxonomy.revision then
		local plays = taxonomy.metrics.playlists
		local entries = {}
		for _, playlist in ipairs(taxonomy.playlists) do
			local metric = plays[playlist.id]
			entries[#entries + 1] = {
				playlist = playlist,
				last = metric?.last or 0,
				edited = playlist.updatedAt or 0,
				name = names.fold(playlist.name)
			}
		end
		table.sort(entries, recentPlaylistOrder)
		local list = {}
		for at = 1, #entries do list[at] = entries[at].playlist end
		cache = { list = list, taxonomy = taxonomy, revision = taxonomy.revision }
		self.recentPlaylistsCache = cache
	end

	local sorted = cache.list
	local count = limit ~= nil and math.min(limit, #sorted) or #sorted
	local list = {}
	for at = 1, count do list[at] = sorted[at] end
	return list
end

--- A listen counts towards the playlist it was started from, the album it is on and its tags.
--- Written after the hand settles: every track start would otherwise rewrite the whole file.
---@param track beat.Track
---@param playlistId number?
---@param at number?
function Collections:recordListen(track, playlistId, at)
	self.taxonomy:recordListen(track, assert(self.library.current), playlistId, at)
	self:saveLater()
end

return Collections
