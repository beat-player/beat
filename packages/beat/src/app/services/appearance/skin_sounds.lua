-- The sounds a skin brings: when which of them is heard. They are as loud as the music lets them, silent when that is
-- muted, and one switch turns them off whatever the skin says.
local threading = require("threading")
local paths = require("beat.paths")
local haptics = require("beat.app.services.system.haptics")
local platform = require("beat.platform")

-- The same one isn't heard again sooner than this, and no more than so many a second altogether.
local AGAIN, A_SECOND = 0.045, 24
local GAIN = 0.7

-- What is heard for what was pressed. Anything else that is a press is `press`.
---@type table<string, string>
local EVENTS = {
	play = "play", playTrack = "play", playAlbum = "play", playArtist = "play", playPlaylist = "play", playPlaylistTrack = "play", jumpTrack = "play",
	next = "skip", previous = "skip", skipGroup = "skip", open = "open", navigate = "open", dismiss = "back", back = "back", escape = "back", forward = "open"
}

---@class beat.SkinSoundsHandlers
---@field trackStarted fun(self: beat.SkinSoundsService)
---@field skinSounds fun(self: beat.SkinSoundsService, message: beat.SkinSoundsMessage)

---@class beat.SkinSoundsService: beat.Service
---@field on beat.SkinSoundsHandlers?
---@field app beat.App
---@field requests threading.Channel<beat.SoundRequest>?
---@field thread threading.Handle?
---@field heard table<string, number>
---@field since number
---@field count number
---@field over unknown # What the pointer is on
---@field theme beat.Theme?
local SkinSounds = {}
SkinSounds.__index = SkinSounds
SkinSounds.needs = { "app" }

---@param deps { app: beat.App }
---@return beat.SkinSoundsService
function SkinSounds.new(deps) return setmetatable({ app = deps.app, heard = {}, since = 0, count = 0 }, SkinSounds) end

--- Plays one of them.
---@param name string # As the skin calls it
---@param volume number?
---@return boolean # Whether it will be heard
function SkinSounds:play(name, volume)
	local app = self.app
	local own, values = app.services.appearance.theme.sounds[name], app.services.settings.values
	if own == nil or values.skinSounds == false or values.isMuted or platform.web then return false end
	local loud = math.max(0, math.min(1, volume or 1)) * own.volume * values.volume * GAIN
	if loud <= 0.002 then return false end
	local now = require("wonderland").time.now()
	if now - (self.heard[name] or -1) < AGAIN then return false end
	if now - self.since > 1 then self.since, self.count = now, 0 end
	if self.count >= A_SECOND then return false end
	self.heard[name], self.count = now, self.count + 1
	self:send({ type = "play", file = paths.file("themes") .. "/" .. own.file, volume = loud })
	return true
end

---@param request beat.SoundRequest
function SkinSounds:send(request)
	local requests = self.requests
	if requests == nil then
		requests = threading.channel()
		self.requests = requests
		self.thread = threading.isolate(function(input) require("beat.app.services.appearance.sound_mixer").run(input) end, requests)
	end
	requests:push(request)
end

--- Something was pressed on the screen.
---@param message beat.AnyMessage
function SkinSounds:message(message)
	local sounds = self.app.services.appearance.theme.sounds
	if next(sounds) == nil then return end
	local name = EVENTS[message.type]
	if message.type == "togglePlay" then name = self.app.services.playback.player:isPlaying() and "pause" or "play" end
	if name == nil and haptics.strengthOf(message) == nil then return end
	if name == nil or sounds[name] == nil then name = "press" end
	self:play(name)
end

--- The pointer has moved: whether it is on something else to press now.
function SkinSounds:moved()
	if self.app.services.appearance.theme.sounds.hover == nil then return end
	local app = self.app
	local layout, window = app.layoutPlugin, app.window
	local ctx = layout ~= nil and window ~= nil and layout.contexts[window] or nil
	if ctx == nil then return end
	local elements = require("wonderland.element")
	local over ---@type unknown
	for at = 1, ctx.hoverCount or 0 do
		local element = elements.pointers[ctx.hoverElements[at]]
		if element ~= nil and element.onclick ~= 0 then
			local message = elements.messages[element.onclick]
			if type(message) == "table" and message.type ~= "keep" and message.type ~= "dismiss" then over = require("beat.app.key_nav").markOf(message) end
		end
	end
	if over == self.over then return end
	self.over = over
	if over ~= nil then self:play("hover") end
end

---@param _now number
---@return boolean changed
function SkinSounds:step(_now)
	local theme = self.app.services.appearance.theme
	if theme ~= self.theme then
		-- A file that was saved again is read again.
		self.theme = theme
		if self.requests ~= nil then self.requests:push({ type = "forget" }) end
	end
	return false
end

function SkinSounds:close()
	local requests, thread = self.requests, self.thread
	self.requests, self.thread = nil, nil
	if requests ~= nil then requests:push({ type = "close" }) end
	if thread ~= nil then pcall(function() thread:join() end) end
end

SkinSounds.on = {
	---@param self beat.SkinSoundsService
	trackStarted = function(self) self:play("track") end,
	---@param self beat.SkinSoundsService
	---@param message beat.SkinSoundsMessage
	skinSounds = function(self, message)
		self.app.services.settings.values.skinSounds = message.value
		self.app.services.settings:changed()
	end
}

return SkinSounds
