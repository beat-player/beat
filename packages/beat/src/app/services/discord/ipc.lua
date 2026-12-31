-- The way to the Discord app on this computer: a socket, or on Windows a pipe, that it listens on while it runs. Nothing
-- here ever waits. What it says is a length and some JSON.
local ffi = require("ffi")
local json = require("json")
local env = require("env")

---@class beat.discord.Ipc
---@field handle unknown
---@field received string # What came in that is not a whole message yet
---@field isOpen boolean
local Ipc = {}
Ipc.__index = Ipc

local HANDSHAKE, FRAME, CLOSE, PING, PONG = 0, 1, 2, 3, 4
local HEADER = 8
-- More than it ever has to say.
local MOST = 1024 * 1024
local isWindows, isMac = jit.os == "Windows", jit.os == "OSX"
local buffer = ffi.new("uint8_t[?]", 16384)

---@class beat.discord.Pipe
---@field open fun(name: string): unknown?
---@field write fun(handle: unknown, bytes: string): boolean
---@field read fun(handle: unknown): string? # What there is, which can be nothing; nil once it is gone
---@field close fun(handle: unknown)
---@field pid fun(): number

---@return beat.discord.Pipe
local function windowsPipe()
	ffi.cdef([[
		void* beat_discord_create(const char*, unsigned long, unsigned long, void*, unsigned long, unsigned long, void*) __asm__("CreateFileA");
		int beat_discord_write(void*, const void*, unsigned long, unsigned long*, void*) __asm__("WriteFile");
		int beat_discord_read(void*, void*, unsigned long, unsigned long*, void*) __asm__("ReadFile");
		int beat_discord_peek(void*, void*, unsigned long, unsigned long*, unsigned long*, unsigned long*) __asm__("PeekNamedPipe");
		int beat_discord_close(void*) __asm__("CloseHandle");
		unsigned long beat_discord_pid(void) __asm__("GetCurrentProcessId");
	]])
	local kernel, count = ffi.load("kernel32"), ffi.new("unsigned long[1]")
	return {
		open = function(name)
			-- To read and write, and it has to be there.
			local handle = kernel.beat_discord_create("\\\\.\\pipe\\" .. name, 0xC0000000, 0, nil, 3, 0, nil)
			return tonumber(ffi.cast("intptr_t", handle)) ~= -1 and handle or nil
		end,
		write = function(handle, bytes) return kernel.beat_discord_write(handle, bytes, #bytes, count, nil) ~= 0 and count[0] == #bytes end,
		read = function(handle)
			if kernel.beat_discord_peek(handle, nil, 0, nil, count, nil) == 0 then return nil end
			if count[0] == 0 then return "" end
			if kernel.beat_discord_read(handle, buffer, math.min(assert(tonumber(count[0])), 16384), count, nil) == 0 then return nil end
			return ffi.string(buffer, assert(tonumber(count[0])))
		end,
		close = function(handle) kernel.beat_discord_close(handle) end,
		pid = || -> assert(tonumber(kernel.beat_discord_pid()))
	}
end

---@return beat.discord.Pipe
local function unixSocket()
	ffi.cdef([[
		int beat_discord_socket(int, int, int) __asm__("socket");
		int beat_discord_connect(int, const void*, unsigned int) __asm__("connect");
		long beat_discord_send(int, const void*, size_t, int) __asm__("send");
		long beat_discord_recv(int, void*, size_t, int) __asm__("recv");
		int beat_discord_option(int, int, int, const void*, unsigned int) __asm__("setsockopt");
		int beat_discord_close(int) __asm__("close");
		int beat_discord_pid(void) __asm__("getpid");
	]])
	local C, AGAIN = ffi.C, isMac and 35 or 11
	-- A write to one that is gone is an answer rather than the end of the app.
	local dontWait, noSignal = isMac and 0x80 or 0x40, isMac and 0 or 0x4000
	local longest = isMac and 103 or 107

	--- Where it can be, which depends on how Discord was installed.
	---@return string[]
	local function foldersOf()
		local folders, seen = {}, {} ---@type string[], table<string, true>
		for _, name in ipairs({ "XDG_RUNTIME_DIR", "TMPDIR", "TMP", "TEMP" }) do
			local folder = (env.var(name) or ""):gsub("/+$", "")
			if folder ~= "" and not seen[folder] then
				folders[#folders + 1], seen[folder] = folder, true
			end
		end
		if not seen["/tmp"] then folders[#folders + 1] = "/tmp" end
		return folders
	end

	---@param at string
	---@return number?
	local function connect(at)
		if #at > longest then return nil end
		local handle = C.beat_discord_socket(1, 1, 0)
		if handle < 0 then return nil end
		local address = ffi.new("uint8_t[?]", longest + 3)
		if isMac then
			address[0], address[1] = #at + 3, 1
			C.beat_discord_option(handle, 0xffff, 0x1022, ffi.new("int[1]", 1), 4)
		else
			ffi.cast("uint16_t*", address)[0] = 1
		end
		ffi.copy(address + 2, at)
		if C.beat_discord_connect(handle, address, #at + 3) ~= 0 then
			C.beat_discord_close(handle)
			return nil
		end
		return handle
	end

	return {
		open = function(name)
			for _, folder in ipairs(foldersOf()) do
				for _, inside in ipairs({ "", "app/com.discordapp.Discord/", "snap.discord/", "app/dev.vencord.Vesktop/", ".flatpak/com.discordapp.Discord/xdg-run/", ".flatpak/dev.vencord.Vesktop/xdg-run/" }) do
					local handle = connect(folder .. "/" .. inside .. name)
					if handle ~= nil then return handle end
				end
			end
			return nil
		end,
		write = function(handle, bytes) return tonumber(C.beat_discord_send(handle, bytes, #bytes, dontWait + noSignal)) == #bytes end,
		read = function(handle)
			local count = assert(tonumber(C.beat_discord_recv(handle, buffer, 16384, dontWait)))
			if count > 0 then return ffi.string(buffer, count) end
			return count < 0 and ffi.errno() == AGAIN and "" or nil
		end,
		close = function(handle) C.beat_discord_close(handle) end,
		pid = || -> assert(tonumber(C.beat_discord_pid()))
	}
end

local pipe ---@type beat.discord.Pipe?

--- What this process is called by the system, which Discord watches so that nothing is shown of an app that is gone.
---@return number
function Ipc.pid() return assert(pipe).pid() end

---@param value number
---@return string
local function word(value) return string.char(value % 256, math.floor(value / 256) % 256, math.floor(value / 65536) % 256, math.floor(value / 16777216) % 256) end

---@param bytes string
---@param at number
---@return number
local function wordAt(bytes, at)
	local a, b, c, d = bytes:byte(at, at + 3)
	return assert(a) + assert(b) * 256 + assert(c) * 65536 + assert(d) * 16777216
end

--- Goes to the Discord that runs, if one does, and says which application this is.
---@param application string
---@return beat.discord.Ipc?
function Ipc.open(application)
	if pipe == nil then pipe = isWindows and windowsPipe() or unixSocket() end
	for at = 0, 9 do
		local handle = pipe.open("discord-ipc-" .. at)
		if handle ~= nil then
			local self = setmetatable({ handle = handle, received = "", isOpen = true }, Ipc)
			if self:write(HANDSHAKE, { v = 1, client_id = application }) then return self end
		end
	end
	return nil
end

---@param kind number
---@param message table<string, unknown>|string
---@return boolean
function Ipc:write(kind, message)
	if not self.isOpen then return false end
	local bytes = type(message) == "string" and message or json.encode(message)
	if not assert(pipe).write(self.handle, word(kind) .. word(#bytes) .. bytes) then
		self:close()
		return false
	end
	return true
end

---@param message table<string, unknown>
---@return boolean
function Ipc:send(message) return self:write(FRAME, message) end

--- What it said since the last time. It is closed once this is the last of it.
---@return table<string, unknown>[]
function Ipc:receive()
	local messages = {} ---@type table<string, unknown>[]
	while self.isOpen do
		local more = assert(pipe).read(self.handle)
		if more == nil then
			self:close()
		elseif more == "" then
			break
		else
			self.received = self.received .. more
		end
	end
	while #self.received >= HEADER do
		local kind, length = wordAt(self.received, 1), wordAt(self.received, 5)
		if length > MOST then
			self:close()
			break
		end
		if #self.received < HEADER + length then break end
		local bytes = self.received:sub(HEADER + 1, HEADER + length)
		self.received = self.received:sub(HEADER + length + 1)
		if kind == PING then
			self:write(PONG, bytes)
		else
			local ok, said = pcall(|| -> json.decode(bytes):unpack())
			if ok and type(said) == "table" then messages[#messages + 1] = said --[[@as table<string, unknown>]] end
			if kind == CLOSE then self:close() end
		end
	end
	return messages
end

function Ipc:close()
	if not self.isOpen then return end
	self.isOpen = false
	assert(pipe).close(self.handle)
end

return Ipc
