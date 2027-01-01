-- Installs and removes bundles in the plugins folder. The list of them is a section of the settings. It is built in: what
-- installs a plugin cannot be one of those that disappear when a bundle fails to load.
local beat = require("beat")
local pluginInstall = require("beat.app.services.plugin_install")

return beat.plugin({
	name = "plugins",
	version = "1.0.0",
	author = "beat",
	description = "Installing plugins, from a link or a file",
	requires = { core = "^1.0.0", tasks = "^1.0.0" },
	---@param handle beat.PluginHandle
	setup = function(handle)
		handle.service("pluginInstall", pluginInstall)
	end
})
