-- The volume bubble, opened from the now-playing controls. It is a panel beside the transport
-- rather than a child of the volume button, and the now-playing screen offsets it there.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local popup = require("beat.app.components.popup")
local slider = require("beat.app.components.slider")

local div, sty = wonderland.div, wonderland.sty

---@class beat.VolumeAnchor
---@field width number
---@field height number
---@field x number
---@field y number

---@class beat.VolumeState: beat.OverlayState
---@field anchor beat.VolumeAnchor?

---@class beat.VolumeOverlay: beat.OverlaySurface
local volume = { light = true, anchored = true, leaves = true }

-- What moving the bubble's slider asks for, made once rather than on every frame the bubble is
-- drawn.
---@param value number
---@return table
local function volumeChanged(value)
	return { type = "volume", value = value }
end

function volume.new()
	---@type beat.VolumeState
	return {}
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.VolumeState>
---@param message beat.AnyMessage
function volume.update(app, overlay, message)
	if message.type == "toggleVolume" then
		-- The volume button closes what it opened rather than opening a second bubble.
		app:close(overlay)
		return true
	elseif message.type == "volume" then
		-- The slider is this panel's own control. A light overlay closes on a message it does not
		-- take, so a drag keeps the bubble open and the change is made here.
		app.services.playback:setVolume(message.value)
		return true
	elseif message.type == "mute" then
		app.services.playback:toggleMute()
		return true
	end
	return false
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.VolumeState>
---@param window wonderland.RenderWindow
---@return wonderland.Element?
function volume.view(app, overlay, window)
	local state = overlay.state
	local opts = state.anchor
	if opts == nil then return nil end
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local muted = app.services.settings.values.isMuted
	local padding = theme:px(10)
	local side = padding - theme:stroke("menus")
	local muteSize = theme:px(22)
	local gap = theme:px(8)
	local sliderWidth = opts.width - padding * 2 - muteSize - gap

	local panel = div()
		:style(
			theme:fill(sty()
				:w(opts.width):h(opts.height):row():align("center"):gap(gap):pad(0, side, 0, side)
				:radius(theme:radius("md", "menus")), "menu"):border(theme:stroke("menus"), theme:color("border"))
		):onClick({ type = "keep" })
		:children(
			{
				ui.iconButton(ctx, { name = muted ? "mute" : "volume", size = muteSize, onClick = { type = "mute" } }),
				slider.view(
					app,
					{
						width = sliderWidth,
						value = muted ? 0 : app.services.settings.values.volume,
						min = 0,
						max = 1,
						onchange = volumeChanged,
						instance = app.services.settings,
						trackColour = theme:color("text", 0.12),
						fillColour = theme:color("muted"),
						thumbColour = theme:color("text"),
						thumbSize = theme:px(12)
					}
				)
			}
		)
	return popup.view(app, {
		panel = panel,
		x = opts.x,
		y = opts.y,
		width = opts.width,
		height = opts.height,
		grows = opts.y < 0 and "up" or "down"
	})
end

return volume
