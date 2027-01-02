-- What artists look like: a picture of their own where one was chosen, and the cover of their first album otherwise. The
-- pictures are copies in beat's own folder, named by the artist, so neither the music nor the file that was chosen is
-- needed for them, and a scan keeps them.
local fs = require("fs")
local path = require("path")
local threading = require("threading")
local md5 = require("beat.music.md5")
local paths = require("beat.paths")

local FOLDER = "artists"
-- The side a picture is kept at: as large as it is ever shown in a page.
local SIDE = 1024
-- No album has one of these.
local FIRST_ID = -1000000

---@class beat.ArtistPictureJob
---@field name string # Of the artist
---@field file string
---@field source string? # What it is made from; nothing to go without one
---@field handle threading.Handle?

---@class beat.ArtistPicturesService: beat.Service
---@field library beat.LibraryService
---@field covers beat.CoversService
---@field toasts beat.ToastsService
---@field revision number # Another one for each change
---@field byFile table<string, beat.Album> # Those there are, as what covers are drawn from, by the file they are in
---@field known table<beat.Artist, beat.Album|false> # Which of them an artist has
---@field jobs beat.ArtistPictureJob[]
---@field nextId number
local Pictures = {}
Pictures.__index = Pictures
Pictures.needs = { "library", "covers", "toasts" }

---@param name string
---@return string
local function fileOf(name) return paths.file(path.join(FOLDER, md5.sumhexa(name:lower()) .. ".jpg")) end

--- A picture of an artist is asked for like the cover of an album. Another picture is another one of these, as what is
--- drawn is kept by it.
---@param self beat.ArtistPicturesService
---@param file string
local function add(self, file)
	local last = self.byFile[file]
	if last ~= nil then self.covers:forget(last.id) end
	self.nextId -= 1
	self.byFile[file] = { id = self.nextId, key = file, title = "", artist = "", tracks = {}, coverCache = file } --[[@as beat.Album]]
end

---@param deps { library: beat.LibraryService, covers: beat.CoversService, toasts: beat.ToastsService }
---@return beat.ArtistPicturesService
function Pictures.new(deps)
	local self = setmetatable({
		library = deps.library, covers = deps.covers, toasts = deps.toasts, revision = 0, byFile = {}, known = setmetatable({}, { __mode = "k" }), jobs = {}, nextId = FIRST_ID
	}, Pictures)
	for entry in fs.readdir(paths.file(FOLDER)) or function() end do
		if entry.type == "file" and entry.name:match("^%x+%.jpg$") then add(self, paths.file(path.join(FOLDER, entry.name))) end
	end
	return self
end

--- The one that was chosen for an artist.
---@param artist beat.Artist
---@return beat.Album?
function Pictures:own(artist)
	local known = self.known[artist]
	if known == nil then
		known = self.byFile[fileOf(artist.name)] or false
		if known then known.title, known.artist = artist.name, artist.name end
		self.known[artist] = known
	end
	return known or nil
end

--- What is drawn for an artist. Nothing for one without albums.
---@param artist beat.Artist
---@return beat.Album?
function Pictures:of(artist) return self:own(artist) or artist.albums[1] end

--- What runs on a thread of its own, as a photo can be large. It has only these to go by.
---@param source string?
---@param file string
---@param side number
---@return fun(): boolean isDone
local function work(source, file, side)
	return function()
		if source == nil then
			local disk = require("fs")
			return disk.delete(file) or not disk.exists(file)
		end
		local artwork = require("beat.music.artwork")
		local decoded = artwork.load(source)
		if decoded == nil then return false end
		local fitted = artwork.fit(decoded, side)
		decoded:close()
		return require("beat.music.artwork_cache").write(file, fitted) ~= nil
	end
end

---@param self beat.ArtistPicturesService
---@param job beat.ArtistPictureJob
---@param isDone boolean
local function finish(self, job, isDone)
	table.remove(self.jobs, 1)
	if not isDone then
		self.toasts:show("Could not change the picture of " .. job.name, "error")
		return
	end
	if job.source ~= nil then
		add(self, job.file)
	else
		local own = self.byFile[job.file]
		if own ~= nil then self.covers:forget(own.id) end
		self.byFile[job.file] = nil
	end
	self.known = setmetatable({}, { __mode = "k" })
	self.revision += 1
end

---@return boolean? changed
---@return boolean|number? busy
function Pictures:step()
	local job = self.jobs[1]
	if job == nil then return nil end
	local handle = job.handle
	if handle == nil then
		job.handle = threading.spawn(work(job.source, job.file, SIDE))
		return false, 0.05
	end
	if not handle:done() then return false, 0.05 end
	local isJoined, isDone = pcall(handle.join, handle)
	finish(self, job, isJoined and isDone)
	return true, self.jobs[1] ~= nil
end

function Pictures:close()
	local handle = self.jobs[1]?.handle
	if handle ~= nil then pcall(handle.join, handle) end
	self.jobs = {}
end

function Pictures:release() self:close() end

Pictures.on = {
	--- Another picture for an artist, or the cover of their first album again.
	---@param self beat.ArtistPicturesService
	---@param message beat.ArtistPictureMessage
	artistPicture = function(self, message)
		local library = self.library.current
		local artist = library ~= nil and library:artist(message.id) or nil
		if artist == nil then return end
		self.jobs[#self.jobs + 1] = { name = artist.name, file = fileOf(artist.name), source = message.path }
	end
}

return Pictures
