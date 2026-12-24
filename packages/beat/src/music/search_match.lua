-- Search over a library: the folded text of every album, artist and track, the distinct words
-- that text holds, and the answer to the last query.
--
-- A query matches a text when every word of the query is found in it; a word is found exactly when
-- the text holds it anywhere, and with a typo when the text holds a library word within one edit
-- of it (two for a word of eight letters or more). A query word under four letters is only ever
-- found exactly: "ab" is within one edit of half the words in a library.
--
-- Typos are looked for once per query, not once per title: the library's distinct words are
-- compared with each query word, and what comes out near is a short list each title is then
-- searched for with plain `find`. The comparison runs in three ffi rows made when the file loads
-- and reads both words in place, so nothing is made per word compared.
local ffi = require("ffi")
local bit = require("bit")
local time = require("wonderland.time")
local searchFold = require("beat.music.search_fold")

local byte, find, min = string.byte, string.find, math.min
local band, bor, bnot, lshift = bit.band, bit.bor, bit.bnot, bit.lshift

-- Rows long enough for any word a query or a title is likely to hold; a longer word is only
-- compared exactly.
local MAX_WORD = 48
local rowA = ffi.new("int32_t[?]", MAX_WORD + 1)
local rowB = ffi.new("int32_t[?]", MAX_WORD + 1)
local rowC = ffi.new("int32_t[?]", MAX_WORD + 1)

--- What one search answered, kept so the same query asked again -- a frame of the search page --
--- is the same lists rather than another pass over the library.
---@class beat.SearchSweep
---@field needle string # The folded query this answers
---@field version number # The library version it was computed for
---@field albums beat.Album[]
---@field artists beat.Artist[]
---@field tracks beat.Track[]
---@field albumCandidates beat.Album[] # The matches in library order; a narrower query rescores only these
---@field artistCandidates beat.Artist[]
---@field trackCandidates beat.Track[]

--- The folded text is kept by record id rather than on the records: a track's is a string of a
--- hundred bytes and more, too much to keep on thousands of track tables for a search nobody may
--- type again, and dropping the index gives all of it back. A title, an artist and an album do not
--- change once the item is in the library, so the text cannot go stale.
---@class beat.SearchIndex
---@field albumTexts table<number, string> # Folded title and artist, by album id
---@field artistTexts table<number, string> # Folded name, by artist id
---@field trackTexts table<number, string> # Folded title, artist and album, by track id
---@field vocabulary string[] # Every distinct folded word the texts hold, for typos
---@field letterSets number[] # Each vocabulary word's letters a-z, as bits
---@field known table<string, boolean> # The words already in `vocabulary`
---@field foldVersion number? # The library version the fold cursors below walk
---@field nextAlbum number # The next album the fold checks
---@field nextArtist number
---@field nextTrack number
---@field sweep beat.SearchSweep? # The last search, answered again for the same query
---@field words string[] # The current query's words; kept from query to query and written over
---@field nearWords string[][] # For each query word, the vocabulary words near it
---@field nearCounts number[]
---@field wordCount number
local SearchIndex = {}
SearchIndex.__index = SearchIndex

---@return beat.SearchIndex
function SearchIndex.new()
	return setmetatable({
		albumTexts = {},
		artistTexts = {},
		trackTexts = {},
		vocabulary = {},
		letterSets = {},
		known = {},
		foldVersion = nil,
		nextAlbum = 1,
		nextArtist = 1,
		nextTrack = 1,
		sweep = nil,
		words = {},
		nearWords = {},
		nearCounts = {},
		wordCount = 0
	}, SearchIndex)
end

--- The letters a-z of a word, as bits.
---@param word string
---@return number
local function lettersOf(word)
	local letters = 0
	for at = 1, #word do
		local b = byte(word, at)
		if b >= 97 and b <= 122 then letters = bor(letters, lshift(1, b - 97)) end
	end
	return letters
end

--- Whether `a` is within `limit` edits of `b`: insertions, deletions, substitutions and swapped
--- neighbours. A row whose best cell is already past the limit ends the comparison.
---@param a string
---@param b string
---@param limit number
---@return boolean
local function near(a, b, limit)
	local aLength, bLength = #a, #b
	local before, previous, current = rowA, rowB, rowC
	for column = 0, bLength do previous[column] = column end
	for row = 1, aLength do
		local letter = byte(a, row)
		current[0] = row
		local best = row
		for column = 1, bLength do
			local other = byte(b, column)
			local substitution = previous[column - 1] + (letter == other and 0 or 1)
			local value = min(previous[column] + 1, current[column - 1] + 1, substitution)
			if row > 1 and column > 1 and letter == byte(b, column - 1) and byte(a, row - 1) == other then
				value = min(value, before[column - 2] + 1)
			end
			current[column] = value
			best = min(best, value)
		end
		if best > limit then return false end
		before, previous, current = previous, current, before
	end
	return previous[bLength] <= limit
end

--- Fills `list` with the vocabulary's words within `limit` edits of `word`, and says how many. A
--- typo changes at most one letter of the set a word holds, so a word missing more of the query
--- word's letters than the edits allowed is passed over before any comparison.
---@param word string
---@param limit number
---@param vocabulary string[]
---@param letterSets number[]
---@param list string[]
---@return number
local function collectNear(word, limit, vocabulary, letterSets, list)
	local count = 0
	local length = #word
	local letters = lettersOf(word)
	for at = 1, #vocabulary do
		local candidate = vocabulary[at]
		local size = #candidate
		if size >= length - limit and size <= length + limit and size <= MAX_WORD then
			local missing = band(letters, bnot(letterSets[at] or 0))
			local off = 0
			while missing ~= 0 and off <= limit do
				missing = band(missing, missing - 1)
				off = off + 1
			end
			if off <= limit and near(candidate, word, limit) then
				count = count + 1
				list[count] = candidate
			end
		end
	end
	return count
end

--- Folds one text into `texts` under `id` and adds the words the vocabulary has not seen yet. A
--- function of its own so the loops that walk the library stay flat: the fold's own scan is a
--- loop, and a trace that carries it inside the walk of every item is one the compiler leaves.
---@param index beat.SearchIndex
---@param texts table<number, string>
---@param id number
---@param value string
local function learn(index, texts, id, value)
	local text = searchFold.text(value)
	texts[id] = text
	local known, vocabulary, letterSets = index.known, index.vocabulary, index.letterSets
	local start, length = 1, #text
	while start <= length do
		local stop = find(text, " ", start, true) or (length + 1)
		local word = text:sub(start, stop - 1)
		if not known[word] then
			known[word] = true
			local at = #vocabulary + 1
			vocabulary[at] = word
			letterSets[at] = lettersOf(word)
		end
		start = stop + 1
	end
end

--- Folds what the index does not hold yet. Only the first walk of a library folds everything;
--- later ones find the texts already there. The walk runs in slices so a caller can build the
--- index ahead of the first query; a search that arrives before it finishes completes it on the
--- spot with `math.huge`. A changed library can shift items and append new ones, so a new library
--- version starts the walk again, which checks what is already folded cheaply.
---@param library beat.Library
---@param deadline number # Absolute time, as `wonderland.time.now` reads
---@return boolean done # False when the slice ran out and another call should continue
function SearchIndex:prepare(library, deadline)
	if self.foldVersion ~= library.version then
		self.foldVersion = library.version
		self.nextAlbum, self.nextArtist, self.nextTrack = 1, 1, 1
	end
	local sliced = deadline ~= math.huge

	local albums, albumTexts = library.albums, self.albumTexts
	for at = self.nextAlbum, #albums do
		local album = albums[at]
		if albumTexts[album.id] == nil then
			learn(self, albumTexts, album.id, album.title .. " " .. album.artist)
			if sliced and time.now() >= deadline then
				self.nextAlbum = at + 1
				return false
			end
		end
	end
	self.nextAlbum = #albums + 1

	local artists, artistTexts = library.artists, self.artistTexts
	for at = self.nextArtist, #artists do
		local artist = artists[at]
		if artistTexts[artist.id] == nil then
			learn(self, artistTexts, artist.id, artist.name)
			if sliced and time.now() >= deadline then
				self.nextArtist = at + 1
				return false
			end
		end
	end
	self.nextArtist = #artists + 1

	local tracks, trackTexts = library.tracks, self.trackTexts
	for at = self.nextTrack, #tracks do
		local track = tracks[at]
		if trackTexts[track.id] == nil then
			learn(self, trackTexts, track.id, track.title .. " " .. track.artist .. " " .. track.album)
			if sliced and time.now() >= deadline then
				self.nextTrack = at + 1
				return false
			end
		end
	end
	self.nextTrack = #tracks + 1
	return true
end

--- Cuts `needle` into the words `score` looks for, and finds the vocabulary words each may be a
--- typo of.
---@param index beat.SearchIndex
---@param needle string # Folded: words of single spaces, none at either end
local function prepareQuery(index, needle)
	local words, nearWords, nearCounts = index.words, index.nearWords, index.nearCounts
	local vocabulary, letterSets = index.vocabulary, index.letterSets
	local wordCount = 0
	local length = #needle
	local start = 1
	while start <= length do
		local stop = find(needle, " ", start, true) or (length + 1)
		local size = stop - start
		wordCount = wordCount + 1
		local word = needle:sub(start, stop - 1)
		words[wordCount] = word
		local list = nearWords[wordCount]
		if list == nil then
			list = {}
			nearWords[wordCount] = list
		end
		local limit = (size < 4 or size > MAX_WORD) and 0 or (size >= 8 and 2 or 1)
		nearCounts[wordCount] = limit == 0 and 0 or collectNear(word, limit, vocabulary, letterSets, list)
		start = stop + 1
	end
	index.wordCount = wordCount
end

--- 2 when the text holds every word of the prepared query as written, 1 when it holds them with
--- typos, 0 when it does not hold them.
---@param index beat.SearchIndex
---@param text string?
---@return number
local function score(index, text)
	local wordCount = index.wordCount
	if text == nil or wordCount == 0 then return 0 end
	local words, nearWords, nearCounts = index.words, index.nearWords, index.nearCounts
	local result = 2
	for at = 1, wordCount do
		if not find(text, words[at] or "", 1, true) then
			local list = nearWords[at]
			local count = nearCounts[at] or 0
			local found = false
			if list ~= nil then
				for candidate = 1, count do
					if find(text, list[candidate] or "", 1, true) then
						found = true
						break
					end
				end
			end
			if not found then return 0 end
			result = 1
		end
	end
	return result
end

--- The index of the last space in a folded text, or 0 when it is one word.
---@param text string
---@return number
local function lastSpace(text)
	for at = #text, 1, -1 do
		if byte(text, at) == 32 then return at end
	end
	return 0
end

--- Whether a query `needle` can only match what `previous` matched, so the last sweep's results
--- are the only candidates worth scoring. Every word is required, so adding a word after the
--- previous words keeps every match. Extending the last word while both the old and the new word
--- are under four letters is also sound: matching is exact substring only there, and a longer
--- substring appears in fewer texts. A word reaching four letters brings typo matches in, and a
--- shortened or middle-edited word can bring new matches in, so those scan the whole library.
---@param previous string
---@param needle string
---@return boolean
local function narrows(previous, needle)
	local previousLength = #previous
	if #needle > previousLength
		and byte(needle, previousLength + 1) == 32
		and needle:sub(1, previousLength) == previous then
		return true
	end
	local previousAt, needleAt = lastSpace(previous), lastSpace(needle)
	if previousAt ~= needleAt then return false end
	local last = needle:sub(needleAt + 1)
	if #last >= 4 then return false end
	local previousLast = previous:sub(previousAt + 1)
	if #last <= #previousLast or last:sub(1, #previousLast) ~= previousLast then return false end
	return previous:sub(1, previousAt) == needle:sub(1, needleAt)
end

--- The items of `list` the prepared query finds: those that hold every word as written first,
--- then those that hold them with typos, each in the list's own order. `matched` is the same
--- items in the list's own order, so a query that narrows can score only them and still produce
--- the order a full scan would.
---@generic T: { id: number } # An album, an artist or a track
---@param index beat.SearchIndex
---@param list T[]
---@param texts table<number, string> # The folded text of each item, by its id
---@return T[] matches
---@return T[] matched
local function found(index, list, texts)
	---@type T[], T[]?, T[]
	local exact, near, matched = {}, nil, {}
	for at = 1, #list do
		local item = list[at]
		local itemScore = score(index, texts[item.id])
		if itemScore == 2 then
			exact[#exact + 1] = item
			matched[#matched + 1] = item
		elseif itemScore == 1 then
			near = near or {}
			near[#near + 1] = item
			matched[#matched + 1] = item
		end
	end
	if near ~= nil then
		for at = 1, #near do exact[#exact + 1] = near[at] end
	end
	return exact, matched
end

--- Albums, artists and tracks of `library` whose text holds every word of the query; see
--- `Library:search`. The same query asked again of the same library version is the same lists,
--- and a query that narrows the last one scores only what the last one matched.
---@param library beat.Library
---@param query string
---@return beat.Album[] albums, beat.Artist[] artists, beat.Track[] tracks
function SearchIndex:search(library, query)
	local needle = searchFold.text(query)
	if needle == "" then return {}, {}, {} end

	local known = self.sweep
	local previous = nil
	if known ~= nil and known.version == library.version then
		if known.needle == needle then return known.albums, known.artists, known.tracks end
		if narrows(known.needle, needle) then previous = known end
	end

	self:prepare(library, math.huge)
	prepareQuery(self, needle)
	local albumTexts, artistTexts, trackTexts = self.albumTexts, self.artistTexts, self.trackTexts
	local albums, albumCandidates
	local artists, artistCandidates
	local tracks, trackCandidates
	if previous ~= nil then
		albums, albumCandidates = found(self, previous.albumCandidates, albumTexts)
		artists, artistCandidates = found(self, previous.artistCandidates, artistTexts)
		tracks, trackCandidates = found(self, previous.trackCandidates, trackTexts)
	else
		albums, albumCandidates = found(self, library.albums, albumTexts)
		artists, artistCandidates = found(self, library.artists, artistTexts)
		tracks, trackCandidates = found(self, library.tracks, trackTexts)
	end
	self.sweep = {
		needle = needle,
		version = library.version,
		albums = albums,
		albumCandidates = albumCandidates,
		artists = artists,
		artistCandidates = artistCandidates,
		tracks = tracks,
		trackCandidates = trackCandidates
	}
	return albums, artists, tracks
end

return SearchIndex
