require("tests.support.sandbox")
local test = require("lde-test")
local Lastfm = require("beat.app.services.lastfm.client")

--- The options one queued request carries, as the client builds them.
---@class TestRequestOptions
---@field method string
---@field body string
---@field timeout number
---@field useragent string
---@field headers table<string, string>

--- One request the fake batch queued, and what the test answered it with.
---@class TestRequest
---@field url string
---@field opts TestRequestOptions
---@field result { ok: boolean?, status: number, body: string }?

---@class TestLastfmBatch
---@field order TestRequest[]
---@field requests TestRequest[]
local TestLastfmBatch = {}
TestLastfmBatch.__index = TestLastfmBatch

---@param self TestLastfmBatch
---@param url string
---@param opts TestRequestOptions
---@return number
function TestLastfmBatch:add(url, opts)
	local request = { url = url, opts = opts }
	self.order[#self.order + 1] = request
	self.requests[#self.requests + 1] = request

	return #self.order
end

---@param self TestLastfmBatch
---@return number
function TestLastfmBatch:pump() return 0 end

function TestLastfmBatch:close() end

---@return table curl, TestRequest[] requests
local function fakeCurl()
	---@type TestRequest[]
	local requests = {}

	local curl = {
		batch = function()
			return setmetatable({ order = {}, requests = requests }, TestLastfmBatch)
		end
	}

	return curl, requests
end

local function testSettings()
	---@type beat.Settings
	local settings = {
		root = nil,
		theme = "night",
		accent = "lime",
		volume = 0.8,
		isMuted = false,
		pauseForOtherAudio = true,
		batteryProfile = "balanced",
		sort = "title",
		view = "grid",
		sidebarWidth = 264,
		sidebarCollapsed = false,
		uiScale = 1,
		roundness = "soft",
		roundArtists = true, trackArtists = false, coverPlay = true, border = 2, glass = 0, glassPage = 60, glassTint = 100, autoBy = "time", autoLight = "day", autoDark = "night", autoFrom = 420, autoTo = 1140,
		reduceMotion = false,
		minimizeToTray = false,
		checkUpdates = true,
		lastfmSessionKey = "",
		lastfmUsername = "",
		lastfmEnabled = true,
		equalizerPreset = "flat",
		equalizerGains = { 0, 0, 0, 0, 0 },
		equalizerCustomPresets = {},
		equalizerPreamp = 0,
		disabledPlugins = {},
		pluginDefaultsVersion = 1,
		plugins = {}
	}
	return settings
end

---@param body string
---@param method string
local function calls(body, method)
	return body:find("method=" .. method, 1, true) ~= nil
end

---@param requests TestRequest[]
---@param method string
local function requestFor(requests, method)
	for at = #requests, 1, -1 do
		local request = requests[at]
		if request.result == nil and calls(request.opts.body, method) then return request end
	end
end

---@param settings beat.Settings
local function connectedSettings(settings)
	settings.lastfmSessionKey = "session-key"
	settings.lastfmUsername = "listener"
	settings.lastfmEnabled = true
end

--- A track complete enough for the client's now-playing call, which reads the fields a scan
--- would have filled.
---@param id number
---@param title string
---@param artist string
---@param album string
---@param duration number
---@param number number?
---@return beat.Track
local function trackFixture(id, title, artist, album, duration, number)
	return {
		id = id,
		path = "/music/" .. id .. ".flac",
		title = title,
		artist = artist,
		album = album,
		albumId = id,
		artistId = id,
		albumArtist = artist,
		disc = 1,
		number = number,
		duration = duration,
		format = "FLAC",
		sampleRate = 44100,
		channels = 2,
		hasPicture = false,
		modified = 0,
			}
end

test.it("authorizes a desktop session and keeps the returned key", function()
	local settings = testSettings()
	local now = 1000
	local curl, requests = fakeCurl()
	local opened
	local saved = 0
	local toasts = {}

	local client = Lastfm.new(settings, { onToast = function(_, tone) toasts[#toasts + 1] = tone end, onSave = function() saved = saved + 1 end }, { curl = curl, apiKey = "api-key", apiSecret = "api-secret", now = function() return now end, openBrowser = function(url)
		opened = url
		return true
	end })

	test.truthy(client:connect())
	local tokenRequest = requestFor(requests, "auth.getToken")
	test.truthy(tokenRequest ~= nil, "the token request was queued")
	test.truthy(tokenRequest.opts.body:find("api_key=api-key", 1, true) ~= nil)
	test.truthy(tokenRequest.opts.body:find("api_sig=", 1, true) ~= nil)

	tokenRequest.result = { ok = true, status = 200, body = '{"token":"request-token"}' }
	client:update(nil, false, {})

	test.equal(client.state, "waiting")
	test.equal(opened, "https://www.last.fm/api/auth/?api_key=api-key&token=request-token")

	now = 1002
	client:update(nil, false, {})
	local sessionRequest = requestFor(requests, "auth.getSession")
	test.truthy(sessionRequest ~= nil, "the session request was sent after the poll")

	sessionRequest.result = { ok = true, status = 200, body = '{"session":{"name":"listener","key":"session-key"}}' }
	client:update(nil, false, {})

	test.equal(client.state, "connected")
	test.equal(settings.lastfmSessionKey, "session-key")
	test.equal(settings.lastfmUsername, "listener")
	test.equal(saved, 1)
	test.equal(toasts[#toasts], "success")

	client:close()
end)

test.it("keeps waiting while Last.fm says the token is not authorized", function()
	local settings = testSettings()
	local now = 1000
	local curl, requests = fakeCurl()
	local client = Lastfm.new(settings, nil, { curl = curl, apiKey = "api-key", apiSecret = "api-secret", now = function() return now end, openBrowser = function() return true end })

	client:connect()
	local tokenRequest = requestFor(requests, "auth.getToken")
	if tokenRequest == nil then error("the token request was not queued") end
	tokenRequest.result = { ok = true, status = 200, body = '{"token":"request-token"}' }
	client:update(nil, false, {})

	now = 1002
	client:update(nil, false, {})
	local sessionRequest = requestFor(requests, "auth.getSession")
	if sessionRequest == nil then error("the session request was not queued") end
	sessionRequest.result = { ok = true, status = 200, body = '{"error":14,"message":"This token has not been authorized"}' }
	client:update(nil, false, {})

	test.equal(client.state, "waiting", "an unauthorized token is not a failure")
	test.equal(client.error, nil)

	now = 1005
	client:update(nil, false, {})
	test.truthy(requestFor(requests, "auth.getSession") ~= nil, "the poll continued")

	client:close()
end)

test.it("sends now playing and a scrobble once a track is heard", function()
	local settings = testSettings()
	connectedSettings(settings)

	local curl, requests = fakeCurl()
	local client = Lastfm.new(settings, nil, { curl = curl, apiKey = "api-key", apiSecret = "api-secret", now = function() return 1700000100 end })

	local track = trackFixture(4, "Jóga", "Björk", "Homogenic", 302, 2)
	---@type beat.Scrobble
	local scrobble = { trackId = 4, title = "Jóga", artist = "Björk", album = "Homogenic", albumArtist = "Björk", number = 2, duration = 302, startedAt = 1700000000 }

	client:update(track, true, { scrobble })

	local nowPlaying = requestFor(requests, "track.updateNowPlaying")
	test.truthy(nowPlaying ~= nil, "now playing was sent")
	test.truthy(nowPlaying.opts.body:find("artist=Bj%C3%B6rk", 1, true) ~= nil)
	test.truthy(nowPlaying.opts.body:find("track=J%C3%B3ga", 1, true) ~= nil)

	local scrobbleRequest = requestFor(requests, "track.scrobble")
	test.truthy(scrobbleRequest ~= nil, "the scrobble was sent")
	test.truthy(scrobbleRequest.opts.body:find("artist%5B0%5D=Bj%C3%B6rk", 1, true) ~= nil)
	test.truthy(scrobbleRequest.opts.body:find("timestamp%5B0%5D=1700000000", 1, true) ~= nil)

	scrobbleRequest.result = { ok = true, status = 200, body = '{"scrobbles":{"accepted":"1","ignored":"0"}}' }
	nowPlaying.result = { ok = true, status = 200, body = '{"nowplaying":{}}' }
	client:update(track, true, {})

	test.equal(#client.scrobbles, 0)
	test.equal(client.state, "connected")

	client:close()
end)

test.it("does not send when scrobbling is paused", function()
	local settings = testSettings()
	settings.lastfmSessionKey = "session-key"
	settings.lastfmUsername = "listener"
	settings.lastfmEnabled = false
	local curl, requests = fakeCurl()
	local client = Lastfm.new(settings, nil, { curl = curl, apiKey = "api-key", apiSecret = "api-secret", now = function() return 100 end })

	local track = trackFixture(1, "Title", "Artist", "Album", 100, nil)
	---@type beat.Scrobble
	local scrobble = { trackId = 1, title = "Title", artist = "Artist", album = "Album", albumArtist = "Artist", duration = 100, startedAt = 50 }

	client:update(track, true, { scrobble })

	test.equal(#requests, 0, "nothing is sent while paused")
	test.equal(#client.scrobbles, 0, "the play is discarded, not queued for later")

	client:close()
end)
