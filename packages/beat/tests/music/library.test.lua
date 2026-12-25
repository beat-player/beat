-- A track and an album keep only the fields a page reads for every row; the rest are held in the
-- library's columns and read back as fields. These tests are about that promise: every documented
-- field still reads, a value written back is kept, and a record dropped from the library takes its
-- columns with it rather than leaving a string behind.
require("tests.support.sandbox")
local test = require("lde-test")
local Library = require("beat.music.library")
local names = require("beat.music.names")
local searchFold = require("beat.music.search_fold")

local ROOT = "/music"

---@class MusicTest.Info: treble.audio.Inspect
---@field format string
---@field duration number
---@field sampleRate number
---@field channels number
---@field hasPicture boolean
---@field fingerprint string
---@field tags treble.Tags

---@class MusicTest.Entry
---@field path string
---@field dir string
---@field name string
---@field ext string
---@field modifyTime number

---@param title string
---@param artist string
---@param track number
---@return MusicTest.Info info
---@return MusicTest.Entry entry
---@class TestInspect: treble.audio.Inspect
---@field tags treble.Tags

---@return TestInspect
---@return { path: string, dir: string, name: string, ext: string, modifyTime: number }
local function file(title, artist, track)
	local name = string.format("%02d - %s", track, title)
	return {
		format = "FLAC",
		duration = 200,
		sampleRate = 44100,
		channels = 2,
		hasPicture = true,
		fingerprint = "fingerprint-" .. title,
		tags = { title = title, artist = artist, album = "Night Drive", track = track, genre = "Ambient", date = "2021" }
	}, {
		path = ROOT .. "/Night Drive/" .. name .. ".flac",
		dir = ROOT .. "/Night Drive",
		name = name .. ".flac",
		ext = "flac",
		modifyTime = 1600000000
	}
end

---@param library beat.Library
---@param at number
local function addTrack(library, at)
	local info, entry = file("Song " .. at, "Mira Vale", at)
	return library:add(info, entry)
end

test.it("reads every documented track field back", function()
	local library = Library.new(ROOT)
	addTrack(library, 1)
	library:finish()

	local track = assert(library.tracks[1])
	test.equal(assert(track).title, "Song 1")
	test.equal(assert(track).artist, "Mira Vale")
	test.equal(assert(track).album, "Night Drive")
	test.equal(assert(track).albumArtist, "Mira Vale")
	test.equal(assert(track).albumId, assert(library.albums[1]).id)
	test.equal(assert(track).artistId, assert(library.artists[1]).id)
	test.equal(assert(track).number, 1)
	test.equal(assert(track).disc, 1)
	test.equal(assert(track).year, 2021)
	test.equal(assert(track).genre, "Ambient")
	test.equal(assert(track).duration, 200)
	test.equal(assert(track).format, "FLAC")
	test.equal(assert(track).sampleRate, 44100)
	test.equal(assert(track).channels, 2)
	test.equal(assert(track).hasPicture, true)
	test.equal(assert(track).modified, 1600000000)
	test.equal(assert(track).fingerprint, "fingerprint-Song 1")
	test.equal(assert(track).coverCache, nil)
end)

test.it("keeps a track to the fields its rows read, and answers the rest from a column", function()
	local library = Library.new(ROOT)
	addTrack(library, 1)
	library:finish()

	local own = 0
	for _ in pairs(assert(library.tracks[1])) do own += 1 end
	test.truthy(own <= 4, "a fifth field doubles what every track's table takes")
	test.truthy(assert(library.columns.fingerprint)[assert(library.tracks[1]).id], "the fingerprint is in a column")
end)

test.it("answers a track's numbers as they were given, whatever they are", function()
	local library = Library.new(ROOT)
	-- Enough tracks for the rows to be moved to a bigger block more than once.
	for at = 1, 700 do
		library:addCached({ path = ROOT .. "/a/" .. at .. ".flac", key = "k", title = "t" .. at, artist = "a", album = "b",
			albumArtist = "a", number = at, disc = at % 3, duration = at + 0.25, modified = 1.7e9 + at, sampleRate = 192000,
			channels = 2, hasPicture = at % 2 == 0, year = at % 5 == 0 and 1970 + at % 50 or nil })
	end
	library:finish()
	for at = 1, 700 do
		local track = assert(library.trackById[at])
		test.equal(track.number, at)
		test.equal(track.disc, at % 3)
		test.equal(track.duration, at + 0.25)
		test.equal(track.modified, 1.7e9 + at)
		test.equal(track.sampleRate, 192000)
		test.equal(track.hasPicture, at % 2 == 0)
		test.equal(track.year, at % 5 == 0 and 1970 + at % 50 or nil)
	end

	-- What a field has no room for is still what the tag said.
	local track = assert(library.trackById[7])
	for _, value in ipairs({ 1.5, 40000, -40000, 2 ^ 40, -32768 }) do
		track.number = value
		test.equal(track.number, value)
	end
	track.number = 3
	test.equal(track.number, 3)
	track.number = nil
	test.equal(track.number, nil)
end)

test.it("leaves a removed track what a queue still holding it reads", function()
	local library = Library.new(ROOT)
	addTrack(library, 1)
	addTrack(library, 2)
	library:finish()
	local track = assert(library.tracks[1])
	local file, albumId, duration, number = track.path, track.albumId, track.duration, track.number

	test.equal(library:removeTracks({ track.id }), true)
	test.equal(track.path, file)
	test.equal(track.albumId, albumId)
	test.equal(track.duration, duration)
	test.equal(track.number, number)
	test.equal(track.modified, nil, "what nothing reads after that is given back")
end)

test.it("computes an album's length and count from its tracks", function()
	local library = Library.new(ROOT)
	addTrack(library, 1)
	addTrack(library, 2)
	library:finish()

	local album = assert(library.albums[1])
	test.equal(assert(album).trackCount, 2)
	test.equal(assert(album).duration, 400)
	test.equal(assert(album).single, nil, "an album tag names an album, not a single")

	-- The values follow the track list they are read from, so a folder dropped from the library
	-- shortens the album it was part of without anything rebuilding a sum.
	library:removeUnder(ROOT .. "/Night Drive")
	local remained = library.albums[1]
	test.equal(remained == nil and 0 or remained.trackCount, 0)
end)

test.it("keeps a value written after the track was built", function()
	local library = Library.new(ROOT)
	addTrack(library, 1)
	library:finish()

	local album = assert(library.albums[1])
	assert(album).coverCache = "/tmp/cover.jpg"
	test.equal(album.coverCache, "/tmp/cover.jpg")

	local track = assert(library.tracks[1])
	assert(track).searchText = "song 1"
	test.equal(track.searchText, "song 1")
	test.equal(assert(library.columns.searchText)[assert(track).id], "song 1")
end)

test.it("gives back a removed track's columns", function()
	local library = Library.new(ROOT)
	addTrack(library, 1)
	addTrack(library, 2)
	library:finish()
	local id = assert(library.tracks[1]).id

	test.equal(library:removeUnder(ROOT), true)
	test.equal(assert(library.columns.fingerprint)[id], nil, "the removed track's column value is gone")
	test.equal(#library.tracks, 0)
end)

test.it("folds the search text once and gives it back when forgotten", function()
	local library = Library.new(ROOT)
	addTrack(library, 1)
	library:finish()

	local albums, _, tracks = library:search("night")
	test.equal(#albums, 1)
	test.equal(#tracks, 1)
	test.equal(assert(library.searchIndex).trackTexts[assert(library.tracks[1]).id], "song 1 mira vale night drive")

	library:forgetSearch()
	test.equal(library.searchIndex, nil, "a forgotten search keeps no folded text")
end)

---@param library beat.Library
---@param title string
---@param artist string
local function addNamed(library, title, artist)
	local info, entry = file(title, artist, #library.tracks + 1)
	info.tags.album = title .. " (Album)"
	entry.path = ROOT .. "/" .. artist .. "/" .. title .. ".flac"
	entry.dir = ROOT .. "/" .. artist
	entry.name = title .. ".flac"
	return library:add(info, entry)
end

---@param tracks beat.Track[]
---@return string[]
local function titles(tracks)
	---@type string[]
	local list = {}
	for at = 1, #tracks do local track = tracks[at]; list[at] = track.title end
	return list
end

---@param library beat.Library
---@param query string
---@return beat.Track[]
local function search(library, query)
	local _, _, tracks = library:search(query)
	return tracks
end

test.it("finds a name without its accents, in any case and word order", function()
	local library = Library.new(ROOT)
	addNamed(library, "Over The Moon", "The Marías")
	addNamed(library, "Halo", "Beyoncé")
	addNamed(library, "Don't Stop Me Now", "Queen")
	library:finish()

	test.deepEqual(titles(search(library, "marias")), { "Over The Moon" })
	test.deepEqual(titles(search(library, "the marias")), { "Over The Moon" })
	test.deepEqual(titles(search(library, "MARÍAS moon")), { "Over The Moon" })
	test.deepEqual(titles(search(library, "beyonce")), { "Halo" })
	test.deepEqual(titles(search(library, "dont stop")), { "Don't Stop Me Now" })
	test.equal(#select(2, library:search("marías")), 1, "the artist is found too")
end)

test.it("finds a word typed with a typo, after the ones typed right", function()
	local library = Library.new(ROOT)
	addNamed(library, "Creep", "Radiohead")
	addNamed(library, "Radiohaed", "Somebody Else")
	addNamed(library, "Abc", "Xyz")
	library:finish()

	test.deepEqual(titles(search(library, "radiohead")), { "Creep", "Radiohaed" }, "exact first, then the typo")
	test.deepEqual(titles(search(library, "radioheda")), { "Creep", "Radiohaed" })
	test.deepEqual(titles(search(library, "rdiohead")), { "Creep", "Radiohaed" })
	test.equal(#select(3, library:search("abd")), 0, "a short word is only found as typed")
	test.equal(#select(3, library:search("zzzzzzzz")), 0)
end)

test.it("builds the search index in slices and a search after it does not fold again", function()
	local library = Library.new(ROOT)
	for at = 1, 6 do addNamed(library, "Song " .. at, "Mira Vale") end
	library:finish()

	local slices = 0
	while not library:prepareSearch(0) do
		slices += 1
		assert(slices < 100, "the sliced index finishes")
	end
	test.truthy(slices > 1, "the index took more than one slice")
	for _, track in ipairs(library.tracks) do
		test.truthy(assert(library.searchIndex).trackTexts[track.id] ~= nil, "every track is folded")
	end

	local original = searchFold.text
	local folds = 0
	searchFold.text = function(value)
		folds += 1
		return original(value)
	end
	local albums, artists, tracks = library:search("mira")
	searchFold.text = original
	test.equal(folds, 1, "the query is folded and the library is not")
	test.equal(#albums, 6)
	test.equal(#artists, 1)
	test.equal(#tracks, 6)
end)

test.it("finishes the index on demand when a search arrives mid-slice", function()
	local whole, sliced = Library.new(ROOT), Library.new(ROOT)
	for at = 1, 6 do
		addNamed(whole, "Song " .. at, "Mira Vale")
		addNamed(sliced, "Song " .. at, "Mira Vale")
	end
	whole:finish()
	sliced:finish()

	test.equal(sliced:prepareSearch(0), false, "the first slice leaves work behind")
	local albums, artists, tracks = sliced:search("mira")
	local wholeAlbums, wholeArtists, wholeTracks = whole:search("mira")
	test.equal(#albums, #wholeAlbums)
	test.equal(#artists, #wholeArtists)
	test.deepEqual(titles(tracks), titles(wholeTracks))
end)

test.it("folds what a change to the library adds", function()
	local library = Library.new(ROOT)
	addNamed(library, "Quiet Night", "Mira Vale")
	library:finish()
	while not library:prepareSearch(0) do end

	addNamed(library, "Loud Day", "Mira Vale")
	test.deepEqual(titles(search(library, "loud")), { "Loud Day" })
	test.equal(library:removeUnder(ROOT .. "/Mira Vale"), true)
	test.equal(#search(library, "loud"), 0, "a removed track leaves the results")
end)

---@param library beat.Library
---@param query string
local function sameAsWholeSearch(library, query)
	local albums, artists, tracks = library:search(query)
	local sweep = library.sweep
	library.sweep = nil
	local wholeAlbums, wholeArtists, wholeTracks = library:search(query)
	test.equal(#albums, #wholeAlbums, "album count for " .. query)
	for at = 1, #wholeAlbums do
		test.equal(albums[at], wholeAlbums[at], "album " .. at .. " for " .. query)
	end
	test.equal(#artists, #wholeArtists, "artist count for " .. query)
	for at = 1, #wholeArtists do
		test.equal(artists[at], wholeArtists[at], "artist " .. at .. " for " .. query)
	end
	test.equal(#tracks, #wholeTracks, "track count for " .. query)
	for at = 1, #wholeTracks do
		test.equal(tracks[at], wholeTracks[at], "track " .. at .. " for " .. query)
	end
	library.sweep = sweep
end

---@param library beat.Library
---@param queries string[]
local function sameAsWholeSearchEach(library, queries)
	for at = 1, #queries do sameAsWholeSearch(library, assert(queries[at])) end
end

---@param text string
---@return string[]
local function prefixes(text)
	local list = {}
	for at = 1, #text do list[at] = text:sub(1, at) end
	return list
end

test.it("narrows a search to its previous results while words are added or a short word typed", function()
	local library = Library.new(ROOT)
	addNamed(library, "Night Drive", "Mira Vale")
	addNamed(library, "The Night", "Aster")
	addNamed(library, "Nigh Song", "Aster")
	addNamed(library, "The Nigt", "Aster")
	addNamed(library, "Moon Night", "Aster")
	addNamed(library, "Radiohead", "Somebody Else")
	library:finish()

	sameAsWholeSearchEach(library, prefixes("the night"))

	local shorter = {}
	for at = #"the night", 1, -1 do shorter[#shorter + 1] = ("the night"):sub(1, at) end
	sameAsWholeSearchEach(library, shorter)

	sameAsWholeSearchEach(library, prefixes("might"))
	sameAsWholeSearchEach(library, prefixes("raidohed"))

	sameAsWholeSearchEach(library, {
		"the night",
		"the m night",
		"the mo night",
		"the moon night"
	})
end)

--- Adds one track under its own album and artist, picked so that neither the album order nor the
--- track order inside an album is the order the files were added in -- and so that folding changes
--- the order too.
---@param library beat.Library
---@param at number
local function addShaped(library, at)
	local titles = { "Zulu", "Alpha", "Mike", "Bravo", "Yankee", "Charlie", "Delta", "Echo" }
	local artists = { "Zed", "Amy", "Zed", "Émile", "Aster", "Aster", "Amy", "Émile" }
	local albums = { "Same Album", "Alpha Album", "Same Album", "Bravo Album", "Same Album", "Alpha Album", "Bravo Album", "Émile Album" }
	local title, artist, album = assert(titles[at]), assert(artists[at]), assert(albums[at])
	local info, entry = file(title, artist, (at * 7) % 5 + 1)
	info.tags.album = album
	info.tags.albumArtist = artist
	entry.path = string.format("%s/%s/%s/%02d.flac", ROOT, artist, album, 9 - at)
	entry.dir = string.format("%s/%s/%s", ROOT, artist, album)
	entry.name = string.format("%02d.flac", 9 - at)
	return library:add(info, entry, "/covers/" .. album .. ".jpg")
end

--- What a closed library holds, by names and paths rather than record identity: two libraries
--- built from the same tracks hold different objects and ids.
---@param library beat.Library
---@return table
local function closedShape(library)
	local albums = {}
	for at, album in ipairs(library.albums) do
		local tracks = {}
		for index, track in ipairs(album.tracks) do tracks[index] = track.path end
		albums[at] = {
			key = album.key,
			tracks = tracks,
			coverTrack = album.coverTrack and album.coverTrack.path,
			coverPath = album.coverPath
		}
	end
	local artists = {}
	for at, artist in ipairs(library.artists) do
		local names = {}
		for index, album in ipairs(artist.albums) do names[index] = album.key end
		artists[at] = { name = artist.name, albums = names, tracks = #artist.tracks }
	end
	return { albums = albums, artists = artists }
end

test.it("sorts in slices to what one finish gives", function()
	local whole = Library.new(ROOT)
	local sliced = Library.new(ROOT)
	for at = 1, 8 do
		addShaped(whole, at)
		addShaped(sliced, at)
	end

	whole:finish()
	local slices = 0
	while not sliced:finishStep(0) do
		slices += 1
		assert(slices < 1000, "the sliced sort finishes")
	end

	test.truthy(slices > 1, "the sort took more than one slice")
	test.deepEqual(closedShape(sliced), closedShape(whole))
	test.truthy(sliced.ready)
	test.equal(sliced.finishing, nil, "nothing is left of the sort")
end)

test.it("drops a sliced sort a track arrives in the middle of, then closes it again", function()
	local library = Library.new(ROOT)
	for at = 1, 4 do addShaped(library, at) end
	test.equal(library:finishStep(0), false, "the sort ran out of its slice")

	addShaped(library, 5)
	test.equal(library.finishing, nil, "the partial sort is dropped rather than finished inside the add")
	test.equal(library.ready, false, "and the library is open again")
	test.equal(#library.tracks, 5, "the added track is in")
	library:finish()

	local last = nil
	for _, album in ipairs(library.albums) do
		local folded = names.fold(album.title)
		if last ~= nil then test.truthy(folded >= last, "the albums are in order") end
		last = folded
	end
	test.equal(library.finishing, nil)
end)

test.it("lets a library that is no longer held go once it is finished", function()
	local held = setmetatable({}, { __mode = "v" })
	;(function()
		local library = Library.new(ROOT)
		addTrack(library, 1)
		addTrack(library, 2)
		library:finish()
		held[1] = library
		held[2] = library.albums[1]
	end)()
	collectgarbage()
	collectgarbage()
	test.equal(held[1], nil, "the closing sort's maps must not keep the library alive")
	test.equal(held[2], nil, "nor its albums")
end)

test.it("holds a finished library's columns and indexes at their exact size", function()
	-- Just past a power of two, where a column grown one track at a time has twice the slots it uses.
	local count = 1100
	local library = Library.new(ROOT)
	for at = 1, count do addTrack(library, at) end
	library:finish()

	-- Columns of a value every track shares, so dropping them frees the slots alone.
	local shared = { "albumArtist", "genre", "format" }
	collectgarbage()
	collectgarbage()
	local before = collectgarbage("count")
	for _, key in ipairs(shared) do library.columns[key] = {} end
	library.tracks, library.trackById = {}, {}
	collectgarbage()
	collectgarbage()
	local perSlot = (before - collectgarbage("count")) * 1024 / ((#shared + 2) * count)
	-- Eight bytes a slot, with a little room; a list rounded up to 2,048 slots costs nearly 15.
	test.truthy(perSlot < 10, string.format("%.1f bytes a slot", perSlot))
end)
