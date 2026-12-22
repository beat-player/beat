-- The phone's side of saving and picking files: android/beat/Documents.java saves a backup into the
-- shared Download folder through MediaStore and opens any file through the system's document picker,
-- copying it into the app's cache under its own name. Scoped storage gives an app no other way to
-- read a file it did not write itself. Off Android, or in a build without the class, `load` answers
-- nil and the caller keeps to the desktop's dialogs.
local AndroidApi = require("beat.app.services.system.android_api")
local dex = require("beat.app.services.system.dex")

---@class beat.DocumentsBridge
---@field jni beat.DexJni
---@field instance unknown
---@field entry string?
---@field pollInFrame fun()
local Bridge = {}
Bridge.__index = Bridge

local documents = {}

-- One bridge for the whole process: the picker answers to the last one made, so a second would take
-- the first one's answers.
---@type beat.DocumentsBridge?
local shared

--- Loads Documents out of the app's dex and attaches the activity to it.
---@return beat.DocumentsBridge? bridge
---@return string? err
function documents.load()
	if shared ~= nil then return shared end
	local android = AndroidApi.load()
	if android == nil then return nil, "androidapi is not installed" end
	local jni = android.jni
	local activity = assert(android.activity())
	local instance, err = jni.frame(function()
		local class = dex.class(jni, activity, "beat.Documents")
		local made = jni.call(class, "java/lang/Class", "newInstance", "()Ljava/lang/Object;", "object")
		jni.call(made, "java/util/function/Consumer", "accept", "(Ljava/lang/Object;)V", "void", activity.clazz)
		return jni.global(made)
	end, 8)
	if instance == nil then return nil, tostring(err or "Documents did not load") end
	local bridge = setmetatable({ jni = jni, instance = instance, entry = nil }, Bridge)
	bridge.pollInFrame = function()
		local value = jni.call(instance, "java/util/function/Supplier", "get", "()Ljava/lang/Object;", "object")
		if value ~= nil then bridge.entry = jni.tostring(value) end
	end
	shared = bridge
	return bridge
end

---@param command string
---@return string? err
function Bridge:send(command)
	local jni, instance = self.jni, self.instance
	local _, err = jni.frame(function()
		jni.call(instance, "java/util/function/Consumer", "accept", "(Ljava/lang/Object;)V", "void", jni.string(command))
	end, 4)
	return err ~= nil and tostring(err) or nil
end

--- Shows the system's document picker; its answer comes back through `poll`.
---@return string? err
function Bridge:open()
	-- An answer nobody waited for, from a picker its page was closed under, is not this one's.
	while self:poll() ~= nil do end
	return self:send("open")
end

--- Saves `source` into the Download folder as `name`; where it went comes back through `poll`.
---@param source string
---@param name string
---@return string? err
function Bridge:save(source, name)
	return self:send("save\n" .. source .. "\n" .. name)
end

--- One answer, if one has arrived: the kind ("opened", "saved", "cancelled", "error") and its
--- detail (the copied file, where the save went, or why it failed).
---@return string? kind
---@return string? detail
function Bridge:poll()
	self.entry = nil
	local _, err = self.jni.frame(self.pollInFrame, 4)
	if err ~= nil then return "error", tostring(err) end
	local entry = self.entry
	if entry == nil then return nil end
	local kind, detail = entry:match("^([^\n]*)\n?(.*)$")
	return kind, detail
end

return documents
