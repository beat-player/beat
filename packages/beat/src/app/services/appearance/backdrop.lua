-- What a theme draws with that is not a plain color: the picture behind the window, and its gradients, which are small
-- pictures as well. They are on the graphics card, so this keeps them and gives them back.
local ffi = require("ffi")
local threading = require("threading")
local paths = require("beat.paths")
local platform = require("beat.platform")
local coverPixels = require("beat.music.cover_pixels")
local gradient = require("beat.app.services.appearance.gradient")
local theme = require("beat.app.services.appearance.theme")
local quicksand = require("beat-ui.font")

-- How large the picture is kept at most, on its longer side. In a browser, making it smaller takes far longer.
local MOST = platform.web and 1280 or 2048
-- And one that is a part of the player bar.
local SMALL_MOST = 512
local STRIP_LENGTH, STRIP_THICKNESS = 256, 2
-- How long what no theme asks for any more is kept: a frame that shows it may still be on its way.
local KEEP_SECONDS = 1

--- One a skin draws somewhere else than behind the window.
---@class beat.SkinPicture
---@field asset wonderland.Asset? # Nil while it is read, and where it can't be
---@field handle threading.Handle?
---@field owner beat.Theme

---@class beat.BackdropService: beat.Service
---@field app beat.App
---@field key string? # Which picture it is, and how blurred
---@field asset wonderland.Asset?
---@field loading { key: string, handle: threading.Handle }?
---@field pictures table<string, beat.SkinPicture> # The ones that are part of the player bar, by their names
---@field strips table<string, { asset: wonderland.Asset, owner: beat.Theme }>
---@field theme beat.Theme? # The last one that was seen
---@field changedAt number
local Backdrop = {}
Backdrop.__index = Backdrop
Backdrop.needs = { "app" }

---@param deps { app: beat.App }
---@return beat.BackdropService
function Backdrop.new(deps)
	local self = setmetatable({ app = deps.app, pictures = {}, strips = {}, changedAt = 0 }, Backdrop)
	---@param owner beat.Theme
	---@param colours beat.GradientColour[]
	---@param alpha number
	theme.strip = function(owner, colours, alpha) return self:strip(owner, colours, alpha) end
	theme.hasPicture = false
	return self
end

--- A gradient as a picture to stretch over what it fills.
---@param owner beat.Theme
---@param colours beat.GradientColour[]
---@param alpha number
---@return wonderland.Asset? # Nil before there is a window
function Backdrop:strip(owner, colours, alpha)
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

--- Reads a picture and makes it as small as it may be, which for one that is blurred is very small: stretching it is
--- most of the blur. For a thread.
---@param path string
---@param most number
---@param blur number # From 0 to 1
---@param isClear boolean # Keep what can be seen through
---@return number? width
---@return number? height
---@return string? address
local function decode(path, most, blur, isClear)
	local ffi = require("ffi")
	local pixels = require("beat.music.cover_pixels")
	local ok, source = pcall(require("image").load, path, { channels = 4 })
	if not ok or source == nil then return nil end
	local from = source.pixels
	if from == nil then return nil end
	if source.channels ~= 4 then
		source = source:convert(4)
		from = assert(source.pixels)
	end
	local size = math.min(most, math.max(source.width, source.height)) / (1 + blur * 48)
	local share = math.min(1, size / math.max(source.width, source.height))
	local width, height = math.max(2, math.floor(source.width * share + 0.5)), math.max(2, math.floor(source.height * share + 0.5))
	local address = pixels.alloc(width * height * 4)
	if address == nil then return nil end
	local into = pixels.pointer(address)
	for y = 0, height - 1 do
		local top = math.floor(y * source.height / height)
		local bottom = math.max(top + 1, math.floor((y + 1) * source.height / height))
		for x = 0, width - 1 do
			local left = math.floor(x * source.width / width)
			local right = math.max(left + 1, math.floor((x + 1) * source.width / width))
			local r, g, b, seen = 0, 0, 0, 0
			for row = top, bottom - 1 do
				local at = (row * source.width + left) * 4
				for _ = left, right - 1 do
					-- What can't be seen has a color too, which is not to show at the edges.
					local share = isClear and from[at + 3] / 255 or 1
					r, g, b, seen = r + from[at] * share, g + from[at + 1] * share, b + from[at + 2] * share, seen + share
					at = at + 4
				end
			end
			local count, at = (bottom - top) * (right - left), (y * width + x) * 4
			local of = math.max(seen, 1e-6)
			into[at], into[at + 1], into[at + 2], into[at + 3] = r / of + 0.5, g / of + 0.5, b / of + 0.5, seen / count * 255 + 0.5
		end
	end
	source:close()
	if blur > 0 then
		-- What is left are steps from one pixel to the next, which three rounds take away.
		local copy = ffi.new("uint8_t[?]", width * height * 4)
		for _ = 1, 3 do
			ffi.copy(copy, into, width * height * 4)
			for y = 0, height - 1 do
				for x = 0, width - 1 do
					for channel = 0, 2 do
						local sum = 0
						for down = -1, 1 do
							local row = math.max(0, math.min(height - 1, y + down)) * width
							for right = -1, 1 do sum = sum + copy[(row + math.max(0, math.min(width - 1, x + right))) * 4 + channel] end
						end
						into[(y * width + x) * 4 + channel] = sum / 9 + 0.5
					end
				end
			end
		end
	end
	return width, height, address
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
	local known = self.pictures[name]
	if known == nil then
		known = { owner = current, handle = threading.spawn(decode, paths.file("themes") .. "/" .. name, SMALL_MOST, 0, true) }
		self.pictures[name] = known
	end
	known.owner = current
	return known.asset
end

--- Takes what the threads have read, and gives back what no skin asks for any more.
---@param now number
---@return boolean changed
---@return boolean busy # Still reading one
---@return boolean stale # Has one to give back later
function Backdrop:stepPictures(now)
	local isChanged, isBusy, isStale = false, false, false
	local current, assets = self.app.services.appearance.theme, self.app.assets
	for name, known in pairs(self.pictures) do
		local handle = known.handle
		if handle ~= nil then
			if handle:done() then
				known.handle, isChanged = nil, true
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
		elseif known.owner ~= current then
			if now - self.changedAt > KEEP_SECONDS then
				if known.asset ~= nil and assets ~= nil then assets:release(known.asset) end
				self.pictures[name] = nil
			else
				isStale = true
			end
		end
	end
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

---@param now number
---@return boolean changed
---@return boolean|number busy
function Backdrop:step(now)
	local appearance, assets = self.app.services.appearance, self.app.assets
	if assets == nil then return false, false end
	local current = appearance.theme
	if current ~= self.theme then
		self.theme, self.changedAt = current, now
		if current.fontFamily ~= quicksand and self.app.renderPlugin ~= nil and not self:hasFont(current.fontFamily) then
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

	local wanted = current.picture ~= nil and current.picture .. "\0" .. current.pictureBlur or nil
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
			self.loading = { key = wanted, handle = threading.spawn(decode, paths.file("themes") .. "/" .. assert(current.picture), MOST, current.pictureBlur, false) }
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
	theme.strip, theme.hasPicture = nil, false
end

return Backdrop
