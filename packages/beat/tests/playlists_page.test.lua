-- The playlists page is built again on every frame it scrolls. Its tiles are kept and reused while
-- nothing they show moves, so such a frame makes neither the tiles nor the lists and props around
-- them again.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local element = require("wonderland.element")
local paths = require("beat.paths")
local App = require("beat.app")
local Library = require("beat.music.library")
local Smart = require("beat.app.services.collections.smart")
local playlistsPage = require("beat.app.pages.playlists")

local configDirectory = os.tmpname() .. "-beat-playlists-page"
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
	for albumAt = 1, 3 do
		local artist = "Artist " .. albumAt
		local dir = "/beat-fixtures/" .. artist .. "/Album " .. albumAt
		for trackAt = 1, 3 do
			library:add(
				{
					format = "FLAC",
					sampleRate = 44100,
					channels = 2,
					duration = 180,
					hasPicture = false,
					tags = { title = "Track " .. trackAt, artist = artist, album = "Album " .. albumAt, albumArtist = artist, track = trackAt }
				},
				{ path = dir .. "/" .. trackAt .. ".flac", dir = dir, name = trackAt .. ".flac", ext = "flac" },
				nil
			)
		end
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

test.it("a frame with nothing new reuses the tiles and still shows every playlist", function()
	App:init({ scan = false })
	App.services.library.current = fixture()
	App.navigator.page = App.navigator:pageFor({ kind = "playlists" })
	local window = { width = 1080, height = 2400 } --[[@as wonderland.RenderWindow]]

	-- Warm enough frames that the compiler has finished with the page: what it records counts too.
	for _ = 1, 60 do
		element.beginFrame()
		playlistsPage.view(App, App.navigator.page --[[@as beat.PageInstance<beat.PlaylistsState>]], window)
	end

	element.beginFrame()
	collectgarbage()
	-- A trace compiled meanwhile is kept on the same heap and would be counted as garbage.
	local compiling = jit.status()
	jit.off()
	collectgarbage("stop")
	local before = collectgarbage("count")
	local root = playlistsPage.view(App, App.navigator.page --[[@as beat.PageInstance<beat.PlaylistsState>]], window)
	local allocated = collectgarbage("count") - before
	collectgarbage("restart")
	if compiling then jit.on() end
	test.truthy(allocated < 4, "a frame with nothing new allocated " .. allocated .. " KiB")
	for _, playlist in ipairs(Smart.all()) do
		test.truthy(hasText(root, playlist.name), "the reused page still shows " .. playlist.name)
	end
	test.truthy(hasText(root, "New playlist"))
end)
