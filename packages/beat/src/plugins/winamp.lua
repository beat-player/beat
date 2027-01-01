-- Winamp skins: a classic one, a `.wsz`, is turned into one of beat's when it is added, and from then on it is a skin
-- like any other, whether this is on or not. What turns it is read only then, on a thread.
local threading = require("threading")
local beat = require("beat")

return beat.plugin({ name = "winamp", version = "1.0.0", author = "beat", description = "Lets you add classic Winamp skins, .wsz files", requires = { core = "^1.0.0" }, setup = function(handle)
	handle.service("winamp:skins", {
		needs = { "themeInstall", "settingsValues" },
		---@param deps { themeInstall: beat.ThemeInstallService, settingsValues: beat.Settings }
		new = function(deps)
			---@type beat.SkinFormat
			deps.themeInstall.formats.wsz = {
				open = function(file, folder, name)
					local style = require("beat.app.components.winamp_settings").style(deps.settingsValues.plugins.winamp)
					return threading.spawn(function() return require("beat.app.services.appearance.winamp").unpack(file, folder, name, style) end)
				end
			}
			return {}
		end
	})
	-- The card is read when it is first seen.
	handle.settings({
		title = "Winamp skins",
		icon = "volume",
		keywords = "wsz classic",
		defaults = { style = "large" },
		view = function(app, ctx) return require("beat.app.components.winamp_settings").view(app, ctx) end,
		height = function(app) return require("beat.app.components.winamp_settings").height(app) end
	})
end })
