-- Whether the system is set to dark. It is asked every second while a skin follows it, so each platform is asked in a
-- way that costs next to nothing: Windows, macOS and phones are read where they keep it, and the desktops of Linux say
-- so themselves when it changes, which is only listened for.
local ffi = require("ffi")
local fs = require("fs")
local jit = require("jit")
local platform = require("beat.platform")

local system = {}

--- Whether this platform can be asked at all.
system.supported = not platform.web

---@class beat.DarkSource
---@field read fun(): boolean? # Nothing while it isn't known
---@field close fun()?

local HKEY_CURRENT_USER = 0x80000001
local RRF_RT_REG_DWORD = 0x10

---@return beat.DarkSource?
local function windows()
	pcall(ffi.cdef, [[
		long RegGetValueA(void *key, const char *sub, const char *value, unsigned long flags, unsigned long *type, void *data, unsigned long *size);
	]])
	local ok, advapi = pcall(ffi.load, "advapi32")
	if not ok then return nil end
	local value, size = ffi.new("unsigned long[1]"), ffi.new("unsigned long[1]")
	local key = ffi.cast("void *", ffi.cast("intptr_t", ffi.cast("int32_t", HKEY_CURRENT_USER)))
	return {
		read = function()
			size[0] = 4
			local status = advapi.RegGetValueA(
				key, "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", "AppsUseLightTheme", RRF_RT_REG_DWORD, nil, value, size
			)
			if status ~= 0 then return nil end
			return value[0] == 0
		end
	}
end

local UTF8 = 0x08000100

--- macOS only has the setting while it is dark.
---@return beat.DarkSource?
local function mac()
	pcall(ffi.cdef, [[
		const void *CFStringCreateWithCString(const void *allocator, const char *text, uint32_t encoding);
		const void *CFPreferencesCopyAppValue(const void *key, const void *application);
		unsigned char CFPreferencesAppSynchronize(const void *application);
		extern const void *const kCFPreferencesAnyApplication;
		void CFRelease(const void *value);
	]])
	local ok, foundation = pcall(ffi.load, "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
	if not ok then return nil end
	local key = foundation.CFStringCreateWithCString(nil, "AppleInterfaceStyle", UTF8)
	local everyone = foundation.kCFPreferencesAnyApplication
	return {
		read = function()
			-- What was read before is kept until it is told to look again.
			foundation.CFPreferencesAppSynchronize(everyone)
			local value = foundation.CFPreferencesCopyAppValue(key, everyone)
			if value == nil then return false end
			foundation.CFRelease(value)
			return true
		end
	}
end

local DESKTOP = "org.freedesktop.portal.Desktop"
local DESKTOP_PATH = "/org/freedesktop/portal/desktop"
local SETTINGS = "org.freedesktop.portal.Settings"
local APPEARANCE, SCHEME = "org.freedesktop.appearance", "color-scheme"
local LISTEN = "type='signal',interface='" .. SETTINGS .. "',member='SettingChanged',arg0='" .. APPEARANCE .. "',arg1='" .. SCHEME .. "'"
local SESSION_BUS, TYPE_STRING, TYPE_VARIANT, TYPE_UINT = 0, 115, 118, 117
-- A desktop that is only starting its portal can take a while. Until the answer is in, the clock says which one it is.
local FIRST_ANSWER_MS = 400

--- The desktop portal, which says it the same way for GNOME, KDE and the rest: 1 is dark, 2 is light.
---@return beat.DarkSource?
local function portal()
	pcall(ffi.cdef, [[
		typedef struct { void *fields[32]; } beat_dbus_iter;
		void *dbus_bus_get_private(int type, void *error);
		void dbus_connection_set_exit_on_disconnect(void *connection, unsigned int value);
		void dbus_bus_add_match(void *connection, const char *rule, void *error);
		void *dbus_message_new_method_call(const char *destination, const char *path, const char *interface, const char *method);
		void *dbus_connection_send_with_reply_and_block(void *connection, void *message, int timeout, void *error);
		unsigned int dbus_connection_read_write(void *connection, int timeout);
		void *dbus_connection_pop_message(void *connection);
		unsigned int dbus_message_is_signal(void *message, const char *interface, const char *name);
		unsigned int dbus_message_iter_init(void *message, beat_dbus_iter *iter);
		void dbus_message_iter_init_append(void *message, beat_dbus_iter *iter);
		unsigned int dbus_message_iter_append_basic(beat_dbus_iter *iter, int type, const void *value);
		int dbus_message_iter_get_arg_type(beat_dbus_iter *iter);
		unsigned int dbus_message_iter_next(beat_dbus_iter *iter);
		void dbus_message_iter_recurse(beat_dbus_iter *iter, beat_dbus_iter *into);
		void dbus_message_iter_get_basic(beat_dbus_iter *iter, void *value);
		void dbus_message_unref(void *message);
		void dbus_connection_close(void *connection);
		void dbus_connection_unref(void *connection);
	]])
	local ok, dbus = pcall(ffi.load, "libdbus-1.so.3")
	if not ok then return nil end
	local connection = dbus.dbus_bus_get_private(SESSION_BUS, nil)
	if connection == nil then return nil end
	-- It would end the program with the desktop's session, before anything is saved.
	dbus.dbus_connection_set_exit_on_disconnect(connection, 0)
	local iters = { ffi.new("beat_dbus_iter"), ffi.new("beat_dbus_iter") }
	local word, text = ffi.new("uint32_t[1]"), ffi.new("const char *[1]")

	--- The number in there, which is in as many boxes as the portal felt like.
	---@param message ffi.cdata*
	---@return boolean?
	local function scheme(message)
		local iter, other = assert(iters[1]), assert(iters[2])
		if dbus.dbus_message_iter_init(message, iter) == 0 then return nil end
		-- A change says what changed first.
		while dbus.dbus_message_iter_get_arg_type(iter) == TYPE_STRING do dbus.dbus_message_iter_next(iter) end
		while dbus.dbus_message_iter_get_arg_type(iter) == TYPE_VARIANT do
			dbus.dbus_message_iter_recurse(iter, other)
			iter, other = other, iter
		end
		if dbus.dbus_message_iter_get_arg_type(iter) ~= TYPE_UINT then return nil end
		dbus.dbus_message_iter_get_basic(iter, word)
		return word[0] == 1
	end

	dbus.dbus_bus_add_match(connection, LISTEN, nil)
	local known ---@type boolean?
	local ask = dbus.dbus_message_new_method_call(DESKTOP, DESKTOP_PATH, SETTINGS, "Read")
	local iter = assert(iters[1])
	dbus.dbus_message_iter_init_append(ask, iter)
	for _, value in ipairs({ APPEARANCE, SCHEME }) do
		text[0] = value
		dbus.dbus_message_iter_append_basic(iter, TYPE_STRING, text)
	end
	local answer = dbus.dbus_connection_send_with_reply_and_block(connection, ask, FIRST_ANSWER_MS, nil)
	dbus.dbus_message_unref(ask)
	if answer ~= nil then
		known = scheme(answer)
		dbus.dbus_message_unref(answer)
	end

	return {
		read = function()
			if connection == nil then return known end
			if dbus.dbus_connection_read_write(connection, 0) == 0 then return known end
			local message = dbus.dbus_connection_pop_message(connection)
			while message ~= nil do
				if dbus.dbus_message_is_signal(message, SETTINGS, "SettingChanged") ~= 0 then
					local said = scheme(message)
					if said ~= nil then known = said end
				end
				dbus.dbus_message_unref(message)
				message = dbus.dbus_connection_pop_message(connection)
			end
			return known
		end,
		close = function()
			if connection == nil then return end
			dbus.dbus_connection_close(connection)
			dbus.dbus_connection_unref(connection)
			connection = nil
		end
	}
end

local STYLE_DARK = 2

---@return beat.DarkSource?
local function iphone()
	local ok, module = pcall(require, "objcapi")
	if not ok then return nil end
	local objc = module --[[@as beat.ObjcApi]]
	if not objc.available then return nil end
	local main, traits = objc.define("mainScreen", {}, "object"), objc.define("traitCollection", {}, "object")
	local style = objc.define("userInterfaceStyle", {}, "integer")
	local screen = objc.class("UIScreen")
	return {
		read = function()
			local said ---@type number?
			objc.pool(function()
				said = tonumber(style(traits(main(screen)) --[[@as unknown]]) --[[@as number]])
				return true
			end)
			if said == nil or said == 0 then return nil end
			return said == STYLE_DARK
		end
	}
end

---@type beat.DarkSource|false|nil
local source

---@return beat.DarkSource?
local function open()
	if platform.android then return { read = platform.readNight } end
	if platform.ios then return iphone() end
	if jit.os == "Windows" then return windows() end
	if jit.os == "OSX" then return mac() end
	return portal()
end

--- Whether it is dark now. Nothing where that isn't known.
---@return boolean?
function system.dark()
	if not system.supported then return nil end
	if source == nil then source = open() or false end
	if not source then return nil end
	return source.read()
end

--- Stops listening.
function system.close()
	if source and source.close ~= nil then source.close() end
	source = nil
end

return system
