-- The settings: how beat looks, the folder the library is read from, sound, the plugins and everything else there is to
-- choose, a section for each, and one for each plugin that has something to choose. The search field at the top looks
-- through all of them while this page is open.
local wonderland = require("wonderland")
local fs = require("fs")
local path = require("path")
local platform = require("beat.platform")
local ui = require("beat-ui")
local ripple = require("beat-ui.ripple")
local format = require("beat.app.components.helpers.format")
local volume = require("beat.app.components.volume")
local metrics = require("beat.app.components.helpers.metrics")
local measure = require("beat.app.components.helpers.measure")
local sections = require("beat.app.pages.settings.sections")
local appearancePart = require("beat.app.pages.settings.appearance")
local pluginsPart = require("beat.app.pages.settings.plugins")
local searchField = require("beat.app.components.search_field")
local topbar = require("beat.app.components.chrome.topbar")
local settingsList = require("beat.app.components.settings_list")
local slider = require("beat.app.components.slider")
local themePicture = require("beat.app.components.theme_picture")
local styles = require("beat.app.components.helpers.styles")
local version = require("beat.version")
local edition = require("beat.edition")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local GITHUB = "https://github.com/bycruz/beat"

--- A choice a segmented control offers, and the extra values the page reads back off it while
--- working out which one is chosen.
---@class beat.pages.SettingsChoice: beat.components.SettingsOption
---@field message table
---@field width number?
---@field channel string?

---@alias beat.pages.SettingsChoices beat.pages.SettingsChoice[]

-- The record each row fills, one per row of this page, kept across frames: a row is built again
-- on every scroll step, and neither it nor the props it was built from is worth making again.
---@type beat.components.SettingsItem[]
local ROW_ITEMS = {}

---@param index integer
---@return beat.components.SettingsItem
local function rowSlot(index)
	local item = ROW_ITEMS[index]
	if item == nil then
		item = {}
		ROW_ITEMS[index] = item
	end
	return item
end

-- The choices the page offers, with their messages: the words never change, and a message is the
-- same table every frame. Only which of them is chosen is written again.
local CHANNEL_OPTIONS = {
	{ label = "Release", message = { type = "updateChannel", value = "release" }, channel = "release" },
	{ label = "Nightly", message = { type = "updateChannel", value = "nightly" }, channel = "nightly" }
} --[[@as beat.pages.SettingsChoices]]
local BATTERY_OPTIONS = {
	{ label = "Performance", message = { type = "batteryProfile", value = "performance" } },
	{ label = "Balanced", message = { type = "batteryProfile", value = "balanced" } },
	{ label = "Battery saver", message = { type = "batteryProfile", value = "saver" } }
} --[[@as beat.pages.SettingsChoices]]

---@type beat.BackupExportMessage
local BACKUP_EXPORT = { type = "backupExport" }
---@type beat.BackupImportMessage
local BACKUP_IMPORT = { type = "backupImport" }
---@type beat.KeepMessage
local KEEP = { type = "keep" }
---@type beat.BackupIncludePluginsMessage
local INCLUDE_PLUGINS_ON = { type = "backupIncludePlugins", value = true }
---@type beat.BackupIncludePluginsMessage
local INCLUDE_PLUGINS_OFF = { type = "backupIncludePlugins", value = false }
local EXPORT_DESCRIPTION = platform.android
	and "Goes to your Download folder"
	or "Settings, playlists, ratings and EQ"

-- Whether the music folder is on this device, checked once per folder rather than per frame: a
-- restored backup can name one from another device, and the row says so until it is chosen again.
---@type string?
local checkedRoot = nil
local rootMissing = false
local missingDescription = ""

local CHOOSE_FOLDER = { type = "chooseFolder" }
local RESCAN = { type = "rescan" }
local GITHUB_ACTION = { type = "openURL", url = GITHUB }
local ISSUES_ACTION = { type = "openURL", url = GITHUB .. "/issues" }
local PRIVACY_ACTION = { type = "openURL", url = GITHUB .. "/blob/master/PRIVACY.md" }

-- What a segmented choice is asked for, written again per control: the component reads it and
-- keeps nothing, and the page is built again on every frame it is scrolled.
---@type beat.components.SegmentedProps
local segmentProps = { options = {} }

--- A segmented choice drawn at the width its labels ask for, filling the room the row leaves when
--- that is wider than the row can give it.
---@param app beat.App
---@param options beat.pages.SettingsChoices
---@param stacked boolean
---@param inner number
---@return wonderland.Element
---@return number
local function segmentedControl(app, options, stacked, inner)
	local theme = app.services.appearance.theme
	segmentProps.options = options
	segmentProps.width = nil
	local element, width = settingsList.segmented(app, segmentProps)
	local limit = stacked and inner or (inner - theme:px(80) - theme:px(16))
	if width > limit then
		segmentProps.width = limit
		element, width = settingsList.segmented(app, segmentProps)
	end
	return element, width
end

---@class beat.pages.SettingsPrivacyStyles
---@field measured boolean? # Whether the width is the label's own, not the guess made before a font is loaded
---@field width number
---@field box wonderland.StyleBuilder
---@field text wonderland.StyleBuilder
---@field hover wonderland.StyleBuilder

--- The privacy policy, beside the project's buttons but as plain text: Google Play wants it reachable
--- from inside the app, and it is not something to draw the eye to.
---@param app beat.App
---@return wonderland.Element
---@return number width
local function privacyLink(app)
	local theme = app.services.appearance.theme
	local kept = styles.of(theme, "settingsPrivacy", 0) --[[@as beat.pages.SettingsPrivacyStyles]]
	if not kept.measured then
		local size = theme:type("sm")
		local natural = measure.width(app, "Privacy", theme:s():text(size):weight("medium"))
		local width = math.ceil(natural or measure.estimate("Privacy", size, 0.55)) + 1
		kept.measured = natural ~= nil
		kept.width = width + theme:px(16)
		kept.box = sty():row():w(kept.width):h(theme:px(32)):align("center"):justify("center")
		kept.text = theme:s():text(size):weight("medium"):fg(theme:color("muted"))
		kept.hover = theme:s():text(size):weight("medium"):fg(theme:color("text"))
	end
	return div():style(kept.box):onClick(PRIVACY_ACTION):children(text("Privacy"):style(kept.text):hover(kept.hover)), kept.width
end

--- What a section is made with.
---@class beat.pages.SettingsKit
---@field app beat.App
---@field window wonderland.RenderWindow & beat.WindowCalls
---@field ctx beat.ui.Context
---@field theme beat.Theme
---@field values beat.Settings
---@field isNarrow boolean
---@field column number
---@field inner number
---@field stacked boolean

--- How the app behaves.
---@param kit beat.pages.SettingsKit
---@return beat.components.SettingsItem[]
local function generalRows(kit)
	local app, theme, values, column, inner, stacked = kit.app, kit.theme, kit.values, kit.column, kit.inner, kit.stacked
	local motionControl, motionWidth = settingsList.toggle(app, { on = values.reduceMotion, onClick = { type = "reduceMotion", value = not values.reduceMotion } })
	local rows = { settingsList.rowAt(app, rowSlot(4), column, "Reduce motion", "Less moves and fades", motionControl, motionWidth, theme:px(26)) }
	-- Hiding the window keeps its loop, media keys and audio alive, so only a backend that can put
	-- an icon in the notification area offers it.
	if kit.window.setTray ~= nil then
		local trayButton, trayWidth = settingsList.toggle(app, { on = values.minimizeToTray == true, onClick = { type = "minimizeToTray", value = not values.minimizeToTray } })
		rows[#rows + 1] = settingsList.rowAt(app, rowSlot(6), column, "Minimize to tray", nil, trayButton, trayWidth, theme:px(26))
	end
	for at = 1, #BATTERY_OPTIONS do
		local choice = BATTERY_OPTIONS[at]
		choice.selected = values.batteryProfile == choice.message.value
	end
	local batteryControl, batteryWidth = segmentedControl(app, BATTERY_OPTIONS, stacked, inner)
	rows[#rows + 1] = settingsList.rowAt(app, rowSlot(22), column, "Battery profile", "How much beat does in the background", batteryControl, batteryWidth, theme:px(settingsList.SEGMENTED_HEIGHT))
	return rows
end

--- The folder the music is in, and what could not be read there.
---@param kit beat.pages.SettingsKit
---@return beat.components.SettingsItem[]
local function libraryRows(kit)
	local app, ctx, theme, values, narrow, column, inner = kit.app, kit.ctx, kit.theme, kit.values, kit.isNarrow, kit.column, kit.inner
	local buttonGap = theme:px(8)
	local chooseWidth = ui.buttonWidth(ctx, "Choose folder…", false, theme:px(narrow ? 160 : 150))
	local rescanWidth = ui.buttonWidth(ctx, "Rescan", false, theme:px(narrow ? 160 : 90))
	local libraryControlWidth = chooseWidth + rescanWidth + buttonGap
	-- iOS gives beat one folder, so there is only looking in it again.
	if platform.ios then
		libraryControlWidth = rescanWidth
	elseif libraryControlWidth > inner then
		chooseWidth = math.floor((inner - buttonGap) / 2)
		rescanWidth = inner - buttonGap - chooseWidth
		libraryControlWidth = inner
	end
	local libraryBox = styles.of(theme, "settingsLibraryBox", libraryControlWidth) --[[@as { style: wonderland.StyleBuilder?, gap: number? }]]
	if libraryBox.style == nil or libraryBox.gap ~= buttonGap then
		libraryBox.gap = buttonGap
		libraryBox.style = sty():row():w(libraryControlWidth):h(theme:px(32)):gap(buttonGap)
	end
	local rescanButton = ui.button(ctx, { label = "Rescan", onClick = RESCAN, height = theme:px(32), width = rescanWidth })
	local libraryButtons = div():style(assert(libraryBox.style))
	if platform.ios then
		libraryButtons:children(rescanButton)
	else
		libraryButtons:children(
			ui.button(
				ctx,
				{
					label = "Choose folder…",
					onClick = CHOOSE_FOLDER,
					variant = "primary",
					height = theme:px(32),
					width = chooseWidth
				}
			),
			rescanButton
		)
	end
	local root = values.root
	-- A browser may bring back the folder of an earlier visit at any time.
	if root ~= checkedRoot or platform.web and rootMissing then
		checkedRoot = root
		rootMissing = root ~= nil and not fs.isdir(root)
		missingDescription = rootMissing and (platform.web and ("Choose " .. platform.folderName(tostring(root)) .. " again to play it")
			or "Can't find " .. tostring(root)) or ""
	end
	local rows = {
		settingsList.rowAt(
			app,
			rowSlot(7),
			column,
			"Music folder",
			rootMissing and missingDescription or (root and platform.folderName(root) or "No folder chosen"),
			libraryButtons,
			libraryControlWidth,
			theme:px(32)
		)
	}
	local scan = app.services.scan
	if scan.skipped > 0 then
		rows[#rows + 1] = settingsList.rowAt(
			app,
			rowSlot(8),
			column,
			format.count(scan.skipped, "file") .. " skipped",
			"These couldn't be read"
		)
		for at, failure in ipairs(scan.errors) do
			if at > 3 then break end
			rows[#rows + 1] = settingsList.rowAt(app, rowSlot(8 + at), column, path.basename(failure.path), failure.message)
		end
	end
	return rows
end

local MOST_CROSSFADE = 12
---@param value number
---@return beat.Message
local function crossfadeTo(value) return { type = "crossfade", value = math.floor(value + 0.5) } end

--- How loud it is.
---@param kit beat.pages.SettingsKit
---@return beat.components.SettingsItem[]
local function audioRows(kit)
	local app, ctx, theme, values, narrow, column = kit.app, kit.ctx, kit.theme, kit.values, kit.isNarrow, kit.column
	local volumeWidth = theme:px(narrow ? 80 : 200)
	local percentWidth = theme:px(38)
	local audioControlWidth = volumeWidth + theme:px(10) + percentWidth
	local audioBox = styles.of(theme, "settingsAudioBox", audioControlWidth) --[[@as { style: wonderland.StyleBuilder?, percent: wonderland.StyleBuilder? }]]
	local audioStyle = audioBox.style
	local percentStyle = audioBox.percent
	if audioStyle == nil or percentStyle == nil then
		audioStyle = sty():row():w(audioControlWidth):h(theme:px(22)):gap(theme:px(10)):align("center")
		percentStyle = theme:s():w(percentWidth):text(theme:type("xs")):weight("semibold"):fg(theme:color("faint"))
		audioBox.style, audioBox.percent = audioStyle, percentStyle
	end
	local audioControl = div()
		:style(audioStyle)
		:children(
			volume.view(app, { width = volumeWidth, ui = ctx }),
			text(tostring(math.floor((values.isMuted ? 0 : values.volume) * 100)) .. "%"):style(percentStyle)
		)
	local rows = {
		settingsList.rowAt(app, rowSlot(12), column, "Volume", nil, audioControl, audioControlWidth, theme:px(22))
	}
	local fade = div():style(audioStyle):children(
		slider.view(app, {
			width = volumeWidth, value = values.crossfade, max = MOST_CROSSFADE, ticks = MOST_CROSSFADE, onchange = crossfadeTo, instance = "crossfade",
			trackColour = theme:color("text", 0.16), fillColour = theme:color("accent"), thumbColour = theme:color("text")
		}),
		text(values.crossfade > 0 and ("%d s"):format(values.crossfade) or "Off"):style(percentStyle)
	)
	rows[#rows + 1] = settingsList.rowAt(app, rowSlot(20), column, "Crossfade", "How long two songs overlap", fade, audioControlWidth, theme:px(22))
	if values.crossfade > 0 then
		local albums, albumsWidth = settingsList.toggle(app, { on = values.crossfadeAlbums, onClick = { type = "crossfadeAlbums", value = not values.crossfadeAlbums } })
		rows[#rows + 1] = settingsList.rowAt(app, rowSlot(21), column, "Crossfade within albums", "When off, albums play as they were recorded", albums, albumsWidth, theme:px(26))
	end
	local silence, silenceWidth = settingsList.toggle(app, { on = values.skipSilence, onClick = { type = "skipSilence", value = not values.skipSilence } })
	rows[#rows + 1] = settingsList.rowAt(app, rowSlot(22), column, "Skip silence", "Leaves out what is silent before and after a song", silence, silenceWidth, theme:px(26))
	-- Only the phone has another app to take audio focus, or a media stream of its own to fall
	-- silent; the setting would mean nothing on a desktop.
	if platform.android then
		local otherAudio, otherAudioWidth = settingsList.toggle(app, {
			on = values.pauseForOtherAudio ~= false,
			onClick = { type = "pauseForOtherAudio", value = values.pauseForOtherAudio == false }
		})
		rows[#rows + 1] = settingsList.rowAt(
			app,
			rowSlot(13),
			column,
			"Pause for other audio",
			"Also pauses when the volume is at zero",
			otherAudio,
			otherAudioWidth,
			theme:px(26)
		)
	end
	return rows
end

--- The account songs are sent to.
---@param kit beat.pages.SettingsKit
---@return beat.components.SettingsItem[]
local function lastfmRows(kit)
	local app, ctx, theme, values, narrow, column = kit.app, kit.ctx, kit.theme, kit.values, kit.isNarrow, kit.column
	local lastfm = app.services.lastfm.client
	local lastfmButton
	local lastfmControlWidth
	if lastfm:isConnected() then
		lastfmControlWidth = ui.buttonWidth(ctx, "Disconnect", false, theme:px(narrow ? 92 : 110))
		lastfmButton = ui.button(
			ctx,
			{ label = "Disconnect", onClick = { type = "lastfmDisconnect" }, height = theme:px(28), width = lastfmControlWidth }
		)
	elseif lastfm:isAuthorizing() then
		local openWidth, cancelWidth = ui.buttonWidth(ctx, "Open page", false, theme:px(narrow ? 78 : 88)), ui.buttonWidth(ctx, "Cancel", false, theme:px(70))
		lastfmControlWidth = openWidth + theme:px(6) + cancelWidth
		lastfmButton = div()
			:style(sty():row():w(lastfmControlWidth):h(theme:px(28)):gap(theme:px(6)))
			:children({
				ui.button(
					ctx,
					{
						label = "Open page",
						onClick = { type = "lastfmOpenAuth" },
						height = theme:px(28),
						width = openWidth
					}
				),
				ui.button(
					ctx,
					{ label = "Cancel", onClick = { type = "lastfmCancel" }, height = theme:px(28), width = cancelWidth }
				)
			})
	else
		lastfmControlWidth = ui.buttonWidth(ctx, "Connect", false, theme:px(narrow ? 84 : 96))
		lastfmButton = ui.button(
			ctx,
			{
				label = "Connect",
				onClick = { type = "lastfmConnect" },
				variant = "primary",
				height = theme:px(28),
				width = lastfmControlWidth
			}
		)
	end
	local scrobbling, scrobblingWidth = settingsList.toggle(app, {
		on = values.lastfmEnabled == true,
		onClick = { type = "lastfmEnabled", value = not values.lastfmEnabled }
	})
	return {
			settingsList.rowAt(
				app,
				rowSlot(14),
				column,
				"Account",
				lastfm:statusText(),
				lastfmButton,
				lastfmControlWidth,
				theme:px(28)
			),
			settingsList.rowAt(
				app,
				rowSlot(15),
				column,
				"Scrobbling",
				nil,
				scrobbling,
				scrobblingWidth,
				theme:px(26)
			)
	}
end

--- A copy of everything that was set.
---@param kit beat.pages.SettingsKit
---@return beat.components.SettingsItem[]
local function backupRows(kit)
	local app, ctx, theme, narrow, column = kit.app, kit.ctx, kit.theme, kit.isNarrow, kit.column
	local backupService = app.services.backup
	local backupStatus = backupService:statusText()
	local backupBusy = backupStatus ~= nil
	local backupButtonWidth = math.max(ui.buttonWidth(ctx, "Export…", false, theme:px(narrow ? 96 : 104)), ui.buttonWidth(ctx, "Import…"))
	local exportButton = ui.button(ctx, {
		label = "Export…",
		onClick = backupBusy and KEEP or BACKUP_EXPORT,
		variant = backupBusy and "quiet" or "primary",
		height = theme:px(28),
		width = backupButtonWidth
	})
	local importButton = ui.button(ctx, {
		label = "Import…",
		onClick = backupBusy and KEEP or BACKUP_IMPORT,
		variant = backupBusy and "quiet" or "secondary",
		height = theme:px(28),
		width = backupButtonWidth
	})
	local includePlugins, includePluginsWidth = settingsList.toggle(app, {
		on = backupService.includePlugins,
		onClick = backupService.includePlugins and INCLUDE_PLUGINS_OFF or INCLUDE_PLUGINS_ON
	})
	local rows = {
		settingsList.rowAt(
			app,
			rowSlot(23),
			column,
			"Export backup",
			backupStatus or EXPORT_DESCRIPTION,
			exportButton,
			backupButtonWidth,
			theme:px(28)
		)
	}
	if edition.outsidePlugins then
		rows[#rows + 1] = settingsList.rowAt(
			app,
			rowSlot(24),
			column,
			"Include plugins",
			nil,
			includePlugins,
			includePluginsWidth,
			theme:px(26)
		)
	end
	rows[#rows + 1] = settingsList.rowAt(
		app,
		rowSlot(25),
		column,
		"Restore backup",
		"Replaces your current settings",
		importButton,
		backupButtonWidth,
		theme:px(28)
	)
	return rows
end

--- Which beat this is, and newer ones.
---@param kit beat.pages.SettingsKit
---@return beat.components.SettingsItem[]
local function aboutRows(kit)
	local app, ctx, theme, values, narrow, column, inner, stacked = kit.app, kit.ctx, kit.theme, kit.values, kit.isNarrow, kit.column, kit.inner, kit.stacked
	local updateService = app.services.update
	local channel = updateService:channel()
	for at = 1, #CHANNEL_OPTIONS do
		local choice = CHANNEL_OPTIONS[at]
		choice.selected = channel == choice.channel
	end
	local channelControl, channelWidth = segmentedControl(app, CHANNEL_OPTIONS, stacked, inner)

	local updateStatus = updateService.status
	---@type string?
	local updateDescription
	local updateLabel
	local updateMessage
	---@type "primary"|"secondary"|"quiet"
	local updateVariant = "secondary"
	if updateStatus == "checking" then
		updateDescription = "Checking…"
		updateLabel = "Checking…"
		updateMessage = { type = "keep" }
		updateVariant = "quiet"
	elseif updateStatus == "downloading" then
		local percent = updateService.progress ~= nil and math.floor(updateService.progress * 100) or nil
		updateDescription = percent ~= nil and ("Downloading… " .. percent .. "%") or "Downloading…"
		updateLabel = "Downloading…"
		updateMessage = { type = "keep" }
		updateVariant = "quiet"
	elseif updateStatus == "ready" then
		updateDescription = "Ready to install"
		updateLabel = "Restart"
		updateMessage = { type = "relaunchUpdate" }
		updateVariant = "primary"
	elseif updateStatus == "available" then
		local label = updateService.offer ~= nil and updateService.offer.label or "An update"
		updateDescription = label .. " is available"
		updateLabel = "Update"
		updateMessage = { type = "applyUpdate" }
		updateVariant = "primary"
	elseif updateStatus == "upToDate" then
		updateDescription = "Up to date"
		updateLabel = "Check"
		updateMessage = { type = "checkForUpdates" }
	elseif updateStatus == "failed" then
		updateDescription = "Couldn't check: " .. (updateService.error or "unknown error")
		updateLabel = "Check"
		updateMessage = { type = "checkForUpdates" }
	elseif updateStatus == "unsupported" then
		updateDescription = "This build doesn't update itself"
		updateLabel = "Check"
		updateMessage = { type = "checkForUpdates" }
	else
		updateDescription = nil
		updateLabel = "Check"
		updateMessage = { type = "checkForUpdates" }
	end
	local updateButtonWidth = ui.buttonWidth(ctx, updateLabel, false, theme:px(narrow ? 104 : 112))
	local updateButton = ui.button(
		ctx,
		{
			label = updateLabel,
			onClick = updateMessage,
			variant = updateVariant,
			height = theme:px(28),
			width = updateButtonWidth
		}
	)
	local autoUpdates, autoUpdatesWidth = settingsList.toggle(app, {
		on = values.checkUpdates ~= false,
		onClick = { type = "checkUpdates", value = values.checkUpdates == false }
	})

	local versionBadge, versionBadgeWidth = settingsList.badge(app, version)
	local versionRow = settingsList.rowAt(app, rowSlot(17), column, "beat", nil, nil, nil, nil, nil, versionBadge, versionBadgeWidth)

	local buttonGap = theme:px(8)
	local githubWidth = ui.buttonWidth(ctx, "GitHub", true, theme:px(narrow ? 160 : 116))
	local issuesWidth = ui.buttonWidth(ctx, "Issues", false, theme:px(narrow ? 160 : 116))
	local privacy, privacyWidth = privacyLink(app)
	local linksWidth = githubWidth + issuesWidth + privacyWidth + buttonGap * 2
	if linksWidth > inner then
		local buttons = inner - privacyWidth - buttonGap * 2
		githubWidth = math.floor(buttons / 2)
		issuesWidth = buttons - githubWidth
		linksWidth = inner
	end
	local linksBox = styles.of(theme, "settingsLinksBox", linksWidth) --[[@as { style: wonderland.StyleBuilder?, gap: number? }]]
	if linksBox.style == nil or linksBox.gap ~= buttonGap then
		linksBox.gap = buttonGap
		linksBox.style = sty():row():w(linksWidth):h(theme:px(32)):gap(buttonGap):align("center")
	end
	local links = div():style(assert(linksBox.style))
	-- Beside the words it comes first, which leaves the buttons at the row's edge like every other
	-- control; under them it comes last, for the same reason.
	if not stacked then links:children(privacy) end
	links:children(
		ui.button(
			ctx,
			{
				label = "GitHub",
				onClick = GITHUB_ACTION,
				icon = "github",
				height = theme:px(32),
				width = githubWidth
			}
		),
		ui.button(ctx, { label = "Issues", onClick = ISSUES_ACTION, height = theme:px(32), width = issuesWidth })
	)
	if stacked then links:children(privacy) end
	local rows = { versionRow }
	-- A store updates the app it installed, so there is no line to follow and nothing to check.
	if edition.updatesItself then
		rows[#rows + 1] = settingsList.rowAt(
			app,
			rowSlot(18),
			column,
			"Update channel",
			"Nightly gets every change as it's made",
			channelControl,
			channelWidth,
			theme:px(settingsList.SEGMENTED_HEIGHT)
		)
		rows[#rows + 1] = settingsList.rowAt(
			app,
			rowSlot(19),
			column,
			"Updates",
			updateDescription,
			updateButton,
			updateButtonWidth,
			theme:px(28)
		)
		rows[#rows + 1] = settingsList.rowAt(
			app,
			rowSlot(20),
			column,
			"Check automatically",
			"When beat starts",
			autoUpdates,
			autoUpdatesWidth,
			theme:px(26)
		)
	end
	rows[#rows + 1] = settingsList.rowAt(
		app,
		rowSlot(21),
		column,
		"Project",
		nil,
		links,
		linksWidth,
		theme:px(32)
	)
	return rows
end


---@class beat.pages.SettingsState: beat.ThemesState, beat.PluginsState
---@field section string?
---@field query string?
---@field navShown string? # Which section the list of them was last brought to

--- A section of beat's own: rows, or a part that is a page of its own.
---@class beat.pages.SettingsOwnSection: beat.pages.SettingsSection
---@field rows (fun(kit: beat.pages.SettingsKit): beat.components.SettingsItem[])?
---@field part { body: fun(app: beat.App, page: beat.PageInstance, window: wonderland.RenderWindow, column: number): wonderland.Element, number }?
---@field words string? # What else it is found by
---@field entry beat.PluginSettings? # What a plugin has there

local LASTFM = "plugin:lastfm"

---@type beat.pages.SettingsOwnSection[]
local OWN = {
	{ id = "appearance", title = "Appearance", icon = "edit", part = appearancePart, words = "skins themes accent color font scale size dark light day night picture background glass editor" },
	{ id = "general", title = "General", icon = "settings", rows = generalRows },
	{ id = "library", title = "Library", icon = "library", rows = libraryRows },
	{ id = "audio", title = "Audio", icon = "volume", rows = audioRows, words = "crossfade gapless silence fade overlap" },
	{ id = "backup", title = "Backup", icon = "folder", rows = backupRows },
	{ id = "plugins", title = "Plugins", icon = "add", part = pluginsPart, words = "install import extensions" },
	{ id = "about", title = "About", icon = "disc", rows = aboutRows },
	{ id = LASTFM, title = "Last.fm", icon = "musicalNote", isPlugin = true, rows = lastfmRows, words = "scrobble account" }
}

-- All of them with those of the plugins, until there are others.
local known ---@type { list: beat.PluginSettings[], all: beat.pages.SettingsOwnSection[] }?

---@param app beat.App
---@return beat.pages.SettingsOwnSection[]
local function allSections(app)
	local list = app.registry:settings()
	if known ~= nil and known.list == list then return known.all end
	local own, others = {}, {} ---@type beat.pages.SettingsOwnSection[], beat.pages.SettingsOwnSection[]
	for _, section in ipairs(OWN) do table.insert(section.isPlugin and others or own, section) end
	for _, entry in ipairs(list) do
		others[#others + 1] = { id = "plugin:" .. entry.plugin.name, title = entry.title, icon = entry.icon, isPlugin = true, entry = entry, words = entry.keywords .. " " .. entry.plugin.name .. " " .. (entry.plugin.description or "") }
	end
	table.sort(others, |a, b| -> a.title:lower() < b.title:lower())
	for _, section in ipairs(others) do own[#own + 1] = section end
	known = { list = list, all = own }
	return own
end

---@param app beat.App
---@param id string?
---@return beat.pages.SettingsOwnSection?
local function sectionOf(app, id)
	for _, section in ipairs(allSections(app)) do
		if section.id == id then return section end
	end
	return nil
end

---@type beat.PageSurface
local settings = {}

---@return beat.Route
function settings.restore() return { kind = "settings" } end

---@param _app beat.App
---@param page beat.PageInstance
---@return beat.pages.SettingsState
function settings.new(_app, page)
	local section = page.section
	return { section = type(section) == "string" and section or nil, url = "", installUrl = "" }
end

---@param app beat.App
---@param state beat.pages.SettingsState
---@param section string?
local function show(app, state, section)
	state.section, state.query = section, nil
	state.naming, state.over = nil, nil
	local keyboard = app.services.keyboard
	if keyboard ~= nil then keyboard.waiting = nil end
	app.services.scroll:reset(app.navigator:key())
	app:refresh()
end

---@param app beat.App
---@param page beat.PageInstance
---@param route beat.Route
function settings.again(app, page, route)
	local section = (route --[[@as { section: string? }]]).section
	show(app, page.state --[[@as beat.pages.SettingsState]], section)
end

---@type beat.PageSearch
local SEARCH = {
	field = "settingsSearch",
	placeholder = "Search the settings",
	---@param _app beat.App
	---@param page beat.PageInstance
	---@return string
	value = function(_app, page) return (page.state --[[@as beat.pages.SettingsState]]).query or "" end,
	---@param value string
	---@return beat.SettingsSearchMessage
	typed = function(value) return { type = "settingsSearch", value = value } end
}

settings.search = SEARCH

---@param app beat.App
---@param page beat.PageInstance
---@return beat.DropHint?
function settings.dropHint(app, page)
	local section = page.state.section
	if section == "plugins" then return pluginsPart.dropHint() end
	return (section == "appearance" or section == nil and not metrics.mobile(app, (app.window --[[@as wonderland.RenderWindow]]).width)) and appearancePart.dropHint() or nil
end

---@param app beat.App
---@param page beat.PageInstance
---@param paths string[]
---@return boolean
function settings.drop(app, page, paths)
	local section = page.state.section
	local isPlugin = section == "plugins"
	for _, dropped in ipairs(paths) do isPlugin = isPlugin or dropped:sub(-4):lower() == ".lua" end
	if isPlugin then return pluginsPart.drop(app, page, paths) end
	return (section == nil or section == "appearance") and appearancePart.drop(app, page, paths)
end

---@param app beat.App
---@param page beat.PageInstance
---@param message beat.AnyMessage
---@return boolean?
function settings.update(app, page, message)
	local state = page.state --[[@as beat.pages.SettingsState]]
	if message.type == "settingsSection" then
		show(app, state, message.id)
		return true
	elseif message.type == "settingsSearch" then
		if (state.query == nil) ~= (message.value == "") then app.services.scroll:reset(app.navigator:key()) end
		state.query = message.value ~= "" and message.value or nil
		app:refresh()
		return true
	elseif message.type == "escape" and #app.overlays == 0 then
		if state.query ~= nil then
			state.query = nil
			app:refresh()
			return true
		elseif state.section ~= nil and app.window ~= nil and metrics.mobile(app, app.window.width) then
			-- On a phone a section is a page further in.
			show(app, state, nil)
			return true
		end
	end
	return appearancePart.update(app, page, message) or pluginsPart.update(app, page, message)
end

---@param app beat.App
---@return string
local function nameOfTheme(app)
	local chosen = app.services.settings.values.theme
	if chosen == "auto" then return "Automatic" end
	for _, choice in ipairs(themePicture.choices(app)) do
		if choice.id == chosen then return choice.name end
	end
	return chosen
end

--- What the sections are set to, for the list a phone begins with.
---@param app beat.App
---@return table<string, string?>
local function summariesOf(app)
	local values = app.services.settings.values
	local count = 0
	for _, entry in ipairs(app.pluginStates) do
		if not entry.builtin then count += 1 end
	end
	return {
		appearance = nameOfTheme(app), general = values.reduceMotion and "Reduced motion" or nil, library = values.root ~= nil and platform.folderName(values.root) or "No folder chosen",
		audio = values.isMuted and "Muted" or math.floor(values.volume * 100) .. "%", plugins = count > 0 and count .. " installed" or nil, about = version, [LASTFM] = app.services.lastfm.client:statusText()
	}
end

---@param app beat.App
---@param window wonderland.RenderWindow & beat.WindowCalls
---@param column number
---@return beat.pages.SettingsKit
local function kitOf(app, window, column)
	local theme = app.services.appearance.theme
	return {
		app = app, window = window, ctx = app:ui(window), theme = theme, values = app.services.settings.values, isNarrow = window.width < 560,
		column = column, inner = column - theme:px(32), stacked = settingsList.stacked(app, column)
	}
end

--- What a search finds: the rows that say all of it, and the sections and plugins that are about it.
---@param kit beat.pages.SettingsKit
---@param query string
---@return beat.components.SettingsStack
local function results(kit, query)
	local app, theme, column = kit.app, kit.theme, kit.column
	local stack = sections.stack(column, theme:px(24))
	local size = theme:px(18)
	---@param label string
	---@param description string?
	---@param id string
	local function way(label, description, id)
		return settingsList.row(app, {
			label = label, description = description, width = column, onClick = { type = "settingsSection", id = id },
			control = ui.icon(kit.ctx, { name = "chevronRight", size = size, colour = theme:color("muted") }), controlWidth = size, controlHeight = size
		})
	end
	---@param title string?
	---@param rows beat.components.SettingsItem[]
	local function add(title, rows)
		if #rows > 0 then stack:add(settingsList.group(app, { title = title, rows = rows, width = column })) end
	end
	local ways, named = {}, {} ---@type beat.components.SettingsItem[], table<string, boolean>
	for _, section in ipairs(allSections(app)) do
		if section.rows == nil and sections.isMatch(query, section.title .. " " .. (section.words or "")) then
			ways[#ways + 1] = way(section.title, section.entry ~= nil and section.entry.plugin.description or nil, section.id)
			if section.entry ~= nil then named[section.entry.plugin.name] = true end
		end
	end
	for _, entry in ipairs(app.pluginStates) do
		if not entry.required and not named[entry.name] and sections.isMatch(query, entry.name .. " " .. (entry.description or "")) then ways[#ways + 1] = way(entry.name, entry.description, "plugins") end
	end
	add(nil, ways)
	for _, section in ipairs(allSections(app)) do
		if section.rows ~= nil then
			local found = {} ---@type beat.components.SettingsItem[]
			for _, row in ipairs(section.rows(kit)) do
				if sections.isMatch(query, section.title .. " " .. (section.words or "") .. " " .. (row.label or "") .. " " .. (row.description or "")) then found[#found + 1] = row end
			end
			add(section.title, found)
		end
	end
	add("Skins", appearancePart.matching(app, query, column))
	if #stack.element == 0 then
		local base = theme:type("base")
		stack:add(sections.line(theme, "Nothing like that", column, base, "medium", "muted"), math.floor(base * 1.3))
	end
	return stack
end

--- What a plugin has to choose, with what it is over it.
---@param kit beat.pages.SettingsKit
---@param entry beat.PluginSettings
---@param stack beat.components.SettingsStack
local function pluginBody(kit, entry, stack)
	local app, theme, plugin, pad = kit.app, kit.theme, entry.plugin, kit.theme:px(16)
	local inset = entry.isBare and 0 or pad + theme:stroke("cards")
	---@type beat.PluginSettingsContext
	local ctx = {
		plugin = plugin.name, values = app.services.settings:plugin(plugin.name), width = kit.column - inset * 2,
		set = |key, value| -> { type = "pluginSetting", plugin = plugin.name, key = key, value = value }
	}
	local isFine, height = pcall(entry.height, app, ctx)
	local view
	if isFine and (type(height) ~= "number" or height ~= height or height < 0) then isFine, height = false, "settings height must be a size" end
	if isFine then
		isFine, view = pcall(entry.view, app, ctx)
		if isFine and view == nil then isFine, view = false, "settings view returned nothing" end
	else
		view = height
	end
	if not isFine then
		app.registry:disable(plugin, tostring(view))
		return
	end
	local about = plugin.description
	if about ~= nil and about ~= "" then
		local size = theme:type("sm")
		stack:add(sections.line(theme, about, kit.column, size, "regular", "muted"), math.floor(size * 1.4))
	end
	local tall = height --[[@as number]] + inset * 2
	if entry.isBare then
		stack:add(view --[[@as wonderland.Element]], tall)
		return
	end
	local card = ui.edge(div():style(theme:fill(sty():column():w(kit.column):h(tall):pad(pad):radius(theme:radius("md", "cards")), "surface"):border(theme:stroke("cards"), theme:color("border"))), theme:edge("cards"))
	card:children(view --[[@as wonderland.Element]])
	stack:add(card, tall)
end

-- What the builder of a section of rows reads, written before the memo calls it, and how tall it came to be.
---@type { app: beat.App?, window: (wonderland.RenderWindow & beat.WindowCalls)?, section: beat.pages.SettingsOwnSection?, column: number, hasBack: boolean, height: number }
local pageBuild = { app = nil, window = nil, section = nil, column = 0, hasBack = false, height = 0 }

---@return wonderland.Element
local function buildRows()
	local app, section = assert(pageBuild.app), assert(pageBuild.section)
	local kit = kitOf(app, assert(pageBuild.window), pageBuild.column)
	local stack = sections.stack(kit.column, kit.theme:px(14))
	if pageBuild.hasBack then stack:add(sections.back(kit.ctx, kit.theme, kit.column)) end
	stack:add(sections.heading(kit.ctx, kit.theme, section, kit.column))
	stack:add(settingsList.group(app, { rows = assert(section.rows)(kit), width = kit.column }))
	local element
	element, pageBuild.height = stack:view()
	return element
end

local navBuild ---@type { ctx: beat.ui.Context, theme: beat.Theme, list: beat.pages.SettingsSection[], shown: string? }

---@return wonderland.Element
local function buildNav() return sections.nav(navBuild.ctx, navBuild.theme, navBuild.list, navBuild.shown) end

-- Everything the sections of rows show is read from these. Each frame writes them into `probe`; the version
-- the memo is given is replaced only when one of them moved, so a frame of a scroll reuses what was
-- built for the last one instead of making its elements and their props again.
local VERSION_KEYS = {
	"app", "theme", "mix", "width", "content", "mobile", "tray", "reduceMotion",
	"minimizeToTray", "root", "isMuted", "volume", "crossfade", "crossfadeAlbums", "skipSilence", "pauseForOtherAudio", "batteryProfile",
	"lastfmEnabled", "checkUpdates", "skipped", "errors", "lastfmConnected", "lastfmAuthorizing",
	"lastfmStatus", "backupStatus", "includePlugins", "channel", "updateStatus", "updateProgress",
	"updateOffer", "updateError", "ripple", "privacyMeasured", "section", "sections"
}
---@type table<string, unknown>
local probe = {}
---@type table<string, unknown>?
local pageVersion = nil

---@param app beat.App
---@param window wonderland.RenderWindow & beat.WindowCalls
---@param section string?
---@return table<string, unknown>
local function versionOf(app, window, section)
	local appearance = app.services.appearance
	local theme, values = appearance.theme, app.services.settings.values
	local lastfm, backup, update = app.services.lastfm.client, app.services.backup, app.services.update
	probe.app, probe.theme, probe.mix, probe.width = app, theme, theme.mix, window.width
	-- The column is the content width, which a collapsed sidebar changes without the window doing so.
	probe.content = metrics.contentWidth(app, window.width)
	probe.mobile, probe.tray = app:ui(window).mobile, window.setTray ~= nil
	probe.reduceMotion, probe.minimizeToTray, probe.root = values.reduceMotion, values.minimizeToTray, values.root
	probe.isMuted, probe.volume, probe.pauseForOtherAudio = values.isMuted, values.volume, values.pauseForOtherAudio
	probe.crossfade, probe.crossfadeAlbums, probe.skipSilence = values.crossfade, values.crossfadeAlbums, values.skipSilence
	probe.batteryProfile, probe.lastfmEnabled, probe.checkUpdates = values.batteryProfile, values.lastfmEnabled, values.checkUpdates
	probe.skipped, probe.errors = app.services.scan.skipped, app.services.scan.errors
	probe.lastfmConnected, probe.lastfmAuthorizing, probe.lastfmStatus = lastfm:isConnected(), lastfm:isAuthorizing(), lastfm:statusText()
	probe.backupStatus, probe.includePlugins = backup:statusText(), backup.includePlugins
	probe.channel, probe.updateStatus, probe.updateProgress = update:channel(), update.status, update.progress
	probe.updateOffer, probe.updateError = update.offer, update.error
	-- A press starts and ends its ripple by moving the generation: the frame it moves on attaches
	-- or takes off the mark's draw, which only a build does.
	probe.ripple = ripple.generation
	-- The privacy link is measured once a font can say how wide it is; until then it is built
	-- again so the guess is replaced.
	probe.privacyMeasured = (styles.of(theme, "settingsPrivacy", 0) --[[@as beat.pages.SettingsPrivacyStyles]]).measured == true
	probe.section, probe.sections = section, allSections(app)

	local last = pageVersion
	local hasMoved = last == nil
	if last ~= nil then
		for at = 1, #VERSION_KEYS do
			local key = VERSION_KEYS[at]
			if probe[key] ~= last[key] then hasMoved = true end
		end
	end
	if hasMoved then
		local fresh = {}
		for at = 1, #VERSION_KEYS do
			local key = VERSION_KEYS[at]
			fresh[key] = probe[key]
		end
		pageVersion = fresh
		return fresh
	end
	return assert(last)
end

---@class beat.pages.SettingsAroundStyles
---@field title wonderland.StyleBuilder?
---@field row wonderland.StyleBuilder
---@field page table<number, { body: wonderland.StyleBuilder, around: wonderland.StyleBuilder }>

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow & beat.WindowCalls
---@return wonderland.Element
function settings.view(app, page, window)
	local theme, ctx = app.services.appearance.theme, app:ui(window)
	local state, mobile = page.state --[[@as beat.pages.SettingsState]], ctx.mobile
	local content = metrics.contentWidth(app, window.width)
	local isBeside = sections.isBeside(theme, content, mobile)
	local list = allSections(app)
	local section = sectionOf(app, state.section)
	if section == nil and isBeside then section = list[1] end
	local column = sections.column(theme, content, mobile)
	local width = isBeside and sections.besideWidth(theme, column) or column
	local gap = theme:px(20)

	local kept = styles.of(theme, "settingsAround", width) --[[@as beat.pages.SettingsAroundStyles]]
	local titleHeight = math.floor(theme:type("xxl") * 1.25)
	if kept.title == nil then
		kept.title = theme:s("heading"):w(width):h(titleHeight):text(theme:type("xxl")):weight("bold"):fg(theme:color("text")):ellipsis()
		kept.page = {}
	end
	local hasTitle = not topbar.namesPage(app, window.width)
	local top = hasTitle and titleHeight + gap or 0
	-- Where the window has no field of its own to look through them with.
	local field, fieldHeight = nil, 0 ---@type wonderland.Element?, number
	if mobile or not topbar.hasSearch(app) then
		fieldHeight = theme:px(mobile and 46 or 38)
		field = searchField.view(ctx, {
			name = SEARCH.field, value = state.query or "", width = width, height = fieldHeight, placeholder = SEARCH.placeholder, oninput = SEARCH.typed --[[@as fun(value: string): beat.Message]], clearMessage = { type = "settingsSearch", value = "" }
		})
		top += fieldHeight + gap
	end

	local part, partHeight ---@type wonderland.Element, number
	if state.query ~= nil then
		part, partHeight = results(kitOf(app, window, column), state.query):view()
	elseif section == nil then
		local stack = sections.stack(column, theme:px(20))
		sections.list(app, ctx, list, summariesOf(app), column, stack)
		part, partHeight = stack:view()
	elseif section.rows ~= nil then
		pageBuild.app, pageBuild.window, pageBuild.section, pageBuild.column, pageBuild.hasBack = app, window, section, column, not isBeside
		part = wonderland.memo("settings.page", versionOf(app, window, section.id), buildRows)
		partHeight = pageBuild.height
	else
		local stack = sections.stack(column, theme:px(14))
		if not isBeside then stack:add(sections.back(ctx, theme, column)) end
		stack:add(sections.heading(ctx, theme, section, column))
		if section.part ~= nil then
			stack:add(section.part.body(app, page, window, column))
		elseif section.entry ~= nil then
			pluginBody(kitOf(app, window, column), section.entry, stack)
		end
		part, partHeight = stack:view()
	end
	if isBeside then
		navBuild = { ctx = ctx, theme = theme, list = list, shown = state.query == nil and section ~= nil and section.id or nil }
		local nav = wonderland.memo("settings.nav", versionOf(app, window, navBuild.shown), buildNav)
		local scroll, tall = app.services.scroll, sections.navHeight(theme, list)
		local offset, key = scroll:offset(app.navigator:key()), sections.NAV_SCROLL
		-- All there is from where the list is to the end of the window, which is more once the title is out of sight.
		local room = math.max(theme:px(120), metrics.viewportHeight(app, window.width, window.height) - theme:space(20) - metrics.pageEnd(theme) - math.max(0, math.floor(top - offset)))
		local most = math.max(0, tall - room)
		scroll:setLimit(key, most)
		if state.navShown ~= navBuild.shown then
			-- One that was come to another way may be out of sight in it.
			state.navShown = navBuild.shown
			local at, high = sections.navPlace(theme, list, navBuild.shown)
			local from = scroll:offset(key)
			if at ~= nil and (at < from or at + high > from + room) then
				scroll:reset(key)
				scroll.offsets[key] = math.max(0, math.min(most, at - math.floor((room - high) / 2)))
			end
		end
		part, partHeight = sections.beside(theme, nav, tall, room, math.min(scroll:offset(key), most), part, partHeight, offset - top, width)
	end

	local height = top + partHeight
	local boxes = kept.page[height]
	if boxes == nil then
		boxes = { body = sty():column():w(width):h(height):gap(gap), around = sty():row():wrel(1.0):h(height):justify("center") }
		kept.page[height] = boxes
	end
	local body = div():style(boxes.body)
	if hasTitle then body:children(text("Settings"):style(assert(kept.title))) end
	if field ~= nil then body:children(field) end
	body:children(part)
	app.services.scroll:setLimit(app.navigator:key(), metrics.pageScrollLimit(app, window, height))
	if mobile then return body end
	return div():style(boxes.around):onMouseMove(appearancePart.off(app)):children(body)
end

return settings
