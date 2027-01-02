-- Editing tags from the dialog: only the fields changed are written, the file gets them, and the
-- track takes its new place in the library and in the queue without a rescan.
require("tests.support.sandbox")
local test = require("lde-test")

local fs = require("fs")
local path = require("path")
local audio = require("treble.audio")
local paths = require("beat.paths")
local Library = require("beat.music.library")
local Queue = require("beat.app.services.playback.queue")
local App = require("beat.app")
local element = require("wonderland.element")
local style = require("wonderland.style")
local ui = require("beat-ui")

local here = assert(debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])"))

---@param value beat.OverlayInstance
---@return value is beat.OverlayInstance<beat.MetadataEditorState>
local function isMetadataOverlay(value)
	return value.name == "metadata_editor"
end
local configDirectory = os.tmpname() .. "-beat-metadata"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)
local realDirectory = paths.directory
paths.directory = || -> configDirectory

test.afterAll(function()
	paths.directory = realDirectory
	fs.rmdir(configDirectory)
end)

test.afterEach(function()
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
end)

---@return string folder, string file
local function copyFixture()
	local folder = os.tmpname() .. "-beat-metadata-music"
	os.remove(folder)
	fs.mkdirAll(folder)
	local source = assert(io.open(here .. "fixtures/tagged.opus", "rb"))
	local data = source:read("*a")
	source:close()
	local file = folder .. "/song.opus"
	local out = assert(io.open(file, "wb"))
	out:write(data)
	out:close()
	return folder, file
end

test.it("writes the changed fields and updates the library and the queue", function()
	App:init({ scan = false })
	local folder, file = copyFixture()
	local before = assert(audio.tags(file))

	local library = Library.new(folder)
	library:add(assert(audio.inspect(file)), { path = file, dir = folder, name = "song.opus", ext = "opus" }, nil)
	library:finish()
	App.services.library.current = library
	local old = assert(library.tracks[1])
	-- A removed track's column values go with it, so the fingerprint is read now.
	local fingerprint = old.fingerprint
	local queue = Queue.new({ old }, 1)
	App.services.playback.player.queue = queue

	App:act({ type = "open", overlay = "metadata_editor", kind = "track", id = old.id })
	App:act({ type = "metadataDraft", field = "title", value = "Edited Title" })
	App:act({ type = "metadataDraft", field = "genre", value = "" })
	App:act({ type = "metadataSave" })

	local window = { width = 1200, height = 720, shouldRedraw = false }
	local deadline = os.clock() + 10
	while App.services.metadata.task ~= nil and os.clock() < deadline do App:tick(10, window) end
	test.equal(App.services.metadata.task, nil, "the write finished")

	local tags = assert(audio.tags(file))
	test.equal(tags.title, "Edited Title")
	test.equal(tags.genre, nil, "an emptied field is removed")
	test.equal(tags.artist, before.artist, "a field left alone is kept")
	test.equal(tags.album, before.album)

	test.equal(#library.tracks, 1, "the track was replaced, not added again")
	local track = assert(library.tracks[1])
	test.equal(assert(track).title, "Edited Title")
	test.equal(assert(track).fingerprint, fingerprint, "the audio is untouched")
	test.equal(queue.tracks[1], track, "the queue holds the new track")

	fs.rmdir(folder)
end)

test.it("refuses a track number that is not a number", function()
	App:init({ scan = false })
	local folder, file = copyFixture()
	local library = Library.new(folder)
	library:add(assert(audio.inspect(file)), { path = file, dir = folder, name = "song.opus", ext = "opus" }, nil)
	library:finish()
	App.services.library.current = library

	App:act({ type = "open", overlay = "metadata_editor", kind = "track", id = assert(library.tracks[1]).id })
	App:act({ type = "metadataDraft", field = "track", value = "two" })
	App:act({ type = "metadataSave" })
	test.equal(App.services.metadata.task, nil, "nothing is written")
	test.truthy(App:overlay("metadata_editor") ~= nil, "the dialog stays open")
	fs.rmdir(folder)
end)

---@param parent wonderland.Element
---@param at number
local function childAt(parent, at)
	local child = element.at(parent.childFirst)
	for _ = 2, at do child = element.at(child.nextSibling) end
	return child
end

--- The field rows of an open editor, as the view builds them: the dialog's panel holds the heading
--- first, then the cover and a column of one row per field. The element arena is a frame, so this is asked once per frame.
---@param overlay beat.OverlayInstance<beat.MetadataEditorState>
---@return wonderland.Element[], beat.Theme
local function fieldRows(overlay)
	local editor = require("beat.app.overlays.metadata_editor")
	element.beginFrame()
	local root = editor.view(App, overlay, { width = 1200, height = 720 })
	local column = childAt(childAt(root, 1), 3)
	local rows = {}
	for at = 1, #overlay.state.fields do rows[at] = childAt(column, at) end
	return rows, App.services.appearance.theme
end

--- The glyph string a field row's icon column draws.
---@param row wonderland.Element
local function glyphOf(row)
	local iconColumn = childAt(row, 1)
	return element.textOf(childAt(childAt(iconColumn, 1), 1))
end

--- The icon component falls back to the GitHub mark for a name the face does not have; a glyph
--- equal to this one is a misspelling rather than an icon.
---@param theme beat.Theme
local function fallbackGlyph(theme)
	local ctx = App:ui({ width = 1200, height = 720 })
	return element.textOf(
		childAt(ui.icon(ctx, { name = "github", size = theme:px(16), colour = theme:color("muted") }), 1)
	)
end

test.it("each track field leads with a glyph in one fixed column", function()
	App:init({ scan = false })
	local folder, file = copyFixture()
	local library = Library.new(folder)
	library:add(assert(audio.inspect(file)), { path = file, dir = folder, name = "song.opus", ext = "opus" }, nil)
	library:finish()
	App.services.library.current = library
	App:act({ type = "open", overlay = "metadata_editor", kind = "track", id = assert(library.tracks[1]).id })

	local overlay = assert(App:overlay("metadata_editor"))
	assert(isMetadataOverlay(overlay), "the open overlay is the metadata editor")
	local rows, theme = fieldRows(overlay)
	---@type table<string, string>
	local glyphs = {}
	local fieldWidth = nil
	local fallback = fallbackGlyph(theme)
	for at, field in ipairs(overlay.state.fields) do
		local row = assert(rows[at])
		local iconColumn = childAt(row, 1)
		local icon = childAt(iconColumn, 1)

		local glyph = assert(glyphOf(row), "a glyph on " .. field.key)
		test.truthy(#glyph > 0, field.key .. " has a glyph")
		test.truthy(glyph ~= fallback, field.key .. " names a glyph the face has")
		glyphs[field.key] = glyph

		local box = style.at(iconColumn.baseStyle)
		test.equal(box.widthUnit, style.ABS, field.key .. " icon is a fixed square")
		test.equal(box.wantWidth, theme:px(16), field.key .. " icon is the menu's size")
		test.equal(box.heightUnit, style.ABS)
		test.equal(box.wantHeight, theme:px(16))

		local label = style.at(childAt(row, 2).baseStyle)
		test.equal(label.wantWidth, theme:px(104), "the label column is the same on every row")

		local inputWidth = style.at(childAt(row, 3).baseStyle).wantWidth
		if fieldWidth == nil then
			fieldWidth = inputWidth
		else
			test.equal(inputWidth, fieldWidth, "the input starts at the same place on every row")
		end

		-- The glyph box itself is the icon the component drew, not an empty square.
		test.equal(style.at(icon.baseStyle).wantWidth, theme:px(16), field.key .. " glyph fills its square")
	end

	test.equal(glyphs.track, glyphs.disc, "the two numbers share the list mark")
	test.truthy(glyphs.title ~= glyphs.artist, "each field has its own mark")
	test.truthy(glyphs.artist ~= glyphs.album)
	test.truthy(glyphs.album ~= glyphs.albumArtist)
	test.truthy(glyphs.date ~= glyphs.genre)

	fs.rmdir(folder)
end)

test.it("advertises cover writing to plugins", function()
	test.equal(require("beat").features.coverWrite, true)
end)

---@param path string
---@return string
local function writePng(path, r, g, b)
	local image = require("image")
	local picture = image.new(4, 4, 4)
	picture:fill(r, g, b, 255)
	local bytes = assert(picture:encode("png"))
	picture:close()
	assert(fs.write(path, bytes))
	return bytes
end

---@param covers beat.CoversService
---@return boolean
local function settleCovers(covers)
	local threading = require("threading")
	local time = require("wonderland.time")
	local deadline = time.now() + 10
	while time.now() < deadline do
		local _, busy = covers:step(0)
		if not busy then return true end
		threading.sleep(1)
	end
	return false
end

test.it("writes a cover and refreshes the album's cover in the covers service", function()
	local ffi = require("ffi")
	local artwork = require("beat.music.artwork")
	App:init({ scan = false })
	local folder, file = copyFixture()
	local library = Library.new(folder)
	local info = assert(audio.inspect(file))
	local stat = assert(fs.stat(file))
	local oldCache = assert(artwork.cacheCover({ path = file, hasPicture = true, modified = stat.modifyTime }, artwork.CACHE_SIZE, folder))
	library:add(info, { path = file, dir = folder, name = "song.opus", ext = "opus", modifyTime = stat.modifyTime }, nil, oldCache)
	library:finish()
	App.services.library.current = library
	local album = assert(library.albums[1])
	local albumId = album.id
	local track = assert(album.tracks[1])

	local uploads = {}
	local assets = {
		upload = function(_, decoded)
			local pixels = ffi.cast("uint8_t*", decoded.pixels)
			uploads[#uploads + 1] = { pixels[0], pixels[1], pixels[2], pixels[3] }
			return { width = decoded.width, height = decoded.height, texture = 0 }
		end,
		release = function() end
	}
	local covers = App.services.covers
	covers:use(assets --[[@as wonderland.Assets]] )
	covers:beginFrame()
	covers:request(album, 16)
	test.truthy(settleCovers(covers), "the old cover decoded")
	test.truthy(covers.entries[albumId] ~= nil, "the covers service holds the old texture")

	local coverPath = folder .. "/new-cover.png"
	local png = writePng(coverPath, 220, 40, 60)
	App:act({ type = "writeMetadata", trackIds = { track.id }, changes = { cover = coverPath } })
	local window = { width = 1200, height = 720, shouldRedraw = false }
	local deadline = os.clock() + 10
	while App.services.metadata.task ~= nil and os.clock() < deadline do App:tick(10, window) end
	test.equal(App.services.metadata.task, nil, "the write finished")

	local tags = assert(audio.tags(file))
	test.equal(tags.picture and tags.picture.mime, "image/png")
	test.equal(tags.picture and tags.picture.data, png)
	test.equal(library:album(albumId), album, "the album keeps its id")
	local updated = assert(library:track(track.id), "the track keeps its id")
	test.truthy(updated.hasPicture)
	test.equal(album.coverCache, updated.coverCache)
	test.truthy(album.coverCache ~= nil, "the album names a cover cache")
	test.falsy(fs.isfile(oldCache), "the old cached cover was invalidated")
	test.equal(covers.entries[albumId], nil, "the covers service dropped its old texture")

	covers:beginFrame()
	covers:request(album, 16)
	test.truthy(settleCovers(covers), "the new cover decoded")
	local entry = assert(covers.entries[albumId] and covers.entries[albumId][16])
	test.truthy(entry.asset, "the new cover was uploaded")
	local uploaded = uploads[#uploads]
	-- The cached cover is a JPEG, so a flat colour comes back within a few levels.
	test.truthy(math.abs(uploaded[1] - 220) <= 4, "the new cover's red channel")
	test.truthy(math.abs(uploaded[2] - 40) <= 4, "the new cover's green channel")
	test.truthy(math.abs(uploaded[3] - 60) <= 4, "the new cover's blue channel")
	test.equal(uploaded[4], 255)

	if album.coverCache ~= nil then os.remove(album.coverCache) end
	os.remove(coverPath)
	covers:close()
	fs.rmdir(folder)
end)

test.it("writes the same cover into every track of an album", function()
	App:init({ scan = false })
	local folder, file = copyFixture()
	local second = folder .. "/song-two.opus"
	local bytes = assert(fs.read(file))
	assert(fs.write(second, bytes))
	local library = Library.new(folder)
	for _, name in ipairs({ "song.opus", "song-two.opus" }) do
		local target = folder .. "/" .. name
		local stat = assert(fs.stat(target))
		library:add(assert(audio.inspect(target)), {
			path = target,
			dir = folder,
			name = name,
			ext = "opus",
			modifyTime = stat.modifyTime
		}, nil)
	end
	library:finish()
	App.services.library.current = library
	local album = assert(library.albums[1])
	test.equal(#album.tracks, 2)
	local ids = {}
	for at, track in ipairs(album.tracks) do ids[at] = track.id end
	local coverPath = folder .. "/cover.png"
	local png = writePng(coverPath, 20, 200, 80)

	App:act({ type = "writeMetadata", trackIds = ids, changes = { cover = coverPath } })
	local window = { width = 1200, height = 720, shouldRedraw = false }
	local deadline = os.clock() + 10
	while App.services.metadata.task ~= nil and os.clock() < deadline do App:tick(10, window) end
	test.equal(App.services.metadata.task, nil, "the write finished")

	for _, name in ipairs({ "song.opus", "song-two.opus" }) do
		local tags = assert(audio.tags(folder .. "/" .. name))
		test.equal(tags.picture and tags.picture.data, png, name .. " carries the cover")
	end
	for _, id in ipairs(ids) do
		local track = assert(library:track(id))
		test.truthy(track.hasPicture)
	end
	if album.coverCache ~= nil then os.remove(album.coverCache) end
	os.remove(coverPath)
	fs.rmdir(folder)
end)

test.it("opens the editor with an image dropped on an album, previews it, and saves it with what was typed", function()
	App:init({ scan = false })
	local folder, file = copyFixture()
	local library = Library.new(folder)
	local stat = assert(fs.stat(file))
	library:add(assert(audio.inspect(file)), {
		path = file,
		dir = folder,
		name = "song.opus",
		ext = "opus",
		modifyTime = stat.modifyTime
	}, nil)
	library:finish()
	App.services.library.current = library
	local album = assert(library.albums[1])
	App.navigator.page = App.navigator:pageFor({ kind = "album", id = album.id })
	local coverPath = folder .. "/dropped.png"
	local png = writePng(coverPath, 30, 90, 220)

	App:event({ name = "fileDrop", paths = { coverPath } })
	local overlay = assert(App:overlay("metadata_editor"), "dropping an image on the album opens its editor")
	assert(isMetadataOverlay(overlay))
	test.equal(overlay.state.kind, "album")
	test.equal(overlay.state.cover, coverPath)
	local editor = require("beat.app.overlays.metadata_editor")
	local element = require("wonderland.element")
	element.beginFrame()
	local view = editor.view(App, overlay, { width = 1200, height = 720 })
	test.truthy(view ~= nil)
	-- Something else is said about, and another one dropped leaves what was typed.
	App:act({ type = "metadataDraft", field = "genre", value = "Ambient" })
	App:act({ type = "coverPicked", path = file })
	test.equal(overlay.state.cover, coverPath)
	test.truthy(overlay.state.coverError)
	App:event({ name = "fileDrop", paths = { coverPath } })
	test.equal(App:overlay("metadata_editor"), overlay)
	test.equal(overlay.state.coverError, nil)
	App:act({ type = "metadataSave" })
	test.equal(App:overlay("metadata_editor"), nil, "saving closes it")
	test.truthy(App.services.metadata.task ~= nil, "the write started")

	local window = { width = 1200, height = 720, shouldRedraw = false }
	local deadline = os.clock() + 10
	while App.services.metadata.task ~= nil and os.clock() < deadline do App:tick(10, window) end
	test.equal(App.services.metadata.task, nil, "the write finished")
	local tags = assert(audio.tags(file))
	test.equal(tags.picture and tags.picture.data, png)
	test.equal(tags.genre, "Ambient")
	os.remove(coverPath)
	fs.rmdir(folder)
end)

test.it("follows an album's page and history to the album its metadata moved it to", function()
	App:init({ scan = false })
	local folder, file = copyFixture()
	local second = folder .. "/song-two.opus"
	assert(fs.write(second, assert(fs.read(file))))
	local library = Library.new(folder)
	for _, target in ipairs({ file, second }) do
		local stat = assert(fs.stat(target))
		library:add(assert(audio.inspect(target)), {
			path = target,
			dir = folder,
			name = path.basename(target),
			ext = "opus",
			modifyTime = stat.modifyTime
		}, nil)
	end
	library:finish()
	App.services.library.current = library
	local oldAlbum = assert(library.albums[1])
	local oldId = oldAlbum.id
	test.equal(#oldAlbum.tracks, 2, "both tracks start on one album")

	App.navigator.page = App.navigator:pageFor({ kind = "home" })
	App.navigator:go({ kind = "album", id = oldId })
	App.navigator:go({ kind = "home" })
	App.navigator:go({ kind = "album", id = oldId })

	App:act({ type = "open", overlay = "metadata_editor", kind = "album", id = oldId })
	App:act({ type = "metadataDraft", field = "album", value = "Renamed Album" })
	App:act({ type = "metadataDraft", field = "albumArtist", value = "New Artist" })
	App:act({ type = "metadataSave" })

	local window = { width = 1200, height = 720, shouldRedraw = false }
	local deadline = os.clock() + 10
	while App.services.metadata.task ~= nil and os.clock() < deadline do App:tick(10, window) end
	test.equal(App.services.metadata.task, nil, "the write finished")

	local moved = nil
	for _, album in ipairs(library.albums) do
		if album.title == "Renamed Album" then moved = album end
	end
	test.truthy(moved ~= nil, "the tracks made an album with the new metadata")
	local newAlbum = assert(moved)
	test.equal(library:album(oldId), nil, "the old album is gone")
	test.equal(App.navigator.page.kind, "album", "the page is still the album")
	local newId = newAlbum.id
	test.equal(App.navigator.page.id, newId, "and names the album its tracks moved to")
	test.equal(assert(library:album(newId)).title, "Renamed Album")
	test.equal(assert(library:album(newId)).artist, "New Artist")

	for _, page in ipairs(App.navigator.history) do
		if page.kind == "album" then
			test.equal(page.id, newAlbum.id, "the history entry follows the album too")
		end
	end

	-- Back visits the same pages as before; the album page in the history resolves to the new one.
	App:act({ type = "back" })
	test.equal(App.navigator.page.kind, "home")
	App:act({ type = "back" })
	test.equal(App.navigator.page.kind, "album")
	test.equal(App.navigator.page.id, newId)
	test.truthy(library:album(newId) ~= nil, "the revisited album page resolves")

	fs.rmdir(folder)
end)

test.it("the album editor's fields lead with the same glyph column", function()
	App:init({ scan = false })
	local folder, file = copyFixture()
	local library = Library.new(folder)
	library:add(assert(audio.inspect(file)), { path = file, dir = folder, name = "song.opus", ext = "opus" }, nil)
	library:finish()
	App.services.library.current = library
	local albumId = assert(library.tracks[1]).albumId
	App:act({ type = "open", overlay = "metadata_editor", kind = "album", id = albumId })

	local overlay = assert(App:overlay("metadata_editor"))
	assert(isMetadataOverlay(overlay), "the open overlay is the metadata editor")
	local rows, theme = fieldRows(overlay)
	local fallback = fallbackGlyph(theme)
	test.equal(#rows, #overlay.state.fields, "the album form has one row per field")
	for at, field in ipairs(overlay.state.fields) do
		local row = assert(rows[at])
		local iconColumn = childAt(row, 1)
		local glyph = assert(glyphOf(row), "a glyph on " .. field.key)
		test.truthy(glyph ~= fallback, field.key .. " names a glyph the face has")
		test.equal(style.at(iconColumn.baseStyle).wantWidth, theme:px(16), field.key .. " icon is the menu's size")
	end

	fs.rmdir(folder)
end)

--- What the phone's MediaStore bridge would be, answering what a test tells it to.
---@return beat.StorageBridge bridge
---@return string[] sent # The requests, as the Java side would receive them
---@return string[][] answers # Answers to hand back, a kind and its detail each
local function fakeStorage()
	local sent = {}
	local answers = {}
	local bridge = {
		send = function(_, command)
			sent[#sent + 1] = command
			return nil
		end,
		poll = function(_)
			local answer = table.remove(answers, 1)
			if answer == nil then return nil end
			return answer[1], answer[2]
		end
	}
	return bridge, sent, answers
end

-- Windows has no chmod to make a folder the account cannot change.
local canLock = fs.chmod ~= nil

--- Two copies of the fixture in a folder this account cannot change, which refuses a rewrite the
--- way the phone refuses one of a file another app made, and the library that has them.
---@return string folder, string[] files, beat.Library library
local function lockedLibrary()
	local folder, first = copyFixture()
	local second = folder .. "/song-2.opus"
	assert(fs.copy(first, second))
	local library = Library.new(folder)
	for _, file in ipairs({ first, second }) do
		library:add(assert(audio.inspect(file)), { path = file, dir = folder, name = path.basename(file), ext = "opus" }, nil)
	end
	library:finish()
	assert(fs.chmod(folder, 365))
	return folder, { first, second }, library
end

---@param sent string[]
---@param count number
local function tickUntilAsked(sent, count)
	local window = { width = 1200, height = 720, shouldRedraw = false }
	local deadline = os.clock() + 10
	while #sent < count and os.clock() < deadline do App:tick(10, window) end
end

local function tickUntilWritten()
	local window = { width = 1200, height = 720, shouldRedraw = false }
	local deadline = os.clock() + 10
	while App.services.metadata.task ~= nil and os.clock() < deadline do App:tick(10, window) end
end

test.skipIf(not canLock)("asks once for every file the phone refused to rewrite, and writes them once allowed", function()
	App:init({ scan = false })
	local folder, files, library = lockedLibrary()
	App.services.library.current = library
	local bridge, sent, answers = fakeStorage()
	App.services.storage.bridge = bridge

	local ok, err = pcall(function()
		local ids = {}
		for at, track in ipairs(library.tracks) do ids[at] = track.id end
		App:act({ type = "writeMetadata", trackIds = ids, changes = { title = "Allowed" } })
		tickUntilAsked(sent, 1)
		test.equal(#sent, 1, "one prompt for both files")
		local asked = {}
		for line in assert(sent[1]):gmatch("[^\n]+") do asked[#asked + 1] = line end
		test.equal(asked[1], "write")
		test.equal(#asked, 3, "naming both files")
		test.truthy(App.services.metadata.task ~= nil, "the write waits for the answer")

		-- Allowed: the files may be written now.
		fs.chmod(folder, 493)
		answers[1] = { "approved", "" }
		tickUntilWritten()
		test.equal(App.services.metadata.task, nil, "the write finished")
		for _, file in ipairs(files) do test.equal(assert(audio.tags(file)).title, "Allowed", "the file has its new tag") end
		for _, track in ipairs(library.tracks) do test.equal(track.title, "Allowed", "and the library shows it") end
		test.equal(#sent, 1, "nothing was asked again")
	end)
	fs.chmod(folder, 493)
	if not ok then error(err, 0) end
	fs.rmdir(folder)
end)

test.skipIf(not canLock)("leaves the tags as they were when the person denies the prompt", function()
	App:init({ scan = false })
	local folder, files, library = lockedLibrary()
	App.services.library.current = library
	local bridge, sent, answers = fakeStorage()
	App.services.storage.bridge = bridge
	local before = assert(audio.tags(assert(files[1]))).title

	local ok, err = pcall(function()
		local ids = {}
		for at, track in ipairs(library.tracks) do ids[at] = track.id end
		App:act({ type = "writeMetadata", trackIds = ids, changes = { title = "Denied" } })
		tickUntilAsked(sent, 1)
		test.equal(#sent, 1)
		answers[1] = { "denied", "" }
		tickUntilWritten()
		test.equal(App.services.metadata.task, nil, "the write ended")
		for _, file in ipairs(files) do test.equal(assert(audio.tags(file)).title, before, "the file is unchanged") end
		for _, track in ipairs(library.tracks) do test.equal(track.title, before, "and so is the library") end
		local denied = nil
		for _, toast in ipairs(App.services.toasts.list) do
			if toast.text:find("not changed · needs your permission", 1, true) then denied = toast end
		end
		test.truthy(denied ~= nil and denied.tone == "info", "a calm toast says permission is what is missing")
	end)
	fs.chmod(folder, 493)
	if not ok then error(err, 0) end
	fs.rmdir(folder)
end)
