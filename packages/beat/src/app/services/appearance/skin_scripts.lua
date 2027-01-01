-- The visualizers skins bring: scripts that are handed what is heard and draw it. Each runs in a state of its own with
-- nothing of beat's in it (`script_state.lua`), and what it draws is a list of shapes that is drawn here.
local fs = require("fs")
local path = require("path")
local paths = require("beat.paths")
local log = require("beat.log")
local ffi = require("ffi")
local Quads = require("wonderland.util.quad_batch")
local scriptState = require("beat.app.services.appearance.script_state")
local scriptData = require("beat.app.services.appearance.script_data")
local skinCursor = require("beat.app.services.appearance.skin_cursor")
local canvasText = require("beat.app.components.helpers.canvas_text")
local Spectrum = require("beat.app.services.playback.spectrum")
local PcmRing = require("beat.app.services.playback.pcm")

-- How often it is looked whether one was saved again, and how long one that isn't on the screen is kept.
local FILES_CHECK = 1
local KEEP_SECONDS = 30
local MOST_BYTES = 256 * 1024
local RECT, QUAD, COVER, PICTURE = 0, 1, 2, 3
local TOKENS = { "accent", "text", "muted", "bg", "surface", "border", "accent", "faint" }
local COVER_COLOR = 6
local PLACES = { bar = 0, player = 1, widget = 2, background = 3, overlay = 4, playing = 5, loading = 6, play = 7, pause = 8, cover = 9 }
-- These are small and many at once: those of a frame that are the same size are run once.
local IS_MARK = { playing = true, loading = true, play = true, pause = true }

---@class beat.SkinScript
---@field name string
---@field modified number?
---@field handle ffi.cdata*? # Nothing once it has failed, and beat's own is drawn
---@field problem string? # Not said yet
---@field isFailed boolean? # It isn't tried again before it is saved again
---@field frame beat_script_frame
---@field theme beat.Theme? # Whose colors the frame has
---@field mix number?
---@field albumColor string?
---@field trackId number?
---@field at number? # When it last drew
---@field cover wonderland.Asset?
---@field isMark boolean?
---@field given table<string, number> # Which of what it is told it has
---@field hasMouse boolean?
---@field hasCursor boolean?
---@field hasLibrary boolean?
---@field rate number? # How often it is drawn while nothing plays
---@field frameId number? # The one it was last drawn in
---@field since number
---@field pictures table<number, string> # What those it draws are, by its own numbers
---@field last { frame: number, width: number, height: number, count: number, shapes: ffi.ptr<beat_script_shape> }? # What it drew last
---@field draw fun(canvas: wonderland.Canvas)

---@class beat.SkinScriptsService: beat.Service
---@field app beat.App
---@field toasts beat.ToastsService
---@field known table<string, beat.SkinScript> # By the file and the place it is in
---@field checkedAt number?
---@field data beat.ScriptData
---@field repaintAt number?
local SkinScripts = {}
SkinScripts.__index = SkinScripts
SkinScripts.needs = { "app", "toasts" }

---@param deps { app: beat.App, toasts: beat.ToastsService }
---@return beat.SkinScriptsService
function SkinScripts.new(deps)
	local self = setmetatable({ app = deps.app, toasts = deps.toasts, known = {}, data = scriptData.new(deps.app) }, SkinScripts)
	scriptState.measure = function(text, size, font)
		local family, weight = self:font(font)
		return canvasText.measure(deps.app, family, weight, size, text)
	end
	return self
end

---@param color string
---@return number
local function packed(color)
	local hex = color:match("^#(%x+)$") or "ffffff"
	return assert(tonumber(#hex == 8 and hex or hex:sub(1, 6) .. "ff", 16))
end

-- One for everything that is drawn: what it comes to is read at once.
local color = { r = 0, g = 0, b = 0, a = 0 }

--- What one of a script's pictures or fonts is called.
---@param script beat.SkinScript
---@param at number
---@return string
local function nameOf(script, at)
	local name = script.pictures[at]
	if name == nil then
		name = scriptState.picture(assert(script.handle), at)
		script.pictures[at] = name
	end
	return name
end

--- A picture or a part of it, as see-through and as round as it is told.
---@param canvas wonderland.Canvas
---@param asset wonderland.Asset
---@param shape beat_script_shape
local function pictured(canvas, asset, shape)
	local store, whole, at = canvas.store, asset.uv, shape.at
	local clip, batch, halfWidth, halfHeight = store.clip, store.batch, store.halfWidth, store.halfHeight
	local left, top = store.left + at[0], store.top + at[1]
	local right, bottom = left + at[2], top + at[3]
	local l, t, r, b = math.max(left, clip.left), math.max(top, clip.top), math.min(right, clip.right), math.min(bottom, clip.bottom)
	if r <= l or b <= t then return end
	local u0, v0, u1, v1 = whole?.u0 or 0, whole?.v0 or 0, whole?.u1 or 1, whole?.v1 or 1
	local across, down = u1 - u0, v1 - v0
	u0, v0, u1, v1 = u0 + at[4] * across, v0 + at[5] * down, u0 + at[6] * across, v0 + at[7] * down
	local perX, perY = (u1 - u0) / at[2], (v1 - v0) / at[3]
	local request = batch.request
	request.left, request.top, request.right, request.bottom = l / halfWidth - 1, 1 - t / halfHeight, r / halfWidth - 1, 1 - b / halfHeight
	request.z, request.texture, request.colour = store.z, asset.texture, bit.tobit(bit.bswap(shape.color))
	request.uv0, request.uv1 = Quads.uv(u0 + (l - left) * perX, v0 + (t - top) * perY), Quads.uv(u0 + (r - left) * perX, v0 + (b - top) * perY)
	request.own, request.blur, request.border, request.spread = 0, 0, 0, 0
	if shape.radius > 0 then
		request.radius, request.band, request.hasBand, request.hasBox = shape.radius, 1, 1, 1
		request.boxLeft, request.boxTop, request.boxRight, request.boxBottom = left / halfWidth - 1, 1 - top / halfHeight, right / halfWidth - 1, 1 - bottom / halfHeight
		request.clipLeft, request.clipTop, request.clipRight, request.clipBottom = 0, 0, 0, 0
		batch:roundQuadFrom()
	else
		batch:quadFrom()
	end
	batch.hasImages = true
end

---@param self beat.SkinScriptsService
---@param script beat.SkinScript
---@param canvas wonderland.Canvas
---@param shapes ffi.ptr<beat_script_shape>
---@param count number
local function replay(self, script, canvas, shapes, count)
	local store = canvas.store
	local batch, left, top = store.batch, store.left, store.top
	local halfWidth, halfHeight, z, white = store.halfWidth, store.halfHeight, store.z, store.white
	for at = 0, count - 1 do
		local shape = shapes[at]
		local kind, rgba = shape.kind, shape.color
		local a, b, c, d = shape.at[0], shape.at[1], shape.at[2], shape.at[3]
		if kind == RECT then
			color.r, color.g, color.b, color.a = bit.band(bit.rshift(rgba, 24), 255) / 255, bit.band(bit.rshift(rgba, 16), 255) / 255, bit.band(bit.rshift(rgba, 8), 255) / 255, bit.band(rgba, 255) / 255
			canvas:rect(a, b, c, d, color, shape.radius)
		elseif kind == QUAD then
			local e, f, g, h = shape.at[4], shape.at[5], shape.at[6], shape.at[7]
			-- The frame's colors have their bytes the other way round.
			batch:points(
				(left + a) / halfWidth - 1, 1 - (top + b) / halfHeight, (left + c) / halfWidth - 1, 1 - (top + d) / halfHeight,
				(left + e) / halfWidth - 1, 1 - (top + f) / halfHeight, (left + g) / halfWidth - 1, 1 - (top + h) / halfHeight,
				z, bit.tobit(bit.bswap(rgba)) % 4294967296, white
			)
		elseif kind == COVER then
			local asset = shape.of > 0 and self.app.services.covers:request({ id = shape.of }, math.min(512, math.max(c, d))) or shape.of == 0 and script.cover or nil
			if asset ~= nil then pictured(canvas, asset, shape) end
		elseif kind == PICTURE then
			local asset = self:picture(nameOf(script, shape.of))
			if asset ~= nil then pictured(canvas, asset, shape) end
		else
			local family, weight = self:font(shape.of >= 0 and nameOf(script, shape.of) or "")
			local words = ffi.string(scriptState.written(assert(script.handle)) --[[@as ffi.ptr<number>]] + shape.from, shape.length)
			canvasText.draw(canvas, self.app, family, weight, words, a, b, c, bit.tobit(bit.bswap(rgba)), d, shape.at[4])
		end
	end
end

---@param self beat.SkinScriptsService
---@param script beat.SkinScript
---@param why string
local function fail(self, script, why)
	local handle = script.handle
	script.handle, script.isFailed, script.problem = nil, true, why
	if handle ~= nil then scriptState.free(handle) end
	self.app:wake()
end

---@param self beat.SkinScriptsService
---@param script beat.SkinScript
local function load(self, script)
	local file = path.join(paths.file("themes"), script.name)
	local stat = fs.stat(file)
	script.modified = stat?.modifyTime
	script.theme, script.trackId, script.isFailed, script.pictures, script.last, script.given = nil, nil, nil, {}, nil, {}
	local text = stat ~= nil and stat.size <= MOST_BYTES and fs.read(file) or nil
	if text == nil then return fail(self, script, "can't be read") end
	local handle, problem = scriptState.new(path.basename(script.name), text)
	if handle == nil then return fail(self, script, problem or "can't be run") end
	script.handle = handle
end

--- Whether something that can be seen is drawn at a point, and is no larger than a cursor is.
---@param shapes ffi.ptr<beat_script_shape>
---@param count number
---@param x number
---@param y number
---@param reach number
---@return boolean
local function isAt(shapes, count, x, y, reach)
	for at = 0, count - 1 do
		local shape = shapes[at]
		local one = shape.at
		if bit.band(shape.color, 255) > 90 then
			local left, top, right, bottom = one[0], one[1], one[0] + one[2], one[1] + one[3]
			if shape.kind == QUAD then
				left, top = math.min(one[0], one[2], one[4], one[6]), math.min(one[1], one[3], one[5], one[7])
				right, bottom = math.max(one[0], one[2], one[4], one[6]), math.max(one[1], one[3], one[5], one[7])
			end
			if right - left < reach * 6 and bottom - top < reach * 6 and right > x - reach / 2 and left < x + reach / 2 and bottom > y - reach / 2 and top < y + reach / 2 then return true end
		end
	end
	return false
end

--- Tells a script of something, unless it knows.
---@param self beat.SkinScriptsService
---@param script beat.SkinScript
---@param name string
---@param frameId number
local function tell(self, script, name, frameId)
	local part = self.data:get(name, frameId)
	if script.given[name] == part.serial then return end
	script.given[name] = part.serial
	scriptState.give(assert(script.handle), name, part.text)
end

---@param self beat.SkinScriptsService
---@param script beat.SkinScript
---@param canvas wonderland.Canvas
---@param album beat.CoverAlbum? # Whose cover this is, for one that draws those
local function draw(self, script, canvas, album)
	if script.handle == nil and not script.isFailed then load(self, script) end
	local handle = script.handle
	if handle == nil then return end
	local app, frame, store = self.app, script.frame, canvas.store
	local clip = store.clip
	-- What is cut off is cut by the script's own shapes, so only one that is all seen is as good for another.
	local isWhole = script.isMark and clip.left <= store.left and clip.top <= store.top and clip.right >= store.left + canvas.width and clip.bottom >= store.top + canvas.height
	local last, drawn = script.last, isWhole and require("wonderland.element").frame() or nil
	if last ~= nil and drawn ~= nil and last.frame == drawn and last.width == canvas.width and last.height == canvas.height and require("wonderland").time.now() - (script.at or 0) < 0.004 then
		return replay(self, script, canvas, last.shapes, last.count)
	end
	local playback, theme = app.services.playback, app.services.appearance.theme
	local track, spectrum = playback:current(), playback.spectrum
	local now, frameId = require("wonderland").time.now(), require("wonderland.element").frame()
	-- One that is in a frame several times is in all of them at the same moment.
	if script.frameId ~= frameId or album == nil then script.since, script.frameId = script.at ~= nil and now - script.at or 0, frameId else script.since = 0 end
	local since = script.since
	script.at = now
	for _, name in ipairs(scriptData.ALWAYS) do tell(self, script, name, frameId) end
	if script.hasLibrary then tell(self, script, "library", frameId) end
	local layout, window = app.layoutPlugin, app.window
	local pointer = layout ~= nil and window ~= nil and layout:pointer(window) or nil
	local mouseX, mouseY = pointer ~= nil and pointer.x - store.left or -1, pointer ~= nil and pointer.y - store.top or -1
	frame.originX, frame.originY, frame.mouseX, frame.mouseY = store.left, store.top, mouseX, mouseY
	frame.mouseDown, frame.mouseInside = pointer?.pressed and 1 or 0, mouseX >= 0 and mouseY >= 0 and mouseX < canvas.width and mouseY < canvas.height and 1 or 0
	frame.width, frame.height, frame.scale = canvas.width, canvas.height, theme.scale
	frame.time, frame.dt = frame.time + math.min(since, 0.1), math.min(since, 0.1)
	frame.left, frame.top = math.max(0, store.clip.left - store.left), math.max(0, store.clip.top - store.top)
	frame.right, frame.bottom = math.min(canvas.width, store.clip.right - store.left), math.min(canvas.height, store.clip.bottom - store.top)
	local isPlaying = playback.player:isPlaying()
	frame.playing = isPlaying and 1 or 0
	frame.position, frame.duration = playback.player:position() or 0, track?.duration or 0
	local display = spectrum:values()
	for band = 1, Spectrum.BANDS do frame.bands[band - 1] = display[band] or 0 end
	frame.power, frame.powerScale = Spectrum.power()
	-- What is in the numbers by now was made smaller by the loudest lately, as the bands are.
	frame.powerScale = frame.powerScale / math.max(0.002, spectrum.top)
	frame.ring, frame.ringMask, frame.heard = spectrum.ring, PcmRing.CAPACITY - 1, spectrum.heard or 0
	frame.hasCover = script.cover ~= nil and 1 or 0
	local albumColor = app.services.appearance.albumColour
	if script.theme ~= theme or script.mix ~= theme.mix or script.albumColor ~= albumColor then
		script.theme, script.mix, script.albumColor = theme, theme.mix, albumColor
		for at, token in ipairs(TOKENS) do frame.colors[at - 1] = packed(theme:color(token)) end
		if albumColor ~= nil then frame.colors[COVER_COLOR] = packed(albumColor) end
	end
	if album ~= nil then
		-- What it is told of is the album, and whether that is the one that plays.
		local known = album --[[@as beat.Album]]
		frame.playing = isPlaying and track?.albumId == known.id and 1 or 0
		if script.trackId ~= known.id then
			script.trackId = known.id
			scriptState.track(handle, known.title or "", known.artist or "", known.title or "")
		end
	elseif script.trackId ~= track?.id then
		script.trackId = track?.id
		scriptState.track(handle, track?.title or "", track?.artist or "", track?.album or "")
	end
	local count, shapes = scriptState.draw(handle, frame)
	if count < 0 then return fail(self, script, scriptState.problem(handle)) end
	local wantsLibrary ---@type boolean
	script.hasMouse, script.rate, wantsLibrary, script.hasCursor = scriptState.wants(handle)
	local sounds = app.services.skinSounds
	for at = 0, 7 do
		local name, volume = scriptState.sound(handle, at)
		if name == nil then break end
		if sounds ~= nil then sounds:play(nameOf(script, name), volume) end
	end
	if script.hasCursor and app.window ~= nil and frame.mouseInside == 1 and app.services.settings.values.ownCursor ~= true and isAt(shapes, count, mouseX, mouseY, 26 * theme.scale) then skinCursor.hide(app.window, now) end
	script.hasLibrary = script.hasLibrary or wantsLibrary
	script.last = nil
	if drawn ~= nil then script.last = { frame = drawn, width = canvas.width, height = canvas.height, count = count, shapes = shapes } end
	replay(self, script, canvas, shapes, count)
end

--- A picture a script asks for by the name of its file alone: one of those the skin lists.
---@param name string
---@return wonderland.Asset?
function SkinScripts:picture(name)
	local theme, backdrop = self.app.services.appearance.theme, self.app.services.backdrop
	local file = theme.pictures[name]
	return file ~= nil and backdrop ~= nil and backdrop:image(file, 1) or nil
end

--- The font a script asks for: `bold`, one of the skin's own, or either with ` bold` after it.
---@param name string
---@return string family
---@return number weight
function SkinScripts:font(name)
	local theme = self.app.services.appearance.theme
	local own, isBold = name:gsub(" ?bold$", "")
	return theme.fonts[own] or theme.fontFamily, isBold > 0 and 700 or 400
end

--- What draws the cover of an album, for a skin that does that itself.
---@param name string
---@param album beat.CoverAlbum
---@param asset wonderland.Asset?
---@return (fun(canvas: wonderland.Canvas))?
function SkinScripts:coverDrawer(name, album, asset)
	if self:drawer(name, "cover", 16) == nil then return nil end
	local script = assert(self.known[name .. "\0cover"])
	return function(canvas)
		script.cover = asset
		draw(self, script, canvas, album)
	end
end

--- The pointer has moved or was pressed: whether something that is drawn follows it.
---@return boolean
function SkinScripts:isWatching()
	local now = require("wonderland").time.now()
	for _, script in pairs(self.known) do
		if script.hasMouse and script.handle ~= nil and script.at ~= nil and now - script.at < KEEP_SECONDS then return true end
	end
	return false
end

--- What draws a script's visualizer, or nothing where it can't be: then beat's own is drawn.
---@param name string # Its file, in the folder of the skins
---@param place string # Where: one that is in two places has a state for each
---@param size number # About how large the cover would be in it
---@return (fun(canvas: wonderland.Canvas))?
function SkinScripts:drawer(name, place, size)
	local key = name .. "\0" .. place
	local script = self.known[key]
	if script == nil then
		local made ---@type beat.SkinScript
		made = { name = name, isMark = IS_MARK[place], pictures = {}, given = {}, since = 0, frame = scriptState.frame(), draw = function(canvas) draw(self, made, canvas) end }
		made.frame.place = PLACES[place] or 0
		self.known[key] = made
		script = made
		load(self, script)
		script.at = require("wonderland").time.now()
	end
	if script.isFailed then return nil end
	local track = self.app.services.playback:current()
	script.cover = track ~= nil and self.app.services.covers:request({ id = track.albumId }, math.min(512, size)) or nil
	return script.draw
end

--- How often a script wants to be drawn by itself. Not with reduced motion, in the battery saver, or while nobody sees it.
---@private
---@param now number
---@return number?
function SkinScripts:rate(now)
	local app, most = self.app, nil ---@type beat.App, number?
	local values = app.services.settings.values
	if values.reduceMotion or values.batteryProfile == "saver" or app.window?.visible == false then return nil end
	for _, script in pairs(self.known) do
		if script.rate ~= nil and script.handle ~= nil and script.at ~= nil and now - script.at < 1.5 then most = math.max(most or 0, script.rate) end
	end
	return most
end

---@param now number
---@return boolean changed
---@return boolean|number busy
---@return boolean repaint
function SkinScripts:step(now)
	if next(self.known) == nil then
		skinCursor.show()
		return false, false, false
	end
	local isChanged = false
	local isDue = self.checkedAt == nil or now - self.checkedAt >= FILES_CHECK
	if isDue then self.checkedAt = now end
	for _, script in pairs(self.known) do
		if script.handle ~= nil and script.at ~= nil and now - script.at > KEEP_SECONDS then
			scriptState.free(script.handle)
			script.handle = nil
		elseif isDue and script.at ~= nil and now - script.at < KEEP_SECONDS then
			local stat = fs.stat(path.join(paths.file("themes"), script.name))
			if stat?.modifyTime ~= script.modified then
				if script.handle ~= nil then
					scriptState.free(script.handle)
					script.handle = nil
				end
				load(self, script)
				isChanged = true
			elseif script.handle ~= nil then
				local said = scriptState.said(script.handle)
				if said ~= "" then log.write("info", path.basename(script.name) .. ": " .. said:gsub("%s+$", "")) end
			end
		end
		local problem = script.problem
		if problem ~= nil then
			script.problem = nil
			log.write("warn", "the script " .. script.name .. ": " .. problem)
			self.toasts:show("A script of the skin stopped. " .. problem, "error")
			isChanged = true
		end
	end
	if isChanged then self.app.services.appearance:screenChanged() end
	if skinCursor.isHidden() then
		local isDrawing = self.app.services.settings.values.ownCursor ~= true
		if isDrawing then
			isDrawing = false
			local overlay = self.app.services.appearance.theme.overlay
			for _, script in pairs(self.known) do isDrawing = isDrawing or script.name == overlay and script.hasCursor == true and script.handle ~= nil end
		end
		if not isDrawing then skinCursor.show() end
	end
	local rate = self:rate(now)
	if rate == nil then return isChanged, false, false end
	local due = (self.repaintAt or 0) + 1 / rate
	if now < due - 0.002 then return isChanged, due - now, false end
	self.repaintAt = now
	return isChanged, 1 / rate, true
end

function SkinScripts:close()
	skinCursor.show()
	for _, script in pairs(self.known) do
		if script.handle ~= nil then scriptState.free(script.handle) end
	end
	self.known = {}
end

return SkinScripts
