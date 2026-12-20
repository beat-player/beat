-- Writing tags into the files of the library. A file is rewritten whole, which on a network mount
-- is a download and an upload, so the writing happens on a worker thread, one file at a time, as
-- a task in the top bar. Each file is read again on the same thread once it is written, and the
-- track takes its new place in the library straight away: a rescan of the folder would read every
-- other file in it too, and a library kept in one folder would be read whole for one title.
local path = require("path")
local threading = require("threading")
local Picker = require("beat.app.services.scan.picker")
local platform = require("beat.platform")
local artwork = require("beat.music.artwork")
local artworkCache = require("beat.music.artwork_cache")

-- How often a dialog still waiting for an answer is checked.
local PICK_INTERVAL = 0.25

---@class beat.MetadataJob
---@field trackId number
---@field changes treble.TagChanges

---@class beat.MetadataService: beat.Service
---@field app beat.App?
---@field library beat.LibraryService
---@field playback beat.PlaybackService
---@field tasks beat.TasksService
---@field covers beat.CoversService
---@field toasts beat.ToastsService
---@field emit fun(message: beat.Message)
---@field window fun(): winit.Window?
---@field jobs beat.MetadataJob[]
---@field nextJob number
---@field pool threading.Pool?
---@field handle threading.PoolHandle?
---@field running beat.MetadataJob?
---@field task beat.Task?
---@field pick beat.FolderPick? # The cover image dialog, while it is open
---@field written number
---@field failures string[]
---@field movedAlbums table<number, number> # Old album id to the album its tracks moved to
local Metadata = {}
Metadata.__index = Metadata
Metadata.needs = { "app", "library", "playback", "tasks", "covers", "toasts", "emit", "window" }

---@class beat.StaleCovers
---@field files string[] # Cached covers the old picture was kept in
---@field directory string # Where the new picture's cache file will be named
---@field size number

--- Runs on the worker: writes the tags, then reads the file back the way a scan does. A new
--- cover also removes the cached pictures of the old one, and the cache file the new one will be
--- named -- a write in the same second can land on the old name -- so the cover worker builds the
--- new picture instead of handing back the old. That happens here, before the track takes its
--- new place, so no cover request can read a file this was about to remove.
---@param file string
---@param changes treble.TagChanges
---@param stale beat.StaleCovers?
---@return boolean ok
---@return table|string infoOrErr
---@return number? modified
local function writeFile(file, changes, stale)
	local audio = require("treble.audio")
	local fs = require("fs")
	local ok, err = audio.writeTags(file, changes)
	if not ok then return false, tostring(err) end
	local info, inspectErr = audio.inspect(file)
	if info == nil then return false, tostring(inspectErr) end
	local stat = fs.stat(file)
	if stale ~= nil then
		for _, cache in ipairs(stale.files) do fs.delete(cache) end
		if info.hasPicture then
			fs.delete(require("beat.music.artwork_cache").fileIn(stale.directory, file, stat?.modifyTime or 0, stale.size))
		end
	end
	return true, info, stat?.modifyTime
end

---@param deps { app: beat.App?, library: beat.LibraryService, playback: beat.PlaybackService, tasks: beat.TasksService, covers: beat.CoversService, toasts: beat.ToastsService, emit: fun(message: beat.Message), window: fun(): winit.Window? }
---@return beat.MetadataService
function Metadata.new(deps)
	return setmetatable({
		app = deps.app,
		library = deps.library,
		playback = deps.playback,
		tasks = deps.tasks,
		covers = deps.covers,
		toasts = deps.toasts,
		emit = deps.emit,
		window = deps.window,
		jobs = {},
		nextJob = 1,
		pool = nil,
		handle = nil,
		running = nil,
		task = nil,
		pick = nil,
		written = 0,
		failures = {},
		movedAlbums = {}
	}, Metadata)
end

--- The queue holds track tables rather than ids, so a track read again is put in the old one's
--- place there; what is playing keeps playing and shows its new title.
---@param self beat.MetadataService
---@param old beat.Track
---@param new beat.Track
local function swapQueued(self, old, new)
	local queue = self.playback.player.queue
	if queue == nil then return end
	local tracks = queue.tracks
	for at = 1, #tracks do
		if tracks[at] == old then tracks[at] = new end
	end
end

---@param self beat.MetadataService
---@param id number
---@return beat.Track?
local function trackOf(self, id)
	local current = self.library.current
	if current == nil then return nil end
	return current:track(id)
end

--- The root a track's cached cover is named under.
---@param self beat.MetadataService
---@param file string
---@return string
local function rootOf(self, file)
	local current = self.library.current
	return current ~= nil and current.root or path.dirname(file)
end

---@param self beat.MetadataService
---@param job beat.MetadataJob
---@param info treble.audio.Inspect
---@param modified number?
local function apply(self, job, info, modified)
	local library = self.library
	local old = trackOf(self, job.trackId)
	if old == nil then return end
	local file = old.path
	local oldAlbumId = old.albumId
	local coverChanged = job.changes.cover ~= nil
	local coverCache = old.coverCache
	if coverChanged then
		-- The worker has already removed the old pictures and whatever was at this name.
		coverCache = nil
		if info.hasPicture then coverCache = artworkCache.file(rootOf(self, file), file, modified or 0, artwork.CACHE_SIZE) end
	end

	local name = path.basename(file)
	local entry = {
		path = file,
		dir = path.dirname(file),
		name = name,
		ext = (name:match("%.([^%.]+)$") or ""):lower(),
		modifyTime = modified
	}
	local track = library:updateTrack(job.trackId, info, entry, old.coverPath, coverCache)
	if track == nil then
		library:forgetFolder(file)
		track = library:add(info --[[@as treble.audio.Inspect]], entry, old.coverPath, coverCache)
	end
	if track == nil then return end
	if track.albumId ~= oldAlbumId then self.movedAlbums[oldAlbumId] = track.albumId end
	if coverChanged and info.hasPicture and track.coverCache ~= nil then
		local current = library.current
		local album = current ~= nil and current:album(track.albumId) or nil
		if album ~= nil then
			album.coverTrack = track
			album.coverCache = track.coverCache
		end
	end
	swapQueued(self, old, track)
	self.covers:forget(oldAlbumId)
	if track.albumId ~= oldAlbumId then self.covers:forget(track.albumId) end
end

---@param self beat.MetadataService
local function finishAll(self)
	local library = self.library
	local current = library.current
	if self.written > 0 and current ~= nil then
		library:finish()
		current:forgetSearch()
		library:save()
	end
	local moved = self.movedAlbums
	self.movedAlbums = {}
	if current ~= nil and self.app ~= nil then
		for oldId, newId in pairs(moved) do
			if current:album(oldId) == nil and current:album(newId) ~= nil then
				self.app:followAlbum(oldId, newId)
			end
		end
	end
	local task = assert(self.task)
	local failed = #self.failures
	if failed == 0 then
		task:finish(self.written == 1 and "1 file updated" or (self.written .. " files updated"))
	else
		task:fail(failed .. (failed == 1 and " file" or " files") .. " could not be written: " .. (self.failures[1] or "unknown error"))
	end
	self.task = nil
	self.jobs = {}
	self.nextJob = 1
	self.written = 0
	self.failures = {}
end

---@param self beat.MetadataService
local function startNext(self)
	local job = self.jobs[self.nextJob]
	if job == nil then
		finishAll(self)
		return
	end
	local track = trackOf(self, job.trackId)
	if track == nil then
		self.nextJob = self.nextJob + 1
		self.failures[#self.failures + 1] = "a track left the library"
		return startNext(self)
	end
	local pool = self.pool
	if pool == nil then
		pool = threading.pool(1, writeFile)
		self.pool = pool
	end
	---@type beat.StaleCovers?
	local stale = nil
	if job.changes.cover ~= nil then
		local current = self.library.current
		local album = current ~= nil and current:album(track.albumId) or nil
		local staleFiles = {}
		if track.coverCache ~= nil then staleFiles[1] = track.coverCache end
		if album ~= nil and album.coverTrack == track and album.coverCache ~= nil and album.coverCache ~= track.coverCache then
			staleFiles[#staleFiles + 1] = album.coverCache
		end
		stale = {
			files = staleFiles,
			directory = artworkCache.directory(rootOf(self, track.path)),
			size = artwork.CACHE_SIZE
		}
	end
	self.running = job
	self.handle = pool:run(track.path, job.changes, stale)
	local total = #self.jobs
	assert(self.task):update({ detail = track.title, progress = (self.nextJob - 1) / total })
end

---@param now number
---@return boolean? changed
---@return boolean|number? busy
function Metadata:step(now)
	local changed = false
	local busy = false
	local pick = self.pick
	if pick ~= nil then
		local chosen, status = Picker.poll(pick)
		if chosen ~= nil then
			self.pick = nil
			self.emit({ type = "coverPicked", path = chosen })
			changed = true
		elseif status ~= nil then
			self.pick = nil
			if status == "no-picker" then
				self.toasts:show(
					platform.android and "No document picker is available on this device"
						or "No file picker is available on this device",
					"error"
				)
			end
			changed = true
		else
			busy = PICK_INTERVAL
		end
	end

	local handle = self.handle
	if handle ~= nil then
		if not handle:done() then
			busy = busy or 0.25
		else
			local job = assert(self.running)
			self.handle = nil
			self.running = nil
			local joined, ok, infoOrErr, modified = pcall(handle.join, handle)
			if not joined then
				self.failures[#self.failures + 1] = tostring(ok)
			elseif not ok then
				self.failures[#self.failures + 1] = tostring(infoOrErr)
			else
				apply(self, job, infoOrErr --[[@as table]], modified --[[@as number?]])
				self.written = self.written + 1
			end
			self.nextJob = self.nextJob + 1
			startNext(self)
			if self.handle ~= nil then busy = busy or 0.25 end
			changed = true
		end
	end
	if not changed and busy == false then return nil end
	return changed, busy
end

function Metadata:close()
	self:closePick()
	if self.handle ~= nil then pcall(self.handle.join, self.handle) end
	self.handle = nil
	if self.pool ~= nil then self.pool:close() end
	self.pool = nil
end

--- Opens the system file dialog for a cover image. Its answer is read in `step`, the way the
--- equalizer's profile import reads its own.
function Metadata:pickCover()
	if self.pick ~= nil then return end
	self.pick = Picker.startFile(self.window(), {
		title = "Choose cover image",
		filters = { { name = "Images", extensions = { "png", "jpg", "jpeg" } } }
	})
end

function Metadata:closePick()
	local pick = self.pick
	if pick ~= nil then
		self.pick = nil
		Picker.cancel(pick)
	end
end

--- The app is leaving. A write that is nearly finished gets a moment: a file is rewritten whole,
--- and a process that ends during one leaves its temporary behind and the library without the
--- track's new tags. What does not finish inside the moment -- a read or a write on a mount that
--- stopped answering -- is left to the process ending. The pool is not closed after this: closing
--- it joins the worker, which is the wait this exists to avoid. A file whose write did finish is
--- read again by the next scan, which compares its modified time.
function Metadata:release()
	self:closePick()
	local handle = self.handle
	if handle ~= nil then
		for _ = 1, 40 do
			if handle:done() then break end
			threading.sleep(5)
		end
		if handle:done() then pcall(handle.join, handle) end
	end
	self.handle = nil
	self.running = nil
	self.pool = nil
	self.jobs = {}
	self.nextJob = 1
	self.task = nil
	self.movedAlbums = {}
end

Metadata.on = {
	--- Tags to write into some tracks' files. Jobs sent while others are being written join them.
	---@param self beat.MetadataService
	---@param message beat.WriteMetadataMessage
	writeMetadata = function(self, message)
		if type(message.trackIds) ~= "table" or type(message.changes) ~= "table" or next(message.changes) == nil then return end
		for _, id in ipairs(message.trackIds) do
			self.jobs[#self.jobs + 1] = { trackId = id, changes = message.changes }
		end
		if self.task == nil then
			self.task = self.tasks:start({ title = "Writing tags", progress = 0 })
		end
		if self.handle == nil then startNext(self) end
	end,

	---@param self beat.MetadataService
	---@param _message beat.CoverPickMessage
	coverPick = function(self, _message)
		self:pickCover()
	end
}

return Metadata
