-- The visualizers skins bring: scripts that are handed what is heard and draw it. Each runs in a state of its own with
-- nothing of beat's in it (`script_state.lua`), and what it draws is a list of shapes that is drawn here.
local fs = require("fs")
local path = require("path")
local paths = require("beat.paths")
local log = require("beat.log")
local scriptState = require("beat.app.services.appearance.script_state")
local Spectrum = require("beat.app.services.playback.spectrum")
local PcmRing = require("beat.app.services.playback.pcm")

-- How often it is looked whether one was saved again, and how long one that isn't on the screen is kept.
local FILES_CHECK = 1
local KEEP_SECONDS = 30
local MOST_BYTES = 256 * 1024
local RECT, QUAD, COVER = 0, 1, 2
local TOKENS = { "accent", "text", "muted", "bg", "surface", "border", "accent", "faint" }
local COVER_COLOR = 6
local PLACES = { bar = 0, player = 1, widget = 2, background = 3, overlay = 4, playing = 5, loading = 6, play = 7, pause = 8 }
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
---@field pictures table<number, string> # What those it draws are, by its own numbers
---@field last { frame: number, width: number, height: number, count: number, shapes: ffi.ptr<beat_script_shape> }? # What it drew last
---@field draw fun(canvas: wonderland.Canvas)

---@class beat.SkinScriptsService: beat.Service
---@field app beat.App
---@field toasts beat.ToastsService
---@field known table<string, beat.SkinScript> # By the file and the place it is in
---@field checkedAt number?
local SkinScripts = {}
SkinScripts.__index = SkinScripts
SkinScripts.needs = { "app", "toasts" }

---@param deps { app: beat.App, toasts: beat.ToastsService }
---@return beat.SkinScriptsService
function SkinScripts.new(deps) return setmetatable({ app = deps.app, toasts = deps.toasts, known = {} }, SkinScripts) end

---@param color string
---@return number
local function packed(color)
	local hex = color:match("^#(%x+)$") or "ffffff"
	return assert(tonumber(#hex == 8 and hex or hex:sub(1, 6) .. "ff", 16))
end

-- One for everything that is drawn: what it comes to is read at once.
local color = { r = 0, g = 0, b = 0, a = 0 }
local part, tint = { u0 = 0, v0 = 0, u1 = 1, v1 = 1 }, { r = 1, g = 1, b = 1, a = 1 }

---@param self beat.SkinScriptsService
---@param script beat.SkinScript
---@param canvas wonderland.Canvas
---@param shapes ffi.ptr<beat_script_shape>
---@param count number
local function replay(self, script, canvas, shapes, count)
	local cover = script.cover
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
			if cover ~= nil then canvas:image(cover, a, b, c, d) end
		else
			local name = script.pictures[shape.radius]
			if name == nil then
				name = scriptState.picture(assert(script.handle), shape.radius)
				script.pictures[shape.radius] = name
			end
			local asset = self:picture(name)
			if asset ~= nil then
				part.u0, part.v0, part.u1, part.v1 = shape.at[4], shape.at[5], shape.at[6], shape.at[7]
				tint.a = bit.band(rgba, 255) / 255
				canvas:image(asset, a, b, c, d, part, tint)
			end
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
	script.theme, script.trackId, script.isFailed, script.pictures, script.last = nil, nil, nil, {}, nil
	local text = stat ~= nil and stat.size <= MOST_BYTES and fs.read(file) or nil
	if text == nil then return fail(self, script, "can't be read") end
	local handle, problem = scriptState.new(path.basename(script.name), text)
	if handle == nil then return fail(self, script, problem or "can't be run") end
	script.handle = handle
end

---@param self beat.SkinScriptsService
---@param script beat.SkinScript
---@param canvas wonderland.Canvas
local function draw(self, script, canvas)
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
	local now = require("wonderland").time.now()
	local since = script.at ~= nil and now - script.at or 0
	script.at = now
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
	local album = app.services.appearance.albumColour
	if script.theme ~= theme or script.mix ~= theme.mix or script.albumColor ~= album then
		script.theme, script.mix, script.albumColor = theme, theme.mix, album
		for at, token in ipairs(TOKENS) do frame.colors[at - 1] = packed(theme:color(token)) end
		if album ~= nil then frame.colors[COVER_COLOR] = packed(album) end
	end
	if script.trackId ~= track?.id then
		script.trackId = track?.id
		scriptState.track(handle, track?.title or "", track?.artist or "", track?.album or "")
	end
	local count, shapes = scriptState.draw(handle, frame)
	if count < 0 then return fail(self, script, scriptState.problem(handle)) end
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
		made = { name = name, isMark = IS_MARK[place], pictures = {}, frame = scriptState.frame(), draw = function(canvas) draw(self, made, canvas) end }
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

---@param now number
---@return boolean changed
---@return boolean|number busy
function SkinScripts:step(now)
	if next(self.known) == nil then return false, false end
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
	return isChanged, false
end

function SkinScripts:close()
	for _, script in pairs(self.known) do
		if script.handle ~= nil then scriptState.free(script.handle) end
	end
	self.known = {}
end

return SkinScripts
