require("tests.support.sandbox")
local test = require("lde-test")
local sides = require("beat.app.services.appearance.sides")
local App = require("beat.app")

local function library(count)
	local tracks = {}
	for at = 1, count do tracks[at] = { id = at, albumId = 9 } end
	return { albumById = { [9] = { tracks = tracks } } }, tracks
end

test.it("the first half of an album is on side A and the rest on B", function()
	for count, last in pairs({ [1] = 1, [2] = 1, [9] = 5, [10] = 5 }) do
		local known, tracks = library(count)
		for at, track in ipairs(tracks) do
			local side, index, of = sides.of(known, track)
			test.equal(side, at > last and "B" or "A")
			test.equal(index, at)
			test.equal(of, count)
		end
	end
	test.equal((sides.of(nil, { id = 1, albumId = 1 })), "A")
end)

test.it("sorts by the album's artist, and one artist's albums as they came out", function()
	App:init({ scan = false })
	local service = App.services.library
	service:replace("/music")
	for _, album in ipairs({ { "B", "Zed", 1999 }, { "A", "Late", 2010 }, { "A", "Undated", 0 }, { "A", "Early", 1990 } }) do
		service:add({ format = "FLAC", sampleRate = 44100, channels = 2, duration = 9, hasPicture = false, tags = { title = "t", artist = "Guest", albumArtist = album[1], album = album[2], trackNumber = 1, year = album[3] } }, { path = "/music/" .. album[2] .. "/1.flac", dir = "/music/" .. album[2], name = "1.flac", ext = "flac", modifyTime = 1 })
	end
	service.current:finish()
	local names = {}
	for at, album in ipairs(service:sorted("albumArtist")) do names[at] = album.title end
	test.deepEqual(names, { "Early", "Late", "Undated", "Zed" })
end)
