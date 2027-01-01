-- Where the app is: the page showing, the pages back and forward of it, and the page the settings
-- file names for the next launch. Every way of moving between pages -- a click, back and forward, a
-- reset, a page whose album or playlist went away -- comes through here, so each takes the page it
-- leaves down and writes the new one down the same way.

--- Where a navigation goes: a page kind and what picks the one page of that kind. `Navigator:go`
--- turns it into a `beat.PageInstance`, which is what the page showing and the history hold.
---@alias beat.Route
--- | { kind: "home" }
--- | { kind: "opening" }
--- | { kind: "search" }
--- | { kind: "searchAll", category: "albums"|"artists"|"tracks" }
--- | { kind: "library" }
--- | { kind: "settings", section: string? }
--- | { kind: "folders" }
--- | { kind: "album", id: number }
--- | { kind: "artist", id: number }
--- | { kind: "playlists" }
--- | { kind: "playlist", id: number }
--- | beat.PageKey

---@class beat.Navigator
---@field app beat.App
---@field page beat.PageInstance
---@field history beat.PageInstance[]
---@field future beat.PageInstance[]
---@field persistedKey string? # The page key the settings file already names
local Navigator = {}
Navigator.__index = Navigator

--- Whether a value is a saved page: a table naming its kind, whose other fields the page's
--- `restore` reads as unknown.
---@param saved unknown
---@return saved is beat.SavedPageInput
local function isSavedPage(saved)
	return type(saved) == "table" and type(saved.kind) == "string"
end

--- The page the last launch was on, or the one a launch without it shows. The cache from the last
--- scan is read after the first frame, so a saved page naming an album or artist cannot be resolved
--- yet: until the library is in, the launch is on a page with nothing on it, and then on that one, or on
--- home if it is gone. Something else that was opened by then stays.
---@param app beat.App
---@return beat.Navigator
function Navigator.new(app)
	local self = setmetatable({ app = app, history = {}, future = {} }, Navigator)
	local values = app.services.settings.values
	local saved = values.root ~= nil and values.lastPage or nil
	local route = self:savedRoute(saved)
	local library = app.services.library
	local waits = route == nil and library:isLoading() and isSavedPage(saved) and app.registry:hasPage(saved.kind)
	self:restore(route or { kind = values.root == nil ? "folders" : waits ? "opening" : "home" }, route ~= nil)

	if waits then
		library.ahead:connect(function()
			local early = self.page.kind == "opening" and self:savedRoute(saved) or nil
			if early ~= nil then self:restore(early, true) end
		end)
		library.loaded:connect(function()
			if self.page.kind ~= "opening" then return end
			local later = self:savedRoute(saved)
			self:restore(later or { kind = "home" }, later ~= nil)
		end)
	end
	return self
end

--- Which page a route or a page is: two with the same key are the same page, and share where
--- they were scrolled to.
---@param page beat.PageKey
---@return string
function Navigator:keyOf(page)
	local surface = self.app.registry:page(page.kind)
	return surface.key ~= nil ? surface.key(page) : page.kind
end

--- The key of the page showing.
---@return string
function Navigator:key()
	return self:keyOf(self.page)
end

--- A page for a route, with the state its module starts it with.
---@param route beat.Route
---@return beat.PageInstance
function Navigator:pageFor(route)
	---@type beat.PageInstance
	local page = { kind = route.kind, state = {} }
	for field, value in pairs(route) do page[field] = value end
	local surface = self.app.registry:page(page.kind)
	page.state = surface.new ~= nil and surface.new(self.app, page) or {}
	return page
end

--- The route a saved page names, or nothing when its page is gone or no longer resolves.
---@param saved unknown
---@return beat.Route?
function Navigator:savedRoute(saved)
	if not isSavedPage(saved) then return nil end
	local registry = self.app.registry
	if not registry:hasPage(saved.kind) then return nil end
	local restore = registry:page(saved.kind).restore
	if restore == nil then return nil end
	return restore(self.app, saved)
end

--- Puts a page in place as where the launch already was, not a navigation, so nothing is written
--- back. Home goes under a restored page: the phone's back gesture leaves it for home rather than
--- asking whether to close the app.
---@param route beat.Route
---@param homeUnder boolean
function Navigator:restore(route, homeUnder)
	self.page = self:pageFor(route)
	self.history = {}
	if homeUnder and route.kind ~= "home" then self.history[1] = self:pageFor({ kind = "home" }) end
	self.persistedKey = self:keyOf(self.page)
end

--- Writes down the page showing, so the next launch opens it again. A phone can end the process at
--- any moment, so this is written on every navigation rather than on the way out. Going to the
--- page already showing is not a change, and costs no write.
function Navigator:persist()
	local key = self:key()
	if key == self.persistedKey then return end
	self.persistedKey = key
	local page = self.page
	local surface = self.app.registry:page(page.kind)
	local settings = self.app.services.settings
	settings.values.lastPage = surface.save ~= nil and surface.save(self.app, page) or { kind = page.kind }
	-- Not through `changed`: that waits for the hand to be still, and the process may not be
	-- alive by then.
	settings:save()
end

--- What a page change takes away: every overlay, whatever the page being left keeps only while it
--- is looked at, and the keyboard from a field unless it is being typed across the change.
---@param keepFocus boolean?
function Navigator:leave(keepFocus)
	local app = self.app
	app:closeOverlays(true)
	local page = self.page
	local surface = app.registry:page(page.kind)
	if surface.leave ~= nil then surface.leave(app, page) end
	if not keepFocus then app:focusField(nil) end
end

--- Shows a page that was just put in front, sliding in from `direction` when it has one.
---@param page beat.PageInstance
---@param direction number?
function Navigator:arrive(page, direction)
	local app = self.app
	self.page = page
	self:persist()
	-- A screen going away uncovers the page, which is movement enough.
	if direction ~= nil and not app:isScreenLeaving() then app.services.motion:slide(direction) end
	-- A ticker asleep for the idle interval would start the slide late.
	app:wake()
	app:refresh()
end

---@param route beat.Route
---@param keepFocus boolean? # Whether a field already being typed in keeps the keyboard across the page change
function Navigator:go(route, keepFocus)
	if self:keyOf(route) == self:key() then
		-- A click on the page already showing does not navigate, but a screen opened over it has
		-- to go -- the album link in the playing view points at the album already underneath it --
		-- and it must still not leave a transition from a moment ago frozen on its first frame.
		self.app:closeOverlays()
		local again = self.app.registry:page(route.kind).again
		if again ~= nil then again(self.app, self.page, route) end
		self.app:wake()
		return
	end

	self:leave(keepFocus)
	-- Nobody was on a page that was still to open.
	self.history[#self.history + 1] = self.page.kind == "opening" and self:pageFor({ kind = "home" }) or self.page
	self.future = {}
	self:arrive(self:pageFor(route), 1)
end

--- Goes to a page and forgets how the app got anywhere.
---@param route beat.Route
function Navigator:reset(route)
	self:leave()
	self.history, self.future = {}, {}
	self:arrive(self:pageFor(route), nil)
end

--- Puts a page in place of the one showing without leaving it: the first launch's welcome is the
--- folders page whatever was showing, and nothing was ever on screen to take down.
---@param route beat.Route
---@return beat.PageInstance
function Navigator:replace(route)
	self.page = self:pageFor(route)
	self:persist()
	return self.page
end

--- Back and forward bring a page back as it was left: its state comes with it.
---@param from beat.PageInstance[]
---@param to beat.PageInstance[]
---@param direction number
function Navigator:travel(from, to, direction)
	if #from == 0 then return end
	to[#to + 1] = self.page
	self:leave()
	self:arrive(assert(table.remove(from)), direction)
end

function Navigator:back()
	self:travel(self.history, self.future, -1)
end

function Navigator:forward()
	self:travel(self.future, self.history, 1)
end

---@param list beat.PageInstance[]
---@param kind string
---@param fromId number
---@param toId number
---@return boolean changed
local function renumber(list, kind, fromId, toId)
	local changed = false
	for _, page in ipairs(list) do
		if page.kind == kind and page.id == fromId then
			page.id = toId
			changed = true
		end
	end
	return changed
end

--- Moves every page of a kind from one id to another. A metadata write can move every track of an
--- album to a new album id, because albums are grouped by their name and album artist: a page
--- showing the old album, and every history entry that named it, follows the tracks to the album
--- they made rather than being left on an id the library no longer has.
---@param kind string
---@param fromId number
---@param toId number
function Navigator:follow(kind, fromId, toId)
	if fromId == toId then return end
	local page = self.page
	local changed = page.kind == kind and page.id == fromId
	if changed then page.id = toId end
	if renumber(self.history, kind, fromId, toId) then changed = true end
	if renumber(self.future, kind, fromId, toId) then changed = true end
	if changed then
		self:persist()
		self.app:refresh()
	end
end

---@param list beat.PageInstance[]
---@param kind string
---@param ids table<number, boolean>
local function without(list, kind, ids)
	for at = #list, 1, -1 do
		local page = list[at]
		if page.kind == kind and page.id ~= nil and ids[page.id] then table.remove(list, at) end
	end
end

--- Takes the pages of a kind whose ids went away out of the history. A page showing one of them
--- has nothing to draw and goes to `landing`: deleting the album being looked at lands on the
--- library, deleting the open playlist on playlists.
---@param kind string
---@param ids table<number, boolean>
---@param landing beat.Route
function Navigator:forget(kind, ids, landing)
	without(self.history, kind, ids)
	without(self.future, kind, ids)
	local page = self.page
	if page.kind == kind and page.id ~= nil and ids[page.id] then
		self:go(landing)
		without(self.history, kind, ids)
		without(self.future, kind, ids)
	end
end

return Navigator
