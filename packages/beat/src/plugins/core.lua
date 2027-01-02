-- The app before it is anything in particular: what it remembers, how it moves, what it looks like
-- and what it says. The menu panel is here too, because every feature draws its context menu with
-- the same one. How it reaches the desktop, the files and the network is the tasks plugin.
local beat = require("beat")
local settings = require("beat.app.services.settings")
local motion = require("beat.app.services.motion")
local ripple = require("beat.app.services.ripple")
local appearance = require("beat.app.services.appearance")
local themeInstall = require("beat.app.services.appearance.theme_install")
local albumAccent = require("beat.app.services.appearance.album_accent")
local toasts = require("beat.app.services.toasts")
local scroll = require("beat.app.services.scroll")

-- Pages and overlays are named by module, not read here: one is read when it is first shown.
local openingPage = "beat.app.pages.opening"
local settingsPage = "beat.app.pages.settings"
local accentPicker = "beat.app.overlays.accent_picker"
local themeDelete = "beat.app.overlays.theme_delete"
local themeRename = "beat.app.overlays.theme_rename"
local skinEditor = "beat.app.overlays.skin_editor"
local menu = "beat.app.overlays.menu"
local mobileMenu = "beat.app.overlays.mobile_menu"
local confirmLeave = "beat.app.overlays.confirm_leave"

return beat.plugin({ name = "core", version = "1.0.0", author = "beat", description = "Settings, appearance and the app's own screens", setup = function(handle)
	handle.service("settings", settings)
	handle.service("motion", motion)
	handle.service("ripple", ripple)
	handle.service("appearance", appearance)
	handle.service("themeInstall", themeInstall)
	handle.service("albumAccent", albumAccent)
	handle.service("backdrop", require("beat.app.services.appearance.backdrop"))
	handle.service("skinIcons", require("beat.app.services.appearance.skin_icons"))
	handle.service("toasts", toasts)
	handle.service("skinScripts", require("beat.app.services.appearance.skin_scripts"))
	handle.service("skinSounds", require("beat.app.services.appearance.skin_sounds"))
	handle.service("scroll", scroll)
	handle.service("longText", require("beat.app.services.long_text"))

	handle.page("opening", openingPage)
	handle.page("settings", settingsPage)
	handle.overlay("accent_picker", accentPicker)
	handle.overlay("theme_delete", themeDelete)
	handle.overlay("skin_editor", skinEditor)
	handle.overlay("theme_rename", themeRename)
	handle.overlay("theme_font", "beat.app.overlays.theme_font")
	handle.overlay("theme_part", "beat.app.overlays.theme_part")
	handle.overlay("menu", menu)
	handle.overlay("menu_bar", "beat.app.overlays.menu_bar")
	handle.overlay("mobile_menu", mobileMenu)
	handle.overlay("confirm_leave", confirmLeave)
	handle.overlay("confirm_action", "beat.app.overlays.confirm_action")
	handle.overlay("crash", "beat.app.overlays.crash")
end })
