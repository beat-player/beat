-- Where the cover of an album can be seen by everyone: Discord shows only pictures that are on the web, and the ones in the
-- library are on this computer. Apple's catalog has most of them and asks for no account.
local json = require("json")

---@class beat.discord.Covers
---@field http beat.HttpService
---@field known table<string, string|false> # By artist and album; false for none, or none yet
---@field count number
local Covers = {}
Covers.__index = Covers

local MOST = 300

---@param http beat.HttpService
---@return beat.discord.Covers
function Covers.new(http) return setmetatable({ http = http, known = {}, count = 0 }, Covers) end

--- Two names that are written a little differently are the same: "Rio (2009 Remaster)" is Rio.
---@param name string
---@return string
local function plain(name)
	local bare = name:lower():gsub("%b()", ""):gsub("%b[]", ""):gsub("%s+%-%s+.*$", ""):gsub("&", "and"):gsub("[%p%s]+", "")
	return bare ~= "" and bare or name:lower()
end

---@param body string?
---@param artist string
---@param album string
---@return string?
function Covers.pick(body, artist, album)
	local ok, said = pcall(|| -> json.decode(assert(body)):unpack())
	local list = ok and type(said) == "table" and (said --[[@as table<string, unknown>]]).results or nil
	if type(list) ~= "table" then return nil end
	local wantedArtist, wantedAlbum = plain(artist), plain(album)
	for _, entry in ipairs(list --[[@as table<string, unknown>[] ]]) do
		local by, name, address = entry.artistName, entry.collectionName, entry.artworkUrl100
		if type(by) == "string" and type(name) == "string" and type(address) == "string" and plain(name) == wantedAlbum then
			local theirs = plain(by)
			if theirs:find(wantedArtist, 1, true) or wantedArtist:find(theirs, 1, true) then return (address:gsub("/%d+x%d+bb%.", "/512x512bb.")) end
		end
	end
	return nil
end

--- The address of an album's cover, when it is known. The first time it is asked for, and `onFound` is told.
---@param track beat.Track
---@param onFound fun()
---@return string?
function Covers:of(track, onFound)
	local artist = track.albumArtist ~= "" and track.albumArtist or track.artist
	if artist == "" or track.album == "" then return nil end
	local key = artist .. "\0" .. track.album
	local known = self.known[key]
	if known ~= nil then return known or nil end
	-- Rather all of them again than a list of those of a whole life.
	if self.count >= MOST then self.known, self.count = {}, 0 end
	self.known[key], self.count = false, self.count + 1
	-- It finds less for the name of an edition than for that of the album.
	local album = track.album:gsub("%s*%b()", ""):gsub("%s*%b[]", "")
	local wanted = (artist .. " " .. (album ~= "" and album or track.album)):gsub("[^%w%-_%.~]", |letter| -> ("%%%02X"):format(assert(letter:byte())))
	self.http:request({
		url = "https://itunes.apple.com/search?media=music&entity=album&limit=10&term=" .. wanted,
		onDone = function(response)
			local found = response.status == 200 and Covers.pick(response.body, artist, track.album) or nil
			-- Without an answer it is asked for again another time.
			if response.status ~= 200 then self.known[key] = nil else self.known[key] = found or false end
			if found ~= nil then onFound() end
		end
	})
	return nil
end

return Covers
