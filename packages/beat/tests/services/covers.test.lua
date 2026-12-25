-- The cover worker gives the window pixels as an address in memory the window frees, not as a
-- Lua string: these tests watch the buffers that cross, and read the pixels through the address
-- where the upload would read them, before the free.
require("tests.support.sandbox")
local test = require("lde-test")
local ffi = require("ffi")
local fs = require("fs")
local image = require("image")
local threading = require("threading")
local time = require("wonderland.time")
local coverPixels = require("beat.music.cover_pixels")
local Covers = require("beat.app.services.covers")

local root = os.tmpname() .. "-beat-cover-pixels"
fs.mkdirAll(root)

test.afterAll(function()
	fs.rmdir(root)
end)

local realAlloc, realFree = coverPixels.alloc, coverPixels.free

-- One buffer is outstanding when the bytes it holds have not been given back, and a decode that
-- returns is balanced when both reach zero again.
---@class CoversTest.Live
---@field bytes number
---@field count number
---@field freed number
---@type CoversTest.Live
local live = { bytes = 0, count = 0, freed = 0 }
---@type table<string, number>
local sizes = {}

--- Watches both sides: what this state allocates and frees -- the decode run in place, and the
--- buffers a fake service answer holds -- so an unbalanced path is a number rather than a leak in
--- a process that ends.
local function watchAllocations()
	---@param bytes number
	coverPixels.alloc = function(bytes)
		local address = realAlloc(bytes)
		if address ~= nil then
			sizes[address] = bytes
			live.bytes += bytes
			live.count += 1
		end
		return address
	end
	---@param address string?
	coverPixels.free = function(address)
		if address ~= nil then
			live.freed += 1
			local bytes = sizes[address]
			if bytes ~= nil then
				sizes[address] = nil
				live.bytes -= bytes
				live.count -= 1
			end
		end
		return realFree(address)
	end
end

--- Watches the window's side of a real worker, whose allocation happened in the worker's state
--- and is therefore not this state's to count: every answer that comes back must still be freed
--- exactly once.
local function watchFrees()
	---@param address string?
	coverPixels.free = function(address)
		if address ~= nil then live.freed += 1 end
		return realFree(address)
	end
end

test.afterEach(function()
	coverPixels.alloc = realAlloc
	coverPixels.free = realFree
	live.bytes, live.count, live.freed = 0, 0, 0
	sizes = {}
end)

---@param name string
local function coverFile(name)
	local file = root .. "/" .. name .. ".png"
	local source = image.new(16, 16, 4)
	source:fill(10, 20, 30, 255)
	assert(fs.write(file, assert(source:encode("png"))))
	source:close()
	return file
end

---@param onUpload fun(decoded: { width: number, height: number, pixels: ffi.cdata* })?
---@return { upload: fun(self: unknown, decoded: unknown): unknown, release: fun(self: unknown, asset: unknown): unknown }
local function assetsWith(onUpload)
	return {
		upload = function(_, pixels)
			local decoded = pixels --[[@as { width: number, height: number, pixels: ffi.cdata* }]]
			if onUpload ~= nil then onUpload(decoded) end
			return { width = decoded.width, height = decoded.height, texture = 0 }
		end,
		release = function() end
	}
end

--- A scroll service that is never moving, so a step decodes and joins instead of waiting for a
--- page to settle.
---@return beat.CoverScroll
local function idleScroll()
	return { isMoving = function() return false end }
end

--- The only part of an album the cover service reads.
---@param id number
---@param file string
---@return beat.CoverAlbum
local function album(id, file)
	return { id = id, coverCache = file }
end

local function coversService()
	local covers = Covers.new({ scroll = idleScroll() })
	covers:use(assetsWith() --[[@as wonderland.Assets]])
	covers:beginFrame()
	return covers
end

--- Steps the service until it is quiet, as the ticker would, without assuming a decode is quick.
---@param covers beat.CoversService
---@return boolean ok # False when the deadline passed with work still running
local function settle(covers)
	local deadline = time.now() + 10
	while time.now() < deadline do
		local _, busy = covers:step(0)
		if not busy then return true end
		threading.sleep(1)
	end
	return false
end

--- Starts the queued cover on a worker and waits for it to finish, without joining it: what a
--- test needs to reach the paths that only run once an answer is waiting.
---@param covers beat.CoversService
---@return boolean ok
local function startAndWaitForDecode(covers)
	covers:step(0)
	local deadline = time.now() + 10
	while time.now() < deadline do
		local item = covers.decoding[1]
		if item ~= nil and item.handle ~= nil and item.handle:done() then return true end
		threading.sleep(1)
	end
	return false
end

test.it("decodes into one buffer and frees it once", function()
	watchAllocations()
	local file = coverFile("square")

	local width, height, address, colour = coverPixels.decode(file, 16)
	test.equal(width, 16)
	test.equal(height, 16)
	test.equal(live.count, 1, "the decode allocated exactly one buffer")
	test.equal(live.bytes, 16 * 16 * 4)

	local pixels = coverPixels.pointer(address --[[@as string]])
	test.equal(pixels[0], 10)
	test.equal(pixels[1], 20)
	test.equal(pixels[2], 30)
	test.equal(pixels[3], 255)
	test.equal(math.floor(assert(colour).r * 255 + 0.5), 10)

	coverPixels.free(address)
	test.equal(live.count, 0)
	test.equal(live.bytes, 0)
end)

test.it("uploads a worker's pixels from their address and frees them after", function()
	watchFrees()
	local file = coverFile("threaded")
	local seen = {}
	local covers = Covers.new({ scroll = idleScroll() })
	covers:use(assetsWith(function(decoded)
		local pixels = ffi.cast("uint8_t*", decoded.pixels)
		seen = { decoded.width, decoded.height, pixels[0], pixels[1], pixels[2], pixels[3] }
	end) --[[@as wonderland.Assets]])

	covers:beginFrame()
	test.equal(covers:request(album(1, file), 16), nil)
	test.truthy(settle(covers), "the worker decoded the cover")
	test.equal(#seen, 6)
	test.equal(seen[1], 16)
	test.equal(seen[2], 16)
	test.equal(seen[3], 10)
	test.equal(seen[4], 20)
	test.equal(seen[5], 30)
	test.equal(seen[6], 255)
	test.equal(live.freed, 1, "the uploaded buffer was given back once")
	test.truthy(covers:request(album(1, file), 16) ~= nil, "the cover is cached")
	covers:close()
end)

test.it("frees a decode the view has scrolled past", function()
	watchFrees()
	local file = coverFile("forgotten")
	local covers = coversService()

	covers:request(album(7, file), 16)
	test.truthy(startAndWaitForDecode(covers), "the worker decoded the cover")
	covers:forget(7)
	test.truthy(settle(covers), "the worker was joined")
	test.equal(live.freed, 1, "the dropped cover's pixels were given back")
	test.equal(covers:request(album(7, file), 16), nil, "a forgotten cover is requested again")
	covers:close()
end)

test.it("frees pixels still on a worker when the service closes", function()
	watchFrees()
	local file = coverFile("closing")
	local covers = coversService()

	covers:request(album(8, file), 16)
	test.truthy(startAndWaitForDecode(covers), "the worker decoded the cover")
	covers:close()
	test.equal(live.freed, 1, "closing joined the decode and gave its pixels back")
end)

test.it("frees before raising when the upload fails", function()
	watchFrees()
	local file = coverFile("failing")
	local covers = Covers.new({ scroll = idleScroll() })
	local rawAssets = {
		upload = function() error("the texture was refused") end,
		release = function() end
	}
	local assets = (rawAssets --[[@as wonderland.Assets]])
	covers:use(assets)

	covers:beginFrame()
	covers:request(album(9, file), 16)
	test.truthy(startAndWaitForDecode(covers), "the worker decoded the cover")
	local ok = pcall(covers.step, covers, 0)
	test.falsy(ok, "the upload error reached the caller")
	test.equal(live.freed, 1, "the buffer was given back before the error")
	covers:close()
	test.equal(live.freed, 1, "the joined handle was not freed twice")
end)

test.it("frees a buffer whose upload was dropped after joining", function()
	watchAllocations()
	local covers = coversService()
	---@type beat.CoverJob
	local job = { album = album(10, "unused"), size = 16, epoch = 0, seen = 1 }
	covers.frame = 1
	covers.pending[10] = { [16] = job }
	covers.jobs[1] = job

	local address = coverPixels.alloc(16 * 16 * 4)
	test.truthy(address ~= nil, "a buffer to hand over")
	covers.frame = 2
	test.falsy(covers:finish(job, covers.assets --[[@as wonderland.Assets]], true, 16, 16, address, nil), "a stale cover is dropped")
	test.equal(live.count, 0)
	test.equal(live.bytes, 0)
	covers:close()
end)

test.it("asks for cover ticks at the battery profile's pace", function()
	---@type { [1]: beat.BatteryProfile, [2]: number }[]
	local cases = {
		{ "performance", 1 / 60 },
		{ "balanced", 1 / 30 },
		{ "saver", 1 / 30 }
	}
	for _, case in ipairs(cases) do
		local settings = { values = { batteryProfile = case[1] } } --[[@as beat.SettingsService]]
		local covers = Covers.new({ scroll = idleScroll(), settings = settings })
		covers.jobs[1] = { album = album(1, "unused"), size = 16, epoch = 0, seen = 1 }
		local _, busy = covers:step(0)
		test.equal(busy, case[2], case[1] .. " sets the cover decode cadence")
		covers:close()
	end
end)

test.it("does not upload or start covers while the window is hidden", function()
	watchFrees()
	local file = coverFile("hidden")
	local uploads = 0
	local covers = Covers.new({ scroll = idleScroll() })
	covers:use(assetsWith(function() uploads += 1 end) --[[@as wonderland.Assets]])
	covers:beginFrame()
	covers:request(album(11, file), 16)

	test.truthy(startAndWaitForDecode(covers), "the worker has a cover ready")
	covers:hidden(1)
	local changed, busy = covers:step(2)
	test.falsy(changed)
	test.falsy(busy, "a hidden window asks for no tick")
	test.equal(uploads, 0, "the finished decode waits on its worker")
	test.equal(live.freed, 0, "and its pixels are still the worker's")

	covers:request(album(12, file), 16)
	covers:step(2)
	test.equal(#covers.decoding, 1, "no new decode is started while hidden")

	covers:shown()
	covers:step(3)
	test.equal(uploads, 1, "showing the window joins the decode and uploads it")
	covers:close()
end)

--- The album of a folder picture: the scan stores the picture beside the tracks, and the cache
--- file it made is named by `file` whether or not anything is there.
---@param id number
---@param file string
---@param cover string?
---@return beat.CoverAlbum
local function folderAlbum(id, file, cover)
	return { id = id, coverCache = file, coverPath = cover, modified = 0, tracks = {} }
end

test.it("makes a cached cover again on a worker when its file was deleted", function()
	local cover = coverFile("regenerated-source")
	local cache = root .. "/cleaned/cache.jpg"
	test.falsy(fs.isfile(cache), "the cache directory is gone to begin with")

	local covers = coversService()
	covers:request(folderAlbum(20, cache, cover), 16)
	test.truthy(settle(covers), "the worker made the cover again")

	local entry = assert(covers.entries[20] and covers.entries[20][16], "the remade cover was stored")
	test.falsy(entry.failed)
	test.truthy(entry.asset, "the remade cover was uploaded")
	test.truthy(fs.isfile(cache), "the cache file is back where the album names it")
	covers:close()
end)

test.it("does not keep asking for an album with no picture at all", function()
	local cache = root .. "/nothing/missing.jpg"

	local covers = coversService()
	covers:request(folderAlbum(21, cache, nil), 16)
	test.equal(covers:request(folderAlbum(21, cache, nil), 16), nil)
	test.truthy(settle(covers), "the one attempt finished")

	local entry = assert(covers.entries[21] and covers.entries[21][16])
	test.truthy(entry.failed, "a genuinely coverless album is remembered as such")
	test.falsy(fs.isfile(cache), "no empty cache file was left behind")

	covers:beginFrame()
	covers:request(folderAlbum(21, cache, nil), 16)
	local changed, busy = covers:step(0)
	test.falsy(changed)
	test.falsy(busy, "no worker is spent on a remembered failure")
	test.equal(#covers.jobs, 0, "nothing is queued for it every frame")
	covers:close()
end)

test.it("forgets failures a finished scan may have made good on", function()
	local cache = root .. "/retry/missing.jpg"
	local covers = coversService()
	covers:request(folderAlbum(22, cache, nil), 16)
	test.truthy(settle(covers))
	test.truthy(covers.entries[22] ~= nil)

	covers:retryFailed()
	test.equal(covers.entries[22], nil, "the failure is dropped")
	test.equal(covers.count, 0)
	covers:close()
end)

test.it("makes a cached cover again when its file cannot be read", function()
	local cover = coverFile("corrupt-source")
	local cache = root .. "/corrupt/cache.jpg"
	fs.mkdirAll(root .. "/corrupt")
	test.truthy(fs.write(cache, "not a picture"))

	local covers = coversService()
	covers:request(folderAlbum(23, cache, cover), 16)
	test.truthy(settle(covers), "the worker made the cover again")

	local entry = assert(covers.entries[23] and covers.entries[23][16], "the remade cover was stored")
	test.falsy(entry.failed)
	test.truthy(entry.asset, "the remade cover was uploaded")

	local remade = assert(image.load(cache, { channels = 4 }), "the cache file is a picture again")
	test.equal(remade.width, remade.height, "and a square")
	remade:close()
	covers:close()
end)

--- A service whose assets record what was uploaded and released, so a test can tell a cache hit
--- from a decode and see which textures were given back.
---@param uploads { n: number }?
---@param releases table<unknown, boolean>?
---@return { upload: fun(self: unknown, decoded: unknown): unknown, release: fun(self: unknown, asset: unknown): unknown }
local function watchingAssets(uploads, releases)
	return {
		upload = function(_, decoded)
			if uploads ~= nil then uploads.n += 1 end
			local sized = decoded --[[@as { width: number, height: number }]]
			return { width = sized.width, height = sized.height, texture = 0 }
		end,
		release = function(_, asset)
			if releases ~= nil then releases[asset] = true end
		end
	}
end

test.it("draws a box from the next power of two at or above its side", function()
	test.equal(Covers.tierFor(1), 16, "nothing decodes below the smallest tier")
	test.equal(Covers.tierFor(16), 16)
	test.equal(Covers.tierFor(120), 128)
	test.equal(Covers.tierFor(128), 128, "a box on a tier stays in it")
	test.equal(Covers.tierFor(129), 256, "and one past it asks for the next")
	test.equal(Covers.tierFor(300), 512)
	test.equal(Covers.tierFor(5000), 2048, "a very large box is capped at the biggest tier")
end)

test.it("keeps the same texture when a box moves within one tier", function()
	local file = coverFile("within-tier")
	local uploads, releases = { n = 0 }, {}
	local covers = Covers.new({ scroll = idleScroll() })
	covers:use(watchingAssets(uploads, releases) --[[@as wonderland.Assets]])
	covers:beginFrame()

	-- 120 and 127 are both drawn from the 128 tier.
	test.equal(covers:request(album(30, file), 120), nil)
	test.truthy(settle(covers), "the first request decoded")
	local asset = covers:request(album(30, file), 120)
	test.truthy(asset, "the texture is cached")
	test.equal(uploads.n, 1)

	covers:beginFrame()
	test.equal(covers:request(album(30, file), 127), asset, "the moved box keeps the same texture")
	test.equal(#covers.jobs, 0, "no decode is queued inside a tier")
	covers:sweep()
	test.equal(uploads.n, 1, "the frame decoded nothing")
	test.equal(releases[asset], nil, "the texture it draws is not released")
	test.equal(assert(assert(assert(covers.entries[30])[128])).asset, asset)
	covers:close()
end)

test.it("keeps drawing the old texture until the next tier is ready, then swaps and releases it", function()
	local file = coverFile("grow-tier")
	local uploads, releases = { n = 0 }, {}
	local covers = Covers.new({ scroll = idleScroll() })
	covers:use(watchingAssets(uploads, releases) --[[@as wonderland.Assets]])
	covers:beginFrame()

	test.equal(covers:request(album(31, file), 120), nil)
	test.truthy(settle(covers), "the small tier decoded")
	local small = assert(covers:request(album(31, file), 120))

	-- The box grows past 128: the picture that is here keeps being drawn while 256 decodes.
	covers:beginFrame()
	test.equal(covers:request(album(31, file), 200), small, "the old texture stands in")
	covers:step(0)
	test.equal(covers:request(album(31, file), 200), small, "and keeps standing in while the worker runs")
	covers:sweep()
	test.equal(releases[small], nil, "the texture on screen is not released while the next tier decodes")
	test.equal(assert(assert(assert(covers.entries[31])[128])).asset, small)
	test.truthy(settle(covers), "the bigger tier decoded")

	covers:beginFrame()
	local big = covers:request(album(31, file), 200)
	test.truthy(big, "the bigger texture is ready")
	test.truthy(big ~= small, "the box swapped to it")
	covers:sweep()
	test.equal(releases[small], true, "the old tier was released after the swap")
	test.equal(assert(covers.entries[31])[128], nil)
	test.equal(assert(assert(assert(covers.entries[31])[256])).asset, big)
	test.equal(uploads.n, 2)
	covers:close()
end)

test.it("issues no decode when a box only shrinks", function()
	local file = coverFile("shrink-tier")
	local uploads, releases = { n = 0 }, {}
	local covers = Covers.new({ scroll = idleScroll() })
	covers:use(watchingAssets(uploads, releases) --[[@as wonderland.Assets]])
	covers:beginFrame()

	test.equal(covers:request(album(32, file), 300), nil)
	test.truthy(settle(covers), "the big tier decoded")
	local big = assert(covers:request(album(32, file), 300))

	covers:beginFrame()
	test.equal(covers:request(album(32, file), 200), big, "the bigger texture is still drawn")
	test.equal(#covers.jobs, 0, "shrinking asks for no decode")
	test.truthy(settle(covers), "nothing was left running")
	test.equal(uploads.n, 1)
	covers:sweep()
	test.equal(releases[big], nil, "and the texture it draws stays")
	test.equal(assert(assert(assert(covers.entries[32])[512])).asset, big)
	covers:close()
end)

test.it("keeps every tier an album is drawn at, and releases the one it left", function()
	local file = coverFile("album-keyed")
	local uploads, releases = { n = 0 }, {}
	local covers = Covers.new({ scroll = idleScroll() })
	covers:use(watchingAssets(uploads, releases) --[[@as wonderland.Assets]])

	covers:beginFrame()
	test.equal(covers:request(album(33, file), 120), nil)
	test.truthy(settle(covers), "the small tier decoded")
	local small = assert(covers:request(album(33, file), 120))

	covers:beginFrame()
	test.equal(covers:request(album(33, file), 300), small, "the old texture stands in while the hero's tier decodes")
	test.truthy(settle(covers), "the big tier decoded")

	-- Both sizes are on screen: the grid tile keeps its tier and the hero keeps its own.
	covers:beginFrame()
	local tile = covers:request(album(33, file), 120)
	local hero = covers:request(album(33, file), 300)
	test.equal(tile, small)
	test.truthy(hero and hero ~= small)
	covers:sweep()
	test.equal(releases[small], nil, "an album drawn at both tiers keeps both")
	test.equal(assert(assert(assert(covers.entries[33])[128])).asset, small)
	test.equal(assert(assert(assert(covers.entries[33])[512])).asset, hero)

	-- The hero goes away: the tier it alone asked for is released, the tile's is kept.
	covers:beginFrame()
	test.equal(covers:request(album(33, file), 120), small)
	covers:sweep()
	test.equal(releases[hero], true, "the tier no longer drawn is released")
	test.equal(assert(covers.entries[33])[512], nil)
	test.equal(assert(assert(covers.entries[33])[128]).asset, small)
	test.equal(uploads.n, 2)
	covers:close()
end)

test.it("evicts the albums the view has left, whole, once over the margin", function()
	local uploads, releases = { n = 0 }, {}
	local covers = Covers.new({ scroll = idleScroll() })
	covers:use(watchingAssets(uploads, releases) --[[@as wonderland.Assets]])

	-- One album per frame, each asked for at two tiers so eviction has more than one texture of
	-- the same album to give back, plus the visible one and the margin.
	local first = coverFile("evict-first")
	covers:beginFrame()
	covers:request(album(40, first), 120)
	test.truthy(settle(covers))
	covers:beginFrame()
	covers:request(album(40, first), 300)
	test.truthy(settle(covers))
	local oldSmall = assert(assert(assert(covers.entries[40])[128])).asset
	local oldBig = assert(assert(assert(covers.entries[40])[512])).asset

	for index = 1, 6 do
		local file = coverFile("evict-" .. index)
		covers:beginFrame()
		covers:request(album(50 + index, file), 120)
		test.truthy(settle(covers))
		covers:beginFrame()
		test.truthy(covers:request(album(50 + index, file), 120))
		covers:sweep()
	end

	test.equal(covers.entries[40], nil, "the album the view left is evicted with both its tiers")
	test.equal(releases[oldSmall], true)
	test.equal(releases[oldBig], true)
	covers:close()
end)

--- A service holding one decoded cover, hidden at time 1000, with a settings stand-in whose
--- profile the caller can change while it stays hidden.
---@param profile beat.BatteryProfile
---@param name string
---@return beat.CoversService covers
---@return table<unknown, boolean> releases
---@return beat.SettingsService settings
---@return unknown asset
local function hiddenCovers(profile, name)
	local file = coverFile(name)
	local uploads, releases = { n = 0 }, {}
	local settings = { values = { batteryProfile = profile } } --[[@as beat.SettingsService]]
	local covers = Covers.new({ scroll = idleScroll(), settings = settings })
	covers:use(watchingAssets(uploads, releases) --[[@as wonderland.Assets]])
	covers:beginFrame()
	covers:request(album(70, file), 16)
	test.truthy(settle(covers), "the cover decoded before hiding")
	local asset = assert(covers:request(album(70, file), 16), "the cover is cached")
	covers:hidden(1000)
	return covers, releases, settings, asset
end

test.it("releases hidden covers at the battery profile's delay", function()
	local performance, performanceReleases, _, performanceAsset = hiddenCovers("performance", "release-performance")
	performance:step(1e9 + 1000)
	test.equal(performanceReleases[performanceAsset], nil, "performance keeps covers however long hidden")
	test.truthy(performance.entries[70] ~= nil)
	performance:close()

	local balanced, balancedReleases, _, balancedAsset = hiddenCovers("balanced", "release-balanced")
	balanced:step(1029)
	test.equal(balancedReleases[balancedAsset], nil, "balanced keeps covers before five minutes")
	balanced:step(1299)
	test.equal(balancedReleases[balancedAsset], nil, "balanced keeps covers one second short")
	balanced:step(1300)
	test.equal(balancedReleases[balancedAsset], true, "balanced gives covers back after five minutes")
	test.equal(balanced.entries[70], nil)
	balanced:close()

	local saver, saverReleases, _, saverAsset = hiddenCovers("saver", "release-saver")
	saver:step(1029)
	test.equal(saverReleases[saverAsset], nil, "saver keeps covers before half a minute")
	saver:step(1030)
	test.equal(saverReleases[saverAsset], true, "saver gives covers back after half a minute")
	test.equal(saver.entries[70], nil)
	saver:close()
end)

test.it("reads the battery profile while hidden, so changing it takes effect", function()
	local toSaver, toSaverReleases, toSaverSettings, toSaverAsset = hiddenCovers("performance", "switch-to-saver")
	toSaver:step(5000)
	test.equal(toSaverReleases[toSaverAsset], nil, "performance kept the covers")
	toSaverSettings.values.batteryProfile = "saver"
	toSaver:step(5001)
	test.equal(toSaverReleases[toSaverAsset], true, "switching to saver releases covers hidden past its delay")
	toSaver:close()

	local toPerformance, toPerformanceReleases, toPerformanceSettings, toPerformanceAsset = hiddenCovers("saver", "switch-to-performance")
	toPerformance:step(1010)
	test.equal(toPerformanceReleases[toPerformanceAsset], nil, "saver kept the covers before its delay")
	toPerformanceSettings.values.batteryProfile = "performance"
	toPerformance:step(2000)
	test.equal(toPerformanceReleases[toPerformanceAsset], nil, "switching to performance keeps them while hidden")
	test.truthy(toPerformance.entries[70] ~= nil)
	toPerformance:close()
end)

test.it("lets its workers go once they have had nothing to decode for a while", function()
	watchFrees()
	local covers = Covers.new({ scroll = idleScroll() })
	covers:use(assetsWith() --[[@as wonderland.Assets]])
	local file = coverFile("rest")

	--- Decodes one album's cover on the service's workers, starting at `at`.
	---@param id number
	---@param at number
	local function decode(id, at)
		covers:beginFrame()
		covers:request({ id = id, coverCache = file }, 16)
		local deadline = time.now() + 10
		repeat
			local _, busy = covers:step(at)
			threading.sleep(1)
		until busy == false or time.now() > deadline
		test.truthy(covers.entries[id], "the cover decoded")
	end

	decode(1, 100)
	test.truthy(covers.pool, "a decode starts the workers")
	covers:step(105)
	test.truthy(covers.pool, "they are kept between the rows of a scroll")

	covers:hidden(105)
	covers:step(200)
	test.equal(covers.pool, nil, "and let go after that, hidden or not")

	covers:shown()
	decode(2, 201)
	test.truthy(covers.pool, "the next cover starts them again")
	covers:close()
end)

test.it("finds the color of the cover that is playing while a list moves and its covers wait", function()
	local picture = image.new(64, 64, 4)
	ffi.fill(picture.pixels, 64 * 64 * 4, 255)
	local pixels = ffi.cast("uint8_t*", picture.pixels)
	for at = 0, 64 * 64 - 1 do pixels[at * 4 + 1], pixels[at * 4 + 2] = 20, 20 end
	local file = root .. "/red.png"
	assert(fs.write(file, assert(picture:encode("png"))))
	picture:close()

	local covers = Covers.new({ scroll = { isMoving = function() return true end } })
	local album = { id = 1, coverCache = file }
	covers:beginFrame()
	for id = 2, 9 do covers:request({ id = id, coverCache = file }, 64) end
	local colour, isComing = covers:accentOf(album)
	test.equal(colour, nil)
	test.truthy(isComing)
	local deadline = time.now() + 5
	while isComing and time.now() < deadline do
		threading.sleep(1)
		colour, isComing = covers:accentOf(album)
	end
	test.equal(colour, require("beat.music.artwork").accentOf(file))
	test.truthy(colour ~= "#ffffff")

	-- One with a cover that cannot be read is not asked for over and over.
	local broken = { id = 3, coverCache = root .. "/none.png" }
	repeat colour, isComing = covers:accentOf(broken) until not isComing
	test.equal(colour, nil)
	test.equal(covers.accentHandle, nil)
	covers:close()
end)
