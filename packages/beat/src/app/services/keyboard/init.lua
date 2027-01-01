-- Which key does what: the template that was chosen, and what was changed in it. Those are settings of the keyboard
-- plugin, each template with changes of its own, so trying another one loses nothing.
local keymap = require("beat.app.services.keyboard.keymap")

--- The messages this service answers, each with the handler that takes it.
---@class beat.KeyboardHandlers
---@field keyTemplate fun(self: beat.KeyboardService, message: beat.KeyTemplateMessage)
---@field keyWait fun(self: beat.KeyboardService, message: beat.KeyWaitMessage)
---@field keyReset fun(self: beat.KeyboardService, message: beat.KeyResetMessage)

---@class beat.KeyboardService: beat.Service
---@field on beat.KeyboardHandlers?
---@field settings beat.SettingsService
---@field map beat.Keymap
---@field waiting string? # The action the next key that is pressed is for
local Keyboard = {}
Keyboard.__index = Keyboard
Keyboard.needs = { "settings" }

---@param deps { settings: beat.SettingsService }
---@return beat.KeyboardService
function Keyboard.new(deps)
	local self = setmetatable({ settings = deps.settings }, Keyboard)
	self:read()
	return self
end

---@private
---@return { template: unknown, changed: table<string, table<string, string[]>> }
function Keyboard:values()
	local values = self.settings:plugin("keyboard")
	if type(values.changed) ~= "table" then values.changed = {} end
	return values --[[@as { template: unknown, changed: table<string, table<string, string[]>> }]]
end

---@private
function Keyboard:read()
	local values = self:values()
	self.map = keymap.compile(values.template, values.changed[keymap.template(values.template).id])
end

--- What was changed in the template that is on.
---@return table<string, string[]>
function Keyboard:changed() return self:values().changed[self.map.template.id] or {} end

--- Gives an action these keys, and takes them from whatever else had them.
---@param action string
---@param keys string[]
function Keyboard:set(action, keys)
	local values, id = self:values(), self.map.template.id
	local changed = values.changed[id] or {}
	values.changed[id] = changed
	for _, key in ipairs(keys) do
		local other = self.map.actions[key]
		if other ~= nil and other ~= action then
			local left = {} ---@type string[]
			for _, known in ipairs(self.map.keys[other] or {}) do
				if known ~= key then left[#left + 1] = known end
			end
			changed[other] = left
		end
	end
	changed[action] = keys
	self.settings:changed()
	self:read()
end

--- A key while the settings wait for one. Esc leaves it as it was, and Backspace is none.
---@param event beat.AppEvent
---@return boolean # Whether it was taken
function Keyboard:take(event)
	local action = self.waiting
	if action == nil then return false end
	local key = event.key --[[@as string]]
	if keymap.isModifier(key) then return true end
	self.waiting = nil
	if key == "backspace" then
		self:set(action, {})
	elseif key ~= "escape" then
		self:set(action, { keymap.written(event) })
	end
	return true
end

Keyboard.on = {
	---@param self beat.KeyboardService
	---@param message beat.KeyTemplateMessage
	keyTemplate = function(self, message)
		self:values().template, self.waiting = keymap.template(message.value).id, nil
		self.settings:changed()
		self:read()
	end,
	---@param self beat.KeyboardService
	---@param message beat.KeyWaitMessage
	keyWait = function(self, message) self.waiting = message.action end,
	---@param self beat.KeyboardService
	---@param message beat.KeyResetMessage
	keyReset = function(self, message)
		local changed = self:values().changed
		local id = self.map.template.id
		if message.action == nil then changed[id] = nil elseif changed[id] ~= nil then changed[id][message.action] = nil end
		self.waiting = nil
		self.settings:changed()
		self:read()
	end
}

return Keyboard
