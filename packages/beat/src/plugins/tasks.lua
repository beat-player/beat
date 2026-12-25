-- How the app reaches outside itself -- the desktop, the files, the network -- and the work that
-- takes long doing so: updating, backing up, and the task list shown from the top bar. The tasks
-- service is shared, so a plugin's own service lists `needs = { "tasks" }` and reports into the
-- same panel the app's work uses.
local beat = require("beat")
local tasks = require("beat.app.services.tasks")
local system = require("beat.app.services.system")
local haptics = require("beat.app.services.system.haptics")
local textInput = require("beat.app.services.system.text_input")
local storage = require("beat.app.services.system.storage")
local http = require("beat.app.services.http")
local update = require("beat.app.services.update")
local files = require("beat.app.services.files")
local backup = require("beat.app.services.backup")

-- Overlays are named by module, not read here: one is read when it is first opened.
local tasksPanel = "beat.app.overlays.tasks"
local updateDialog = "beat.app.overlays.update"
local backupRestore = "beat.app.overlays.backup_restore"

return beat.plugin({ name = "tasks", version = "1.0.0", author = "beat", description = "The desktop, files and network, and long-running work shown from the top bar", requires = { core = "^1.0.0" }, setup = function(handle)
	handle.service("tasks", tasks)
	handle.service("system", system)
	handle.service("haptics", haptics)
	handle.service("textInput", textInput)
	handle.service("storage", storage)
	handle.service("http", http)
	handle.service("update", update)
	handle.service("files", files)
	handle.service("backup", backup)

	handle.overlay("tasks", tasksPanel)
	handle.overlay("update", updateDialog)
	handle.overlay("backup_restore", backupRestore)
end })
