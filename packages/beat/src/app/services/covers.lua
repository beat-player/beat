-- The pictures the current screen is drawing.
--
-- This is not a cache of everything: it holds the covers that screens have asked for lately, keeps
-- a bounded number of them, decodes the ones a page asked for on a small pool of worker threads
-- (so the frame that asks for a cover draws a placeholder and a later one draws the art), and
-- releases every texture when the assets go away. Staying on a page does not decode anything
-- twice. While the list is moving, nothing is uploaded or started: the frames a finger is waiting
-- for carry only the cheap placeholder, and the queue of visible covers is decoded once it settles.
local threading = require("threading")
local artwork = require("beat.music.artwork")
local coverPixels = require("beat.music.cover_pixels")
local battery = require("beat.app.battery")

-- Covers stay across page changes: going home again, or back to an album, must not decode and
-- upload the same picture again. What is kept is what the last frame asked for plus a small
-- margin, oldest first, so a page change gives back the pictures the new page does not show.
-- A phone's cover is near a megabyte of texture, and a fixed limit of several dozen was tens of
-- megabytes of GPU memory held for pages that had already gone. Four are enough that a scroll
-- turned back over the rows it just left finds their pictures still here: the bench's own scroll,
-- and one that goes down and back up, ask for no cover it had already decoded.
local CACHE_MARGIN = 4

-- Covers are decoded to a tier, not to the box they happen to be drawn in: the sidebar opening
-- changes a grid tile's width on every frame of a fifth of a second, and a texture keyed by the
-- exact width would be a decode per frame, each one missing the cache and releasing the picture
-- that was on screen. What matters is roughly how big the art is, so a box asks for the next
-- power of two at or above its side, and the texture it gets is drawn scaled to the box. A box
-- that moves a few pixels stays in its tier and pays nothing; one that grows past the tier asks
-- for the next while it keeps drawing the old picture, and only swaps once that arrives. The cap
-- is a 2048-pixel texture, 16 MB: a wall-sized box gets that scaled up rather than a picture four
-- times the memory of any screen it is shown on.
local MIN_TIER = 16
local MAX_TIER = 2048

-- The tier of a picture that is looked at by itself: read from the music rather than from the scan's
-- cached copy, and as large as a texture gets. It is above every other, so what is here already
-- stands in for it, and it goes when nothing asks for it any more.
local ORIGINAL_TIER = MAX_TIER * 2

--- The tier a box of `size` physical pixels draws from.
---@param size number
---@return number
local function tierFor(size)
	local tier = MIN_TIER
	while tier < size and tier < MAX_TIER do tier *= 2 end
	return tier
end

-- A hidden window keeps the pictures it was showing for as long as its battery profile says: a
-- cover given back is a texture freed and a decode to pay for when it is asked for again --
-- tens of milliseconds on a phone, which is a screen that comes back with holes in it. A
-- minimize or an app switch is usually short; balanced gives the pictures back after five
-- minutes, saver after half a minute, and performance never. The profile in force when a tick
-- arrives decides, so changing it while hidden takes effect on that tick.

-- How many covers decode at once. A decode is tens of milliseconds on a phone -- longer than a
-- frame -- which on the window's own thread is a list that stutters every time a row of albums
-- scrolls in; on threads of their own the window only uploads what comes back. Two keep a grid
-- filling quickly without taking every core from the rest of the machine.
local WORKERS = 2

-- One more for the color of the cover that is playing: the whole window may be drawn in it, so it does not
-- wait for the covers of the page, or for a list to stop moving.
local COLOUR_WORKERS = 1

-- How long the workers are kept with nothing to decode. Each is a Lua state with the image
-- decoders, the modules around them and the traces compiled for them, which is worth keeping
-- between the rows of a scroll and the pages of a browse, and is a megabyte apiece held for
-- nothing while one page stays open. The next cover makes them again, on their own threads.
local WORKERS_IDLE = 10

local olderFirst = |a, b| -> a.seen < b.seen

-- The lists `sweep` makes on every frame of a scroll, kept with their records and refilled in
-- place: a frame that left covers behind would otherwise make a table per album it walked.
---@type { albumId: number, size: number }[]
local superseded = {}
---@type { albumId: number, seen: number }[]
local stale = {}

--- The part of a scroll service a cover tick asks about.
---@interface beat.CoverScroll
---@field isMoving fun(self: beat.CoverScroll, now: number): boolean

--- The parts of an album the cover service reads.
---@interface beat.CoverAlbum
---@field id number
---@field coverCache string?
---@field coverTrack beat.Track?
---@field coverPath string?
---@field tracks beat.Track[]?
---@field modified number?

---@class beat.CoverJob
---@field album beat.CoverAlbum
---@field size number # The tier decoded, not the box's own size
---@field epoch number
---@field seen number

---@class beat.CoverEntry
---@field asset wonderland.Asset?
---@field colour { r: number, g: number, b: number, accent: string? }?
---@field failed boolean?
---@field seen number

---@class beat.CoversService: beat.Service
---@field scroll beat.CoverScroll
---@field settings beat.SettingsService?
---@field assets wonderland.Assets?
---@field look string? # What a skin makes of them: see `beat.music.cover_pixels`
---@field entries table<number, table<number, beat.CoverEntry>> # album id, then tier
---@field count number # entries, kept as they are added and evicted
---@field onScreen number # entries this view asked for, so a frame over the limit knows if any is stale
---@field jobs beat.CoverJob[] # what the last view asked for and is still missing
---@field pending table<number, table<number, beat.CoverJob>> # album id, then tier
---@field epoch number
---@field tierFor fun(size: number): number # The tier a box of that side draws from
---@field pageFrame number? # The last view of the page, while a screen covers it: its covers are kept for when it is uncovered
---@field frame number # The view being built, which is what says a cover is still on screen
---@field pool threading.Pool? # The threads covers decode on, made when the first one is needed
---@field decoding { job: beat.CoverJob, handle: threading.PoolHandle? }[] # Covers on a worker, in the order they started
---@field accent { album: beat.CoverAlbum, colour: string? }? # The color `accentOf` was last asked for, once it is known
---@field accentHandle threading.PoolHandle? # The worker that is finding it
---@field quietSince number? # When the workers ran out of covers to decode, while they have none
---@field hiddenSince number? # When the window stopped showing, while it has not shown again
---@field notShowing boolean? # Whether the window is not showing, release or no release
---@field releasedWhileHidden boolean? # Whether the last hidden stretch gave the textures back
local Covers = {}
Covers.__index = Covers
Covers.needs = { "scroll", "settings" }
Covers.tierFor = tierFor

--- What a worker decodes: the cached cover of one album, fitted for one size, handed back as the
--- address of pixels the window frees and the colour its page tints with. The function takes its
--- job as arguments rather than closing over them, because one worker runs many covers: its Lua
--- state, the modules it requires and the traces JIT compiled for the image work all stay warm.
--- The pixels are a buffer the worker allocates rather than a Lua string, so crossing back into
--- the window copies no picture onto its heap. See `beat.music.cover_pixels`.
---@param coverCache string
---@param size number
---@param source { path: string, hasPicture: boolean, coverPath: string?, modified: number? }?
---@param isOriginal boolean
---@param look string?
---@return (number|string)? width # Or the accent alone, for a size of nought
---@return number? height
---@return string? address
---@return { r: number, g: number, b: number, accent: string? }? colour
local function decodeCover(coverCache, size, source, isOriginal, look)
	if size == 0 then return require("beat.music.artwork").accentOf(coverCache) end
	local pixels = require("beat.music.cover_pixels")
	return pixels.decode(coverCache, size, source, isOriginal, look)
end

---@param deps { scroll: beat.CoverScroll, settings: beat.SettingsService? }
---@return beat.CoversService
function Covers.new(deps)
	return setmetatable({
		scroll = deps.scroll,
		settings = deps.settings,
		assets = nil,
		entries = {},
		count = 0,
		onScreen = 0,
		jobs = {},
		pending = {},
		epoch = 0,
		frame = 0,
		pool = nil,
		decoding = {},
		quietSince = nil,
		hiddenSince = nil,
		notShowing = nil,
		releasedWhileHidden = nil
	}, Covers)
end

--- The workers, made when a cover first needs one: an app that opens on a text page should not
--- have two threads waiting for it, and a test that never decodes a cover starts none.
---@return threading.Pool
function Covers:workers()
	local pool = self.pool
	if pool == nil then
		pool = threading.pool(WORKERS + COLOUR_WORKERS, decodeCover)
		self.pool = pool
	end
	---@cast pool -nil
	return pool
end

--- What the skin makes of covers. Those that are there are given back: they are of the one before.
---@param look string?
---@return boolean changed
function Covers:setLook(look)
	if self.look == look then return false end
	self.look = look
	self:releaseAll()
	return true
end

---@param assets wonderland.Assets
function Covers:use(assets)
	if self.assets ~= assets then
		self:releaseAll()
		self.assets = assets
	end
end

--- A view is about to be built. Covers it asks for are kept; ones it does not ask for are
--- released by `sweep`, which is what keeps a scan's changing recently-added row from keeping a
--- texture for every album it ever showed.
function Covers:beginFrame()
	self.frame += 1
	self.onScreen = 0
end

--- Says whether the view being built leaves the page out because a screen covers it. The page is what
--- shows as that screen goes away, and its pictures should be there rather than decoded again.
---@param covered boolean
function Covers:coverPage(covered)
	if not covered then
		self.pageFrame = nil
	elseif self.pageFrame == nil then
		self.pageFrame = self.frame - 1
	end
end

--- Drops jobs for covers the view no longer asks for, releases a visible album's texture from a
--- tier it has already swapped away from, and evicts the oldest albums once the cache is over its
--- limit. Cache and eviction are by album: a picture's tiers are one thing on screen, and an
--- album the view drew this frame is never split -- every tier it asked for stays.
function Covers:sweep()
	local jobs = self.jobs
	local kept = 0
	for at = 1, #jobs do
		local job = jobs[at]
		if job.seen == self.frame then
			kept += 1
			jobs[kept] = job
		else
			local pending = self.pending[job.album.id]
			if pending ~= nil then
				pending[job.size] = nil
				if next(pending) == nil then self.pending[job.album.id] = nil end
			end
		end
	end
	for at = #jobs, kept + 1, -1 do jobs[at] = nil end

	-- A frame that drew every texture it holds has nothing stale and nothing to evict: two
	-- numbers settle it, without walking the cache.
	if self.count == self.onScreen then return end

	-- What the view drew is kept whole; the rest is a cache of albums the view has left, oldest
	-- first. A tier of a visible album that this frame did not ask for is a picture that has
	-- already been swapped out -- the box grew and the bigger decode arrived -- so it goes now
	-- rather than waiting for space to run out.
	local supersededCount = 0
	local staleCount = 0
	for albumId, byTier in pairs(self.entries) do
		local visible = false
		local newest = 0
		for _, entry in pairs(byTier) do
			if entry.seen == self.frame or entry.seen == self.pageFrame then
				visible = true
			elseif entry.seen > newest then
				newest = entry.seen
			end
		end
		if visible then
			for tier, entry in pairs(byTier) do
				if entry.seen ~= self.frame and entry.seen ~= self.pageFrame then
					supersededCount += 1
					local item = superseded[supersededCount]
					if item == nil then
						superseded[supersededCount] = { albumId = albumId, size = tier }
					else
						item.albumId, item.size = albumId, tier
					end
				end
			end
		else
			staleCount += 1
			local item = stale[staleCount]
			if item == nil then
				stale[staleCount] = { albumId = albumId, seen = newest }
			else
				item.albumId, item.seen = albumId, newest
			end
		end
	end
	-- Records past this frame's count are spares from a busier frame; the sort and the walks
	-- below must not see them, so they are moved out of the list rather than left at its end.
	for at = #stale, staleCount + 1, -1 do stale[at] = nil end

	local assets = self.assets
	for at = 1, supersededCount do
		local item = superseded[at]
		if item == nil then error("a superseded cover is missing") end
		local byTier = self.entries[item.albumId]
		if byTier ~= nil then
			local entry = byTier[item.size]
			if entry ~= nil then
				if entry.asset ~= nil and assets ~= nil then assets:release(entry.asset) end
				byTier[item.size] = nil
				self.count -= 1
				if next(byTier) == nil then self.entries[item.albumId] = nil end
			end
		end
	end

	-- A frame that left covers behind while over the limit pays for a list of what could go and
	-- the sort that picks the oldest of it.
	local limit = self.onScreen + CACHE_MARGIN
	if self.count <= limit or staleCount == 0 then return end
	table.sort(stale, olderFirst)

	for at = 1, #stale do
		if self.count <= limit then break end
		local item = stale[at]
		local albumId = item.albumId
		local byTier = self.entries[albumId]
		if byTier ~= nil then
			for _, entry in pairs(byTier) do
				if entry.asset ~= nil and assets ~= nil then assets:release(entry.asset) end
				self.count -= 1
			end
			self.entries[albumId] = nil
		end
	end
end

--- The best texture already loaded for an album, drawn in a box whose tier is not loaded: the
--- smallest tier at or above the box if there is one, else the largest below it, which is blurry
--- rather than missing while a bigger one decodes. An album's pictures are all of the same song,
--- so any of them is the right art.
---@param albumId number
---@param tier number
---@return beat.CoverEntry? entry
---@return number? tier
function Covers:standIn(albumId, tier)
	local byTier = self.entries[albumId]
	if byTier == nil then return nil end
	---@type beat.CoverEntry?
	local larger = nil
	---@type number?
	local largerTier = nil
	---@type beat.CoverEntry?
	local largest = nil
	---@type number?
	local largestTier = nil
	for at, entry in pairs(byTier) do
		if entry.asset ~= nil then
			if at >= tier and (larger == nil or (largerTier ~= nil and at < largerTier)) then
				larger, largerTier = entry, at
			end
			if largest == nil or (largestTier ~= nil and at > largestTier) then
				largest, largestTier = entry, at
			end
		end
	end
	if larger ~= nil then return larger, largerTier end
	return largest, largestTier
end

--- The asset for one album's cover at one size, if it is ready, or nil while it decodes. Called
--- for every visible cover on every frame, so it looks a cover up by album id and tier rather
--- than building a key for it and does not walk the jobs looking for one to mark as seen.
---
--- A box that moved within its tier gets the texture it already had, untouched. A box that grew
--- past its tier keeps drawing the picture that is here -- an old texture scaled up reads as a
--- picture, where the placeholder reads as a hole -- and asks a worker for the next tier; the
--- swap happens when that arrives, in `finish`. A box that shrank keeps the bigger texture and
--- asks for nothing: decoding a smaller copy of a picture already on screen is memory and a
--- worker spent to make the screen no better.
---@param album beat.CoverAlbum
---@param size number # Side of the box in physical pixels
---@param original boolean? # The picture in the music, whatever the box's size
---@return wonderland.Asset?
function Covers:request(album, size, original)
	local albumId = album.id
	local tier = original and ORIGINAL_TIER or tierFor(size)
	local frame = self.frame
	---@type table<number, beat.CoverEntry>?
	local byTier = self.entries[albumId]
	---@type beat.CoverEntry?
	local entry = byTier ~= nil and byTier[tier] or nil
	if entry ~= nil then
		if entry.seen ~= frame then
			entry.seen = frame
			self.onScreen += 1
		end
		if entry.asset ~= nil then return entry.asset end
		-- This tier failed while another one is loaded: the picture is still the right art,
		-- and a placeholder over it would be a hole where an album's cover already was.
		local other = self:standIn(albumId, tier)
		if other ~= nil then
			if other.seen ~= frame then
				other.seen = frame
				self.onScreen += 1
			end
			return other.asset
		end
		return nil
	end

	local standIn, standInTier = self:standIn(albumId, tier)
	if standIn ~= nil and standIn.seen ~= frame then
		standIn.seen = frame
		self.onScreen += 1
	end

	local pending = self.pending[albumId]
	if pending ~= nil then
		local job = pending[tier]
		if job ~= nil then
			job.seen = frame
			return standIn ~= nil and standIn.asset or nil
		end
		-- A bigger tier already on its way is the picture this box would have asked for at the
		-- size it had a frame ago: wait for it rather than decoding a smaller one as well.
		for higher, waiting in pairs(pending) do
			if higher > tier then
				waiting.seen = frame
				return standIn ~= nil and standIn.asset or nil
			end
		end
	end

	-- The box only got smaller: the texture it has is bigger than the tier it now asks for.
	if standIn ~= nil and standInTier ~= nil and standInTier > tier then
		return standIn.asset
	end

	local job = { album = album, size = tier, epoch = self.epoch, seen = frame }
	if pending == nil then
		pending = {}
		self.pending[albumId] = pending
	end
	pending[tier] = job
	self.jobs[#self.jobs + 1] = job

	return standIn ~= nil and standIn.asset or nil
end

---@param album beat.CoverAlbum
---@return { r: number, g: number, b: number, accent: string? }?
function Covers:colourOf(album)
	---@type table<number, beat.CoverEntry>?
	local byTier = self.entries[album.id]
	if byTier == nil then return nil end
	for _, entry in pairs(byTier) do
		if entry.colour ~= nil then return entry.colour end
	end
	return nil
end

--- The accent of an album's cover, whether or not anything draws it. Nothing while it is being found: ask
--- again on the next tick.
---@param album beat.CoverAlbum
---@return string? colour
---@return boolean isComing
function Covers:accentOf(album)
	local drawn = self:colourOf(album)
	if drawn ~= nil and drawn.accent ~= nil then return drawn.accent, false end

	local handle, known = self.accentHandle, self.accent
	if handle ~= nil then
		if not handle:done() then return nil, true end
		self.accentHandle = nil
		local ok, colour = pcall(handle.join, handle)
		if known ~= nil then known.colour = ok and type(colour) == "string" and colour or nil end
	end
	if known ~= nil and known.album == album then return known.colour, false end

	local cache = album.coverCache
	if cache == nil then return nil, false end
	self.accentHandle = self:workers():run(cache, 0, {}, false)
	if self.accentHandle ~= nil then self.accent = { album = album } end
	return nil, true
end

--- Lets the workers go once they have had nothing to decode for a while. None of them is running
--- a cover by then, so closing the pool waits for nothing. Asked on every tick, hidden or not.
---@param now number
function Covers:restWorkers(now)
	local pool = self.pool
	if pool == nil or #self.jobs > 0 or #self.decoding > 0 or self.accentHandle ~= nil then
		self.quietSince = nil
		return
	end
	local since = self.quietSince
	if since == nil then
		self.quietSince = now
	elseif now - since >= WORKERS_IDLE then
		self.quietSince = nil
		self.pool = nil
		pool:close()
	end
end

-- How soon the next tick comes while covers wait or decode: the battery profile's pace, since an
-- upload and its rebuild can wait a frame without anything the user is reading depending on it.
---@param self beat.CoversService
---@return number
local function busyInterval(self)
	local settings = self.settings
	local profile = settings ~= nil and settings.values.batteryProfile or nil
	return battery.policy(profile).coverBusy
end

--- Starts what the view asked for, as workers come free, and uploads what they decoded. The job
--- list holds only covers the last view asked for, so what is on screen starts first. Busy while
--- covers are waiting or decoding, so the ticker comes back for them rather than at the idle
--- interval.
---
--- While the page is scrolling, nothing is taken in and nothing is started: a texture upload and
--- the view rebuild that shows it are exactly the work a moving list cannot afford. Finished
--- decodes wait on their workers. Once the page settles the next tick joins them -- dropping the
--- ones the view has scrolled past -- and the visible covers decode on the workers that are left.
---@param now number
---@return boolean changed
---@return boolean|number busy
function Covers:step(now)
	self:restWorkers(now)

	-- A hidden window keeps its pictures for as long as the battery profile says: a quick
	-- minimize or app switch comes back to the art it was showing instead of a page of
	-- placeholders while the decodes run. Past its delay the textures are given back, and
	-- performance never gives them back.
	local since = self.hiddenSince
	if since ~= nil then
		local settings = self.settings
		local profile = settings ~= nil and settings.values.batteryProfile or nil
		if now - since >= battery.policy(profile).hiddenCoverRelease then
			self.hiddenSince = nil
			self.releasedWhileHidden = true
			self:releaseAll()
		end
	end

	-- A window that is not showing draws no cover: joining a decode would upload a texture nobody
	-- sees and starting one spends a worker on the same. What was already decoding stays on its
	-- worker; the first step after the window shows again joins and starts it.
	if self.notShowing then return false, false end

	local assets = self.assets
	if assets == nil then
		if #self.jobs == 0 then return false, false end
		return false, busyInterval(self)
	end
	if self.scroll:isMoving(now) then
		if #self.jobs == 0 and #self.decoding == 0 then return false, false end
		return false, busyInterval(self)
	end

	-- One cover is taken in a tick: what it costs the window is a texture upload and a rebuild of
	-- the view that shows it, and two of those in one frame are a frame that comes late. Another
	-- that has finished waits for the next tick, a frame away. A decode the view no longer wants
	-- is not stored, so it costs only the join and does not count against that budget.
	local changed = false
	local stored = false
	local decoding = self.decoding
	local kept = 0
	for at = 1, #decoding do
		local item = decoding[at]
		local keep = true
		-- Taken out before the join, so a failure in the upload that follows cannot leave a handle
		-- whose answer -- and with it the address of pixels already freed -- can be joined again.
		local handle = item.handle
		if handle ~= nil and handle:done() then
			if not stored then
				item.handle = nil
				if self:finish(item.job, assets, pcall(handle.join, handle)) then
					changed = true
					stored = true
				end
				keep = false
			end
		end
		if keep then
			kept += 1
			decoding[kept] = item
		end
	end
	for at = #decoding, kept + 1, -1 do decoding[at] = nil end

	local jobs = self.jobs
	local started = 0
	---@type threading.Pool?
	local pool = nil
	while #decoding < WORKERS and started < #jobs do
		local job = jobs[started + 1]
		if job == nil then break end
		local cache = job.album.coverCache
		if cache == nil then
			-- Nothing has ever been cached for this album, so there is no file to make again and
			-- no path to put one at: a placeholder until a scan reads the folder. Still a store
			-- and a rebuild, so it waits its turn like a decoded cover.
			if stored then break end
			started += 1
			if self:finish(job, assets, true, nil) then changed = true end
			stored = true
		else
			pool = pool or self:workers()
			local handle = pool:run(cache, math.min(job.size, MAX_TIER), artwork.source(job.album) or {}, job.size == ORIGINAL_TIER, job.size ~= ORIGINAL_TIER and self.look or "")
			if handle == nil then break end
			started += 1
			decoding[#decoding + 1] = { job = job, handle = handle }
		end
	end

	-- The started jobs leave the queue; what is left keeps the order the view asked for them in.
	if started > 0 then
		local left = #jobs
		for index = started + 1, left do jobs[index - started] = jobs[index] end
		for index = left - started + 1, left do jobs[index] = nil end
	end

	if #jobs > 0 or #decoding > 0 then return changed, busyInterval(self) end
	return changed, false
end

--- What a worker came back with, into the cache: a texture, or a failure that is not tried again.
--- A cover for a library that has since been replaced, an album that has since been forgotten, or
--- one the view scrolled past before it finished is dropped: the decode is already spent, and
--- uploading a texture nothing draws is the part that would cost the next frame.
---
--- Whatever happens here, the pixels the worker allocated are given back: the upload reads them
--- once into the texture's staging memory, and a cover that is dropped or whose upload fails must
--- not leave a buffer behind.
---@param job beat.CoverJob
---@param assets wonderland.Assets
---@param ok boolean
---@param width number?
---@param height number?
---@param address string?
---@param colour { r: number, g: number, b: number, accent: string? }?
---@return boolean stored # False when the cover was dropped without becoming an entry
function Covers:finish(job, assets, ok, width, height, address, colour)
	local albumId, size = job.album.id, job.size
	local pending = self.pending[albumId]
	if pending ~= nil and pending[size] == job then
		pending[size] = nil
		if next(pending) == nil then self.pending[albumId] = nil end
	end
	if job.epoch ~= self.epoch or job.seen ~= self.frame then
		coverPixels.free(address)
		return false
	end

	if ok and address ~= nil then
		local uploaded, asset = pcall(assets.upload, assets, {
			width = width,
			height = height,
			channels = 4,
			pixels = coverPixels.pointer(address)
		})
		coverPixels.free(address)
		if not uploaded then error(asset, 0) end
		self:store(albumId, size, { asset = asset, colour = colour, seen = job.seen })
	else
		-- A missing picture is normal; a broken one is only worth a single attempt.
		coverPixels.free(address)
		self:store(albumId, size, { failed = true, seen = job.seen })
	end
	return true
end

---@param albumId number
---@param tier number
---@param entry beat.CoverEntry
function Covers:store(albumId, tier, entry)
	local byTier = self.entries[albumId]
	if byTier == nil then
		byTier = {}
		self.entries[albumId] = byTier
		self.count += 1
	elseif byTier[tier] == nil then
		self.count += 1
	end
	byTier[tier] = entry
end

--- Drops what is known about one album, for when a later track brings its embedded picture.
---@param albumId number
function Covers:forget(albumId)
	if self.accent ~= nil and self.accent.album.id == albumId and self.accentHandle == nil then self.accent = nil end
	local byTier = self.entries[albumId]
	if byTier ~= nil then
		if self.assets ~= nil then
			for _, entry in pairs(byTier) do
				if entry.asset ~= nil then self.assets:release(entry.asset) end
			end
		end
		for _ in pairs(byTier) do self.count -= 1 end
		self.entries[albumId] = nil
	end
	if self.pending[albumId] ~= nil then
		self.pending[albumId] = nil
		for at = #self.jobs, 1, -1 do
			if self.jobs[at].album.id == albumId then table.remove(self.jobs, at) end
		end
	end
	-- A cover still decoding is of the picture being forgotten: what it comes back with is dropped.
	for _, item in ipairs(self.decoding) do
		if item.job.album.id == albumId then item.job.epoch = -1 end
	end
end

--- Drops the remembered failures, so the next frame asks for those covers again. A scan that
--- rebuilt a cache -- including one made after the cache directory was cleaned -- can make good on
--- a cover this service had found missing; without this, a page that was open while it happened
--- would keep the placeholder it stored for good.
function Covers:retryFailed()
	for albumId, bySize in pairs(self.entries) do
		for size, entry in pairs(bySize) do
			if entry.failed then
				bySize[size] = nil
				self.count -= 1
			end
		end
		if next(bySize) == nil then self.entries[albumId] = nil end
	end
end

--- The window stopped showing: when it started matters only after the battery profile's release
--- delay, so the pictures stay for now and a tick is what gives them back if the window stays away.
---@param now number
function Covers:hidden(now)
	self.notShowing = true
	if self.hiddenSince == nil then self.hiddenSince = now end
end

--- The window is showing again. Answers whether its last hidden stretch was long enough that the
--- pictures were given back, which is a screen that has to be built rather than only drawn: the
--- covers it shows are asked for again by the view, and decoded then.
---@return boolean released
function Covers:shown()
	local released = self.releasedWhileHidden == true
	self.notShowing = false
	self.hiddenSince = nil
	self.releasedWhileHidden = nil
	return released
end

function Covers:releaseAll()
	local assets = self.assets
	if assets ~= nil then
		for _, bySize in pairs(self.entries) do
			for _, entry in pairs(bySize) do
				if entry.asset ~= nil then assets:release(entry.asset) end
			end
		end
	end

	self.entries = {}
	self.count = 0
	self.onScreen = 0
	self.jobs = {}
	self.pending = {}
	self.epoch += 1
	self.frame = 0
end

--- The app is going or being set up again: a warm worker state is no longer worth keeping. A
--- cover still decoding is dropped with the pool rather than uploaded into assets that are gone;
--- joining it here is what lets the pixels it allocated be given back, which the pool's own close
--- cannot do because it only knows the answer as bytes it throws away.
function Covers:close()
	local decoding = self.decoding
	for at = 1, #decoding do
		local handle = decoding[at].handle
		if handle ~= nil then
			local ok, _, _, address = pcall(handle.join, handle)
			if ok then coverPixels.free(address --[[@as string?]]) end
		end
	end
	self.decoding = {}
	self.accent, self.accentHandle = nil, nil

	local pool = self.pool
	if pool ~= nil then
		self.pool = nil
		pool:close()
	end
	self:releaseAll()
end

return Covers
