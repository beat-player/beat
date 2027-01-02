-- Editing tags and covers: an "Edit metadata" entry on the track and album menus, the dialog it opens, and
-- the service that writes the changes into the files.
local beat = require("beat")
local platform = require("beat.platform")
local metadata = require("beat.app.services.metadata")
local openActions = require("beat.plugins.open_actions")

-- Overlays are named by module, not read here: one is read when it is first opened.
local editor = "beat.app.overlays.metadata_editor"

return beat.plugin({ name = "metadata", version = "1.0.0", author = "beat", description = "Editing the tags and covers in your files", requires = { core = "^1.0.0", tasks = "^1.0.0", library = "^1.0.0", playback = "^1.0.0" }, setup = function(handle)
	handle.service("metadata", metadata)
	handle.overlay("metadata_editor", editor)
	openActions(handle, "metadata_editor", "edit", 60, "Edit metadata", nil, platform.changesMusic, true)
end })
