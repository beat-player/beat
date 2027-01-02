-- A phone on its side: what can be pressed on every screen is on the screen, and clear of the camera.
require("tests.support.sandbox")
local test = require("lde-test")
local wonderland = require("wonderland")
local Library = require("beat.music.library")
local Queue = require("beat.app.services.playback.queue")
local metrics = require("beat.app.components.helpers.metrics")
local platform = require("beat.platform")
local App = require("beat.app")

local canRender = pcall(function()
	wonderland.headless.new(function() return wonderland.div() end, { width = 8, height = 8 }):close()
end)

local LEFT, RIGHT, BOTTOM = 44, 30, 20

test.skipIf(not canRender)("landscape: everything there is to press is on the screen, on every screen", function()
	local realScreen, realWindow = platform.screen, App.window
	platform.screen = function() return { density = 1, top = 0, bottom = BOTTOM, left = LEFT, right = RIGHT } end
	local ok, err = xpcall(function()
		for _, size in ipairs({ { 640, 360 }, { 740, 360 }, { 844, 390 }, { 932, 430 }, { 568, 320 } }) do
			App:init({ scan = false })
			local library = Library.new("/beat-fixtures")
			for at = 1, 24 do
				library:add(
					{ format = "flac", duration = 100, sampleRate = 44100, channels = 2, hasPicture = false, tags = { title = "Song " .. at, artist = "Artist " .. at % 5, album = "Album " .. at % 8, track = at } } --[[@as treble.audio.Inspect]],
					{ path = "/beat-fixtures/" .. at .. ".flac", dir = "/beat-fixtures/" .. at % 8, name = at .. ".flac", ext = "flac" }
				)
			end
			library:finish()
			App.services.collections.save = function() end
			App.services.settings.values.root = "/beat-fixtures"
			App.services.library.current = library
			App.services.scan.job = nil
			App.services.motion.clock.reduce = true
			local album = assert(library.albums[1])
			App.services.playback.player.queue = Queue.new(library.tracks, 1)
			local playlist = assert(App.services.collections.taxonomy:addPlaylist("Mine", false))
			App.navigator:go({ kind = "home" })
			local width, height = assert(size[1]), assert(size[2])
			local screen = wonderland.headless.new(function(window, assets) return App:view(window, assets) end, { width = width, height = height })
			App.layoutPlugin, App.uiPlugin, App.window = screen.plugins.layout, screen.plugins.ui, screen.window

			---@param name string
			local function check(name)
				screen:draw()
				screen:draw()
				App.keyNav.scanned = nil
				local found = assert(App.keyNav:scan())
				test.truthy(#found.targets > 0, name)
				for _, target in ipairs(found.targets) do
					local pane = target.pane
					local where = ("%s at %dx%d: %s is at %d,%d to %d,%d"):format(name, width, height, target.mark, target.left, target.top, target.right, target.bottom)
					if pane == nil or pane.max <= 0 then
						test.truthy(target.top >= -1 and target.bottom <= height + 1, where)
						test.truthy(target.left >= -1 and target.right <= width + 1, where)
					end
					-- A strip along a whole side is fine under the camera, what is in it isn't.
					if target.right - target.left < width / 2 then test.truthy(target.right > LEFT + 8 and target.left < width - RIGHT - 8, where) end
				end
			end

			test.truthy(metrics.landscape(App, width))
			for _, page in ipairs({
				{ kind = "home" }, { kind = "library" }, { kind = "playlists" }, { kind = "playlist", id = playlist.id }, { kind = "search" }, { kind = "settings" }, { kind = "settings", section = "appearance" },
				{ kind = "album", id = album.id }, { kind = "artist", id = album.artistId }, { kind = "folders" }, { kind = "settings", section = "plugins" }
			}) do
				App.navigator:go(page)
				check(page.kind)
				test.truthy(metrics.viewportHeight(App, width, height) > height * 0.6, "the page has most of the window")
			end
			for _, overlay in ipairs({
				{ overlay = "now_playing" }, { overlay = "equalizer" }, { overlay = "mobile_menu" }, { overlay = "playlist_dialog" }, { overlay = "tag_dialog" }, { overlay = "confirm_leave" }, { overlay = "accent_picker" },
				{ overlay = "metadata_editor", kind = "track", id = album.tracks[1].id }, { overlay = "tag_picker", id = album.tracks[1].id }, { overlay = "playlist_picker", kind = "track", id = album.tracks[1].id },
				{ overlay = "playlist_adder", id = playlist.id }, { overlay = "theme_font" }, { overlay = "artist_picture", id = 1 }, { overlay = "lyrics" }, { overlay = "menu", menu = "shuffle" }, { overlay = "menu", menu = "skip" }, { overlay = "sort_menu" }, { overlay = "keys" }
			}) do
				local name = overlay.overlay --[[@as string]]
				overlay.type = "open"
				App:act(overlay)
				if App:overlay(name) ~= nil then check(name) end
				if name == "now_playing" then
					for _, panel in ipairs({ "toggleQueue", "toggleMore", "toggleVolume" }) do
						App:act({ type = panel })
						check(panel)
						App:act({ type = "dismiss" })
					end
				end
				while #App.overlays > 0 do App:act({ type = "dismiss" }) end
			end
			screen:close()
			App.services.playback.player:close()
		end
	end, debug.traceback)
	platform.screen, App.window, App.layoutPlugin, App.uiPlugin = realScreen, realWindow, nil, nil
	if not ok then error(err, 0) end
end)

test.skipIf(not canRender)("landscape: a low window on a desktop is no phone when a skin says so, and upright nothing changes", function()
	App:init({ scan = false })
	local realWindow = App.window
	App.window = { width = 400, height = 800 } --[[@as wonderland.RenderWindow]]
	test.falsy(metrics.landscape(App, 400))
	test.truthy(metrics.mobile(App, 400))
	App.window = { width = 1200, height = 700 } --[[@as wonderland.RenderWindow]]
	test.falsy(metrics.landscape(App, 1200))
	test.falsy(metrics.mobile(App, 1200))
	App.window = { width = 800, height = 1280 } --[[@as wonderland.RenderWindow]]
	test.falsy(metrics.landscape(App, 800), "a tablet held upright is none either")
	App.window = { width = 1280, height = 800 } --[[@as wonderland.RenderWindow]]
	test.falsy(metrics.landscape(App, 1280))
	App.window = realWindow
	App.services.playback.player:close()
end)

test.it("landscape: what covers the screen is read again when a phone is turned, and upright it is as it was", function()
	local realScreen = platform.screen()
	local window = { width = 1080, height = 2340 }
	test.falsy(platform.followTurn(window, 1))
	test.equal(platform.screen(), realScreen)
	window.width, window.height = 2340, 1080
	platform.followTurn(window, 2)
	test.falsy(platform.isTurning(2.1))
	test.truthy(platform.isTurning(2.3), "the system may still have said what it was before")
	platform.followTurn(window, 2.3)
	test.falsy(platform.isTurning(9))
	window.width, window.height = 1080, 2340
	platform.followTurn(window, 3)
	test.equal(platform.screen(), realScreen)
	test.falsy(platform.isTurning(9))
end)
