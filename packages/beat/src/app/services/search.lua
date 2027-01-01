-- The words in the bar and the tags narrowing them. The field belongs to the top bar, which sits
-- over every page, so typing anywhere goes to search rather than to the page underneath; and the
-- results are computed over the library, so a new library makes what was typed and picked for the
-- old one meaningless and clears both here.
local names = require("beat.music.names")
---
---@class beat.SearchCache
---@field query string
---@field filter string # The selected tags' ids, sorted and joined: any change to the selection is a miss
---@field match "all"|"any"
---@field version number # The library version the lists answer
---@field taxonomy beat.Taxonomy # The tags the filtered lists were narrowed with
---@field revision number # That taxonomy's revision, which every tag change bumps
---@field albums beat.Album[]
---@field artists beat.Artist[]
---@field tracks beat.Track[]

--- The messages this service answers, each with the handler that takes it.
---@class beat.SearchHandlers
---@field search fun(self: beat.SearchService, message: beat.SearchMessage)
---@field clearSearch fun(self: beat.SearchService, message: beat.ClearSearchMessage)
---@field openSearch fun(self: beat.SearchService, message: beat.OpenSearchMessage)
---@field toggleTagFilter fun(self: beat.SearchService, message: beat.ToggleTagFilterMessage)
---@field tagFilterMatch fun(self: beat.SearchService, message: beat.TagFilterMatchMessage)
---@field clearTagFilter fun(self: beat.SearchService, message: beat.ClearTagFilterMessage)

---@class beat.SearchService: beat.Service
---@field on beat.SearchHandlers?
---@field query string
---@field tagFilter table<number, boolean>
---@field match "all"|"any"
---@field cache beat.SearchCache?
---@field keeping boolean # Whether the search screen is open, so the index is kept
---@field focusKeeping boolean # Whether the search field alone was focused, which keeps it too
---@field app beat.App
---@field library beat.LibraryService
---@field collections beat.CollectionsService
---@field emit fun(message: beat.Message)
local Search = {}
Search.__index = Search
Search.needs = { "library", "collections", "emit", "app" }

-- How much of a frame one tick of the index built ahead of the search field may take. The first
-- query over a large library folds it in tens of milliseconds; a couple of milliseconds a tick
-- while the search screen sits open finishes the same work before a key is pressed.
local INDEX_BUDGET = 0.002

---@param deps { library: beat.LibraryService, collections: beat.CollectionsService, emit: fun(message: beat.Message), app: beat.App }
---@return beat.SearchService
function Search.new(deps)
	local self = setmetatable({
		query = "",
		tagFilter = {},
		match = "all",
		cache = nil,
		keeping = false,
		focusKeeping = false,
		app = deps.app,
		library = deps.library,
		collections = deps.collections,
		emit = deps.emit
	}, Search)

	-- A scan replaces the library with a different set of songs: what was typed and selected for
	-- the old one would keep showing nothing, so the field starts empty again.
	deps.library.replaced:connect(function()
		self.query = ""
		self.tagFilter = {}
		self.cache = nil
	end)
	-- The kept results are the library's answer for a query; a track added or a scan finished
	-- changes that answer, as does a tag that narrows it.
	deps.library.changed:connect(function() self.cache = nil end)
	deps.collections.changed:connect(function()
		self.cache = nil
		-- A deleted tag cannot filter anything, and leaving it selected would hide every track.
		local taxonomy = deps.collections.taxonomy
		for id in pairs(self.tagFilter) do
			if taxonomy.tagById[id] == nil then self.tagFilter[id] = nil end
		end
	end)

	return self
end

--- The query's albums, artists and tracks, narrowed by the selected tags. Everything the answer
--- depends on is part of the key -- the query, the selected tags, how they combine and the library
--- version -- so a frame that changes none of them reads the lists the last frame did instead of
--- walking the tracks again. The library's own answer is kept per query, so selecting a tag does
--- not search again, and any library or tag change drops the cache.
---@return beat.Album[] albums, beat.Artist[] artists, beat.Track[] tracks
function Search:results()
	local library = self.library.current
	if library == nil then return {}, {}, {} end

	local ids = self:filterIds()
	local filter = #ids == 0 ? "" : table.concat(ids, ",")
	local taxonomy = self.collections.taxonomy
	local cache = self.cache
	if cache ~= nil and cache.query == self.query and cache.filter == filter and cache.match == self.match and cache.version == library.version and cache.taxonomy == taxonomy and cache.revision == taxonomy.revision then
		return cache.albums, cache.artists, cache.tracks
	end

	local albums, artists, tracks = library:search(self.query)
	if #ids > 0 then
		local matchedTracks = {}
		for _, track in ipairs(tracks) do
			if taxonomy:matches(names.trackKey(track), ids, self.match) then
				matchedTracks[#matchedTracks + 1] = track
			end
		end

		local matchedAlbums = {}
		for _, album in ipairs(albums) do
			local keep = false
			for _, track in ipairs(album.tracks) do
				if taxonomy:matches(names.trackKey(track), ids, self.match) then
					keep = true
					break
				end
			end
			if keep then matchedAlbums[#matchedAlbums + 1] = album end
		end

		local matchedArtists = {}
		for _, artist in ipairs(artists) do
			local keep = false
			for _, track in ipairs(artist.tracks) do
				if taxonomy:matches(names.trackKey(track), ids, self.match) then
					keep = true
					break
				end
			end
			if keep then matchedArtists[#matchedArtists + 1] = artist end
		end

		albums, artists, tracks = matchedAlbums, matchedArtists, matchedTracks
	end

	self.cache = {
		query = self.query,
		filter = filter,
		match = self.match,
		version = library.version,
		taxonomy = taxonomy,
		revision = taxonomy.revision,
		albums = albums,
		artists = artists,
		tracks = tracks
	}
	return albums, artists, tracks
end

--- Tags selected on the search screen. Empty means no filtering.
---@return number[]
function Search:filterIds()
	local ids = {}
	for id, on in pairs(self.tagFilter) do
		if on then ids[#ids + 1] = id end
	end
	table.sort(ids)
	return ids
end

--- The search screen or its field is open: keep the folded text while it is, and have `step`
--- finish building it before the first query arrives. Emptying the query keeps it: the screen
--- stays open and the next query is usually typed a moment later.
function Search:keepIndex()
	self.keeping = true
	self.focusKeeping = false
end

--- Drops the folded text when the search screen is left. It is a few hundred kilobytes of strings
--- kept for a search nobody is looking at; the next visit builds it again ahead of the first key.
function Search:releaseIndex()
	self.keeping = false
	self.focusKeeping = false
	local library = self.library.current
	if library ~= nil then library:forgetSearch() end
end

--- The search page clears the field itself when Escape is pressed before it leaves.
function Search:clear()
	self.query = ""
end

--- Builds the search index a slice of a tick while the search screen or field is open. Once it is
--- complete `prepareSearch` is a walk of finished cursors and asks for no tick of its own, so an
--- open search screen with nothing left to fold does not keep the app awake.
---@param now number
---@return boolean? changed
---@return boolean? busy
function Search:step(now)
	if not self.keeping then
		-- The top bar's field sits over every page, so it can be focused with no search page open;
		-- typing there is about to become a search, so it asks for the index too. When it loses
		-- focus without a search page left behind it, the index goes with it.
		local layout = self.app.layoutPlugin
		local window = self.app.window
		local focused = layout ~= nil and layout.getFocusedId ~= nil and window ~= nil
			and layout:getFocusedId(window)
		if focused == "search" or focused == "pageSearch" then
			self.focusKeeping = true
		elseif self.focusKeeping then
			self.focusKeeping = false
			local library = self.library.current
			if library ~= nil then library:forgetSearch() end
			return nil
		end
	end
	if not self.keeping and not self.focusKeeping then return nil end
	local library = self.library.current
	if library == nil then return nil end
	if not library:prepareSearch(now + INDEX_BUDGET) then return false, true end
	return false
end

--- The bar and the tag chips on the search screen.
Search.on = {
	--- The field started this navigation. It keeps the keyboard and its caret, so the next
	--- character is typed after the first rather than put in front of it; navigating to the page
	--- already showing does nothing.
	---@param self beat.SearchService
	---@param message beat.SearchMessage
	search = function(self, message)
		self.query = message.value or ""
		self:keepIndex()
		self.emit({ type = "navigate", page = { kind = "search" }, keepFocus = true })
	end,
	---@param self beat.SearchService
	---@param message beat.ClearSearchMessage
	clearSearch = function(self, message) self:clear() end,
	---@param self beat.SearchService
	---@param message beat.OpenSearchMessage
	openSearch = function(self, message)
		local page = self.app.navigator.page
		local search = self.app.registry:page(page.kind).search
		if search ~= nil then
			self.app:closeOverlays()
			self.emit({ type = "focus", field = search.field, at = #search.value(self.app, page) })
			return
		end
		self:keepIndex()
		self.emit({ type = "navigate", page = { kind = "search" } })
		self.emit({ type = "focus", field = "search", at = #self.query })
	end,
	---@param self beat.SearchService
	---@param message beat.ToggleTagFilterMessage
	toggleTagFilter = function(self, message)
		if self.tagFilter[message.id] then
			self.tagFilter[message.id] = nil
		else
			self.tagFilter[message.id] = true
		end
	end,
	---@param self beat.SearchService
	---@param message beat.TagFilterMatchMessage
	tagFilterMatch = function(self, message) self.match = message.value == "any" ? "any" : "all" end,
	---@param self beat.SearchService
	---@param message beat.ClearTagFilterMessage
	clearTagFilter = function(self, message) self.tagFilter = {} end
}

return Search
