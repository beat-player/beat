-- The system's dialog for one picture: a cover, or what an artist looks like. Whoever is open when it is answered hears
-- of it as `coverPicked`.
local Picker = require("beat.app.services.system.picker")
local platform = require("beat.platform")

-- How often a dialog still waiting for an answer is checked.
local INTERVAL = 0.25

---@class beat.ImagePickService: beat.Service
---@field toasts beat.ToastsService
---@field emit fun(message: beat.Message)
---@field window fun(): winit.Window?
---@field pick beat.FolderPick? # While it is open
local ImagePick = {}
ImagePick.__index = ImagePick
ImagePick.needs = { "toasts", "emit", "window" }

---@param deps { toasts: beat.ToastsService, emit: fun(message: beat.Message), window: fun(): winit.Window? }
---@return beat.ImagePickService
function ImagePick.new(deps) return setmetatable({ toasts = deps.toasts, emit = deps.emit, window = deps.window }, ImagePick) end

---@return boolean? changed
---@return boolean|number? busy
function ImagePick:step()
	local pick = self.pick
	if pick == nil then return nil end
	local chosen, status = Picker.poll(pick)
	if chosen == nil and status == nil then return false, INTERVAL end
	self.pick = nil
	if chosen ~= nil then
		self.emit({ type = "coverPicked", path = chosen })
	elseif status == "no-picker" then
		self.toasts:show(platform.android and "No document picker is available on this device" or "No file picker is available on this device", "error")
	elseif status == "failed" then
		self.toasts:show("Could not read that file", "error")
	end
	return true
end

function ImagePick:close()
	local pick = self.pick
	self.pick = nil
	if pick ~= nil then Picker.cancel(pick) end
end

function ImagePick:release() self:close() end

ImagePick.on = {
	---@param self beat.ImagePickService
	---@param _message beat.CoverPickMessage
	coverPick = function(self, _message)
		if self.pick ~= nil then return end
		self.pick = Picker.startFile(self.window(), { title = "Choose image", filters = { { name = "Images", extensions = { "png", "jpg", "jpeg" } } } })
	end
}

return ImagePick
