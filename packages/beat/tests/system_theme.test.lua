-- Following whether the desktop is light or dark: what the portal says is listened for, on a bus of the test's own.
require("tests.support.sandbox")
local test = require("lde-test")
local env = require("env")
local fs = require("fs")
local jit = require("jit")
local threading = require("threading")

---@param program string
---@return boolean
local function has(program) return os.execute("command -v " .. program .. " >/dev/null 2>&1") == 0 end

test.skipIf(jit.os ~= "Linux" or not has("dbus-daemon") or not has("python3") or os.execute("python3 -c 'import dbus, gi' 2>/dev/null") ~= 0)("turns with the desktop, at once and without asking it again", function()
	local root = os.tmpname()
	os.remove(root)
	fs.mkdirAll(root)
	fs.write(root .. "/portal.py", [[
import dbus, dbus.service, os, sys
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib
DBusGMainLoop(set_as_default=True)
S, root = "org.freedesktop.portal.Settings", sys.argv[1]
class Portal(dbus.service.Object):
    scheme, asked = 2, 0
    @dbus.service.method(S, in_signature="ss", out_signature="v")
    def Read(self, space, key):
        self.asked += 1
        open(root + "/asked", "w").write(str(self.asked))
        return dbus.UInt32(self.scheme, variant_level=2)
    @dbus.service.signal(S, signature="ssv")
    def SettingChanged(self, space, key, value): pass
name = dbus.service.BusName("org.freedesktop.portal.Desktop", dbus.SessionBus())
portal = Portal(name, "/org/freedesktop/portal/desktop")
def look():
    try: said = open(root + "/say").read()
    except OSError: return True
    os.remove(root + "/say")
    portal.SettingChanged("org.freedesktop.appearance", "accent-color", dbus.UInt32(1, variant_level=1))
    portal.scheme = int(said)
    portal.SettingChanged("org.freedesktop.appearance", "color-scheme", dbus.UInt32(portal.scheme, variant_level=1))
    open(root + "/told", "w").close()
    return True
GLib.timeout_add(10, look)
open(root + "/ready", "w").close()
GLib.MainLoop().run()
]])
	---@param name string
	local function await(name)
		for _ = 1, 400 do
			if fs.exists(root .. "/" .. name) then return end
			threading.sleep(10)
		end
		error("no " .. name)
	end
	local real = env.var("DBUS_SESSION_BUS_ADDRESS")
	local address = "unix:path=" .. root .. "/bus"
	os.execute("dbus-daemon --session --fork --address='" .. address .. "' --print-pid > " .. root .. "/pid")
	env.set("DBUS_SESSION_BUS_ADDRESS", address)
	os.execute("python3 " .. root .. "/portal.py " .. root .. " >/dev/null 2>&1 &")
	local ok, err = pcall(function()
		await("ready")
		local App = require("beat.app")
		App:init({ scan = false })
		App:act({ type = "theme", name = "auto" })
		local appearance = App.services.appearance
		test.equal(App.services.settings.values.autoBy, "system", "automatic is what the system says")
		test.equal(appearance.theme.name, "day")
		local now = require("wonderland").time.now()
		for turn, said in ipairs({ { "1", "night" }, { "2", "day" }, { "1", "night" } }) do
			fs.write(root .. "/say.new", said[1])
			os.rename(root .. "/say.new", root .. "/say")
			await("told")
			os.remove(root .. "/told")
			threading.sleep(30)
			appearance:step(now + turn * 2)
			test.equal(appearance.theme.name, said[2])
		end
		test.equal(fs.read(root .. "/asked"), "1", "it is asked once, and tells the rest")
		App:act({ type = "themeAuto", by = "time" })
		App:act({ type = "theme", name = "auto" })
		test.equal(App.services.settings.values.autoBy, "time", "the hours someone chose stay")
		App.services.playback.player:close()
		appearance:close()
	end)
	os.execute("kill $(cat " .. root .. "/pid)")
	env.set("DBUS_SESSION_BUS_ADDRESS", real or "")
	fs.rmdir(root)
	test.truthy(ok, tostring(err))
end)
