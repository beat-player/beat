-- Deleting tracks and albums means deleting their files, because a track only removed from the
-- library comes back at the next scan. The service drops the tracks from the library, the queue
-- and the pages at once, then has the file worker move each file through the platform's trash
-- helper; its answer clears playlists and cached covers, or puts back a track whose file stayed.
-- The menu's delete entries only ask; the confirmation overlay is what calls here.
--
-- A phone refuses to delete a file in shared storage that another app made; those files are
-- gathered from the worker's answer and the system is asked about all of them in one prompt,
-- which deletes them itself once allowed. Denied, their tracks come back like any file that stayed.
local path = require("path")
local files = require("beat.files")
local names = require("beat.music.names")
local duplicates = require("beat.music.duplicates")
local trash = require("beat.trash")
local format = require("beat.app.components.helpers.format")
local LibraryCache = require("beat.app.services.library.cache")
local Storage = require("beat.app.services.system.storage")

---@class beat.DeleteService: beat.Service
---@field app beat.App
---@field library beat.LibraryService
---@field playback beat.PlaybackService
---@field collections beat.CollectionsService
---@field covers beat.CoversService
---@field toasts beat.ToastsService
---@field storage beat.StorageService
local Delete = {}
Delete.__index = Delete
Delete.needs = { "app", "library", "playback", "collections", "covers", "toasts", "storage" }

---@param deps { app: beat.App, library: beat.LibraryService, playback: beat.PlaybackService, collections: beat.CollectionsService, covers: beat.CoversService, toasts: beat.ToastsService, storage: beat.StorageService }
---@return beat.DeleteService
function Delete.new(deps)
	return setmetatable({
		app = deps.app,
		library = deps.library,
		playback = deps.playback,
		collections = deps.collections,
		covers = deps.covers,
		toasts = deps.toasts,
		storage = deps.storage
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
---@field albumCover string? # The album's cached cover as the deletion found it
---@field record table # The track as a cache record, to put back if its file stays

--- The files the trash could not take, named for a toast: a few by name, the rest counted.
---@param failed beat.DeleteEntry[]
---@return string
local function namesOf(failed)
	local shown = {}
	for at = 1, math.min(#failed, 3) do shown[at] = path.basename(assert(failed[at]).path) end
	local text = table.concat(shown, ", ")
	if #failed > 3 then text = text .. " and " .. (#failed - 3) .. " more" end
	return text
end

--- The deletion is settled. Tracks whose file is gone lose their playlist entries and cached
--- covers too; a track whose file is still there goes back into the library, so the list never
--- says a file is gone that is not.
---@param self beat.DeleteService
---@param done beat.DeleteEntry[]
---@param kept beat.DeleteEntry[] # Files that stayed, those the person would not let go among them
---@param firstErr string? # Why the first of the rest stayed
---@param denied beat.DeleteEntry[]? # Files the person did not allow beat to delete
local function settle(self, done, kept, firstErr, denied)
	local library = self.library
	if #kept > 0 and library.current ~= nil then
		for _, entry in ipairs(kept) do
			local track = library:addCached(entry.record)
			if track ~= nil then self.covers:forget(track.albumId) end
		end
		library:finish()
		library:save()
	end

	local keys = {}
	---@type table<string, boolean>
	local keptKeys = {}
	for _, entry in ipairs(kept) do keptKeys[entry.key] = true end
	---@type table<string, boolean>
	local cacheFiles = {}
	for _, entry in ipairs(done) do
		if not keptKeys[entry.key] then keys[#keys + 1] = entry.key end
		if entry.albumCover ~= nil then cacheFiles[entry.albumCover] = true end
		if entry.coverCache ~= nil then cacheFiles[entry.coverCache] = true end
	end
	self.collections:forgetTracks(keys)

	-- A cached cover is a file of its own, shared by every track of an album. Delete only the ones
	-- nothing left in the library names; the user's own picture beside the music is never touched.
	local current = library.current
	if current ~= nil and next(cacheFiles) ~= nil then
		---@type table<string, boolean>
		local used = {}
		for _, track in ipairs(current.tracks) do
			if track.coverCache ~= nil then used[track.coverCache] = true end
		end
		for _, album in ipairs(current.albums) do
			if album.coverCache ~= nil then used[album.coverCache] = true end
		end
		for file in pairs(cacheFiles) do
			if not used[file] then files.delete(file) end
		end
	end

	local failed = kept
	if denied ~= nil and #denied > 0 then
		local what = #denied == 1 and "Not deleted" or (format.count(#denied, "track") .. " not deleted")
		self.toasts:show(what .. " · needs your permission")
		failed = {}
		local wasDenied = {}
		for _, entry in ipairs(denied) do wasDenied[entry] = true end
		for _, entry in ipairs(kept) do
			if not wasDenied[entry] then failed[#failed + 1] = entry end
		end
	end
	if #failed > 0 then
		require("beat.log").write("warn", "could not delete " .. assert(failed[1]).path .. ": " .. tostring(firstErr))
		self.toasts:show("Could not delete " .. namesOf(failed) .. " · " .. tostring(firstErr), "error")
	end
	if #done == 1 then
		self.toasts:show("Deleted · " .. assert(done[1]).title)
	elseif #done > 1 then
		self.toasts:show("Deleted " .. format.count(#done, "track"))
	end
	self.app:refresh()
end

--- The worker has answered. A file the phone refused because another app made it waits for the
--- person's answer to one prompt for all of them; the rest are settled with it.
---@param self beat.DeleteService
---@param entries beat.DeleteEntry[]
---@param result beat.FileResult
local function finishDelete(self, entries, result)
	local outcomes = result.outcomes or {}
	---@type beat.DeleteEntry[]
	local done = {}
	---@type beat.DeleteEntry[]
	local kept = {}
	---@type beat.DeleteEntry[]
	local refused = {}
	local firstErr = nil
	local refusedErr = nil
	for at, entry in ipairs(entries) do
		local outcome = outcomes[at]
		if outcome ~= nil and outcome.outcome ~= nil then
			done[#done + 1] = entry
		elseif outcome ~= nil and not outcome.exists then
			-- A file the trash refused that has gone anyway is as deleted as one it took.
			done[#done + 1] = entry
		elseif outcome ~= nil and Storage.refused(outcome.err) then
			refusedErr = refusedErr or outcome.err
			refused[#refused + 1] = entry
		else
			firstErr = firstErr or (outcome ~= nil and outcome.err) or result.err or "unknown error"
			kept[#kept + 1] = entry
		end
	end
	if #refused == 0 then return settle(self, done, kept, firstErr) end

	local refusedPaths = {}
	---@type table<string, boolean>
	local listed = {}
	for _, entry in ipairs(refused) do
		if not listed[entry.path] then
			listed[entry.path] = true
			refusedPaths[#refusedPaths + 1] = entry.path
		end
	end
	require("beat.log").write("info", "delete refused for " .. #refusedPaths .. " file(s): " .. tostring(refusedErr))
	local asked = self.storage:ask("delete", refusedPaths, function(answer, detail)
		if answer == "approved" then
			-- Android deleted them itself; it names any that is somehow still there.
			---@type table<string, boolean>
			local still = {}
			for line in (detail or ""):gmatch("[^\n]+") do still[line] = true end
			for _, entry in ipairs(refused) do
				if still[entry.path] then
					firstErr = firstErr or "it is still there"
					kept[#kept + 1] = entry
				else
					done[#done + 1] = entry
				end
			end
			return settle(self, done, kept, firstErr)
		end
		for _, entry in ipairs(refused) do kept[#kept + 1] = entry end
		if answer == "denied" then return settle(self, done, kept, firstErr, refused) end
		return settle(self, done, kept, firstErr or detail or "Android could not ask to delete it")
	end)
	if asked then return end
	for _, entry in ipairs(refused) do kept[#kept + 1] = entry end
	settle(self, done, kept, firstErr or refusedErr)
end

--- Deletes the files of these tracks and removes every trace of them from the app. The tracks
--- leave the library, the queue and the pages at once and the library is saved; the files go to
--- the trash on the file worker, which can take seconds on a network mount. Its answer puts back
--- any track whose file stayed, and drops the playlist entries and cached covers of the rest.
---@param trackIds number[]
---@return number deleting # How many tracks were taken out of the library
function Delete:deleteTracks(trackIds)
	local library = self.library.current
	if library == nil then return 0 end

	---@type beat.DeleteEntry[]
	local entries = {}
	local paths = {}
	local seen = {}
	for _, id in ipairs(trackIds) do
		local track = library:track(id)
		if track ~= nil and not seen[id] then
			seen[id] = true
			local album = library:album(track.albumId)
			entries[#entries + 1] = {
				id = track.id,
				title = track.title,
				path = track.path,
				key = names.trackKey(track),
				albumId = track.albumId,
				coverCache = track.coverCache,
				albumCover = album?.coverCache,
				record = LibraryCache.pack(track, album?.key)
			}
			paths[#paths + 1] = track.path
		end
	end
	if #entries == 0 then return 0 end

	local ids = {}
	local albumIds = {}
	for at, entry in ipairs(entries) do
		ids[at] = entry.id
		albumIds[entry.albumId] = true
	end

	self.library:removeTracks(ids)
	local removedSet = {}
	for _, id in ipairs(ids) do removedSet[id] = true end
	self.playback:forgetTracks(removedSet)
	local goneAlbums = {}
	local currentLibrary = self.library.current
	for albumId in pairs(albumIds) do
		if currentLibrary == nil or currentLibrary:album(albumId) == nil then goneAlbums[albumId] = true end
	end
	if next(goneAlbums) ~= nil then self.app.navigator:forget("album", goneAlbums, { kind = "library" }) end
	for albumId in pairs(albumIds) do self.covers:forget(albumId) end
	self.library:save()

	files.trash(paths, trash.root(), function(result) finishDelete(self, entries, result) end)
	self.app:refresh()
	return #entries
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
