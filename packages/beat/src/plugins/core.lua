-- The app before it is anything in particular: what it remembers, how it moves, what it looks
-- like, what it says and how it reaches the desktop. The menu panel is here too, because every
-- feature draws its context menu with the same one.
local beat = require("beat")
local settings = require("beat.app.services.settings")
local motion = require("beat.app.services.motion")
local ripple = require("beat.app.services.ripple")
local appearance = require("beat.app.services.appearance")
local themeInstall = require("beat.app.services.appearance.theme_install")
local albumAccent = require("beat.app.services.appearance.album_accent")
local toasts = require("beat.app.services.toasts")
local scroll = require("beat.app.services.scroll")
local system = require("beat.app.services.system")
local haptics = require("beat.app.services.system.haptics")
local textInput = require("beat.app.services.system.text_input")
local storage = require("beat.app.services.system.storage")
local http = require("beat.app.services.http")
local update = require("beat.app.services.update")
local filesService = require("beat.app.services.files")
local backup = require("beat.app.services.backup")

-- Pages and overlays are named by module, not read here: one is read when it is first shown.
local settingsPage = "beat.app.pages.settings"
local themesPage = "beat.app.pages.themes"
local accentPicker = "beat.app.overlays.accent_picker"
local themeDelete = "beat.app.overlays.theme_delete"
local themeRename = "beat.app.overlays.theme_rename"
local menu = "beat.app.overlays.menu"
local mobileMenu = "beat.app.overlays.mobile_menu"
local confirmLeave = "beat.app.overlays.confirm_leave"
local updateDialog = "beat.app.overlays.update"
local backupRestore = "beat.app.overlays.backup_restore"

return beat.plugin({ name = "core", version = "1.0.0", author = "beat", description = "Settings, appearance and the app's own screens", setup = function(handle)
	handle.service("settings", settings)
	handle.service("motion", motion)
	handle.service("ripple", ripple)
	handle.service("appearance", appearance)
	handle.service("albumAccent", albumAccent)
	handle.service("toasts", toasts)
	handle.service("scroll", scroll)
	handle.service("system", system)
	handle.service("haptics", haptics)
	handle.service("textInput", textInput)
	handle.service("storage", storage)
	handle.service("http", http)
	handle.service("update", update)
	handle.service("files", filesService)
	handle.service("backup", backup)

	handle.service("themeInstall", themeInstall)

	handle.page("settings", settingsPage)
	handle.page("themes", themesPage)
	handle.overlay("accent_picker", accentPicker)
	handle.overlay("theme_delete", themeDelete)
	handle.overlay("theme_rename", themeRename)
	handle.overlay("menu", menu)
	handle.overlay("mobile_menu", mobileMenu)
	handle.overlay("confirm_leave", confirmLeave)
	handle.overlay("update", updateDialog)
	handle.overlay("backup_restore", backupRestore)
end })
