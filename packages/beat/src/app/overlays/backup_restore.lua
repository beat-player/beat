-- Restoring a backup replaces what beat remembers on this device, so the backup service asks here
-- first, once the file has been read and checked: where the backup came from, what it replaces and
-- what it removes. The lines are worked out when the panel opens; the backup does not change while
-- it is shown.
local fs = require("fs")
local confirmDialog = require("beat.app.overlays.confirm_dialog")
local edition = require("beat.edition")
local format = require("beat.app.components.helpers.format")


---@type beat.BackupRestoreCancelMessage
local CANCEL = { type = "backupRestoreCancel" }
---@type beat.BackupRestoreConfirmMessage
local CONFIRM = { type = "backupRestoreConfirm" }

---@class beat.BackupRestoreState: beat.OverlayState
---@field origin string
---@field replaces string
---@field plugins string
---@field folder string
---@field folderMissing boolean

---@param app beat.App
---@return beat.BackupRestoreState?
local function new(app)
	local contents = app.services.backup.pending
	if contents == nil then return nil end
	local manifest = contents.manifest

	local origin = "From " .. tostring(manifest.created or "an unknown date"):sub(1, 10)
	if type(manifest.beat) == "string" then origin = origin .. " · beat " .. manifest.beat end
	if type(manifest.platform) == "string" then origin = origin .. " · " .. manifest.platform end

	local bundles = 0
	local replaced = {}
	for name in pairs(contents.files) do
		if name:sub(1, 8) == "plugins/" then
			bundles += 1
		else
			replaced[#replaced + 1] = name
		end
	end
	local hasSettings, hasTags = contents.files["settings.json"] ~= nil, contents.files["tags.json"] ~= nil
	local replaces
	if hasSettings and hasTags then
		replaces = "Replaces settings, EQ presets, playlists, tags and ratings"
	elseif hasSettings then
		replaces = "Replaces settings and EQ presets"
	else
		replaces = "Replaces playlists, tags and ratings"
	end

	local plugins
	if not edition.outsidePlugins then
		plugins = bundles > 0 and "Its plugins are left out: this version of beat does not install them" or "It has no plugins"
	elseif manifest.plugins ~= true then
		plugins = "Installed plugins stay as they are"
	elseif #contents.replaced > 0 then
		plugins = "Installs " .. format.count(bundles, "plugin") .. "; removes " .. table.concat(contents.replaced, ", ")
	else
		plugins = "Installs " .. format.count(bundles, "plugin") .. " from the backup"
	end

	local folder
	local missing = false
	if contents.root == nil then
		folder = "No music folder in the backup"
	elseif fs.isdir(contents.root) then
		folder = "Music folder: " .. contents.root
	else
		missing = true
		folder = "Music folder not on this device: " .. contents.root
	end

	return { origin = origin, replaces = replaces, plugins = plugins, folder = folder, folderMissing = missing }
end

return confirmDialog.overlay({
	width = 460,
	confirm = CONFIRM,
	cancel = CANCEL,
	confirmLabel = "Replace",
	new = new,
	---@param state beat.BackupRestoreState
	describe = function(_, state, body)
		body:copy(state.origin)
		body:copy(state.replaces)
		body:copy(state.plugins)
		body:copy(state.folder, state.folderMissing and "danger" or nil)
		body:copy("What beat has on this device now cannot be brought back.")
		return "Restore this backup?"
	end,
	-- The restore takes the checked backup before the dialog's close forgets it.
	run = |app| -> app.services.backup:restore(),
	close = |app| -> app.services.backup:cancelRestore()
})
