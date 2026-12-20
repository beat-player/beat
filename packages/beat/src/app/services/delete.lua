-- Deleting tracks and albums means deleting their files, because a track only removed from the
-- library comes back at the next scan. The service moves each file through the platform's trash
-- helper, then drops the tracks from the library, playlists, queue and cover caches and writes the
-- library cache. The menu's delete entries only ask; the confirmation overlay is what calls here.
local fs = require("fs")
local names = require("beat.music.names")
local duplicates = require("beat.music.duplicates")
local trash = require("beat.trash")
local format = require("beat.app.components.helpers.format")

---@class beat.DeleteService: beat.Service
---@field app beat.App
---@field library beat.LibraryService
---@field playback beat.PlaybackService
---@field collections beat.CollectionsService
---@field covers beat.CoversService
---@field toasts beat.ToastsService
local Delete = {}
Delete.__index = Delete
Delete.needs = { "app", "library", "playback", "collections", "covers", "toasts" }

---@param deps { app: beat.App, library: beat.LibraryService, playback: beat.PlaybackService, collections: beat.CollectionsService, covers: beat.CoversService, toasts: beat.ToastsService }
---@return beat.DeleteService
function Delete.new(deps)
	return setmetatable({
		app = deps.app,
		library = deps.library,
		playback = deps.playback,
		collections = deps.collections,
		covers = deps.covers,
		toasts = deps.toasts
	}, Delete)
end

--- The menu's confirmation ask: a track, an album or an album's duplicates whose files the
--- overlay will name before anything is removed.
---@param kind "track"|"album"|"duplicates"
---@param id number
function Delete:request(kind, id)
	local library = self.library.current
	if library == nil then return end
	if kind == "track" then
		if library:track(id) == nil then return end
	elseif kind == "album" then
		local album = library:album(id)
		if album == nil or #album.tracks == 0 then return end
	elseif kind == "duplicates" then
		local album = library:album(id)
		if album == nil or #duplicates.find(album.tracks) == 0 then return end
	else
		return
	end
	self.app:open("track_delete", { kind = kind, id = id })
end

---@class beat.DeleteEntry
---@field id number
---@field title string
---@field path string
---@field key string
---@field albumId number
---@field coverCache string?

--- Deletes the files of these tracks and removes every trace of them from the app. Tracks whose
--- file could not be deleted stay in the library; the successful ones are removed together so a
--- playing track can move to the first track that really remains.
---@param trackIds number[]
---@return number deleted # How many tracks were removed
function Delete:deleteTracks(trackIds)
	local library = self.library.current
	if library == nil then return 0 end

	---@type beat.DeleteEntry[]
	local entries = {}
	local seen = {}
	for _, id in ipairs(trackIds) do
		local track = library:track(id)
		if track ~= nil and not seen[id] then
			seen[id] = true
			entries[#entries + 1] = {
				id = track.id,
				title = track.title,
				path = track.path,
				key = names.trackKey(track),
				albumId = track.albumId,
				coverCache = track.coverCache
			}
		end
	end
	if #entries == 0 then return 0 end

	---@type beat.DeleteEntry[]
	local done = {}
	---@type { title: string, err: string }[]
	local failures = {}
	for _, entry in ipairs(entries) do
		local outcome, err = trash.delete(entry.path)
		if outcome ~= nil then
			done[#done + 1] = entry
		else
			failures[#failures + 1] = { title = entry.title, err = err or "unknown error" }
		end
	end

	if #done == 0 then
		local first = failures[1]
		self.toasts:show(
			"Could not delete " .. (first ~= nil and first.title or "the file") .. " · " .. (first ~= nil and first.err or "unknown error"),
			"error"
		)
		self.app:refresh()
		return 0
	end

	local ids = {}
	local keys = {}
	local albumIds = {}
	---@type table<string, boolean>
	local cacheFiles = {}
	for _, entry in ipairs(done) do
		ids[#ids + 1] = entry.id
		keys[#keys + 1] = entry.key
		albumIds[entry.albumId] = true
		local album = library:album(entry.albumId)
		if album ~= nil and album.coverCache ~= nil then cacheFiles[album.coverCache] = true end
		if entry.coverCache ~= nil then cacheFiles[entry.coverCache] = true end
	end

	self.library:removeTracks(ids)
	self.collections:forgetTracks(keys)
	local removedSet = {}
	for _, id in ipairs(ids) do removedSet[id] = true end
	self.playback:forgetTracks(removedSet)
	local goneAlbums = {}
	local currentLibrary = self.library.current
	for albumId in pairs(albumIds) do
		if currentLibrary == nil or currentLibrary:album(albumId) == nil then goneAlbums[albumId] = true end
	end
	if next(goneAlbums) ~= nil then self.app:leaveDeletedAlbums(goneAlbums) end
	for albumId in pairs(albumIds) do self.covers:forget(albumId) end

	-- A cached cover is a file of its own, shared by every track of an album. Delete only the ones
	-- nothing left in the library names; the user's own picture beside the music is never touched.
	local current = self.library.current
	if current ~= nil then
		---@type table<string, boolean>
		local used = {}
		for _, track in ipairs(current.tracks) do
			if track.coverCache ~= nil then used[track.coverCache] = true end
		end
		for _, album in ipairs(current.albums) do
			if album.coverCache ~= nil then used[album.coverCache] = true end
		end
		for file in pairs(cacheFiles) do
			if not used[file] then fs.delete(file) end
		end
	end

	self.library:save()

	if #failures > 0 then
		local first = failures[1]
		self.toasts:show(
			"Could not delete " .. format.count(#failures, "file") .. " · " .. (first ~= nil and first.err or "unknown error"),
			"error"
		)
	end
	if #done == 1 then
		self.toasts:show("Deleted · " .. assert(done[1]).title)
	else
		self.toasts:show("Deleted " .. format.count(#done, "track"))
	end
	self.app:refresh()
	return #done
end

---@param value unknown
---@return value is beat.DeleteService
local function isDeleteService(value)
	if type(value) ~= "table" then return false end
	return type(value.library) == "table" and type(value.playback) == "table"
end

Delete.on = {
	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	deleteTrack = function(self, message)
		if not isDeleteService(self) then return end
		if message.type ~= "deleteTrack" then return end
		self:request("track", message.id)
	end,
	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	deleteAlbum = function(self, message)
		if not isDeleteService(self) then return end
		if message.type ~= "deleteAlbum" then return end
		self:request("album", message.id)
	end,
	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	deleteDuplicates = function(self, message)
		if not isDeleteService(self) then return end
		if message.type ~= "deleteDuplicates" then return end
		self:request("duplicates", message.id)
	end
}

return Delete
