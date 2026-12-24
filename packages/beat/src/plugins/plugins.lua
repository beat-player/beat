-- The page that lists beat's own plugins and the outside ones, switches off the optional ones, and
-- installs or removes bundles in the plugins folder. It is built in, like settings: the app's plugin
-- list is what it shows, so it cannot be one of the outside plugins that disappear when a bundle
-- fails to load.
local beat = require("beat")
local pluginInstall = require("beat.app.services.plugin_install")

local pluginsPage = "beat.app.pages.plugins"

return beat.plugin({
	name = "plugins",
	version = "1.0.0",
	author = "beat",
	description = "The plugins page, its switches and installing from a URL",
	requires = { core = "^1.0.0", tasks = "^1.0.0" },
	---@param handle beat.PluginHandle
	setup = function(handle)
		handle.service("pluginInstall", pluginInstall)
		handle.page("plugins", pluginsPage)
	end
})
