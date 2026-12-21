-- Restoring a backup replaces what beat remembers on this device, so the backup service asks here
-- first, once the file has been read and checked: where the backup came from, what it replaces and
-- what it removes. The lines are worked out when the panel opens; the backup does not change while
-- it is shown.
local wonderland = require("wonderland")
local fs = require("fs")
local ui = require("beat-ui")
local edition = require("beat.edition")
local format = require("beat.app.components.helpers.format")
local styles = require("beat.app.components.helpers.styles")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@type beat.KeepMessage
local KEEP = { type = "keep" }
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

---@class beat.BackupRestoreStyles
---@field mix number
---@field panelHeight number
---@field backdrop wonderland.StyleBuilder
---@field panel wonderland.StyleBuilder
---@field title wonderland.StyleBuilder
---@field copy wonderland.StyleBuilder
---@field warning wonderland.StyleBuilder
---@field actions wonderland.StyleBuilder
---@field confirm wonderland.StyleBuilder
---@field confirmHover wonderland.StyleBuilder
---@field confirmText wonderland.StyleBuilder

---@class beat.BackupRestoreOverlay: beat.OverlaySurface
local backupRestore = {}

---@param app beat.App
---@param _params beat.OverlayParams
---@return beat.BackupRestoreState?
function backupRestore.new(app, _params)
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

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.BackupRestoreState>
---@param message beat.AnyMessage
function backupRestore.update(app, overlay, message)
	if message.type == "backupRestoreConfirm" then
		-- The restore takes the checked backup before the panel's close forgets it.
		app.services.backup:restore()
		app:close(overlay)
		return true
	elseif message.type == "backupRestoreCancel" then
		app:close(overlay)
		return true
	end
	return false
end

---@param app beat.App
---@param _overlay beat.OverlayInstance<beat.BackupRestoreState>
function backupRestore.close(app, _overlay)
	app.services.backup:cancelRestore()
end

---@param app beat.App
---@param width number
---@return beat.BackupRestoreStyles
local function panelStyles(app, width)
	local theme = app.services.appearance.theme
	local panelHeight = theme:px(18) * 2 + theme:px(26) + theme:px(18) * 5 + theme:px(32) + theme:px(10) * 6
	local kept = styles.of(theme, "backupRestore", width) --[[@as beat.BackupRestoreStyles]]
	if kept.mix ~= theme.mix or kept.panelHeight ~= panelHeight then
		local confirmWidth = theme:px(96)
		local confirmHeight = theme:px(30)
		kept.mix, kept.panelHeight = theme.mix, panelHeight
		kept.backdrop = sty():fill():offset(0, 0):z(124):column():align("center"):justify("center"):bg(theme:color("overlay"))
		kept.panel = sty()
			:w(width):h(panelHeight):column():pad(theme:px(18)):gap(theme:px(10)):radius(theme:radius("lg"))
			:bg(theme:color("elevated")):border(theme:px(1), theme:color("border"))
			:shadow(0, theme:px(16), theme:px(42), "#00000080")
		kept.title = theme:s():wrel(1.0):h(theme:px(26)):text(theme:type("lg")):weight("bold"):fg(theme:color("text")):ellipsis()
		kept.copy = theme:s():wrel(1.0):h(theme:px(18)):text(theme:type("sm")):fg(theme:color("muted")):ellipsis()
		kept.warning = theme:s():wrel(1.0):h(theme:px(18)):text(theme:type("sm")):fg(theme:color("danger")):ellipsis()
		kept.actions = sty():row():wrel(1.0):h(theme:px(32)):gap(theme:px(8)):align("center"):justify("end")
		kept.confirm = sty()
			:w(confirmWidth):h(confirmHeight):radius(theme:radius("full")):align("center"):justify("center")
			:bg(theme:color("danger"))
		kept.confirmHover = sty()
			:w(confirmWidth):h(confirmHeight):radius(theme:radius("full")):align("center"):justify("center")
			:bg(theme:color("danger")):bright(1.08)
		kept.confirmText = theme:s():text(theme:type("sm")):weight("semibold"):fg(theme:color("bg"))
	end
	return kept
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.BackupRestoreState>
---@param window wonderland.RenderWindow
---@return wonderland.Element?
function backupRestore.view(app, overlay, window)
	local state = overlay.state
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local kept = panelStyles(app, ctx:panelWidth(440))

	local panel = div():style(kept.panel):onClick(KEEP):children(
		text("Restore this backup?"):style(kept.title),
		text(state.origin):style(kept.copy),
		text(state.replaces):style(kept.copy),
		text(state.plugins):style(kept.copy),
		text(state.folder):style(state.folderMissing and kept.warning or kept.copy),
		text("What beat has on this device now cannot be brought back."):style(kept.copy),
		div():style(kept.actions):children(
			ui.button(ctx, { label = "Cancel", onClick = CANCEL, height = theme:px(30), width = theme:px(80) }),
			div():style(kept.confirm):hover(kept.confirmHover):onClick(CONFIRM):children(text("Replace"):style(kept.confirmText))
		)
	)

	return div():style(kept.backdrop):onClick(CANCEL):children(panel)
end

return backupRestore
