-- What plays, shown on Discord. It reads what playback is doing every tick as the scrobbler does, and says something only
-- when that is something else: a new song, a pause, a jump, or a setting.
local Covers = require("beat.app.services.discord.covers")
local Ipc = require("beat.app.services.discord.ipc")
local presence = require("beat.app.services.discord.presence")

-- beat's own application on Discord, which is what says "Beat" there.
local APPLICATION = "1588296043391615058"
-- How long until it is looked for again after it wasn't there.
local RETRY = 15
-- It takes five in twenty seconds and leaves the rest.
local MOST, WITHIN = 5, 20
-- What is typed, or skipped through, is told when that is over.
local SETTLE, SETTLE_TYPING = 0.4, 1.2
-- How far the song has to be from where it was going to be, to have been moved.
local JUMP = 2

---@alias beat.discord.Status "waiting"|"connecting"|"connected"|"refused"

---@class beat.DiscordService: beat.Service
---@field settings beat.SettingsService
---@field playback beat.PlaybackService
---@field covers beat.discord.Covers
---@field ipc beat.discord.Ipc?
---@field status beat.discord.Status
---@field person string? # What the one who is signed in there is called
---@field problem string?
---@field application string? # The one it was opened for
---@field retryAt number
---@field sentAt number[] # When the last few were
---@field dueAt number? # When what is new is told
---@field coverAt number? # When the cover is looked at again
---@field cover string? # The one that is shown
---@field trackId number?
---@field isPlaying boolean?
---@field startedAt number
---@field revision number?
---@field sent boolean # Something is shown there
---@field nonce number
local Discord = {}
Discord.__index = Discord
Discord.needs = { "settings", "playback", "http" }

---@param deps { settings: beat.SettingsService, playback: beat.PlaybackService, http: beat.HttpService }
---@return beat.DiscordService
function Discord.new(deps)
	return setmetatable({
		settings = deps.settings, playback = deps.playback, covers = Covers.new(deps.http), status = "waiting",
		retryAt = 0, sentAt = {}, startedAt = 0, sent = false, nonce = 0
	}, Discord)
end

---@return beat.discord.Settings
function Discord:values() return self.settings:plugin("discord") --[[@as beat.discord.Settings]] end

--- Which application this is there: someone's own, or beat's.
---@return string
function Discord:applicationId()
	local own = (self:values().application or ""):match("^%s*(%d+)%s*$")
	return own or APPLICATION
end

--- What is shown of the song that is on now.
---@param now number
---@return beat.discord.Shown?
function Discord:shown(now)
	local track = self.playback:current()
	if track == nil then return nil end
	local values = self:values()
	self.cover, self.coverAt = nil, nil
	if values.cover == "album" then self.cover, self.coverAt = self.covers:of(track, now) end
	return presence.of(values, track, self.isPlaying == true, self.startedAt, self.cover)
end

function Discord:disconnect()
	if self.ipc ~= nil then self.ipc:close() end
	self.ipc, self.person, self.application, self.sent = nil, nil, nil, false
end

---@param shown beat.discord.Shown?
function Discord:tell(shown)
	self.nonce = self.nonce + 1
	self.sent = shown ~= nil
	assert(self.ipc):send({
		cmd = "SET_ACTIVITY", nonce = tostring(self.nonce),
		args = { pid = Ipc.pid(), activity = shown ~= nil and presence.activity(shown) or nil }
	})
end

---@param messages table<string, unknown>[]
---@param now number
function Discord:hear(messages, now)
	for _, message in ipairs(messages) do
		local data = message.data --[[@as table<string, unknown>?]]
		if message.evt == "READY" then
			local user = data?.user --[[@as table<string, unknown>?]]
			local name = type(user?.global_name) == "string" and user?.global_name or user?.username
			-- Vesktop answers without saying who it is.
			self.status, self.person, self.problem = "connected", type(name) == "string" and name:lower() ~= "arrpc" and name or nil, nil
			self.dueAt = now
		elseif message.code ~= nil then
			-- It ends the talk itself after this: there is no such application.
			self.status, self.problem = "refused", tostring(message.message)
		elseif message.evt == "ERROR" then
			self.problem = tostring(data?.message)
		end
	end
end

--- Keeps the connection. There is only one while something plays or is shown.
---@param now number
---@param isWanted boolean
function Discord:connect(now, isWanted)
	local application = self:applicationId()
	if self.ipc ~= nil and self.application ~= application then
		self:disconnect()
		self.retryAt, self.status = 0, "waiting"
	end
	local ipc = self.ipc
	if ipc ~= nil then
		self:hear(ipc:receive(), now)
		if not ipc.isOpen then
			self:disconnect()
			if self.status ~= "refused" then self.status = "waiting" end
			self.retryAt = now + RETRY
		end
	elseif isWanted and now >= self.retryAt then
		self.retryAt = now + RETRY
		self.ipc = Ipc.open(application)
		if self.ipc ~= nil then
			self.application, self.status = application, "connecting"
		elseif self.status ~= "refused" then
			self.status = "waiting"
		end
	end
end

---@param now number
---@return boolean changed
---@return number|false busy
function Discord:step(now)
	local track, player = self.playback:current(), self.playback.player
	local isPlaying = track ~= nil and player:isPlaying()
	local trackId, revision = track?.id, self.settings.revision
	local startedAt = os.time() - (track ~= nil and player:position() or 0)
	if trackId ~= self.trackId or isPlaying ~= self.isPlaying or isPlaying and math.abs(startedAt - self.startedAt) > JUMP then
		self.trackId, self.isPlaying, self.startedAt = trackId, isPlaying, startedAt
		self.dueAt = now + SETTLE
	end
	if revision ~= self.revision then
		self.revision = revision
		self.dueAt = math.max(self.dueAt or 0, now + SETTLE_TYPING)
	end

	local status, person, problem = self.status, self.person, self.problem
	self:connect(now, isPlaying)
	local hasChanged = status ~= self.status or person ~= self.person or problem ~= self.problem
	if self.status ~= "connected" then return hasChanged, self.ipc ~= nil and 0.1 or isPlaying and RETRY or false end

	if self.dueAt == nil and self.coverAt ~= nil and now >= self.coverAt then
		local cover = self.cover
		self:shown(now)
		if self.cover ~= cover then self.dueAt = now end
	end
	if self.dueAt == nil then return hasChanged, self.coverAt ~= nil and self.coverAt - now or false end
	if now < self.dueAt then return hasChanged, self.dueAt - now end
	local sent = self.sentAt
	if #sent >= MOST and now - assert(sent[1]) < WITHIN then
		self.dueAt = assert(sent[1]) + WITHIN
		return hasChanged, self.dueAt - now
	end
	self.dueAt = nil
	local shown = self:shown(now)
	if shown ~= nil or self.sent then
		self:tell(shown)
		sent[#sent + 1] = now
		if #sent > MOST then table.remove(sent, 1) end
	end
	return hasChanged, self.coverAt ~= nil and self.coverAt - now or false
end

--- What was shown goes with the app.
function Discord:close() self:disconnect() end

return Discord
