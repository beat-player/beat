-- Last.fm, on its own: the desktop client and the scrobbler that decides when a track has been
-- heard. Playback plays and knows nothing about it; this service reads what playback is doing
-- every tick, so a scrobble is the track actually playing rather than what a control asked for.
-- Its connection state is in settings and its only way of speaking is a toast (and a request that
-- settings be saved), so a library change or a new queue cannot leave it holding stale state.
local Scrobbler = require("beat.app.services.lastfm.scrobbler")
local LastfmClient = require("beat.app.services.lastfm.client")

--- The messages this service answers, each with the handler that takes it.
---@class beat.LastfmMessageHandlers
---@field lastfmConnect fun(self: beat.LastfmService, message: beat.LastfmConnectMessage)
---@field lastfmCancel fun(self: beat.LastfmService, message: beat.LastfmCancelMessage)
---@field lastfmOpenAuth fun(self: beat.LastfmService, message: beat.LastfmOpenAuthMessage)
---@field lastfmDisconnect fun(self: beat.LastfmService, message: beat.LastfmDisconnectMessage)
---@field lastfmEnabled fun(self: beat.LastfmService, message: beat.LastfmEnabledMessage)

---@class beat.LastfmService: beat.Service
---@field on beat.LastfmMessageHandlers?
---@field client beat.LastfmClient
---@field scrobbler beat.Scrobbler
---@field settings beat.SettingsService
---@field toasts beat.ToastsService
---@field playback beat.PlaybackService
---@field system beat.SystemService
local Lastfm = {}
Lastfm.__index = Lastfm
Lastfm.needs = { "settings", "toasts", "playback", "system" }

---@param deps {
--- settings: beat.SettingsService,
--- toasts: beat.ToastsService,
--- playback: beat.PlaybackService,
--- system: beat.SystemService,
--- }
---@return beat.LastfmService
function Lastfm.new(deps)
	local self = setmetatable(
		{
			settings = deps.settings,
			toasts = deps.toasts,
			playback = deps.playback,
			system = deps.system,
			scrobbler = Scrobbler.new()
		},
		Lastfm
	)

	-- Last.fm keeps its own authorisation state, so the handlers are the only way it says anything
	-- to the rest of the app: a toast, and a request to write what it just changed in settings.
	-- Opening the authorization page is a link like any other, so it goes through the service that
	-- owns that rather than a second copy of the platform's browser command.
	self.client = LastfmClient.new(
		self.settings.values,
		{ onToast = |text, tone| -> self.toasts:show(text, tone), onSave = || -> self.settings:save() },
		{ openBrowser = |url| -> self.system:open(url) }
	)

	return self
end

--- The Last.fm card's controls. Every one of them moves the client rather than this service, so
--- what the card shows is the state the client reports on the next tick.
Lastfm.on = {
	---@param self beat.LastfmService
	---@param message beat.LastfmConnectMessage
	lastfmConnect = function(self, message) self.client:connect() end,

	---@param self beat.LastfmService
	---@param message beat.LastfmCancelMessage
	lastfmCancel = function(self, message) self.client:cancelAuth() end,

	---@param self beat.LastfmService
	---@param message beat.LastfmOpenAuthMessage
	lastfmOpenAuth = function(self, message)
		if not self.client:openAuthPage() then
			self.toasts:show("Could not open a browser for Last.fm", "error")
		end
	end,

	---@param self beat.LastfmService
	---@param message beat.LastfmDisconnectMessage
	lastfmDisconnect = function(self, message) self.client:disconnect() end,

	---@param self beat.LastfmService
	---@param message beat.LastfmEnabledMessage
	lastfmEnabled = function(self, message)
		self.settings.values.lastfmEnabled = message.value == true
		self.settings:changed()
	end
}

--- What playback has been doing since the last tick: a listen that reached the scrobbler's
--- threshold is sent, and what is playing is reported. While a request it started is still out the
--- ticker comes back four times a second: the answer has nothing on screen moving.
function Lastfm:step(_now)
	local changed = false
	local current = self.playback:current()
	-- What is scrobbled is what was heard: a track still loading or buffering is not a listen yet.
	local playing = self.playback.player:isAudible()
	self.scrobbler:update(current, self.playback.player:position(), playing, os.time())
	if self.client:update(current, playing, self.scrobbler:take()) then changed = true end
	return changed, self.client:isBusy() and 0.25 or false
end

--- The libcurl handle goes when the app is set up again, so a test that makes many apps does not
--- keep one alive per app.
function Lastfm:close()
	self.client:close()
end

return Lastfm
