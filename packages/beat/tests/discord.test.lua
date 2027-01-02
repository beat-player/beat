-- Discord: what is said of a song, how it is said to the app that runs beside this one, and what of it is said at all.
require("tests.support.sandbox")
local test = require("lde-test")
local ffi = require("ffi")
local fs = require("fs")
local env = require("env")
local json = require("json")
local Covers = require("beat.app.services.discord.covers")
local Discord = require("beat.app.services.discord")
local presence = require("beat.app.services.discord.presence")

---@param more table?
---@return beat.Track
local function song(more)
	local made = { id = 7, title = "Rio", artist = "Duran Duran", albumArtist = "Duran Duran", album = "Rio (2009 Remaster)", year = 1982, duration = 337 }
	for key, value in pairs(more or {}) do made[key] = value end
	return made --[[@as beat.Track]]
end

---@param more table?
---@return beat.discord.Settings
local function settings(more)
	local made = {}
	for key, value in pairs(presence.DEFAULTS) do made[key] = value end
	for key, value in pairs(more or {}) do made[key] = value end
	return made --[[@as beat.discord.Settings]]
end

test.it("says a song as the settings have it", function()
	local shown = assert(presence.of(settings({ second = "by {artist} ({year})" }), song(), true, 1000, "https://a/b.jpg"))
	test.equal(shown.top, "Rio")
	test.equal(shown.second, "by Duran Duran (1982)")
	local activity = presence.activity(shown) --[[@as table<string, any>]]
	test.equal(activity.type, 2)
	test.equal(activity.status_display_type, 2)
	test.equal(activity.assets.large_image, "https://a/b.jpg")
	test.equal(activity.assets.large_text, "Rio (2009 Remaster)")
	test.equal(activity.timestamps.start, 1000000)
	test.equal(activity.timestamps["end"], 1337000)
	test.equal(activity.buttons, nil)
	test.equal(assert(presence.of(settings({ time = "elapsed" }), song(), true, 1000)).endsAt, nil)
	test.equal(presence.activity(assert(presence.of(settings({ time = "none", cover = "none" }), song(), true, 1000))).assets, nil)
end)

test.it("leaves out what isn't known, and says nothing that would be refused", function()
	local shown = assert(presence.of(settings({ top = "{title}", second = "by {artist}", coverText = "{nonsense}" }), song({ title = "7", artist = "" }), true, 0))
	test.equal(shown.second, nil, "a line about someone who isn't known")
	test.equal(#assert(shown.top), 4, "one letter is too few")
	test.equal(shown.coverText, "{nonsense}")
	test.equal(presence.activity(assert(presence.of(settings({ name = "second", second = "" }), song(), true, 0))).status_display_type, 0)
	local long = assert(assert(presence.of(settings(), song({ title = ("é"):rep(100) }), true, 0)).top)
	test.truthy(#long <= 128)
	test.equal(long:gsub("é", ""):gsub("…", ""), "", "no letter is cut in half")
end)

test.it("hides a pause or says so", function()
	test.equal(presence.of(settings(), song(), false, 0), nil)
	local shown = assert(presence.of(settings({ paused = "show" }), song(), false, 0))
	test.equal(shown.second, "Paused · Duran Duran")
	test.equal(shown.startedAt, nil)
end)

test.it("has a button only when it goes somewhere", function()
	local found = assert(assert(presence.of(settings({ button = "youtube" }), song({ title = "A&B" }), true, 0)).button)
	test.equal(found.url, "https://www.youtube.com/results?search_query=Duran%20Duran%20A%26B")
	test.equal(assert(presence.of(settings({ button = "own", buttonUrl = "javascript:x" }), song(), true, 0)).button, nil)
	test.equal(assert(assert(presence.of(settings({ button = "own", buttonUrl = "https://me.example", buttonLabel = "My page" }), song(), true, 0)).button).label, "My page")
end)

--- Catalogs that say what they are told to, by what is in the address.
---@param answers table<string, { status: number, body: unknown }>
local function catalogs(answers)
	local asked = {} ---@type string[]
	return Covers.new({ request = function(_, request)
		asked[#asked + 1] = request.url
		for part, answer in pairs(answers) do
			if request.url:find(part, 1, true) then return request.onDone({ status = answer.status, body = type(answer.body) == "string" and answer.body or json.encode(answer.body) }) end
		end
		request.onDone({ status = 0 })
	end } --[[@as beat.HttpService]]), asked
end
local NONE = { status = 200, body = { data = {}, results = {}, ["release-groups"] = {} } }

test.it("finds the cover of the album and not of another", function()
	local function pick(artist, album, by, name) return Covers.pick({ { artist = "Someone", album = album, address = "no" }, { artist = by, album = name, address = "yes" } }, artist, album)?.address end
	test.equal(pick("Duran Duran", "Rio (2009 Remaster)", "Duran Duran", "Rio (Collector's Edition)"), "yes")
	test.equal(pick("a-ha", "Hunting High and Low", "a-ha", "Hunting High & Low (Remastered)"), "yes")
	test.equal(pick("Kanye West feat. God", "Yeezus", "Kanye West", "Yeezus"), "yes")
	test.equal(pick("Ariabl’eyeS", "終劇のロマネスク", "Ariabl'eyeS", "終劇のロマネスク"), "yes")
	test.equal(pick("a‐ha", "Hunting High and Low", "a-ha", "Hunting High and Low"), "yes")
	test.equal(pick("Duran Duran", "Notorious", "Duran Duran", "Rio"), nil)
end)

test.it("asks one catalog after the other until one has it, and then no more", function()
	local covers, asked = catalogs({
		["api.deezer.com"] = NONE, ["itunes.apple.com"] = NONE,
		["musicbrainz.org"] = { status = 200, body = { ["release-groups"] = { { id = "abc", title = "Rio", ["artist-credit"] = { { name = "Duran Duran" } } } } } },
		["release-group/abc"] = { status = 200, body = { images = { { front = false, thumbnails = { ["500"] = "http://back" } }, { front = true, thumbnails = { ["500"] = "http://front" } } } } }
	})
	test.equal(covers:of(song(), 100), "https://front")
	test.equal(#asked, 4)
	test.truthy(asked[1]:find("q=Duran%20Duran%20Rio", 1, true) == #asked[1] - 20, "without the name of the edition")
	local address, at = covers:of(song(), 101)
	test.equal(address, "https://front")
	test.equal(at, nil)
	test.equal(#asked, 4)
end)

test.it("asks those again that didn't answer, and only those", function()
	local answers = { ["api.deezer.com"] = NONE, ["itunes.apple.com"] = { status = 429, body = "" }, ["musicbrainz.org"] = { status = 503, body = "" } }
	local covers, asked = catalogs(answers)
	local address, at = covers:of(song(), 100)
	test.equal(address, nil)
	test.equal(at, 115)
	test.equal(#asked, 3)
	covers:of(song(), 110)
	test.equal(#asked, 3, "not before its time")
	answers["itunes.apple.com"] = { status = 200, body = { results = { { artistName = "Duran Duran", collectionName = "Rio", artworkUrl100 = "https://b/100x100bb.jpg" } } } }
	test.equal(covers:of(song(), 115), "https://b/512x512bb.jpg")
	test.equal(#asked, 4)
	-- One nobody has is not asked for again. Deezer says it is busy in an answer like any other.
	local none, count = catalogs({ ["api.deezer.com"] = NONE, ["itunes.apple.com"] = NONE, ["musicbrainz.org"] = NONE })
	local _, never = none:of(song(), 100)
	test.equal(never, nil)
	none:of(song(), 9999)
	test.equal(#count, 3)
	local _, later = catalogs({ ["api.deezer.com"] = { status = 200, body = { error = { code = 4 } } }, ["itunes.apple.com"] = NONE, ["musicbrainz.org"] = NONE }):of(song(), 100)
	test.equal(later, 115)
end)

if ffi.os ~= "Windows" then
	ffi.cdef([[
		int beat_test_socket(int, int, int) __asm__("socket");
		int beat_test_bind(int, const void*, unsigned int) __asm__("bind");
		int beat_test_listen(int, int) __asm__("listen");
		int beat_test_accept(int, void*, void*) __asm__("accept");
		long beat_test_send(int, const void*, size_t, int) __asm__("send");
		long beat_test_recv(int, void*, size_t, int) __asm__("recv");
		int beat_test_wait(void*, unsigned long, int) __asm__("poll");
		int beat_test_close(int) __asm__("close");
	]])
	local C, buffer = ffi.C, ffi.new("uint8_t[65536]")

	--- Waits a moment for something to come in: one that never does is a failure rather than a run that never ends.
	---@param handle number
	local function wait(handle)
		local asked = ffi.new("int16_t[4]")
		ffi.cast("int*", asked)[0], asked[2] = handle, 1
		assert(C.beat_test_wait(asked, 1, 2000) == 1, "nothing came")
	end

	--- A Discord that listens where the real one would. It says only what it is told to.
	local function fake()
		-- An address has room for about a hundred letters, and a folder of temporary files on a Mac can be longer than that.
		local taken = os.tmpname()
		os.remove(taken)
		local folder = "/tmp/beat-discord-" .. assert(taken:match("[^/]+$"))
		fs.mkdirAll(folder)
		env.set("XDG_RUNTIME_DIR", folder)
		local at = folder .. "/discord-ipc-3"
		assert(#at <= 103, "too long for an address")
		local address = ffi.new("uint8_t[110]")
		if ffi.os == "OSX" then address[0], address[1] = #at + 3, 1 else ffi.cast("uint16_t*", address)[0] = 1 end
		ffi.copy(address + 2, at)
		local listener = C.beat_test_socket(1, 1, 0)
		assert(C.beat_test_bind(listener, address, #at + 3) == 0)
		assert(C.beat_test_listen(listener, 4) == 0)
		local own = { handle = nil } ---@type { handle: number? }
		return {
			accept = function() wait(listener) own.handle = C.beat_test_accept(listener, nil, nil) end,
			---@return number kind
			---@return table<string, any> said
			hear = function()
				wait(assert(own.handle))
				local count = assert(tonumber(C.beat_test_recv(assert(own.handle), buffer, 65536, 0)))
				local length = buffer[4] + buffer[5] * 256
				assert(count == length + 8, "one message at a time")
				return buffer[0], json.decode(ffi.string(buffer + 8, length)):unpack()
			end,
			---@param kind number
			---@param said table
			say = function(kind, said)
				local bytes = json.encode(said)
				local whole = string.char(kind, 0, 0, 0, #bytes % 256, math.floor(#bytes / 256), 0, 0) .. bytes
				-- In two pieces, as it may well come.
				C.beat_test_send(assert(own.handle), whole:sub(1, 5), 5, 0)
				C.beat_test_send(assert(own.handle), whole:sub(6), #whole - 5, 0)
			end,
			leave = function() C.beat_test_close(assert(own.handle)) end,
			close = function()
				C.beat_test_close(listener)
				fs.rmdir(folder)
			end
		}
	end

	---@param more table?
	local function service(more)
		local values = settings(more)
		local player = { at = 10, playing = true }
		function player:position() return self.at end
		function player:isPlaying() return self.playing end
		local playback = { player = player, track = song() }
		function playback:current() return self.track end
		local config = { revision = 0 }
		function config:plugin() return values end
		return Discord.new({ settings = config, playback = playback, http = { request = function() end } } --[[@as any]]), player, playback, config, values
	end

	test.it("tells a Discord that runs what plays, and only when that is something else", function()
		local discord = fake()
		local own, player, playback, config, values = service({ application = "123" })
		own:step(100)
		test.equal(own.status, "connecting")
		discord.accept()
		local kind, said = discord.hear()
		test.equal(kind, 0)
		test.equal(said.client_id, "123")
		discord.say(1, { cmd = "DISPATCH", evt = "READY", data = { user = { username = "david", global_name = "David" } } })
		local changed = own:step(100.1)
		test.truthy(changed)
		test.equal(own.person, "David")
		own:step(102)
		_, said = discord.hear()
		test.equal(said.cmd, "SET_ACTIVITY")
		test.equal(said.args.activity.details, "Rio")
		test.truthy(said.args.pid > 0)

		-- Playing on is nothing new. A pause is, and what was shown goes.
		local before = own.nonce
		for at = 103, 110 do own:step(at) end
		test.equal(own.nonce, before)
		player.playing = false
		own:step(111)
		own:step(112)
		_, said = discord.hear()
		test.equal(said.args.activity, nil)

		-- Many songs in a row are not told one by one, and never more than it takes.
		player.playing = true
		for at = 1, 40 do
			playback.track = song({ id = 100 + at, title = "Song " .. at })
			own:step(113 + at * 0.1)
		end
		test.equal(own.nonce, before + 1)
		for at = 1, 12 do
			values.top = "{title} " .. at
			config.revision = at
			own:step(120 + at)
			own:step(120.9 + at)
		end
		test.truthy(own.nonce - before <= 6)

		-- It is asked whether this is alive, and it is gone after that.
		discord.leave()
		own:step(200)
		own:step(201)
		test.equal(own.status, "waiting")
		own:close()
		discord.close()
	end)

	test.it("tells the cover once it is found, and once", function()
		local discord = fake()
		local own = service()
		local waiting ---@type function?
		own.covers.http = { request = function(_, request) waiting = request.onDone end } --[[@as any]]
		own:step(100)
		discord.accept()
		discord.hear()
		discord.say(1, { cmd = "DISPATCH", evt = "READY", data = {} })
		own:step(101)
		own:step(102)
		local _, said = discord.hear()
		test.equal(said.args.activity.assets.large_image, presence.LOGO)
		local _, busy = own:step(102.5)
		test.truthy(type(busy) == "number" and busy < 1, "it isn't asleep when the answer comes")
		assert(waiting)({ status = 200, body = json.encode({ data = { { title = "Rio", artist = { name = "Duran Duran" }, cover_big = "https://d/rio.jpg" } } }) })
		own:step(103)
		_, said = discord.hear()
		test.equal(said.args.activity.assets.large_image, "https://d/rio.jpg")
		local before = own.nonce
		for at = 104, 130 do own:step(at) end
		test.equal(own.nonce, before)
		own:close()
		discord.close()
	end)

	test.it("is connected to a Vesktop, which doesn't say who it is", function()
		local own = service()
		own:hear({ { evt = "READY", data = { user = { username = "arrpc", global_name = "arRPC" } } } }, 100)
		test.equal(own.status, "connected")
		test.equal(own.person, nil)
	end)

	test.it("says that an application isn't known, and tries another at once", function()
		local discord = fake()
		local own, _, _, _, values = service({ application = "1" })
		own:step(100)
		discord.accept()
		discord.hear()
		discord.say(2, { code = 4000, message = "Invalid Client ID" })
		own:step(101)
		test.equal(own.status, "refused")
		values.application = "2"
		own:step(102)
		own:step(130)
		test.equal(own.status, "connecting")
		values.application = "not a number"
		own:step(131)
		test.equal(own.application, "1588296043391615058", "what is no number is beat's own")
		own:close()
		discord.close()
	end)
end
