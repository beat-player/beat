-- What beat looks like in each skin, as a picture: the library, drawn out of sight in the skin that is on and kept in a
-- file. So every skin that was on once has one, and until then it is drawn from its colors. A picture is made once the
-- skin is all there, when nothing moves, and again when its file or beat is another one.
local bit = require("bit")
local ffi = require("ffi")
local fs = require("fs")
local path = require("path")
local threading = require("threading")
local wonderland = require("wonderland")
local LayoutPlugin = require("wonderland.plugin.layout")
local UIPlugin = require("wonderland.plugin.ui")
local paths = require("beat.paths")
local memory = require("beat.memory")
local coverPixels = require("beat.music.cover_pixels")
local platform = require("beat.platform")
local version = require("beat.version")
local skinFiles = require("beat.app.services.appearance.files")

-- The window in the picture, and how long a skin is on before it is taken: pictures and fonts of a skin come a little later.
local WIDTH, HEIGHT = 1280, 820
local SETTLE = 1.2
-- The first time it is drawn says which covers are in it. They are waited for, but not for longer than this.
local COVERS = 2
-- How much of it is read back at once.
local ROWS = 20
-- How many are kept in memory. The ones somebody looks through are next to each other.
local MOST = 6

---@class beat.SkinPreviewsService: beat.Service
---@field app beat.App
---@field files table<string, string>? # The picture of each skin, by what it is called in the folder
---@field loaded table<string, { asset: wonderland.Asset?, used: number }>
---@field theme beat.Theme? # The one that is on, and since when
---@field since number
---@field isTaken boolean # Whether it has its picture
---@field askedAt number? # When its covers were asked for
---@field covers { album: beat.CoverAlbum, size: number }[]? # Those
---@field uses number
---@field reading beat.SkinPreviews.Reading?
---@field writing { handle: threading.Handle, name: string, file: string }?
local Previews = {}
Previews.__index = Previews
Previews.needs = { "app", "appearance", "scroll", "library" }

---@param deps { app: beat.App }
---@return beat.SkinPreviewsService
function Previews.new(deps) return setmetatable({ app = deps.app, loaded = {}, since = 0, isTaken = false, uses = 0 }, Previews) end

---@return string
local function folder() return paths.file("skin-previews") end

---@param value string
---@return string
local function hash(value)
	local made = 5381
	for at = 1, #value do made = bit.tobit(bit.lshift(made, 5) + made + value:byte(at)) end
	return bit.tohex(made)
end

---@param id string
---@return string
local function nameOf(id) return (id:gsub("[^%w%-]", "_")) .. "-" .. hash(id) end

---@private
---@return table<string, string>
function Previews:known()
	local known = self.files
	if known == nil then
		known = {}
		for entry in fs.readdir(folder()) or function() return nil end do
			local name = entry.name:match("^(.+)%-%x+%.png$")
			if name ~= nil then known[name] = entry.name end
		end
		self.files = known
	end
	return known
end

--- The picture of a skin, or nothing for one without.
---@param id string
---@return wonderland.Asset?
function Previews:of(id)
	local assets = self.app.assets
	local file = self:known()[nameOf(id)]
	if file == nil or assets == nil then return nil end
	self.uses += 1
	local kept = self.loaded[file]
	if kept == nil then
		local isRead, picture = pcall(require("image").load, path.join(folder(), file))
		kept = { asset = isRead and picture ~= nil and assets:upload(picture) or nil, used = self.uses }
		self.loaded[file] = kept
		local count, oldest, least = 0, nil, math.huge ---@type number, string?, number
		for name, one in pairs(self.loaded) do
			count += 1
			if one.used < least and one ~= kept then oldest, least = name, one.used end
		end
		if count > MOST and oldest ~= nil then self:forget(oldest) end
	end
	kept.used = self.uses
	return kept.asset
end

---@private
---@param file string
function Previews:forget(file)
	local kept = self.loaded[file]
	self.loaded[file] = nil
	if kept ~= nil and kept.asset ~= nil and self.app.assets ~= nil then self.app.assets:release(kept.asset) end
end

--- What a picture is of: another one is made when any of this is another.
---@return string
function Previews:stamp()
	local appearance = self.app.services.appearance
	local file, values = appearance.file, self.app.services.settings.values
	if file ~= nil and file.plugin == nil then return hash(version .. (skinFiles.bytes(file.file) or "")) end
	return hash(table.concat({ version, appearance.theme.name, values.accent, values.roundness, values.border, values.font or "", values.fontSize, values.density, values.picture, values.glass, values.coverPlay and 1 or 0 }, "|"))
end

--- Draws the library as a window of its own that nobody sees.
---@private
---@param isKept boolean # It is for a picture, and not only for the covers in it
---@return wonderland.RenderWindow? # That window, with the picture on its way
function Previews:draw(isKept)
	local app = self.app
	local render, textPlugin = app.renderPlugin, app.layoutPlugin?.textPlugin
	if render == nil or textPlugin == nil then return nil end
	local scale = math.max(1, math.min(2, platform.screen().density))
	---@type wonderland.RenderWindow
	local window = { width = math.floor(WIDTH * scale), height = math.floor(HEIGHT * scale), shouldRedraw = false }
	local navigator, scroll = app.navigator, app.services.scroll
	local page, overlays, leaving, shown, layout, drawing = navigator.page, app.overlays, app.leaving, app.window, app.layoutPlugin, app.uiContext
	local toasts, scan = app.services.toasts, app.services.scan
	local said, summary = toasts.list, scan.summary
	local key = navigator:keyOf({ kind = "library" })
	local offset, target, limit = scroll.offsets[key], scroll.targets[key], scroll.limits[key]
	local covers = app.services.covers
	local asked = {} ---@type { album: beat.CoverAlbum, size: number }[]
	if not isKept then
		local request = covers.request
		---@param self_ beat.CoversService
		---@param album beat.CoverAlbum
		---@param size number
		---@param original boolean?
		rawset(covers, "request", function(self_, album, size, original)
			asked[#asked + 1] = { album = album, size = size }
			return request(self_, album, size, original)
		end)
	end
	-- What the view reads of the app is put back whatever comes of it.
	local isDrawn, problem = pcall(function()
		navigator.page = navigator:pageFor({ kind = "library" })
		app.overlays, app.leaving, app.window, app.uiContext = {}, {}, window --[[@as wonderland.RenderWindow & beat.WindowCalls]], nil
		scroll.offsets[key], scroll.targets[key] = 0, nil
		toasts.list, scan.summary = {}, nil
		local own = LayoutPlugin.new(function(target_) return require("beat.app.shell").view(app, target_) end, textPlugin, render)
		local ui = UIPlugin.new(own, render)
		render:registerHeadless(window)
		own:register(window)
		app.layoutPlugin = own
		ui:refreshView(window)
		if not isKept then return end
		local ctx = render:getContext(window)
		render:draw(ctx)
		local device = render:getDevice()
		local encoder = device:createCommandEncoder()
		device.queue:waitIdle()
		render:recordCopy(ctx, encoder)
		device.queue:submit(encoder:finish())
	end)
	navigator.page, app.overlays, app.leaving, app.window, app.layoutPlugin, app.uiContext = page, overlays, leaving, shown, layout, drawing
	scroll.offsets[key], scroll.targets[key], scroll.limits[key] = offset, target, limit
	toasts.list, scan.summary = said, summary
	if not isKept then
		rawset(covers, "request", nil)
		self.covers = asked
	end
	-- All windows keep their elements in one place, which now has those of the picture. The pointer can move before the
	-- next frame, so the screen gets its own back right here.
	local context = shown ~= nil and layout?.contexts[shown] or nil
	if layout ~= nil and shown ~= nil and context?.screen ~= nil then
		-- Where the pointer is gets looked up in the screen before this one, and what that was made of is gone.
		context.screen.root = 0
		layout:refreshView(shown)
	end
	if not isDrawn then require("beat.log").write("warn", "the skin could not be drawn: " .. tostring(problem)) end
	if isDrawn and isKept then return window end
	if render.contexts[window] ~= nil then render:destroy(window) end
	return nil
end

-- A picture that was drawn and is read back, a few rows at a time: that memory is slow to read, and a frame is not to
-- wait for it.
---@class beat.SkinPreviews.Reading
---@field window wonderland.RenderWindow
---@field pixels ffi.cdata*
---@field row number
---@field name string
---@field file string

--- Writes a picture to its file, on a thread of its own.
---@param address string
---@param width number
---@param height number
---@param file string
---@return boolean
local function write(address, width, height, file)
	local pixels = require("beat.music.cover_pixels")
	local ffi = require("ffi")
	local from = ffi.cast("const uint8_t*", pixels.pointer(address))
	-- Every two by two of them are one. A window that is seen through has nothing behind it here.
	local wide, tall = math.floor(width / 2), math.floor(height / 2)
	local made = ffi.new("uint8_t[?]", wide * tall * 4)
	for y = 0, tall - 1 do
		for x = 0, wide - 1 do
			local at, one = (y * wide + x) * 4, (y * 2 * width + x * 2) * 4
			for channel = 0, 2 do made[at + channel] = (from[one + channel] + from[one + 4 + channel] + from[one + width * 4 + channel] + from[one + width * 4 + 4 + channel]) / 4 end
			made[at + 3] = 255
		end
	end
	pixels.free(address)
	local isSaved = require("image").new(wide, tall, 4, made):save(file)
	return isSaved == true
end

---@private
---@param reading beat.SkinPreviews.Reading
---@return boolean isDone
function Previews:read(reading)
	local render = assert(self.app.renderPlugin)
	local capture = assert(render:getContext(reading.window).capture)
	local buffer = assert(capture.buffer)
	buffer:mapAsync()
	local source = ffi.cast("const uint8_t*", buffer:getMappedRange())
	local width, height = reading.window.width, reading.window.height
	local rows = math.min(ROWS, height - reading.row)
	local from = reading.row * width * 4
	ffi.copy(ffi.cast("uint8_t*", reading.pixels) + from, source + from, rows * width * 4)
	buffer:unmap()
	reading.row += rows
	if reading.row < height then return false end
	render:destroy(reading.window)
	return true
end

--- What the picture of the skin that is on is called.
---@private
---@return string name
---@return string file
function Previews:wanted()
	local name = nameOf(self.app.services.appearance.theme.name)
	return name, name .. "-" .. self:stamp() .. ".png"
end

--- Asks for the covers that are waited for along with those of the screen: one is only read for as long as something does.
---@return boolean # Whether all of them are there
function Previews:hasCovers()
	local hasAll = true
	for _, one in ipairs(self.covers or {}) do
		if self.app.services.covers:request(one.album, one.size) == nil then hasAll = false end
	end
	return hasAll
end

--- The file is there: it is the picture from now on, and the one before it goes.
---@private
---@param name string
---@param file string
function Previews:keep(name, file)
	local known = self:known()
	local old = known[name]
	if old ~= nil and old ~= file then
		self:forget(old)
		fs.delete(path.join(folder(), old))
	end
	known[name] = file
end

---@param now number
---@return boolean changed
---@return number|boolean wait
function Previews:step(now)
	local app = self.app
	local reading, writing = self.reading, self.writing
	if reading ~= nil then
		if self:read(reading) then
			self.reading = nil
			fs.mkdirAll(folder())
			self.writing = { handle = threading.spawn(write, coverPixels.address(reading.pixels), reading.window.width, reading.window.height, path.join(folder(), reading.file)), name = reading.name, file = reading.file }
		end
		return false, 1 / 60
	elseif writing ~= nil then
		if not writing.handle:done() then return false, 0.05 end
		self.writing = nil
		local isFine, isSaved = pcall(writing.handle.join, writing.handle)
		if isFine and isSaved then self:keep(writing.name, writing.file) end
		return true, false
	end

	local theme = app.services.appearance.theme
	if theme ~= self.theme then self.theme, self.since, self.isTaken, self.askedAt, self.covers = theme, now, false, nil, nil end
	if self.isTaken then return false, false end
	local window, library = app.window, app.services.library.current
	if platform.android or platform.ios or platform.web or window == nil or window.visible == false or library == nil or #library.albums == 0 then return false, false end
	if now - self.since < SETTLE then return false, SETTLE - (now - self.since) + 0.05 end
	-- Not while it is being made, and not in the middle of something that moves.
	if app:overlay("skin_editor") ~= nil or app.services.scroll.animating or app.services.appearance.fade ~= nil or app.services.scan.job ~= nil then return false, 0.5 end
	local name, file = self:wanted()
	if self:known()[name] == file then
		self.isTaken = true
		return false, false
	end
	local askedAt = self.askedAt
	if askedAt == nil then
		self.askedAt = now
		self:draw(false)
		return true, 0.1
	elseif not self:hasCovers() and now - askedAt < COVERS then
		return false, 0.1
	end
	self.isTaken, self.covers = true, nil
	local drawn = self:draw(true)
	if drawn ~= nil then self.reading = { window = drawn, pixels = memory.alloc(drawn.width * drawn.height * 4), row = 0, name = name, file = file } end
	return true, 1 / 60
end

function Previews:close()
	for file in pairs(self.loaded) do self:forget(file) end
	local reading, writing = self.reading, self.writing
	self.reading, self.writing = nil, nil
	if reading ~= nil then
		if self.app.renderPlugin ~= nil then self.app.renderPlugin:destroy(reading.window) end
		memory.free(reading.pixels)
	end
	if writing ~= nil then pcall(writing.handle.join, writing.handle) end
end

return Previews
