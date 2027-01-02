-- The now-playing screen is built again every second a track plays, for its clock. Its buttons,
-- glyphs and rows are handed their props and children without lists made for the build, so such a
-- build is the screen's elements and little else.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local element = require("wonderland.element")
local paths = require("beat.paths")
local App = require("beat.app")
local Library = require("beat.music.library")
local nowPlaying = require("beat.app.overlays.now_playing")

local configDirectory = os.tmpname() .. "-beat-now-playing-view"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local realDirectory = paths.directory
paths.directory = function() return configDirectory end

test.afterAll(function()
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
	paths.directory = realDirectory
	fs.rmdir(configDirectory)
end)

local function fixture()
	local library = Library.new("/beat-fixtures")
	for trackAt = 1, 3 do
		local dir = "/beat-fixtures/Artist/Album"
		library:add(
			{
				format = "FLAC",
				sampleRate = 44100,
				channels = 2,
				duration = 180,
				hasPicture = false,
				tags = { title = "Track " .. trackAt, artist = "Artist", album = "Album", albumArtist = "Artist", track = trackAt }
			},
			{ path = dir .. "/" .. trackAt .. ".flac", dir = dir, name = trackAt .. ".flac", ext = "flac" },
			nil
		)
	end
	library:finish()
	return library
end

--- Whether a text with this value is somewhere under `root`, walked with a stack.
---@param root wonderland.Element
---@param value string
---@return boolean
local function hasText(root, value)
	local stack, top = { root }, 1
	while top > 0 do
		local node = stack[top]
		top = top - 1
		if element.textOf(node) == value then return true end
		local child = node.childFirst
		while child ~= 0 do
			top = top + 1
			stack[top] = element.at(child)
			child = element.at(child).nextSibling
		end
	end
	return false
end

test.it("a build of the screen makes its elements and not lists of them", function()
	App:init({ scan = false })
	local library = fixture()
	App.services.library.current = library
	App.services.playback.player:playTracks(assert(library.albums[1]).tracks, 1)
	App:open("now_playing")
	local overlay = assert(App:overlay("now_playing"))
	local window = { width = 1080, height = 2400 } --[[@as wonderland.RenderWindow]]

	-- Warm enough builds that the compiler has finished with the screen: what it records counts too.
	for _ = 1, 60 do
		element.beginFrame()
		nowPlaying.view(App, overlay, window)
	end

	-- A trace compiled meanwhile is kept on the same heap and would be counted as garbage.
	local compiling = jit.status()
	jit.off()
	-- Now and then something which is kept grows during a build. What each build makes is in the least of a few.
	local allocated, root = math.huge, nil ---@type number, wonderland.Element?
	for _ = 1, 8 do
		element.beginFrame()
		collectgarbage()
		collectgarbage("stop")
		local before = collectgarbage("count")
		root = nowPlaying.view(App, overlay, window)
		allocated = math.min(allocated, collectgarbage("count") - before)
		collectgarbage("restart")
	end
	if compiling then jit.on() end
	test.truthy(allocated < 3.5, "a build allocated " .. allocated .. " KiB")
	test.truthy(hasText(assert(root), "Track 1"), "the screen shows the track")
	test.truthy(hasText(assert(root), "Album"), "and its album")
end)
