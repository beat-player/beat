-- The notification-area icon a minimized window goes to when the setting asks for it. While the
-- window sits there the icon's tooltip names the track and its menu mirrors the player bar's
-- controls, so every message the app finishes delivering checks whether either changed.
local logo = require("beat.app.logo")

---@class beat.TrayService: beat.Service
---@field playback beat.PlaybackService
---@field settings beat.SettingsService
---@field window fun(): (wonderland.RenderWindow & beat.WindowCalls)?
---@field shown boolean # True while the icon is in the notification area
---@field trackId number? # What the icon was last built from, so an unchanged message does not build it again
---@field title string?
---@field artist string?
---@field playing boolean?
---@field icon table?
local Tray = {}
Tray.__index = Tray
Tray.needs = { "playback", "settings", "window", "settled" }

---@class beat.TrayDeps
---@field playback beat.PlaybackService
---@field settings beat.SettingsService
---@field window fun(): (wonderland.RenderWindow & beat.WindowCalls)?
---@field settled beat.Signal<nil>

---@param deps beat.TrayDeps
---@return beat.TrayService
function Tray.new(deps)
	local self = setmetatable(
		{ playback = deps.playback, settings = deps.settings, window = deps.window, shown = false },
		Tray
	)
	deps.settled:connect(function() self:update() end)
	return self
end

--- Hands the window the icon, tooltip and menu for what is loaded and playing, and records what it
--- was built from. The tooltip names the track; the menu mirrors the player bar's controls, in the
--- order a menu reads.
---@param self beat.TrayService
---@param window wonderland.RenderWindow & beat.WindowCalls
---@param icon { width: number, height: number, rgba: string }
---@param current beat.Track?
---@param playing boolean
---@return boolean # False where the desktop has no place for it
local function put(self, window, icon, current, playing)
	local tooltip = "beat"
	if current ~= nil then
		tooltip = current.artist ~= "" ? (current.title .. " – " .. current.artist) : current.title
	end
	local isShown = window:setTray(
		{
			icon = { width = icon.width, height = icon.height, rgba = icon.rgba },
			tooltip = tooltip,
			menu = {
				{ id = "toggle", label = playing ? "Pause" : "Play" },
				{ id = "next", label = "Next" },
				{ id = "previous", label = "Previous" },
				{ separator = true },
				{ id = "show", label = "Show beat", default = true },
				{ id = "quit", label = "Quit" }
			}
		}
	)
	self.trackId = current?.id
	self.title = current?.title
	self.artist = current?.artist
	self.playing = playing
	self.icon = icon
	return isShown ~= false
end

--- Keeps the icon in step with what is loaded and playing. Only while it is showing: a window
--- that was never minimized has no icon to update. Messages arrive every time the player moves,
--- and the menu shows only a track's name and its play state: an unchanged tray is left alone
--- rather than built again for a tooltip that reads the same.
function Tray:update()
	if not self.shown then return end
	local window = self.window()
	if window == nil or window.setTray == nil then return end

	local current = self.playback:current()
	local playing = self.playback.player:isPlaying()
	local icon = logo()
	if icon == nil then return end
	local sameTrack = current?.id == self.trackId and current?.title == self.title and current?.artist == self.artist
	if icon == self.icon and sameTrack and playing == self.playing then return end
	-- A panel that went away takes the icon with it, and the window would be out of reach.
	if not put(self, window, icon, current, playing) then self:show(window) end
end

--- A minimized window goes off the screen and the taskbar, with its loop, media keys and sound
--- still running, and the icon that brings it back goes into the notification area. False when
--- the setting is off or the desktop has no tray, and the window is left alone.
---@param window wonderland.RenderWindow & beat.WindowCalls
---@return boolean
function Tray:minimize(window)
	if not self.settings.values.minimizeToTray then return false end
	local hide = window.hide
	if hide == nil or window.setTray == nil then return false end
	local icon = logo()
	if icon == nil then return false end
	local current = self.playback:current()
	local playing = self.playback.player:isPlaying()
	if not put(self, window, icon, current, playing) then
		if window.removeTray ~= nil then window:removeTray() end
		return false
	end
	hide(window)
	self.shown = true
	return true
end

--- Brings a hidden window back, restored and in front, and takes the icon away. A click on the
--- icon and the menu's default item both come here.
---@param window wonderland.RenderWindow & beat.WindowCalls
function Tray:show(window)
	self.shown = false
	self.icon = nil
	if window.show ~= nil then window:show() end
	if window.removeTray ~= nil then window:removeTray() end
end

--- What another launch of beat asks for: this copy's window, in front -- out of the tray if it is
--- there, up from the taskbar if it is minimized. A backend that cannot raise a window leaves it
--- where it is.
---@param window wonderland.RenderWindow & beat.WindowCalls
function Tray:bringForward(window)
	if self.shown then
		self:show(window)
	elseif window.show ~= nil then
		window:show()
	end
end

return Tray
