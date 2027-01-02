-- What a text in a skin's bars can say that is about the library and the queue rather than about the song: how much there
-- is of it, and which page is open.
local about = {}

-- Which fields those are.
about.FIELDS = { page = true, songs = true, albums = true, length = true, queued = true } ---@type table<string, true?>

---@type table<string, string>
local NAMES = { home = "Home", library = "Library", playlists = "Playlists", settings = "Settings", search = "Search", searchAll = "Search", folders = "Music folder" }

---@class beat.AboutLibrary
---@field library beat.Library?
---@field version number?
---@field length string
local sums = { length = "" } ---@type beat.AboutLibrary
local queued = { at = -1, said = "" } ---@type { queue: unknown, order: unknown, at: number, count: number?, said: string }

---@param seconds number
---@return string
local function long(seconds)
	local whole = math.floor(seconds + 0.5)
	local hours, minutes = math.floor(whole / 3600), math.floor(whole / 60) % 60
	return hours > 0 and ("%d:%02d:%02d"):format(hours, minutes, whole % 60) or ("%d:%02d"):format(minutes, whole % 60)
end

---@param app beat.App
---@return beat.AboutLibrary
local function sumsOf(app)
	local library = app.services.library.current
	if sums.library == library and sums.version == library?.version then return sums end
	local length = 0
	for _, track in ipairs(library?.tracks or {}) do length = length + math.max(0, track.duration or 0) end
	sums = { library = library, version = library?.version, length = long(length) }
	return sums
end

---@param app beat.App
---@return string
local function pageName(app)
	local page, library = app.navigator.page, app.services.library.current
	local id = page.id --[[@as number]]
	if library ~= nil and page.kind == "album" then return library:album(id)?.title or "Album" end
	if library ~= nil and page.kind == "artist" then return library:artist(id)?.name or "Artist" end
	return NAMES[page.kind] or (page.kind:gsub("^%l", string.upper))
end

---@param app beat.App
---@param field string
---@return string
function about.say(app, field)
	local library = app.services.library.current
	if field == "page" then return pageName(app) end
	if field == "songs" then return tostring(#(library?.tracks or {})) end
	if field == "albums" then return tostring(#(library?.albums or {})) end
	if field == "length" then return sumsOf(app).length end
	-- From the song that plays to the end.
	local queue = app.services.playback.player.queue
	if queue == nil then return "0:00" end
	if queued.queue ~= queue or queued.order ~= queue.order or queued.at ~= queue.position or queued.count ~= #queue.order then
		local left = 0
		for at = math.max(1, queue.position), #queue.order do left = left + math.max(0, queue.tracks[queue.order[at] or 0]?.duration or 0) end
		queued = { queue = queue, order = queue.order, at = queue.position, count = #queue.order, said = long(left) }
	end
	return queued.said
end

return about
