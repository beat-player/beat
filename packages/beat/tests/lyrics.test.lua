-- Lyrics: every way they are written, in which order they are looked for, that nobody is asked before they are to be seen, and a
-- widget of them wherever a skin has one.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local json = require("json")
local threading = require("threading")
local wonderland = require("wonderland")
local paths = require("beat.paths")
local beat = require("beat")
local Library = require("beat.music.library")
local Queue = require("beat.app.services.playback.queue")
local App = require("beat.app")
local lyricsText = require("beat.app.services.lyrics.text")
local embedded = require("beat.app.services.lyrics.embedded")
local sources = require("beat.app.services.lyrics.sources")
local widgets = require("beat.app.services.appearance.widgets")

local folder = os.tmpname() .. "-beat-lyrics"
os.remove(folder)
fs.mkdirAll(folder)
local realDirectory, realNow = paths.directory, wonderland.time.now
-- Another one for each test: what is still being written is not to be found by the next.
local round = 1
paths.directory = || -> folder .. "/config" .. round
local now = 1000
test.afterAll(function()
	paths.directory, wonderland.time.now = realDirectory, realNow
	fs.rmdir(folder)
end)
test.afterEach(function()
	if App.services ~= nil then App.services.playback.player:close() end
	wonderland.time.now = realNow
	App.layoutPlugin, App.renderPlugin = nil, nil
	round += 1
end)

test.it("reads lines, words, repeated times and plain text, and makes rests of their own", function()
	local made = lyricsText.parse("\239\187\191[ti:Song]\r\n[offset:+500]\r\n[00:12.00][00:40.5]Again\r\n[00:14.50]Once\r\n[00:16.00]\r\n[00:30.00]After the rest\r\n")
	test.truthy(made.isSynced)
	local said = {}
	for at, line in ipairs(made.lines) do said[at] = ("%.1f-%.1f %s"):format(line.at, line.ends, line.text) end
	-- The offset has all of them half a second sooner.
	test.equal(table.concat(said, "|"), "0.0-11.5 |11.5-14.0 Again|14.0-15.5 Once|15.5-29.5 |29.5-40.0 After the rest|40.0-48.0 Again")

	local words = lyricsText.parse("[00:01.00]<00:01.00>One <00:01.50>more <00:02.00>time<00:02.50>\n[00:03.00]Next")
	test.truthy(words.hasWords)
	local first = assert(words.lines[1])
	test.equal(first.text, "One more time")
	test.equal(first.ends, 2.5)
	test.equal(assert(first.words)[2].at, 1.5)
	test.equal(assert(first.words)[2].ends, 2)
	-- Written and read again they are the same.
	local again = lyricsText.parse(lyricsText.write(words.lines))
	test.equal(assert(again.lines[1].words)[3].ends, 2.5)
	test.equal(again.lines[2].text, "Next")

	local plain = lyricsText.parse("\n\nOne\n\n\nTwo\n\n")
	test.falsy(plain.isSynced)
	test.equal(#plain.lines, 3)
	test.equal(#lyricsText.parse("").lines, 0)
end)

test.it("reads the file of LRCLIB, and leaves one it doesn't understand", function()
	local file = "version: '1.0'\nmetadata:\n  title: X\n  language: en\nlines:\n- text: It's 'fine'\n  start_ms: 1000\n  end_ms: 2000\n  words:\n  - text: 'It''s '\n    start_ms: 1000\n  - text: \"'fine'\"\n    start_ms: 1400\n- text: \"Say \\\"hi\\\": \\u00e9\"\n  start_ms: 3000\n  end_ms: 4000\nplain: x\n"
	local lines = assert(lyricsText.readFile(file))
	test.equal(#lines, 2)
	test.equal(lines[1].text, "It's 'fine'")
	test.equal(assert(lines[1].words)[1].text, "It's ")
	test.equal(assert(lines[1].words)[2].ends, 2)
	test.equal(lines[2].text, 'Say "hi": é')
	test.equal(lyricsText.readFile("lines:\n- text: |\n    a"), nil)
	test.equal(lyricsText.readFile("\nlines:\n- text: |\n    a\n"), nil)
	test.equal(lyricsText.readFile("nothing"), nil)
end)

local function big(value, count)
	local made = ""
	for _ = 1, count do made, value = string.char(value % 256) .. made, math.floor(value / 256) end
	return made
end
local function little(value) return big(value, 4):reverse() end
local function safe(value) return string.char(math.floor(value / 2097152) % 128, math.floor(value / 16384) % 128, math.floor(value / 128) % 128, value % 128) end

test.it("finds the lyrics in the tags of each kind of file, and nothing in what is none", function()
	local function read(bytes)
		local file = folder .. "/song"
		assert(fs.write(file, bytes))
		return embedded.read(file)
	end
	local function comments(list)
		local made = little(3) .. "me!" .. little(#list)
		for _, one in ipairs(list) do made ..= little(#one) .. one end
		return made
	end
	local own = comments({ "TITLE=x", "LYRICS=only words", "SYNCEDLYRICS=[00:01.00]timed" })
	test.equal(read("fLaC" .. "\0" .. big(4, 3) .. "abcd" .. "\132" .. big(#own, 3) .. own), "[00:01.00]timed")
	-- On two pages of Ogg, as comments with a picture are.
	local long = "OpusTags" .. comments({ "LYRICS=" .. ("la "):rep(200) .. "end" })
	local function page(bytes, goesOn)
		local segments, left = "", #bytes
		while left >= 255 do segments, left = segments .. "\255", left - 255 end
		if not goesOn then segments ..= string.char(left) end
		return "OggS" .. ("\0"):rep(22) .. string.char(#segments) .. segments .. bytes
	end
	test.truthy(assert(read(page("OpusHead") .. page(long:sub(1, 510), true) .. page(long:sub(511)))):find("la end$"))
	local function id3(version, name, frame)
		local size = version == 4 and safe(#frame) or big(#frame, 4)
		local all = name .. size .. "\0\0" .. frame
		return "ID3" .. string.char(version) .. "\0\0" .. safe(#all) .. all .. "audio"
	end
	test.equal(read(id3(4, "USLT", "\3eng\0Hé")), "Hé")
	test.equal(read(id3(3, "USLT", "\0eng\0H\233")), "Hé")
	test.equal(read(id3(3, "USLT", "\1eng\255\254\0\0\255\254H\0\233\0")), "Hé")
	test.equal(read(id3(4, "SYLT", "\3eng\2\1\0" .. "Hel\0" .. big(1000, 4) .. "lo\0" .. big(1500, 4) .. "\nYou\0" .. big(3000, 4))), "[00:01.000]<00:01.000>Hel<00:01.500>lo\n[00:03.000]<00:03.000>You")
	local function atom(name, bytes) return big(#bytes + 8, 4) .. name .. bytes end
	local lyr = atom("\169lyr", atom("data", big(1, 4) .. big(0, 4) .. "In a box"))
	test.equal(read(atom("ftyp", "M4A ") .. atom("moov", atom("free", "xx") .. atom("udta", atom("meta", big(0, 4) .. atom("ilst", lyr))))), "In a box")
	for _, bytes in ipairs({ "", "fLaC", "ID3", "ID3\4\0\0\0\0\127\127", "OggS", "fLaC\4\255\255\255", "nothing at all", atom("ftyp", "M4A ") .. "\0\0\0\1moov" }) do test.equal(read(bytes), nil) end
	test.equal(embedded.read(folder .. "/none"), nil)
end)

test.it("keeps the order and the switches of the sources, and has new ones at the end", function()
	test.equal(sources.write(sources.read(nil)), "files,lrclib,netease,-ovh")
	test.equal(sources.write(sources.read("netease,-lrclib,unknown,netease")), "netease,-lrclib,files,-ovh")
end)

---@param answers table<string, fun(url: string): beat.HttpResponse> # By a part of the address
---@return string[] asked
local function start(answers)
	wonderland.time.now = || -> now
	App:init({ scan = false })
	local library = Library.new(folder)
	for at = 1, 2 do
		library:add({ format = "FLAC", sampleRate = 44100, channels = 2, duration = 200, hasPicture = false, tags = { title = "Song " .. at, artist = "Somebody", album = "Album", albumArtist = "Somebody", track = at } },
			{ path = folder .. "/" .. at .. ".flac", dir = folder, name = at .. ".flac", ext = "flac" }, nil)
	end
	library:finish()
	App.services.library.current, App.services.scan.job = library, nil
	App.services.settings.values.root = folder
	App.services.playback.player.queue = Queue.new(library.tracks, 1)
	local asked = {}
	App.services.http.request = function(_, request)
		asked[#asked + 1] = request.url
		for part, answer in pairs(answers) do
			if request.url:find(part, 1, true) then request.onDone(answer(request.url)) return { cancel = function() end } end
		end
		request.onDone({ status = 0, error = "no network" })
		return { cancel = function() end }
	end
	return asked
end

---@return beat.LyricsEntry
local function settle()
	local service = assert(App.services.lyrics)
	local entry = assert(service:current())
	local deadline = realNow() + 10
	while entry.state == "looking" and realNow() < deadline do
		App.services.files:step(now)
		service:step(now)
		threading.sleep(2)
	end
	test.truthy(entry.state ~= "looking")
	return entry
end

local function record(fields)
	local made = { trackName = "Song 1", artistName = "Somebody", duration = 200 }
	for key, value in pairs(fields) do made[key] = value end
	return made
end
---@param value unknown
local function says(value) return || -> { status = 200, body = json.encode(value) } end
local MISSING = || -> { status = 404, body = "{}" }

test.it("asks nobody until they are to be seen, and then once for each song", function()
	local asked = start({ ["lrclib.net/api/get"] = says(record({ syncedLyrics = "[00:01.00]Line" })) })
	for _ = 1, 5 do App:tick(now, { width = 1200, height = 700, shouldRedraw = false } --[[@as wonderland.RenderWindow]]) end
	test.equal(#asked, 0)
	local entry = settle()
	test.equal(entry.source, "lrclib")
	test.equal(#asked, 1)
	test.truthy(asked[1]:find("track_name=Song%201&artist_name=Somebody&album_name=Album&duration=200", 1, true))
	App.services.playback.player:close()
	-- Another start has them from its own file.
	local files = App.services.files
	local deadline = realNow() + 5
	while fs.readdir(paths.file("lyrics")) == nil and realNow() < deadline do files:step(now) threading.sleep(2) end
	asked = start({})
	test.equal(settle().state, "found")
	test.equal(#asked, 0)
end)

test.it("takes what has times over what has none, and only the same recording", function()
	start({
		["lrclib.net/api/get"] = MISSING,
		["lrclib.net/api/search"] = says({ record({ duration = 260, syncedLyrics = "[00:01.00]A longer one" }), record({ trackName = "Song 11", syncedLyrics = "[00:01.00]Another" }), record({ plainLyrics = "Only words" }) }),
		["163.com/api/search"] = says({ result = { songs = { { id = 5, name = "Song 1 (Live)", duration = 260000, artists = { { name = "Somebody" } } }, { id = 7, name = "Song 1", duration = 201000, artists = { { name = "Somebody" } } } } } }),
		["163.com/api/song/lyric?id=7"] = says({ lrc = { lyric = "[00:00.000] 作词 : Somebody\n[00:02.00]Sung" } })
	})
	local entry = settle()
	test.equal(entry.source, "netease")
	local lines = assert(entry.lyrics).lines
	test.equal(lines[#lines].text, "Sung")
	test.equal(#lines, 1, "who wrote it is not sung")

	-- These are wrong: the next is asked, and after the last all of them are again.
	App:act({ type = "lyrics:another", custom = true })
	entry = settle()
	test.equal(entry.source, "lrclib")
	test.falsy(assert(entry.lyrics).isSynced)
	App:act({ type = "lyrics:another", custom = true })
	test.equal(settle().source, "netease")
end)

test.it("a file beside the song is first, and what is off isn't asked", function()
	assert(fs.write(folder .. "/1.lrc", "[00:03.00]Mine"))
	local asked = start({})
	test.equal(settle().source, "files")
	test.equal(#asked, 0)
	App:act({ type = "pluginSetting", plugin = "lyrics", key = "sources", value = "-files,-lrclib,netease,-ovh" })
	local entry = settle()
	fs.delete(folder .. "/1.lrc")
	test.equal(entry.state, "offline")
	test.equal(#asked, 1)
	test.truthy(asked[1]:find("163.com", 1, true))
	-- It is asked again after a while, and not before.
	assert(App.services.lyrics):current()
	test.equal(#asked, 1)
	now += 60
	assert(App.services.lyrics):current()
	test.equal(#asked, 2)
end)

test.it("they are moved in time, and a song without words says so", function()
	start({ ["lrclib.net/api/get"] = says(record({ instrumental = true })), ["163.com"] = says({ result = {} }) })
	test.equal(settle().state, "instrumental")
	App.services.playback.player.queue.position = 2
	local service = assert(App.services.lyrics)
	App.services.http.request = function(_, request) request.onDone({ status = 200, body = json.encode(record({ trackName = "Song 2", syncedLyrics = "[00:10.00]Line" })) }) return { cancel = function() end } end
	local entry = settle()
	App.services.playback.player.position = || -> 9
	test.equal(service.lineAt(assert(entry.lyrics).lines, service:position(entry)), 1)
	for _ = 1, 4 do App:act({ type = "lyrics:shift", custom = true, by = -0.25 }) end
	test.equal(entry.offset, -1)
	test.equal(service.lineAt(assert(entry.lyrics).lines, service:position(entry)), 2)
	App.services.playback.player.position = nil
end)

local canRender = pcall(function() wonderland.headless.new(function() return wonderland.div() end, { width = 8, height = 8 }):close() end)

test.skipIf(not canRender)("a skin has them anywhere, a press on a line goes there, and the whole window has them", function()
	local said = {}
	for at = 1, 40 do said[at] = ("[00:%02d.00]Line %d"):format(at, at) end
	local asked = start({ ["lrclib.net/api/get"] = says(record({ syncedLyrics = table.concat(said, "\n") })) })
	fs.mkdirAll(paths.file("themes"))
	fs.write(paths.file("themes/sing.json"), '{ "name": "Sing", "asideLayout": { "isAlways": true, "top": [{ "widget": "lyrics", "height": 300 }] }, "playerBar": { "left": ["controls"], "center": [{ "widget": "lyrics", "width": 300, "height": 24, "size": 14 }] } }')
	App.services.appearance:readFiles()
	local screen = wonderland.headless.new(function(window, assets)
		App.window, App.assets = window, assets
		return require("beat.app.shell").view(App, window)
	end, { width = 1200, height = 720, onMessage = function(message) App:act(message) end })
	App.uiPlugin, App.layoutPlugin, App.renderPlugin, App.window = screen.plugins.ui, screen.plugins.layout, screen.plugins.render, screen.window
	App.services.motion.clock.reduce = true
	local player, sought = App.services.playback.player, nil
	player.position = || -> 10.5
	player.seek = function(_, seconds) sought = seconds end
	screen:draw()
	test.equal(#asked, 0)
	App:act({ type = "theme", name = "file:sing" })
	test.equal(App.services.appearance.file?.problem, nil)
	screen:draw()
	settle()
	for _ = 1, 3 do screen:draw() end
	local top = App.services.appearance.theme:px(0)
	-- The one that is sung is at 0.42 of the height: one under it is a later one.
	local x = 1200 - 60
	for _, y in ipairs({ top + 200, top + 60 }) do
		sought = nil
		screen:event({ name = "mouseMove", window = screen.window, x = x, y = y })
		screen:click(x, y)
		test.truthy(sought ~= nil, "a line was pressed")
		test.truthy(y > 126 and sought > 10 or y <= 126 and sought < 11, tostring(sought))
	end
	-- It is drawn again when the next line is sung, and not before.
	player.isPlaying = || -> true
	local service = assert(App.services.lyrics)
	service.nextAt = nil
	screen:draw()
	local _, wait, repaint = service:step(now)
	test.truthy(math.abs((tonumber(wait) or 0) - 0.5) < 0.01 and not repaint, tostring(wait))
	_, _, repaint = service:step(now + 0.51)
	test.truthy(repaint)
	player.isPlaying = nil
	App:act({ type = "open", overlay = "lyrics" })
	for _ = 1, 3 do screen:draw() end
	test.truthy(App:overlay("lyrics"))
	App:act({ type = "escape" })
	test.falsy(App:overlay("lyrics"))
	player.position, player.seek = nil, nil
	screen:close()
end)

test.it("a plugin has widgets of its own, which are gone with it and can't take the app along", function()
	local drawn = 0
	local function plugin(draw)
		return beat.plugin({ name = "sky", version = "1.0.0", setup = function(handle)
			handle.widget("sky:moon", { label = "Moon", icon = "star", height = 40, fields = { size = { 8, 200 }, phase = { new = true, full = true } }, draw = draw })
		end })
	end
	App:init({ scan = false, plugins = { plugin(function() drawn += 1 return wonderland.div() end) } })
	local problems = {}
	local function parse(text)
		problems = {}
		return widgets.parse(json.decode(text):unpack(), |problem| -> table.insert(problems, problem), "playerBar")
	end
	local layout = assert(parse('{ "left": [{ "widget": "sky:moon", "size": 900, "phase": "full" }] }'))
	test.equal(#problems, 0)
	test.equal(assert(assert(layout.left)[1]).size, 200)
	test.truthy(widgets.write(layout):find('"phase": "full"', 1, true), "and is written again")
	parse('{ "left": [{ "widget": "sky:moon", "phase": "half" }] }')
	test.equal(#problems, 1)
	local context = {} --[[@as beat.ui.Context]]
	assert(widgets.definitionOf("sky:moon")).draw(App, context, {} --[[@as beat.BarPlace]], "a")
	test.equal(drawn, 1)
	App.services.playback.player:close()

	App:init({ scan = false, plugins = { plugin(function() error("no moon") end) } })
	test.equal(assert(widgets.definitionOf("sky:moon")).draw(App, context, {} --[[@as beat.BarPlace]], "a"), nil)
	test.equal(App.registry:hasPlugin("sky"), false)
	App.services.playback.player:close()
	App:init({ scan = false })
	parse('{ "left": ["sky:moon"] }')
	test.equal(#problems, 1)
end)
