-- What a theme draws with that is not a plain color: the picture behind the window, and its gradients, which are small
-- pictures as well. They are on the graphics card, so this keeps them and gives them back.
local ffi = require("ffi")
local threading = require("threading")
local paths = require("beat.paths")
local platform = require("beat.platform")
local coverPixels = require("beat.music.cover_pixels")
local pictures = require("beat.app.services.appearance.pictures")
local gradient = require("beat.app.services.appearance.gradient")
local theme = require("beat.app.services.appearance.theme")
local quicksand = require("beat-ui.font")
local fs = require("fs")
local wonderland = require("wonderland")
local fontReader = require("wonderland.font.reader")
local artwork = require("beat.music.artwork")

-- How large the picture is kept at most, on its longer side. In a browser, making it smaller takes far longer.
local MOST = platform.web and 1280 or 2048
-- And one that is a part of the player bar.
local SMALL_MOST = 1200
-- One the skin draws the app with is cut in its own pixels, so it is never made smaller than this.
local IMAGE_MOST = 2048
local STRIP_LENGTH, STRIP_THICKNESS = 256, 2
-- How long what no theme asks for any more is kept: a frame that shows it may still be on its way.
local KEEP_SECONDS = 1

--- One a skin draws somewhere else than behind the window.
---@class beat.SkinPicture
---@field asset wonderland.Asset? # Nil while it is read, and where it can't be
---@field handle threading.Handle?
---@field file string
---@field isPart boolean? # Of what the skin draws itself, which is kept for as long as that skin is on
---@field owner beat.Theme

---@class beat.BackdropService: beat.Service
---@field app beat.App
---@field key string? # Which picture it is, and how blurred
---@field asset wonderland.Asset?
---@field loading { key: string, handle: threading.Handle }?
---@field hasFonts boolean?
---@field pictures table<string, beat.SkinPicture> # The ones that are part of the player bar, by their names
---@field strips table<string, { asset: wonderland.Asset, owner: beat.Theme }>
---@field theme beat.Theme? # The last one that was seen
---@field changedAt number
---@field coverAlbum beat.Album? # Whose cover was looked for last
---@field lastCover string? # And the last one that was found
local Backdrop = {}
Backdrop.__index = Backdrop
Backdrop.needs = { "app" }

-- The fonts skins bring that were read, by what they are called here.
---@type table<string, boolean>
local fonts = {}
local MOST_FONT_BYTES = 24 * 1024 * 1024

--- Reads the font a skin brings. It is called by its file and how long that is, so one that is changed is another.
---@param file string
---@param bold string?
---@return string? # Nil where it can't be read
local function readFont(file, bold)
	local folder = paths.file("themes") .. "/"
	local stat, boldStat = fs.stat(folder .. file), bold ~= nil and fs.stat(folder .. bold) or nil
	if stat == nil or stat.size > MOST_FONT_BYTES then return nil end
	local name = ("skin:%s:%d:%d"):format(file, stat.size, boldStat?.size or 0)
	if fonts[name] then return name elseif fonts[name] == false then return nil end
	---@param from string
	---@param weight number
	---@return boolean
	local function take(from, weight)
		local bytes = fs.read(folder .. from)
		if bytes == nil then return false end
		local ok, face = pcall(fontReader.openBytes, bytes)
		if fontReader.available() and (not ok or face == nil) then return false end
		wonderland.embedFont(name, bytes, weight)
		return true
	end
	fonts[name] = take(file, 400)
	if fonts[name] and bold ~= nil and boldStat ~= nil and boldStat.size <= MOST_FONT_BYTES then take(bold, 700) end
	if not fonts[name] then require("beat.log").write("warn", "the font of the skin could not be read: " .. file) end
	if not fonts[name] then return nil end
	return name
end

---@param deps { app: beat.App }
---@return beat.BackdropService
function Backdrop.new(deps)
	local self = setmetatable({ app = deps.app, pictures = {}, strips = {}, changedAt = 0 }, Backdrop)
	---@param owner beat.Theme
	---@param colours beat.GradientColour[]
	---@param alpha number
	theme.strip = function(owner, colours, alpha) return self:strip(owner, colours, alpha) end
	theme.readImage = function(file, grown) return self:image(file, grown) end
	theme.readFont = readFont
	theme.hasPicture = false
	return self
end

--- A gradient as a picture to stretch over what it fills.
---@param owner beat.Theme
---@param colours beat.GradientColour[]
---@param alpha number
---@return wonderland.Asset? # Nil before there is a window
function Backdrop:strip(owner, colours, alpha)
	-- A small one in the skin editor is there for as long as the one it was made from.
	owner = owner.root or owner
	local assets = self.app.assets
	if assets == nil then return nil end
	local isAcross = gradient.isAcross(colours)
	local parts = { ("%.2f%s"):format(alpha, isAcross and "a" or "") }
	for index, colour in ipairs(colours) do parts[index + 1] = ("%d,%d,%d,%d,%.3f"):format(colour.r, colour.g, colour.b, colour.a, colour.at) end
	local key = table.concat(parts, "|")
	local known = self.strips[key]
	if known == nil then
		local pixels = ffi.new("uint8_t[?]", STRIP_LENGTH * STRIP_THICKNESS * 4)
		for along = 0, STRIP_LENGTH - 1 do
			local r, g, b, a = gradient.colourAt(colours, (along + 0.5) / STRIP_LENGTH)
			for beside = 0, STRIP_THICKNESS - 1 do
				local at = (isAcross and beside * STRIP_LENGTH + along or along * STRIP_THICKNESS + beside) * 4
				pixels[at], pixels[at + 1], pixels[at + 2], pixels[at + 3] = r + 0.5, g + 0.5, b + 0.5, a * alpha + 0.5
			end
		end
		local picture = { width = isAcross and STRIP_LENGTH or STRIP_THICKNESS, height = isAcross and STRIP_THICKNESS or STRIP_LENGTH, channels = 4, pixels = pixels } --[[@as unknown]]
		known = { asset = assets:upload(picture --[[@as image.Image]]), owner = owner }
		self.strips[key] = known
	end
	known.owner = owner
	return known.asset
end

--- The part of the picture that fills a window without being stretched.
---@param imageWidth number
---@param imageHeight number
---@param width number
---@param height number
---@return wonderland.UV
function Backdrop.part(imageWidth, imageHeight, width, height)
	local wide = (imageWidth / imageHeight) / (width / math.max(1, height))
	if wide > 1 then
		local side = (1 - 1 / wide) / 2
		return { u0 = side, v0 = 0, u1 = 1 - side, v1 = 1 }
	end
	local side = (1 - wide) / 2
	return { u0 = 0, v0 = side, u1 = 1, v1 = 1 - side }
end

--- A picture that is part of the skin, which is there a moment after it was first asked for.
---@param name string # Its file, in the folder of the themes
---@return wonderland.Asset?
function Backdrop:picture(name)
	local current = self.app.services.appearance.theme
	current = current.root or current
	local known = self.pictures[name]
	if known == nil then
		known = { owner = current, handle = threading.spawn(pictures.decode, paths.file("themes") .. "/" .. name, SMALL_MOST, 0, true), file = name }
		self.pictures[name] = known
	end
	known.owner = current
	return known.asset
end

--- One the skin draws a part of the app with. It is the same texture at every size that is drawn.
---@param name string
---@param grown number # How many pixels each of its own is made
---@return wonderland.Asset?
function Backdrop:image(name, grown)
	local key = name .. "\0" .. grown
	local known = self.pictures[key]
	if known == nil then
		known = {
			owner = self.app.services.appearance.theme, file = name, isPart = true,
			handle = threading.spawn(pictures.decode, paths.file("themes") .. "/" .. name, IMAGE_MOST, 0, true, grown)
		}
		self.pictures[key] = known
	end
	return known.asset
end

--- Whether a skin still draws with a file.
---@param of beat.Theme
---@param file string
---@return boolean
local function draws(of, file)
	if of.pictures[file:match("[^/]+$")] == file then return true end
	for _, own in pairs(of.marks) do
		if own?.file == file then return true end
	end
	for _, said in pairs(of.images) do
		if said?.file == file or said?.pressed == file then return true end
	end
	return false
end

--- Takes what the threads have read, and gives back what no skin asks for any more.
---@param now number
---@return boolean changed
---@return boolean busy # Still reading one
---@return boolean stale # Has one to give back later
function Backdrop:stepPictures(now)
	local isChanged, isBusy, isStale, isPart = false, false, false, false
	local current, assets = self.app.services.appearance.theme, self.app.assets
	for name, known in pairs(self.pictures) do
		local handle = known.handle
		if handle ~= nil then
			if handle:done() then
				known.handle, isChanged = nil, true
				-- What was built without it is built again.
				isPart = isPart or known.isPart == true
				local ok, width, height, address = pcall(handle.join, handle)
				if ok and type(width) == "number" and type(height) == "number" and type(address) == "string" then
					local picture = { width = width, height = height, channels = 4, pixels = coverPixels.pointer(address) } --[[@as unknown]]
					known.asset = assets ~= nil and assets:upload(picture --[[@as image.Image]]) or nil
					coverPixels.free(address)
				else
					require("beat.log").write("warn", "a picture of the skin could not be read: " .. name)
				end
			else
				isBusy = true
			end
		elseif known.owner ~= current and not (known.isPart and draws(current, known.file)) then
			if now - self.changedAt > KEEP_SECONDS then
				if known.asset ~= nil and assets ~= nil then assets:release(known.asset) end
				self.pictures[name] = nil
			else
				isStale = true
			end
		end
	end
	if isPart then self.app.services.appearance:screenChanged() end
	return isChanged, isBusy, isStale
end

function Backdrop:release()
	local asset, assets = self.asset, self.app.assets
	if asset ~= nil and assets ~= nil then assets:release(asset) end
	self.asset = nil
end

--- Whether this machine has a font. A browser does not tell, and finds another one itself.
---@param name string
---@return boolean
function Backdrop:hasFont(name)
	local registry = self.app.renderPlugin?.sharedResources?.fontManager?.registry --[[@as { familyFace: (fun(self: table, name: string, weight: number, isItalic: boolean): unknown)? }?]]
	local find = registry?.familyFace
	return registry == nil or find == nil or find(registry, name, 400, false) ~= nil
end

--- The cover of what is playing, as a file, or of what was the last to have one.
---@return string?
function Backdrop:coverFile()
	local services = self.app.services
	local library = services.library ~= nil and services.library.current or nil
	local track = services.playback ~= nil and services.playback:current() or nil
	local album = track ~= nil and library ~= nil and library:album(track.albumId) or nil
	if album ~= nil and album ~= self.coverAlbum then
		-- The scan keeps every cover at one size, which is plenty for one that is blurred.
		local cache = (album --[[@as { coverCache: string? }]]).coverCache
		local source = artwork.source(album --[[@as beat.CoverAlbum]])
		local file = source?.coverPath
		if cache ~= nil and fs.isfile(cache) then file = cache end
		self.coverAlbum = album
		if file ~= nil then self.lastCover = file end
	end
	return self.lastCover
end

---@param now number
---@return boolean changed
---@return boolean|number busy
function Backdrop:step(now)
	local appearance, assets = self.app.services.appearance, self.app.assets
	if not self.hasFonts then
		-- The theme the app starts with was made before there was anything to read a skin's fonts.
		self.hasFonts = true
		if appearance.file?.font ~= nil or appearance.file?.fonts ~= nil then
			appearance:screenChanged()
			return true, false
		end
	end
	if assets == nil then return false, false end
	local current = appearance.theme
	if current ~= self.theme then
		self.theme, self.changedAt = current, now
		local covers = self.app.services.covers
		if covers ~= nil and covers:setLook(current.coverLook) then appearance:screenChanged() end
		if current.fontFamily ~= quicksand and not fonts[current.fontFamily] and self.app.renderPlugin ~= nil and not self:hasFont(current.fontFamily) then
			theme.missingFonts[current.fontFamily] = true
			appearance:screenChanged()
			return true, false
		end
	end

	local isPictured, isReading, isStale = self:stepPictures(now)
	for key, strip in pairs(self.strips) do
		if strip.owner ~= current then
			if now - self.changedAt > KEEP_SECONDS then
				assets:release(strip.asset)
				self.strips[key] = nil
			else
				isStale = true
			end
		end
	end

	local file = current.picture ~= nil and (current.picture == theme.COVER and self:coverFile() or paths.file("themes") .. "/" .. current.picture) or nil
	-- While nothing plays, and for a song without one, the last cover stays.
	local wanted = file ~= nil and file .. "\0" .. current.pictureBlur or nil
	local loading = self.loading
	if loading ~= nil then
		if not loading.handle:done() then return isPictured, 0.03 end
		self.loading = nil
		local ok, width, height, address = pcall(loading.handle.join, loading.handle)
		if ok and type(width) == "number" and type(height) == "number" and type(address) == "string" then
			if loading.key == wanted then
				self:release()
				local picture = { width = width, height = height, channels = 4, pixels = coverPixels.pointer(address) } --[[@as unknown]]
				self.asset = assets:upload(picture --[[@as image.Image]])
			end
			coverPixels.free(address)
		else
			self:release()
			require("beat.log").write("warn", "the picture of the theme could not be read: " .. tostring(ok and "" or width))
		end
		self.key = loading.key
	end
	if wanted ~= self.key then
		if wanted == nil then
			self.key = nil
			self:release()
		else
			self.loading = { key = wanted, handle = threading.spawn(pictures.decode, assert(file), MOST, current.pictureBlur, false) }
		end
	end
	local hasPicture = self.asset ~= nil and wanted ~= nil
	local isChanged = loading ~= nil and self.loading == nil or hasPicture ~= theme.hasPicture
	if isChanged then
		theme.hasPicture = hasPicture
		appearance:screenChanged()
	end
	return isChanged or isPictured, (self.loading ~= nil or isReading) and 0.03 or isStale and KEEP_SECONDS or false
end

function Backdrop:close()
	local loading = self.loading
	self.loading = nil
	if loading ~= nil then
		local ok, _, _, address = pcall(loading.handle.join, loading.handle)
		if ok and type(address) == "string" then coverPixels.free(address) end
	end
	for _, known in pairs(self.pictures) do
		if known.handle ~= nil then
			local ok, _, _, address = pcall(known.handle.join, known.handle)
			if ok and type(address) == "string" then coverPixels.free(address) end
		end
		if known.asset ~= nil and self.app.assets ~= nil then self.app.assets:release(known.asset) end
	end
	self.pictures = {}
	self:release()
	theme.strip, theme.readImage, theme.readFont, theme.hasPicture = nil, nil, nil, false
end

return Backdrop
