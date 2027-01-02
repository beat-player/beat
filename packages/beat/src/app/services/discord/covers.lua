-- Where the cover of an album can be seen by everyone: Discord shows only pictures that are on the web, and the ones in the
-- library are on this computer. There are catalogs that ask for no account, and each has some that the others don't.
local json = require("json")

---@class beat.discord.Release
---@field artist unknown
---@field album unknown
---@field address string? # Of its cover
---@field id string? # What its cover has to be asked for with

---@class beat.discord.Catalog
---@field address fun(artist: string, album: string): string
---@field read fun(said: table<string, unknown>): beat.discord.Release[]? # Nothing when that is no answer

---@class beat.discord.Lookup
---@field address string?
---@field left number[] # The catalogs that are still to be asked
---@field isAsking boolean
---@field tries number # How often one of them didn't answer
---@field wait number? # How long until those are asked again, from when that is seen
---@field retryAt number? # And when that is

---@class beat.discord.Covers
---@field http beat.HttpService
---@field known table<string, beat.discord.Lookup> # By artist and album
---@field count number
local Covers = {}
Covers.__index = Covers

local MOST = 300
-- How long until one that didn't answer is asked again, the longer the more often that was.
local AGAIN = { 15, 45, 120, 300 }
-- MusicBrainz wants to know who asks.
local AGENT = { ["User-Agent"] = "beat/1.0 ( https://github.com/beat-player/beat )" }

---@param http beat.HttpService
---@return beat.discord.Covers
function Covers.new(http) return setmetatable({ http = http, known = {}, count = 0 }, Covers) end

-- What isn't a letter either, and Lua takes for one.
local MARKS = { "’", "‘", "“", "”", "～", "〜", "！", "？", "・", "…", "–", "—", "‐", "‑", "　", "（", "）", "、", "。", "：" }

--- Two names that are written a little differently are the same: "Rio (2009 Remaster)" is Rio.
---@param name string
---@return string
local function plain(name)
	local bare = name:lower():gsub("%b()", ""):gsub("%b[]", ""):gsub("%s+%-%s+.*$", ""):gsub("&", "and")
	for _, mark in ipairs(MARKS) do bare = bare:gsub(mark, "") end
	bare = bare:gsub("[%p%s]+", "")
	return bare ~= "" and bare or name:lower()
end

--- The one an album is by, without who else is on it.
---@param artist string
---@return string
local function first(artist)
	local lower = artist:lower()
	local at = lower:find("%s+feat%.?%s") or lower:find("%s+ft%.?%s")
	return at ~= nil and at > 1 and artist:sub(1, at - 1) or artist
end

--- It is found less by the name of an edition than by that of the album.
---@param album string
---@return string
local function short(album)
	local bare = album:gsub("%s*%b()", ""):gsub("%s*%b[]", "")
	return bare ~= "" and bare or album
end

-- What catalogs write with the keys there are, and tags often don't.
local KEYS = { ["’"] = "'", ["‘"] = "'", ["‐"] = "-", ["‑"] = "-" } ---@type table<string, string>

--- Words as a catalog is asked for them.
---@param words string
---@return string
local function typed(words)
	for mark, key in pairs(KEYS) do words = words:gsub(mark, key) end
	return words
end

---@param words string
---@return string
local function encoded(words) return (words:gsub("[^%w%-_%.~]", |letter| -> ("%%%02X"):format(assert(letter:byte())))) end

---@param value unknown
---@return table<string, unknown>[]?
local function listOf(value) return type(value) == "table" and value --[[@as table<string, unknown>[] ]] or nil end

---@type beat.discord.Catalog[]
local CATALOGS = {
	-- Deezer
	{
		address = |artist, album| -> "https://api.deezer.com/search/album?limit=10&q=" .. encoded(artist .. " " .. album),
		read = function(said)
			local list = listOf(said.data)
			if list == nil then return nil end
			local releases = {} ---@type beat.discord.Release[]
			for at, entry in ipairs(list) do
				local by = entry.artist --[[@as table<string, unknown>?]]
				local cover = type(entry.cover_big) == "string" and entry.cover_big --[[@as string]] or ""
				-- Without a picture there is an address all the same, of nothing.
				releases[at] = { artist = by?.name, album = entry.title, address = cover ~= "" and not cover:find("/cover//", 1, true) and cover or nil }
			end
			return releases
		end
	},
	-- Apple Music, which answers about twenty times a minute
	{
		address = |artist, album| -> "https://itunes.apple.com/search?media=music&entity=album&limit=10&term=" .. encoded(artist .. " " .. album),
		read = function(said)
			local list = listOf(said.results)
			if list == nil then return nil end
			local releases = {} ---@type beat.discord.Release[]
			for at, entry in ipairs(list) do
				local cover = entry.artworkUrl100
				releases[at] = { artist = entry.artistName, album = entry.collectionName, address = type(cover) == "string" and (cover:gsub("/%d+x%d+bb%.", "/512x512bb.")) or nil }
			end
			return releases
		end
	},
	-- MusicBrainz, whose covers are in an archive of their own
	{
		address = function(artist, album)
			---@param words string
			local function quoted(words) return '"' .. words:gsub('[\\"]', "\\%0") .. '"' end
			return "https://musicbrainz.org/ws/2/release-group?fmt=json&limit=10&query=" .. encoded("releasegroup:" .. quoted(album) .. " AND artist:" .. quoted(artist))
		end,
		read = function(said)
			local list = listOf(said["release-groups"])
			if list == nil then return nil end
			local releases = {} ---@type beat.discord.Release[]
			for at, entry in ipairs(list) do
				local credits = listOf(entry["artist-credit"])
				local credit = credits ~= nil and credits[1] or nil
				releases[at] = { artist = credit?.name, album = entry.title, id = type(entry.id) == "string" and entry.id or nil }
			end
			return releases
		end
	}
}

---@param body string?
---@return table<string, unknown>?
local function decoded(body)
	local ok, said = pcall(|| -> json.decode(assert(body)):unpack())
	return ok and type(said) == "table" and said --[[@as table<string, unknown>]] or nil
end

--- The release that is this album, if there is one with a cover.
---@param releases beat.discord.Release[]
---@param artist string
---@param album string
---@return beat.discord.Release?
function Covers.pick(releases, artist, album)
	local wantedArtist, wantedAlbum = plain(first(artist)), plain(album)
	for _, release in ipairs(releases) do
		local by, name = release.artist, release.album
		if type(by) == "string" and type(name) == "string" and (release.address ~= nil or release.id ~= nil) and plain(name) == wantedAlbum then
			local theirs = plain(by)
			if theirs:find(wantedArtist, 1, true) or wantedArtist:find(theirs, 1, true) then return release end
		end
	end
	return nil
end

--- The front of a release in the archive of covers.
---@param body string?
---@return string?
local function frontOf(body)
	for _, image in ipairs(listOf(decoded(body)?.images) or {}) do
		local sizes = image.thumbnails --[[@as table<string, unknown>?]]
		local address = sizes ~= nil and (sizes["500"] or sizes.large) or nil
		if image.front == true and type(address) == "string" then return (address:gsub("^http:", "https:")) end
	end
	return nil
end

--- Asks the next catalog, or is done.
---@private
---@param lookup beat.discord.Lookup
---@param at number # Of those that are left
---@param artist string
---@param album string
function Covers:ask(lookup, at, artist, album)
	local index = lookup.left[at]
	local catalog = index ~= nil and CATALOGS[index] or nil
	if catalog == nil then
		lookup.isAsking = false
		if #lookup.left > 0 then
			lookup.tries += 1
			lookup.wait = assert(AGAIN[math.min(lookup.tries, #AGAIN)])
		end
		return
	end
	---@param address string?
	local function answered(address)
		if address ~= nil then
			lookup.address, lookup.left, lookup.isAsking = address, {}, false
			return
		end
		table.remove(lookup.left, at)
		self:ask(lookup, at, artist, album)
	end
	-- It stays in the list, and is asked again another time.
	local function silent() self:ask(lookup, at + 1, artist, album) end

	self.http:request({
		url = catalog.address(typed(first(artist)), typed(short(album))), headers = AGENT,
		onDone = function(response)
			local said = response.status == 200 and decoded(response.body) or nil
			local releases = said ~= nil and catalog.read(said) or nil
			if releases == nil then return silent() end
			local found = Covers.pick(releases, artist, album)
			if found == nil or found.id == nil then return answered(found?.address) end
			self.http:request({
				url = "https://coverartarchive.org/release-group/" .. found.id, headers = AGENT,
				onDone = function(cover)
					-- There is none when it says that it isn't there.
					if cover.status == 200 or cover.status == 404 then answered(frontOf(cover.body)) else silent() end
				end
			})
		end
	})
end

-- How often a catalog that was asked is looked at for its answer.
local ASKING = 0.25

--- The address of an album's cover, when it is known. It is looked for when it is asked for first, and again when a catalog
--- didn't answer.
---@param track beat.Track
---@param now number
---@return string? address
---@return number? at # When to ask for it again, if there may be something else then
function Covers:of(track, now)
	local artist = track.albumArtist ~= "" and track.albumArtist or track.artist
	if artist == "" or track.album == "" then return nil end
	local key = artist .. "\0" .. track.album
	local lookup = self.known[key]
	if lookup == nil then
		-- Rather all of them again than a list of those of a whole life.
		if self.count >= MOST then self.known, self.count = {}, 0 end
		lookup = { left = {}, isAsking = false, tries = 0, retryAt = now }
		for at in ipairs(CATALOGS) do lookup.left[at] = at end
		self.known[key], self.count = lookup, self.count + 1
	end
	if lookup.wait ~= nil then lookup.retryAt, lookup.wait = now + lookup.wait, nil end
	if not lookup.isAsking and lookup.retryAt ~= nil and now >= lookup.retryAt then
		lookup.isAsking, lookup.retryAt = true, nil
		self:ask(lookup, 1, artist, track.album)
		local wait = lookup.wait --[[@as number?]]
		if wait ~= nil then lookup.retryAt, lookup.wait = now + wait, nil end
	end
	if lookup.isAsking then return nil, now + ASKING end
	return lookup.address, lookup.retryAt
end

return Covers
