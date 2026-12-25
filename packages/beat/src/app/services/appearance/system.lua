-- Whether the desktop is set to dark. Every platform has its own place for that, and none of them can
-- be asked for nothing: Windows' is read straight from the registry, and the others are a small
-- program that is started and left alone, whose answer is there the next time anyone asks.
local ffi = require("ffi")
local fs = require("fs")
local jit = require("jit")
local platform = require("beat.platform")

local system = {}

-- The desktop portal says it the same way for GNOME, KDE and the rest: 1 is dark, 2 is light.
local LINUX = "gdbus call --session --timeout 2 --dest org.freedesktop.portal.Desktop "
	.. "--object-path /org/freedesktop/portal/desktop --method org.freedesktop.portal.Settings.Read "
	.. "org.freedesktop.appearance color-scheme"
local MAC = "defaults read -g AppleInterfaceStyle"

local HKEY_CURRENT_USER = 0x80000001
local RRF_RT_REG_DWORD = 0x10

--- Whether this platform can be asked at all.
system.supported = not platform.android and not platform.ios and not platform.web

---@type string?
local answerFile
---@type boolean?
local known

---@return boolean?
local function windowsDark()
	pcall(ffi.cdef, [[
		long RegGetValueA(void *key, const char *sub, const char *value, unsigned long flags, unsigned long *type, void *data, unsigned long *size);
	]])
	local ok, advapi = pcall(ffi.load, "advapi32")
	if not ok then return nil end
	local value, size = ffi.new("unsigned long[1]"), ffi.new("unsigned long[1]", 4)
	local status = advapi.RegGetValueA(
		ffi.cast("void *", ffi.cast("intptr_t", ffi.cast("int32_t", HKEY_CURRENT_USER))),
		"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
		"AppsUseLightTheme",
		RRF_RT_REG_DWORD,
		nil,
		value,
		size
	)
	if status ~= 0 then return nil end
	return value[0] == 0
end

--- What a program answered, or nothing where it did not.
---@param answer string
---@return boolean?
function system.parse(answer)
	if jit.os == "OSX" then return answer:match("Dark") ~= nil end
	local scheme = answer:match("uint32 (%d)")
	if scheme == nil then return nil end
	return scheme == "1"
end

--- Whether it was dark when last asked, asking again for the next time. Nothing until the first
--- answer is in.
---@return boolean?
function system.dark()
	if not system.supported then return nil end
	if jit.os == "Windows" then return windowsDark() end
	if answerFile ~= nil then
		local answer = fs.read(answerFile)
		if answer ~= nil and (jit.os == "OSX" or answer ~= "") then
			local dark = system.parse(answer)
			if dark ~= nil then known = dark end
		end
	else
		answerFile = os.tmpname()
		-- The first answer is worth the moment it takes: without it the window opens in one theme
		-- and turns to the other.
		os.execute((jit.os == "OSX" and MAC or LINUX) .. " > '" .. answerFile .. "' 2>/dev/null")
		local answer = fs.read(answerFile)
		if answer ~= nil then known = system.parse(answer) end
		return known
	end
	os.execute("(" .. (jit.os == "OSX" and MAC or LINUX) .. " > '" .. answerFile .. ".new' 2>/dev/null; mv '" .. answerFile .. ".new' '" .. answerFile .. "') &")
	return known
end

--- Takes the answer's file away.
function system.close()
	if answerFile ~= nil then os.remove(answerFile) end
	answerFile = nil
end

return system
