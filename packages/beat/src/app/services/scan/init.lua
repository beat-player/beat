-- Reading a folder into the library: where the library comes from, the job that walks it, and
-- the two cards over the corner that say how far it has got. The scan is the only thing that makes
-- a library appear, so it also owns the folder the library was chosen from and the question the
-- first launch asks -- everything a view needs to say "no folder yet" comes from here.
local Picker = require("beat.app.services.system.picker")
-- The job that walks a folder is read when a scan starts rather than when the app does: a launch
-- that only browses the cached library never needs it.
local function scanJob() return require("beat.app.services.scan.job") end
local path = require("path")
local fs = require("fs")
local threading = require("threading")
local format = require("beat.app.components.helpers.format")
local copy = require("beat.music.copy")
local rows = require("beat.app.services.library.rows")
local time = require("wonderland.time")
local Log = require("beat.log")
local platform = require("beat.platform")

-- How much of a scan's output one tick takes into the library. A fast local scan can produce a
-- whole library in a fraction of a second: taking it a fixed handful of tracks a tick makes the
-- scan last as many frames as the library has tracks, and taking all of it in one tick holds a
-- frame for as long as the reading and adding take. A share of a frame per tick keeps both ends
-- bounded, and the batch cap keeps one add loop from growing without limit on a slow machine.
local INGEST_BUDGET = 0.002
-- Messages one poll may decode. With the budget checked between polls, the batch is what bounds
-- how far a single poll can run past it: a message is a track with its tags, and a hundred is
-- several milliseconds before the clock is asked again.
local INGEST_BATCH = 32

-- While a scan runs, the page behind it is rebuilt at most this often. A scan adds tracks every
-- tick, and a scan of a fast local folder produces thousands a second: rebuilding the view sixty
-- times a second for a progress count nobody can read is work with no picture to show for it.
-- Endings -- the last track, the folder chosen, a failure -- are reported at once.
local SCAN_REBUILD_INTERVAL = 1 / 8

-- Showing a permission dialog leaves the app waiting for a person, not for a frame: asking the
-- system whether access was granted is a JNI call, and once a second is plenty.
local ACCESS_INTERVAL = 1

-- How often a folder dialog that is still open is asked for its answer. The chooser runs on a
-- worker thread on Linux, so this is a file check, not a UI-thread wait.
local PICK_INTERVAL = 0.25

---@class beat.ScanSummary
---@field tracks number
---@field albums number
---@field skipped number
---@field at number

-- How often a thread that looks through dropped folders, or copies them, is asked whether it is done.
local COPY_INTERVAL = 0.1

---@class beat.MusicCopy # Folders on their way into the music folder
---@field folders string[]
---@field counting threading.Handle<number>?
---@field copying threading.Handle<beat.MusicCopyResult>?
---@field stop threading.Channel<boolean>?

---@class beat.ScanService: beat.Service
---@field copies beat.MusicCopy?
---@field arrived string[] # Folders that were copied, and aren't read yet
---@field on table<string, fun(self: beat.ServiceInstance, message: beat.Message): unknown>?
---@field job beat.ScanJob? # The job reading the folder, while there is one
---@field addJob beat.ScanJob? # The job reading one folder into the existing library, while there is one
---@field addFolderPath string? # The folder that job is reading
---@field pick beat.FolderPick? # The system folder dialog, while it is open
---@field isFolderGone boolean? # A browser forgot the folder of the library that is shown, and has to be given it again
---@field lookingSince number? # When that began
---@field looked number? # How many files of the chosen folder were looked at, while that takes a browser long
---@field pickRequest { reply: string? }? # Who the open dialog's answer goes to; nil reply is a library root
---@field pickQueue { reply: string? }[] # Dialogs asked for while one was open
---@field islandOpen boolean # Whether the reading island was left showing
---@field summary beat.ScanSummary? # What the last finished scan added, until it is dismissed
---@field skipped number # Files the last finished scan could not read
---@field errors { path: string, message: string }[]
---@field awaitingAccess boolean? # Asked the system for access to the music folder; the scan starts once it is granted
---@field accessCheckedAt number? # When `canReadMusic` was last asked while waiting for access
---@field saving table? # The library save a finished job asked for, until it answers; a newer one replaces it
---@field savingFor "scan"|"add"? # Which finished job the write belongs to
---@field saveAnswered boolean? # The save answered since the last tick, which the view is told
---@field pendingAdd { tracks: number, skipped: number }? # What the folder add says once its cache is written
---@field reportedAt number? # When the running scan last asked for a rebuilt view
---@field settings beat.SettingsService
---@field library beat.LibraryService
---@field covers beat.CoversService
---@field playback beat.PlaybackService
---@field toasts beat.ToastsService
---@field emit fun(message: unknown)
---@field window fun(): winit.Window? # The window the native dialog is shown in
---@field options { scan: boolean? }
local Scan = {}
Scan.__index = Scan
Scan.needs = { "settings", "library", "covers", "playback", "toasts", "emit", "window", "options" }

---@param deps {
--- settings: beat.SettingsService,
--- library: beat.LibraryService,
--- covers: beat.CoversService,
--- playback: beat.PlaybackService,
--- toasts: beat.ToastsService,
--- emit: fun(message: unknown),
--- window: fun(): winit.Window?,
--- options: { scan: boolean? },
--- }
---@return beat.ScanService
function Scan.new(deps)
	return setmetatable(
		{
			job = nil,
			addJob = nil,
			addFolderPath = nil,
			pick = nil,
			pickRequest = nil,
			pickQueue = {},
			arrived = {},
			islandOpen = true,
			summary = nil,
			skipped = 0,
			errors = {},
			accessCheckedAt = nil,
			saving = nil,
			savingFor = nil,
			pendingAdd = nil,
			reportedAt = nil,
			settings = deps.settings,
			library = deps.library,
			covers = deps.covers,
			playback = deps.playback,
			toasts = deps.toasts,
			emit = deps.emit,
			window = deps.window,
			options = deps.options or {}
		},
		Scan
	)
end

--- A root that was never chosen is the first launch: the folder browser asks for one.
---@return boolean
function Scan:needsFolder()
	return self.settings.values.root == nil
end

--- How many files of a folder that was chosen were looked at, out of how many, while that is still going on.
---@return number? done
---@return number? total
function Scan:looking() return Picker.progress(self.pick) end

--- How far the running scan has got, from nothing to done. The two cards that draw it and the
--- home screen's placeholder all ask the scan rather than working the fraction out themselves.
---@return number
function Scan:fraction()
	local job = self.job
	if job == nil then return 0 end
	local progress = job:progress()
	if progress.files <= 0 then return 0 end
	return math.max(0, math.min(1, progress.inspected / progress.files))
end

--- Says that a browser forgot the folder of the last visit, or only gives it back after a click. The
--- library is still there, and what it is about to be played from is not.
---@param root string
function Scan:askForFolder(root)
	local asking = require("beat.app.services.system.browser").files().folder(root) == "asking"
	if asking then self.toasts:show("Click anywhere to let beat read your music folder again")
	else
		self.isFolderGone = true
		self.toasts:show("Your browser needs your music folder again", "info", { type = "chooseFolder" })
	end
end

--- Whether the library that is shown is a complete scan and nothing in it has to be read again.
---@return boolean
function Scan:hasLibrary()
	local library = self.library
	return library.current ~= nil and (library.outdated == nil or #library.outdated == 0)
end

--- A launch draws the last complete scan, so it only scans when there is nothing to draw; a
--- manual Rescan replaces what is there. `App:init` used to decide this before anything had a
--- chance to draw. A cache from the previous layout can still be drawn, but the tracks it may
--- have grouped by folder are read again by a scan that takes the rest from the cache.
---@param granted boolean? # The caller just found access granted; do not ask the system again
function Scan:resume(granted)
	local root = self.settings.values.root
	if root == nil or self.options.scan == false then return end
	if platform.web and not platform.canReadMusic(root) then self:askForFolder(root) end
	if self:hasLibrary() then return end
	-- A phone keeps the music folder behind a permission. Without it the folder reads as empty,
	-- and a scan of it would save an empty library over the one the listener is about to allow.
	if granted ~= true and not platform.canReadMusic(root) then
		self.awaitingAccess = true
		self.accessCheckedAt = time.now()
		platform.requestMusicAccess()
		return
	end
	self:start(root)
end

--- Asks before a library goes for another folder's. Nothing is asked when there is none, or for the folder it is from.
---@param root string
function Scan:choose(root)
	local library, known = self.library.current, self.settings.values.root
	local isEmpty = library ~= nil and #library.tracks == 0 or library == nil and not self.library.loading
	if known == nil or isEmpty or copy.isUnder(root, known) and copy.isUnder(known, root) then return self:start(root) end
	local songs = library ~= nil and " with " .. format.count(#library.tracks, "song") or ""
	self.emit({
		type = "open", overlay = "confirm_action", title = "Change your music folder?",
		lines = {
			"Now: " .. platform.folderName(known) .. songs, "New: " .. platform.folderName(root),
			"The library is made again from the new folder, and what is playing stops. No files are deleted or moved."
		},
		label = "Change folder", sends = { type = "startScan", root = root, isSure = true }
	})
end

--- Folders of music that were dropped: their songs can be copied to the music folder, which itself stays what it is.
---@param folders string[]
---@param isSure boolean?
function Scan:copyMusic(folders, isSure)
	local root = self.settings.values.root
	if root == nil then
		if folders[1] ~= nil then self:start(folders[1]) end
		return
	end
	if self.copies ~= nil then return self.toasts:show("Wait until the last folder is copied", "error") end
	if not platform.changesMusic() then return self.toasts:show("beat can't copy music in a browser", "error") end
	if not fs.isdir(root) then return self.toasts:show("Your music folder isn't there right now", "error") end
	for _, folder in ipairs(folders) do
		if copy.isUnder(folder, root) then return self.toasts:show("That is in your music folder already. Rescan to see what is new in it.") end
		if copy.isUnder(root, folder) then return self.toasts:show("Your music folder is in that folder, so it can't be copied there", "error") end
	end
	if not isSure then
		self.copies = { folders = folders, counting = threading.spawn(function() return require("beat.music.copy").count(folders) end) }
		return
	end
	local stop = threading.channel() --[[@as threading.Channel<boolean>]]
	self.copies = {
		folders = folders, stop = stop,
		copying = threading.spawn(function(ending) return require("beat.music.copy").run(folders, root, ending) end, stop)
	}
	self.toasts:show("Copying to your music folder")
end

--- What the thread on dropped folders came to.
---@param copies beat.MusicCopy
---@return boolean changed
function Scan:followCopies(copies)
	local counting, copying = copies.counting, copies.copying
	if counting ~= nil then
		if not counting:done() then return false end
		self.copies = nil
		local ok, songs = pcall(counting.join, counting)
		if not ok or songs == 0 then
			self.toasts:show("There is no music in there, and no skin", "error")
			return true
		end
		local first = assert(copies.folders[1])
		self.emit({
			type = "open", overlay = "confirm_action",
			title = "Copy " .. format.count(songs --[[@as number]], "song") .. " to your music folder?",
			lines = {
				"From: " .. (#copies.folders == 1 and first or format.count(#copies.folders, "folder")),
				"To: " .. platform.folderName(assert(self.settings.values.root)),
				"The originals stay where they are, and nothing in your music folder is changed."
			},
			label = "Copy", tone = "primary", sends = { type = "copyMusic", folders = copies.folders, isSure = true }
		})
	elseif copying ~= nil then
		if not copying:done() then return false end
		self.copies = nil
		local ok, result = pcall(copying.join, copying)
		if not ok then
			Log.write("error", "music could not be copied: " .. tostring(result))
			self.toasts:show("Couldn't copy the music", "error")
			return true
		end
		---@cast result beat.MusicCopyResult
		if result.failed > 0 then self.toasts:show("Couldn't copy " .. format.count(result.failed, "song"), "error") end
		for _, folder in ipairs(result.folders) do self.arrived[#self.arrived + 1] = folder end
	end
	return true
end

--- A new library for a root. What was playing is from the old one, so it stops; every cover on
--- screen belongs to an album that is gone, so they are released. The app goes home with the
--- history forgotten, because every page behind the scan showed the library it replaced.
---
--- A scan of the same root takes the records of the library already loaded, so an inspector can
--- answer for a file whose modification time has not changed without opening it. A new root has
--- nothing in common with the old library, and starts from nothing.
---@param root string
function Scan:start(root)
	Picker.cancel(self.pick)
	self.pick = nil
	if self.job ~= nil then self.job:cancel() end
	-- A cache write of the library this scan replaces has no reader left: drop it rather than let
	-- it rename its temp file over the cache the new scan will write.
	self:abortSave()
	self.pendingAdd = nil
	self.reportedAt = nil

	local current = self.library.current
	local known = nil
	if current ~= nil and path.normalize(current.root) == path.normalize(root) then
		known = self.library:records()
	end

	self.playback:reset()
	self.covers:releaseAll()
	self.library:replace(root)
	self.job = scanJob().start(root, known)
	self.islandOpen = true
	self.summary = nil
	self.skipped = 0
	self.errors = {}

	self.settings.values.root = root
	self.settings:save()

	self.emit({ type = "reset", page = { kind = "home" } })
end

--- Adds one folder to the library that is already there. The tracks under it are dropped first,
--- so a folder downloaded again replaces what the library had rather than appearing twice. The
--- rest of the library -- and what is playing, and the queue -- is left alone.
---@param folder string
function Scan:addFolder(folder)
	if self.job ~= nil then
		self.toasts:show("Wait for the library scan to finish", "error")
		return
	end
	if self.addJob ~= nil then
		self.addJob:cancel()
		self.addJob:close()
		self.addJob = nil
	end

	local library = self.library
	if library.current == nil then
		-- A plugin can download before a library exists. The library still needs a root, and the
		-- settings' one is what a later full scan would use; the folder itself is the fallback.
		local root = self.settings.values.root or folder
		library:replace(root)
		self.settings.values.root = root
		self.settings:save()
	end

	library:forgetFolder(folder)
	self.addFolderPath = folder
	self.addJob = scanJob().start(folder)
end

--- Starts the folder dialog, or waits for the one already open. A request with a reply is a
--- plugin's; one without is the library's own root choice.
---@param request { reply: string? }
function Scan:startPick(request)
	if self.pick ~= nil then
		-- The same question twice is one: whoever presses play meanwhile wants the folder that is being asked for.
		if request.reply ~= nil then self.pickQueue[#self.pickQueue + 1] = request end
		return
	end

	self.pickRequest = request
	local title = request.reply ~= nil and "Choose a folder" or "Choose music folder"
	self.toasts:opened()
	self.pick = Picker.start(self.window(), { title = title })
end

--- The next dialog asked for while one was open, if any.
function Scan:nextPick()
	local request = table.remove(self.pickQueue, 1)
	if request ~= nil then self:startPick(request) end
end

--- One file an inspector read.
---@class beat.ScanTrackEvent
---@field type "track"
---@field info treble.audio.Inspect
---@field entry beat.ScanEntry
---@field cover string?
---@field coverCache string?

--- A file the scan did not open: the library's row for it (`beat.app.services.library.rows`).
---@class beat.ScanReusedEvent
---@field type "reused"
---@field record table<number, unknown>

---@param value unknown
---@return value is beat.ScanTrackEvent
local function isTrackEvent(value)
	if type(value) ~= "table" or value.type ~= "track" then return false end
	return type(value.info) == "table" and type(value.entry) == "table"
end

---@param value unknown
---@return value is beat.ScanReusedEvent
local function isReusedEvent(value)
	if type(value) ~= "table" or value.type ~= "reused" then return false end
	local record = value.record
	return type(record) == "table" and type(record[rows.PATH]) == "string"
end

-- The named record a reused row is read into, one row at a time: `addCached` keeps none of it.
---@type table<string, unknown>
local reusedRecord = {}

--- The tracks a job has produced, into the library, until the tick's share of a frame is spent.
--- The inspectors may have pushed them long ago: what bounds a tick is the reading and the adding,
--- not how much output is waiting.
---@param job beat.ScanJob
---@param errors { path: string, message: string }[]?
---@return boolean changed
function Scan:ingest(job, errors)
	local library = self.library
	local changed = false
	local deadline = time.now() + INGEST_BUDGET

	while true do
		local events, progressed = job:poll(INGEST_BATCH)
		if progressed then changed = true end
		for _, event in ipairs(events) do
			if isTrackEvent(event) and library.current ~= nil then
				self:addTrack(event, errors)
				changed = true
			elseif isReusedEvent(event) and library.current ~= nil then
				-- A file the scan did not open: the library's own record for it, which a cache
				-- stored and the scan carried forward.
				local ok, err = pcall(library.addCached, library, rows.unpack(event.record, reusedRecord))
				if not ok then
					self.toasts:show("Could not read a scanned track", "error")
					if errors ~= nil then
						local record = event.record
						errors[#errors + 1] = {
							path = tostring(record[rows.PATH]),
							message = tostring(err)
						}
					end
				end
				changed = true
			end
		end

		if #events == 0 or time.now() >= deadline then break end
	end

	return changed
end

--- One inspected file into the library. A full scan also keeps the failures for the settings
--- screen; a folder added by a plugin only says so in a toast.
---@param event beat.ScanTrackEvent
---@param errors { path: string, message: string }[]?
function Scan:addTrack(event, errors)
	local library = self.library
	if library.current == nil then return end

	local track, gainedCover
	-- One unreadable file must not stop the scan: it is a toast and a line in the settings
	-- screen's list, not the end of the folder.
	local ok, err = pcall(function()
		track, gainedCover = library:add(event.info, event.entry, event.cover, event.coverCache)
	end)
	if not ok then
		self.toasts:show("Could not read a scanned track", "error")
		if errors ~= nil then
			errors[#errors + 1] = { path = event.entry.path, message = tostring(err) }
		end
	elseif track ~= nil and (track.hasPicture or gainedCover) then
		self.covers:forget(track.albumId)
	end
end

--- A cache write of a library this scan replaces is dropped: it has no reader left, and must not
--- rename its temp file over the cache the new scan will write.
function Scan:abortSave()
	self.library:abortSave()
	self.saving = nil
	self.savingFor = nil
end

--- Has the library write its cache over the ticks that follow. `kind` says what to do once the
--- disk has it: a full scan only logs a failure, while a folder add reports to the page and the
--- listener. A save asked for again before the last answered replaces it, and only the newest
--- answer is acted on: a pending folder add is reported by the save that is running when it lands.
---@param kind "scan"|"add"
function Scan:startSave(kind)
	if self.library.current == nil then return end
	local token = {}
	self.saving = token
	self.savingFor = kind
	self.library:save(function(ok, err)
		if self.saving ~= token then return end
		self.saveAnswered = true
		if ok then
			self:saveFinished()
		else
			self:saveFailed(err)
		end
	end)
end

--- The page shows the folder add's result once the cache agrees: the listener is told once, after
--- the write, and the toasts say what the folder brought.
function Scan:finishAdd()
	local added = self.pendingAdd
	self.pendingAdd = nil
	self.emit({ type = "libraryChanged" })
	if added == nil then return end

	local tracks = added.tracks
	self.toasts:show("Added " .. tracks .. " track" .. (tracks == 1 and "" or "s") .. " to the library")
	if added.skipped > 0 then
		self.toasts:show(added.skipped .. " files could not be read", "error")
	end
end

--- The cache writer finished. A full scan has nothing left to say; a folder add tells the page
--- and the listener only now, because they read the cache and the library must be on disk first.
function Scan:saveFinished()
	local kind = self.savingFor
	self.saving = nil
	self.savingFor = nil
	if kind == "add" then self:finishAdd() end
end

---@param err string?
function Scan:saveFailed(err)
	local kind = self.savingFor
	self.saving = nil
	self.savingFor = nil
	if kind == "add" then
		self.toasts:show(err or "Could not save the library", "error")
		-- The folder is in the library whether or not the disk took it: the page still shows it.
		self:finishAdd()
	else
		Log.write("error", "library cache could not be written: " .. tostring(err))
	end
end

--- Whether a service instance is this service: the fields its handlers read.
---@param value unknown
---@return value is beat.ScanService
local function isScanService(value)
	if type(value) ~= "table" then return false end
	return type(value.settings) == "table" and type(value.library) == "table"
end

Scan.on = {
	--- A root chosen for the first time, or one a page asked for: the library it reads replaces
	--- whatever was showing.
	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	startScan = function(self, message)
		if not isScanService(self) then return end
		if message.type ~= "startScan" then return end
		if message.isSure then self:start(message.root) else self:choose(message.root) end
	end,

	--- A manual rescan of the root already chosen. A launch with no root has nothing to rescan.
	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	rescan = function(self, message)
		if not isScanService(self) then return end
		if message.type ~= "rescan" then return end
		local root = self.settings.values.root
		if root ~= nil and platform.web and not platform.canReadMusic(root) then
			-- Reading it as it is would empty the library.
			self:startPick({})
		elseif root ~= nil then
			self:start(root)
		end
	end,

	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	copyMusic = function(self, message)
		if not isScanService(self) then return end
		if message.type ~= "copyMusic" then return end
		self:copyMusic(message.folders, message.isSure)
	end,

	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	chooseFolder = function(self, message)
		if not isScanService(self) then return end
		if message.type ~= "chooseFolder" then return end
		-- iOS gives beat one folder, and there is no other to choose: looking in it again is what
		-- asking for music comes to.
		local folder = platform.ios and platform.defaultMusicFolder() or nil
		if folder ~= nil then
			self:start(folder)
		else
			self:startPick({})
		end
	end,

	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	pickFolder = function(self, message)
		if not isScanService(self) then return end
		if message.type ~= "pickFolder" then return end
		if type(message.reply) ~= "string" or message.reply == "" then
			self.toasts:show("A folder pick needs a reply message type", "error")
		else
			self:startPick({ reply = message.reply })
		end
	end,

	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	libraryAddFolder = function(self, message)
		if not isScanService(self) then return end
		if message.type ~= "libraryAddFolder" then return end
		if type(message.path) ~= "string" or message.path == "" then
			self.toasts:show("Adding a folder needs a path", "error")
		else
			self:addFolder(message.path)
		end
	end,

	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	cancelScan = function(self, message)
		if not isScanService(self) then return end
		if message.type ~= "cancelScan" then return end
		if self.job ~= nil then
			self.job:cancel()
			self.job = nil
			self.islandOpen = false
			self.toasts:show("Scan cancelled")
		end
	end,

	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	hideScanIsland = function(self, message)
		if not isScanService(self) then return end
		if message.type ~= "hideScanIsland" then return end
		self.islandOpen = false
	end,

	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	showScanIsland = function(self, message)
		if not isScanService(self) then return end
		if message.type ~= "showScanIsland" then return end
		self.islandOpen = true
	end,

	---@param self beat.ServiceInstance
	---@param message beat.AnyMessage
	dismissScanSummary = function(self, message)
		if not isScanService(self) then return end
		if message.type ~= "dismissScanSummary" then return end
		self.summary = nil
	end
}

--- The dialog is modal, so its answer is read back from a file; the tracks arrive through the
--- scan job's channel, a batch a tick, so a fast local scan cannot make one frame add thousands of
--- rows.
function Scan:step(now)
	local changed = false
	-- What the page must be built again for at once: something a person is waiting on, not a
	-- scan's progress, which is coalesced below.
	local urgent = false

	if self.awaitingAccess then
		local checkedAt = self.accessCheckedAt
		if checkedAt == nil or now - checkedAt >= ACCESS_INTERVAL then
			self.accessCheckedAt = now
			if platform.canReadMusic(self.settings.values.root) then
				self.awaitingAccess = false
				self.accessCheckedAt = nil
				self:resume(true)
				changed = true
				urgent = true
			end
		end
	end

	if self.pick ~= nil then
		local looked = Picker.progress(self.pick)
		if looked ~= self.looked then
			self.looked = looked
			changed = true
		end
		-- The welcome card says how far it is; anywhere else somebody has to be told once, if it takes long.
		if looked == nil then self.lookingSince = nil
		elseif self.lookingSince == nil then self.lookingSince = now
		elseif now - self.lookingSince >= 1 and not self:needsFolder() then
			self.lookingSince = math.huge
			self.toasts:show("Looking through your music folder")
			changed = true
		end
		local chosen, status = Picker.poll(self.pick)
		if chosen ~= nil then
			local request = self.pickRequest
			self.pick = nil
			self.pickRequest = nil
			if request ~= nil and request.reply ~= nil then
				self.emit({ type = request.reply, path = chosen })
			elseif self.isFolderGone and chosen == self.settings.values.root and self:hasLibrary() then
				-- Everything is there already, and a scan would take the song away that waits to go on.
				self.toasts:show("Your music is ready to play")
			else
				self:choose(chosen)
			end
			self.isFolderGone = nil
			self:nextPick()
			changed = true
			urgent = true
		elseif status ~= nil then
			local request = self.pickRequest
			self.pick = nil
			self.pickRequest = nil
			if status == "no-picker" then
				-- beat can list folders itself. A plugin that asked is told there was no answer.
				if request == nil or request.reply == nil then
					self.toasts:show("Your system has no folder dialog, so beat shows its own")
					-- The first launch is on that page already, a step before its folders.
					self.emit(self:needsFolder() and { type = "onboardingBrowse" } or { type = "navigate", page = { kind = "folders" } })
				else
					self.toasts:show("No system folder dialog is available on this machine", "error")
				end
			end
			if request ~= nil and request.reply ~= nil then
				self.emit({ type = request.reply, path = nil })
			end
			self:nextPick()
			changed = true
			urgent = true
		end
	end

	local copies = self.copies
	if copies ~= nil and self:followCopies(copies) then changed, urgent = true, true end
	-- One after the other, and not into a library that is being made.
	if #self.arrived > 0 and self.job == nil and self.addJob == nil and self.saving == nil then
		self:addFolder(assert(table.remove(self.arrived, 1)))
		changed = true
	end

	local job = self.job
	if job ~= nil then
		local library = self.library
		if self:ingest(job, self.errors) then changed = true end

		if job:isDone() and not job:hasPending() then
			local progress = job:progress()
			if progress.phase == "done" then
				---@cast library.current -nil
				library:finish()
				-- A scan can have made good on a cover this page had found missing -- a cache
				-- directory that was cleaned, say -- so the placeholders left over are asked for
				-- again rather than kept for the rest of the session.
				self.covers:retryFailed()
				-- The cache is written over the ticks that follow: finishing a scan has a summary
				-- to show, and encoding and writing every track here is the hitch that follows one.
				local currentLibrary = assert(library.current)
				self:startSave("scan")
				self.skipped = progress.skipped
				self.errors = progress.errors
				self.summary = {
					tracks = #currentLibrary.tracks,
					albums = #currentLibrary.albums,
					skipped = progress.skipped,
					at = now
				}
				Log.write(
					"info",
					string.format(
						"scan of %s: %d tracks, %d files, %d skipped",
						job.root,
						#currentLibrary.tracks,
						progress.files,
						progress.skipped
					)
				)
			elseif job.error ~= nil then
				self.toasts:show(job.error or "Scan failed", "error")
			else
				self.toasts:show("Scan cancelled", "error")
			end
			job:close()
			self.job = nil
			self.islandOpen = false
			changed = true
			urgent = true
		end
	end

	local addJob = self.addJob
	if addJob ~= nil then
		local library = self.library
		if self:ingest(addJob, nil) then changed = true end

		if addJob:isDone() and not addJob:hasPending() then
			local progress = addJob:progress()
			if progress.phase == "done" then
				---@cast library.current -nil
				library:finish()
				self.covers:retryFailed()
				self.pendingAdd = { tracks = tonumber(progress.tracks) or 0, skipped = progress.skipped or 0 }
				self:startSave("add")
			elseif addJob.error ~= nil then
				self.toasts:show(addJob.error or "Could not add the folder", "error")
			else
				self.toasts:show("Adding the folder was cancelled", "error")
			end
			addJob:close()
			self.addJob = nil
			self.addFolderPath = nil
			changed = true
			urgent = true
		end
	end

	-- The cache write after a finished job answered: its completion is what a folder add's page
	-- waits for.
	if self.saveAnswered then
		self.saveAnswered = nil
		urgent = true
	end

	-- The summary is a glance, not a report: it goes by itself after a moment.
	if self.summary ~= nil and now - self.summary.at >= 5 then
		self.summary = nil
		changed = true
	end

	if self.job == nil and self.addJob == nil and self.pick == nil then
		self.reportedAt = nil
		if self.awaitingAccess == true then return urgent or changed, ACCESS_INTERVAL end
		if self.copies ~= nil or #self.arrived > 0 then return urgent or changed, COPY_INTERVAL end
		return urgent or changed, false
	end

	-- A scan wants the display's rate to take what its threads have made; the page behind it is
	-- rebuilt eight times a second instead of sixty. A folder dialog waits for a person, so it leaves
	-- the tick idle between looks.
	local report = urgent
	if not report and changed then
		local at = self.reportedAt
		report = at == nil or now - at >= SCAN_REBUILD_INTERVAL
	end
	if report then self.reportedAt = now end

	if self.job ~= nil or self.addJob ~= nil then return report, true end
	return report, PICK_INTERVAL
end

--- The app is being set up again, so nothing will read this job's events any more: tell the
--- inspectors to stop and drop it. Their threads are joined on the next scan -- one of them is in
--- the middle of a file read, and the app is being closed rather than made to wait for it. The
--- dialog's answer file is dropped too, since nobody will poll it.
function Scan:close()
	if self.job ~= nil then
		self.job:cancel()
		self.job = nil
	end
	if self.addJob ~= nil then
		self.addJob:cancel()
		self.addJob = nil
	end
	local copies = self.copies
	self.copies = nil
	if copies ~= nil then
		-- What was copied stays. The thread ends after the file it is at.
		if copies.stop ~= nil then copies.stop:push(true) end
		local thread = copies.copying or copies.counting
		if thread ~= nil then pcall(function() thread:join() end) end
	end
	-- The library's own close finishes a save still running; this scan only stops waiting for it.
	self.saving = nil
	self.savingFor = nil
	self.pendingAdd = nil
	Picker.cancel(self.pick)
	self.pick = nil
	self.pickRequest = nil
	self.pickQueue = {}
end

--- The process is leaving: the inspectors can be in the middle of a file read, and `close` is the
--- cancel that does not wait for them.
function Scan:release()
	self:close()
end

return Scan
