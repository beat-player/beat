-- Adding one folder to a library that already exists: the folder replaces what was there under
-- it, the rest of the library and the queue stay put, and the cache is written. The scan worker
-- is a stand-in, so no process is started and no music folder is read.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local paths = require("beat.paths")
local Library = require("beat.music.library")
local LibraryCache = require("beat.app.services.library.cache")
local Queue = require("beat.app.services.playback.queue")
local ScanJob = require("beat.app.services.scan.job")
local fileWorker = require("beat.files")
local App = require("beat.app")

local configDirectory = os.tmpname() .. "-beat-folder-add"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local realDirectory = paths.directory
paths.directory = || -> configDirectory
local realScanJobStart = ScanJob.start

test.afterAll(function()
	paths.directory = realDirectory
	fs.rmdir(configDirectory)
end)

test.afterEach(function()
	ScanJob.start = realScanJobStart
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
end)

---@param root string
---@param dir string
---@param name string
---@param title string
local function trackEvent(root, dir, name, title)
	return {
		type = "track",
		info = {
			format = "MP3",
			sampleRate = 44100,
			channels = 2,
			duration = 120,
			hasPicture = false,
			tags = {
				title = title,
				artist = "Artist",
				album = "Album",
				albumArtist = "Artist",
				track = tonumber(name:match("^(%d+)")) or 1
			}
		},
		entry = { path = dir .. "/" .. name, dir = dir, name = name, ext = "mp3", key = root }
	}
end

---@class FolderAddTest.JobLatest
---@field phase string
---@field files number
---@field inspected number
---@field tracks number
---@field skipped number
---@field errors unknown[]

---@class FolderAddTest.Job
---@field events unknown[]
---@field done boolean
---@field latest FolderAddTest.JobLatest
---@field closed boolean
---@field poll fun(self: FolderAddTest.Job): unknown[], boolean
---@field isDone fun(self: FolderAddTest.Job): boolean
---@field hasPending fun(self: FolderAddTest.Job): boolean
---@field progress fun(self: FolderAddTest.Job): FolderAddTest.JobLatest
---@field close fun(self: FolderAddTest.Job)
---@field cancel fun(self: FolderAddTest.Job)

---@param events unknown[]
---@param phase string?
---@return FolderAddTest.Job
local function fakeJob(events, phase)
	---@param self FolderAddTest.Job
	local function poll(self)
		local queued = self.events
		self.events = {}
		return queued, #queued > 0
	end
	---@param self FolderAddTest.Job
	local function isDone(self) return self.done end
	---@param self FolderAddTest.Job
	local function hasPending(self) return #self.events > 0 end
	---@param self FolderAddTest.Job
	local function progress(self) return self.latest end
	---@param self FolderAddTest.Job
	local function close(self) self.closed = true end
	local function cancel(_) end
	---@type FolderAddTest.Job
	local job = {
		events = events,
		done = true,
		latest = { phase = phase or "done", files = #events, inspected = #events, tracks = #events, skipped = 0, errors = {} },
		closed = false,
		poll = poll,
		isDone = isDone,
		hasPending = hasPending,
		progress = progress,
		close = close,
		cancel = cancel
	}
	return job
end

test.it("adds a folder without duplicating it and leaves the queue alone", function()
	App:init({ scan = false })
	local library = Library.new("/library")
	library:add({
		format = "MP3",
		sampleRate = 44100,
		channels = 2,
		duration = 100,
		hasPicture = false,
		tags = { title = "Old One", artist = "Artist", album = "Album", albumArtist = "Artist", track = 1 }
	}, { path = "/downloads/Album/01.mp3", dir = "/downloads/Album", name = "01.mp3", ext = "mp3" }, nil)
	library:add({
		format = "MP3",
		sampleRate = 44100,
		channels = 2,
		duration = 100,
		hasPicture = false,
		tags = { title = "Elsewhere", artist = "Artist", album = "Other", albumArtist = "Artist", track = 1 }
	}, { path = "/library/Other/01.mp3", dir = "/library/Other", name = "01.mp3", ext = "mp3" }, nil)
	library:finish()
	App.services.library.current = library

	local queue = Queue.new({ assert(library.tracks[1]) }, 1)
	App.services.playback.player.queue = queue

	local job = fakeJob({
		trackEvent("/downloads/Album", "/downloads/Album", "01.mp3", "New One"),
		trackEvent("/downloads/Album", "/downloads/Album", "02.mp3", "New Two")
	})
	local realStart = ScanJob.start
	ScanJob.start = function(folder)
		test.equal(folder, "/downloads/Album")
		return job
	end

	local window = { width = 1200, height = 720, shouldRedraw = false }
	local ok, err = pcall(function()
		App:act({ type = "libraryAddFolder", path = "/downloads/Album" })
		test.equal(#library.tracks, 1, "the old track under the folder is dropped before the scan")
		App:tick(10, window)
		-- The cache is written in slices over the ticks after the folder lands, not in the one
		-- that adds its tracks, and its last slice is renamed into place by the file worker on its
		-- own thread: wait for both instead of assuming a number of ticks was enough.
		local now = 10
		local deadline = os.clock() + 10
		while App.services.scan.saving ~= nil and os.clock() < deadline do
			now += 1 / 60
			App:tick(now, window)
			fileWorker.drain()
		end
	end)
	ScanJob.start = realStart
	if not ok then error(err, 0) end

	test.equal(App.services.scan.saving, nil, "the cache write finished")
	test.equal(job.closed, true)
	test.equal(#library.tracks, 3, "the two new tracks joined the one outside the folder")
	local titles = {}
	for _, track in ipairs(library.tracks) do titles[#titles + 1] = track.title end
	table.sort(titles)
	test.equal(table.concat(titles, ","), "Elsewhere,New One,New Two", "the folder was replaced, not duplicated")

	test.equal(App.services.playback.player.queue, queue, "the queue was not rebuilt")
	test.equal(#queue.tracks, 1, "the queue was not reset")

	local cached = LibraryCache.load("/library")
	test.truthy(cached ~= nil, "the library cache was written")
	if cached ~= nil then
		test.equal(#cached.tracks, 3, "the cache has the replaced folder")
	end

	-- The result is reported after the write, not before it: the toast the listener sees is the
	-- one the save's completion sends.
	local said = false
	for _, toast in ipairs(App.services.toasts.list) do
		if toast.text == "Added 2 tracks to the library" then said = true end
	end
	test.truthy(said, "the added folder is reported once its cache is written")
end)

test.it("keeps the library when the folder scan fails", function()
	App:init({ scan = false })
	local library = Library.new("/library")
	library:add({
		format = "MP3",
		sampleRate = 44100,
		channels = 2,
		duration = 100,
		hasPicture = false,
		tags = { title = "Kept", artist = "Artist", album = "Album", albumArtist = "Artist", track = 1 }
	}, { path = "/library/Kept/01.mp3", dir = "/library/Kept", name = "01.mp3", ext = "mp3" }, nil)
	library:finish()
	App.services.library.current = library

	local job = fakeJob({}, "error")
	job.error = "the worker could not start"
	local realStart = ScanJob.start
	ScanJob.start = || -> job

	local window = { width = 1200, height = 720, shouldRedraw = false }
	local ok, err = pcall(function() App:act({ type = "libraryAddFolder", path = "/elsewhere" }) end)
	if ok then ok, err = pcall(function() App:tick(10, window) end) end
	ScanJob.start = realStart
	if not ok then error(err, 0) end

	test.equal(#library.tracks, 1, "a failed folder add leaves the library it found")
	test.equal(job.closed, true)
end)
