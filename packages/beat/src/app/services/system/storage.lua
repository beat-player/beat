-- Deleting and rewriting music files another app put in the phone's shared storage.
--
-- Android's scoped storage lets an app delete or change a file in Music/ only if it created the
-- file itself. One copied from a computer, downloaded by another app or made by an earlier install
-- is refused with a permission error. MediaStore can ask the person to allow it, for a whole set of
-- files in one system prompt (android/beat/Storage.java): a delete the person allows is done by
-- Android itself, and a write they allow lets the app open those files for writing by their paths.
--
-- So the callers try first -- the files beat made itself need no prompt -- and hand what was
-- refused here, once per action, however many files that is. Off Android there is no bridge and
-- `ask` answers false at once: the desktop never prompts.
local platform = require("beat.platform")

---@alias beat.StorageAnswer "approved"|"denied"|"error"

--- What the Java side is reached through; a test hands its own.
---@class beat.StorageBridge
---@field send fun(self: beat.StorageBridge, command: string): string?
---@field poll fun(self: beat.StorageBridge): string?, string?

---@class beat.StorageAsk
---@field kind "delete"|"write"
---@field paths string[]
---@field onAnswer fun(answer: beat.StorageAnswer, detail: string?)

---@class beat.StorageService: beat.Service
---@field bridge beat.StorageBridge|false|nil # False once loading it failed, so it is not tried again
---@field asking beat.StorageAsk? # The prompt on screen
---@field waiting beat.StorageAsk[] # Asks made while another prompt was open
local Storage = {}
Storage.__index = Storage
Storage.needs = {}

-- How often a prompt still open is checked: the answer comes from a person.
local POLL_INTERVAL = 0.25

---@return beat.StorageService
function Storage.new()
	return setmetatable({ bridge = nil, asking = nil, waiting = {} }, Storage)
end

--- Whether a failed delete or write was refused for permission: EPERM or EACCES, as the C
--- library words them. On a phone that is scoped storage guarding a file beat did not create; a
--- desktop's is the user's own file mode, and `ask` answers false there, so no prompt follows.
---@param err string?
---@return boolean
function Storage.refused(err)
	if err == nil then return false end
	return err:find("Operation not permitted", 1, true) ~= nil or err:find("Permission denied", 1, true) ~= nil
end

---@class beat.StorageJavaBridge: beat.StorageBridge
---@field jni beat.DexJni
---@field instance unknown
---@field entry string?
---@field pollInFrame fun()

---@return beat.StorageBridge?
---@return string? err
local function load()
	local AndroidApi = require("beat.app.services.system.android_api")
	local dex = require("beat.app.services.system.dex")
	local android = AndroidApi.load()
	if android == nil then return nil, "androidapi is not installed" end
	local jni = android.jni
	local activity = android.activity()
	if activity == nil then return nil, "no activity" end
	local instance, err = jni.frame(function()
		local class = dex.class(jni, activity, "beat.Storage")
		local made = jni.call(class, "java/lang/Class", "newInstance", "()Ljava/lang/Object;", "object")
		jni.call(made, "java/util/function/Consumer", "accept", "(Ljava/lang/Object;)V", "void", activity.clazz)
		return jni.global(made)
	end, 8)
	if instance == nil then return nil, tostring(err or "Storage did not load") end
	---@type beat.StorageJavaBridge
	local bridge = { jni = jni, instance = instance, entry = nil, pollInFrame = function() end }
	bridge.pollInFrame = function()
		local value = jni.call(instance, "java/util/function/Supplier", "get", "()Ljava/lang/Object;", "object")
		if value ~= nil then bridge.entry = jni.tostring(value) end
	end
	function bridge.send(_, command)
		local _, sendErr = jni.frame(function()
			jni.call(instance, "java/util/function/Consumer", "accept", "(Ljava/lang/Object;)V", "void", jni.string(command))
		end, 4)
		return sendErr ~= nil and tostring(sendErr) or nil
	end
	function bridge.poll(_)
		bridge.entry = nil
		local _, pollErr = jni.frame(bridge.pollInFrame, 4)
		if pollErr ~= nil then return "error", tostring(pollErr) end
		local entry = bridge.entry
		if entry == nil then return nil end
		return entry:match("^([^\n]*)\n?(.*)$")
	end
	return bridge
end

--- The bridge, loaded the first time a file is refused. Nil off Android.
---@return beat.StorageBridge?
function Storage:loaded()
	local bridge = self.bridge
	if bridge == false then return nil end
	if bridge ~= nil then return bridge end
	if not platform.android then return nil end
	local made, err = load()
	if made == nil then
		require("beat.log").write("warn", "no storage bridge: " .. tostring(err))
		self.bridge = false
		return nil
	end
	self.bridge = made
	return made
end

---@param self beat.StorageService
---@param ask beat.StorageAsk
local function start(self, ask)
	local bridge = assert(self:loaded())
	self.asking = ask
	require("beat.log").write("info", "asking to " .. ask.kind .. " " .. #ask.paths .. " file(s) another app made")
	local err = bridge:send(ask.kind .. "\n" .. table.concat(ask.paths, "\n"))
	if err ~= nil then
		self.asking = nil
		ask.onAnswer("error", err)
	end
end

--- Asks the person to let beat delete or change these files, in one system prompt. The answer
--- comes to `onAnswer` from a later step: "approved" (for a delete, with the paths still there
--- after it, one per line), "denied", or "error" and why. False when this platform cannot ask --
--- a desktop, Android before 11 -- and nothing was asked.
---@param kind "delete"|"write"
---@param paths string[]
---@param onAnswer fun(answer: beat.StorageAnswer, detail: string?)
---@return boolean asked
function Storage:ask(kind, paths, onAnswer)
	if #paths == 0 or self:loaded() == nil then return false end
	local ask = { kind = kind, paths = paths, onAnswer = onAnswer }
	if self.asking ~= nil then
		self.waiting[#self.waiting + 1] = ask
	else
		start(self, ask)
	end
	return true
end

---@return boolean? changed
---@return number? busy
function Storage:step()
	local ask = self.asking
	if ask == nil then return nil end
	local bridge = assert(self:loaded())
	local kind, detail = bridge:poll()
	if kind == nil then return false, POLL_INTERVAL end
	self.asking = nil
	if kind == "unsupported" then
		kind, detail = "error", "Android before 11 cannot ask for this"
	elseif kind ~= "approved" and kind ~= "denied" then
		kind = "error"
	end
	require("beat.log").write("info", ask.kind .. " request " .. kind .. (detail ~= nil and detail ~= "" and (": " .. detail) or ""))
	ask.onAnswer(kind --[[@as beat.StorageAnswer]], detail ~= "" and detail or nil)
	local nextAsk = table.remove(self.waiting, 1)
	if nextAsk ~= nil then start(self, nextAsk) end
	return true, self.asking ~= nil and POLL_INTERVAL or nil
end

return Storage
