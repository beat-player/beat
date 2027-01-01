-- The settings screen: theme, accent, scale, motion, the window, sidebar, the folder the library is
-- read from, volume, Last.fm, the plugins page, backups and the About section, as rows in grouped
-- lists.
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
local settingsList = require("beat.app.components.settings_list")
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
local SHOW_KEYS = { type = "open", overlay = "keys" }
---@type beat.NavigateMessage
local OPEN_THEMES = { type = "navigate", page = { kind = "themes" } }
---@type beat.EditSkinMessage
local EDIT_SKIN = { type = "editSkin" }
---@type beat.NavigateMessage
local OPEN_PLUGINS = { type = "navigate", page = { kind = "plugins" } }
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

---@type beat.PageSurface
local settings = {}

---@return beat.Route
function settings.restore() return { kind = "settings" } end

-- About how wide a theme's picture is among the settings.
local PICTURE_WIDTH = 116

local THEMES_ITEM = {} --[[@as beat.components.SettingsItem]]

-- What the pictures were last built from: they are the same ones on every frame of a scroll, so a
-- memo keeps them, and a new one of these is what tells it that they are not.
---@class beat.pages.SettingsThemesVersion
---@field app beat.App
---@field theme beat.Theme
---@field files beat.ThemeFile[]
---@field chosen string
---@field column number
---@field album string?
---@field mix number
local themesVersion ---@type beat.pages.SettingsThemesVersion?

--- Some of the themes as small pictures to press, and the one that turns by itself in front of them.
---@return wonderland.Element
local function buildThemes()
	local version = assert(themesVersion)
	local app, theme, chosen, column = version.app, version.theme, version.chosen, version.column
	local padX, padY = theme:px(16), theme:px(16)
	local choices = themePicture.choices(app)
	table.insert(choices, 1, { id = "auto", name = "Auto" })
	-- One line of them, with the one that is on among them: the rest are a press further.
	local room = column - (padX + theme:stroke("cards")) * 2
	local count = math.max(2, math.floor((room + theme:px(12)) / (theme:px(PICTURE_WIDTH) + theme:px(12))))
	for at = #choices, count + 1, -1 do
		local choice = table.remove(choices)
		if choice?.id == chosen then choices[count] = choice end
	end
	local strip, height = themePicture.strip(
		theme,
		choices,
		chosen,
		room,
		PICTURE_WIDTH,
		|id| -> { type = "theme", name = id }
	)
	height = height + padY * 2
	THEMES_ITEM.height = height
	return div():style(sty():column():wrel(1.0):h(height):pad(padY, padX, padY, padX)):children(strip)
end

---@param app beat.App
---@param column number
---@return beat.components.SettingsItem
local function themesItem(app, column)
	local appearance = app.services.appearance
	local theme, chosen = appearance.theme, app.services.settings.values.theme
	local known = themesVersion
	if
		known == nil or known.app ~= app or known.theme ~= theme or known.files ~= appearance.files
		or known.chosen ~= chosen or known.column ~= column or known.mix ~= theme.mix
		or known.album ~= appearance.albumColour
	then
		themesVersion = { app = app, theme = theme, files = appearance.files, chosen = chosen, column = column, mix = theme.mix, album = appearance.albumColour }
	end
	THEMES_ITEM.element = wonderland.memo("settings.themes", assert(themesVersion), buildThemes)
	return THEMES_ITEM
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

-- What the page's builder reads, written before the memo calls it, and the height the build came
-- to, which the scroll limit is set from on every frame whether the page was built or reused.
---@type { app: beat.App?, window: (wonderland.RenderWindow & beat.WindowCalls)?, height: number }
local pageBuild = { app = nil, window = nil, height = 0 }

--- The whole page, built when something it shows changed: see `settings.view`.
---@return wonderland.Element
local function buildPage()
	local app, window = assert(pageBuild.app), assert(pageBuild.window)
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local values = app.services.settings.values
	local narrow = window.width < 560
	local content = metrics.contentWidth(app, window.width)
	local column = settingsList.columnWidth(app, content)
	local inner = column - theme:px(32)
	local stacked = settingsList.stacked(app, column)

	local motionControl, motionWidth = settingsList.toggle(app, {
		on = values.reduceMotion,
		onClick = { type = "reduceMotion", value = not values.reduceMotion }
	})

	local appearanceRows = {
		themesItem(app, column),
		settingsList.rowAt(
			app,
			rowSlot(1),
			column,
			"All skins",
			nil,
			ui.icon(ctx, { name = "chevronRight", size = theme:px(18), colour = theme:color("muted") }),
			theme:px(18),
			theme:px(18),
			OPEN_THEMES
		),
		settingsList.rowAt(
			app,
			rowSlot(4),
			column,
			"Reduce motion",
			nil,
			motionControl,
			motionWidth,
			theme:px(26)
		)
	}
	-- After the way to all of them. A phone has no room for it.
	if not ctx.mobile then
		table.insert(appearanceRows, 3, settingsList.rowAt(
			app,
			rowSlot(26),
			column,
			"Skin editor",
			"Make the app look the way you want. Ctrl+Shift+S opens it from anywhere.",
			ui.icon(ctx, { name = "edit", size = theme:px(18), colour = theme:color("muted") }),
			theme:px(18),
			theme:px(18),
			EDIT_SKIN
		))
	end

	local appearance, appearanceHeight = settingsList.group(app, { title = "Appearance", rows = appearanceRows, width = column })

	-- Hiding the window keeps its loop, media keys and audio alive, so only a backend that can put
	-- an icon in the notification area offers it.
	local windowGroup, windowHeight
	if window.setTray ~= nil then
		local trayButton, trayWidth = settingsList.toggle(app, {
			on = values.minimizeToTray == true,
			onClick = { type = "minimizeToTray", value = not values.minimizeToTray }
		})
		windowGroup, windowHeight = settingsList.group(app, {
			title = "Window",
			rows = {
				settingsList.rowAt(
					app,
					rowSlot(6),
					column,
					"Minimize to tray",
					nil,
					trayButton,
					trayWidth,
					theme:px(26)
				)
			},
			width = column
		})
	end

	local keyboardGroup, keyboardHeight
	if not ctx.mobile then
		local lettersButton, lettersWidth = settingsList.toggle(app, { on = values.letterKeys, onClick = { type = "letterKeys", value = not values.letterKeys } })
		local keysWidth = theme:px(72)
		keyboardGroup, keyboardHeight = settingsList.group(app, {
			title = "Keyboard",
			rows = {
				settingsList.rowAt(app, rowSlot(40), column, "Keys for everything", "Tab and the arrows go around, Enter presses",
					ui.button(ctx, { label = "Show", onClick = SHOW_KEYS, height = theme:px(32), width = keysWidth }), keysWidth, theme:px(32)),
				settingsList.rowAt(app, rowSlot(41), column, "Letter keys", "h j k l, f for labels, g and G, like in vim", lettersButton, lettersWidth, theme:px(26))
			},
			width = column
		})
	end

	local buttonGap = theme:px(8)
	local chooseWidth = theme:px(narrow ? 160 : 150)
	local rescanWidth = theme:px(narrow ? 160 : 90)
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
	local libraryRows = {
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
		libraryRows[#libraryRows + 1] = settingsList.rowAt(
			app,
			rowSlot(8),
			column,
			format.count(scan.skipped, "file") .. " skipped",
			"These couldn't be read"
		)
		for at, failure in ipairs(scan.errors) do
			if at > 3 then break end
			libraryRows[#libraryRows + 1] = settingsList.rowAt(app, rowSlot(8 + at), column, path.basename(failure.path), failure.message)
		end
	end
	local library, libraryHeight = settingsList.group(app, { title = "Library", rows = libraryRows, width = column })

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
	local audioRows = {
		settingsList.rowAt(app, rowSlot(12), column, "Volume", nil, audioControl, audioControlWidth, theme:px(22))
	}
	-- Only the phone has another app to take audio focus, or a media stream of its own to fall
	-- silent; the setting would mean nothing on a desktop.
	if platform.android then
		local otherAudio, otherAudioWidth = settingsList.toggle(app, {
			on = values.pauseForOtherAudio ~= false,
			onClick = { type = "pauseForOtherAudio", value = values.pauseForOtherAudio == false }
		})
		audioRows[#audioRows + 1] = settingsList.rowAt(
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
	local audio, audioHeight = settingsList.group(app, {
		title = "Audio",
		rows = audioRows,
		width = column
	})

	for at = 1, #BATTERY_OPTIONS do
		local choice = BATTERY_OPTIONS[at]
		choice.selected = values.batteryProfile == choice.message.value
	end
	local batteryControl, batteryWidth = segmentedControl(app, BATTERY_OPTIONS, stacked, inner)
	local battery, batteryHeight = settingsList.group(app, {
		title = "Battery",
		rows = {
			settingsList.rowAt(
				app,
				rowSlot(22),
				column,
				"Battery profile",
				nil,
				batteryControl,
				batteryWidth,
				theme:px(settingsList.SEGMENTED_HEIGHT)
			)
		},
		width = column
	})

	local lastfm = app.services.lastfm.client
	local lastfmButton
	local lastfmControlWidth
	if lastfm:isConnected() then
		lastfmControlWidth = theme:px(narrow ? 92 : 110)
		lastfmButton = ui.button(
			ctx,
			{ label = "Disconnect", onClick = { type = "lastfmDisconnect" }, height = theme:px(28), width = lastfmControlWidth }
		)
	elseif lastfm:isAuthorizing() then
		lastfmControlWidth = theme:px(narrow ? 78 : 88) + theme:px(6) + theme:px(70)
		lastfmButton = div()
			:style(sty():row():w(lastfmControlWidth):h(theme:px(28)):gap(theme:px(6)))
			:children({
				ui.button(
					ctx,
					{
						label = "Open page",
						onClick = { type = "lastfmOpenAuth" },
						height = theme:px(28),
						width = theme:px(narrow ? 78 : 88)
					}
				),
				ui.button(
					ctx,
					{ label = "Cancel", onClick = { type = "lastfmCancel" }, height = theme:px(28), width = theme:px(70) }
				)
			})
	else
		lastfmControlWidth = theme:px(narrow ? 84 : 96)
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
	local lastfmGroup, lastfmHeight = settingsList.group(app, {
		title = "Last.fm",
		rows = {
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
		},
		width = column
	})

	local pluginsRow = settingsList.rowAt(
		app,
		rowSlot(16),
		column,
		"Plugins",
		nil,
		ui.icon(ctx, { name = "chevronRight", size = theme:px(18), colour = theme:color("muted") }),
		theme:px(18),
		theme:px(18),
		OPEN_PLUGINS
	)
	local pluginsGroup, pluginsHeight = settingsList.group(app, {
		title = "Plugins",
		rows = { pluginsRow },
		width = column
	})

	local backupService = app.services.backup
	local backupStatus = backupService:statusText()
	local backupBusy = backupStatus ~= nil
	local backupButtonWidth = theme:px(narrow ? 96 : 104)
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
	local backupRows = {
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
		backupRows[#backupRows + 1] = settingsList.rowAt(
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
	backupRows[#backupRows + 1] = settingsList.rowAt(
		app,
		rowSlot(25),
		column,
		"Restore backup",
		"Replaces your current settings",
		importButton,
		backupButtonWidth,
		theme:px(28)
	)
	local backupGroup, backupHeight = settingsList.group(app, { title = "Backup", rows = backupRows, width = column })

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
	local updateButtonWidth = theme:px(narrow ? 104 : 112)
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

	local githubWidth = theme:px(narrow ? 160 : 116)
	local issuesWidth = theme:px(narrow ? 160 : 116)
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
	local aboutRows = { versionRow }
	-- A store updates the app it installed, so there is no line to follow and nothing to check.
	if edition.updatesItself then
		aboutRows[#aboutRows + 1] = settingsList.rowAt(
			app,
			rowSlot(18),
			column,
			"Update channel",
			"Nightly gets every change as it's made",
			channelControl,
			channelWidth,
			theme:px(settingsList.SEGMENTED_HEIGHT)
		)
		aboutRows[#aboutRows + 1] = settingsList.rowAt(
			app,
			rowSlot(19),
			column,
			"Updates",
			updateDescription,
			updateButton,
			updateButtonWidth,
			theme:px(28)
		)
		aboutRows[#aboutRows + 1] = settingsList.rowAt(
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
	aboutRows[#aboutRows + 1] = settingsList.rowAt(
		app,
		rowSlot(21),
		column,
		"Project",
		nil,
		links,
		linksWidth,
		theme:px(32)
	)
	local about, aboutHeight = settingsList.group(app, { title = "About", rows = aboutRows, width = column })

	local groupElements = { appearance }
	local groupHeights = { appearanceHeight }
	if windowGroup ~= nil then
		groupElements[#groupElements + 1] = windowGroup
		groupHeights[#groupHeights + 1] = windowHeight
	end
	if keyboardGroup ~= nil then
		groupElements[#groupElements + 1] = keyboardGroup
		groupHeights[#groupHeights + 1] = keyboardHeight
	end
	groupElements[#groupElements + 1] = library
	groupHeights[#groupHeights + 1] = libraryHeight
	groupElements[#groupElements + 1] = audio
	groupHeights[#groupHeights + 1] = audioHeight
	groupElements[#groupElements + 1] = battery
	groupHeights[#groupHeights + 1] = batteryHeight
	groupElements[#groupElements + 1] = lastfmGroup
	groupHeights[#groupHeights + 1] = lastfmHeight
	groupElements[#groupElements + 1] = pluginsGroup
	groupHeights[#groupHeights + 1] = pluginsHeight
	groupElements[#groupElements + 1] = backupGroup
	groupHeights[#groupHeights + 1] = backupHeight
	groupElements[#groupElements + 1] = about
	groupHeights[#groupHeights + 1] = aboutHeight

	local titleHeight = math.floor(theme:type("xxl") * 1.25)
	local gap = theme:px(28)
	local totalHeight = titleHeight
	for at = 1, #groupHeights do totalHeight += groupHeights[at] end
	totalHeight += gap * #groupElements

	pageBuild.height = totalHeight

	local titleBox = styles.of(theme, "settingsTitle", column) --[[@as { style: wonderland.StyleBuilder? }]]
	if titleBox.style == nil then
		titleBox.style = theme:s():w(column):h(titleHeight):text(theme:type("xxl")):weight("bold"):fg(theme:color("text"))
	end
	local children = { text("Settings"):style(titleBox.style) }
	for at = 1, #groupElements do children[#children + 1] = groupElements[at] end

	local pageBox = styles.of(theme, "settingsColumn", totalHeight) --[[@as { style: wonderland.StyleBuilder?, column: number? }]]
	if pageBox.style == nil or pageBox.column ~= column then
		pageBox.column = column
		pageBox.style = sty():column():w(column):h(totalHeight):gap(gap)
	end
	local pageColumn = div():style(pageBox.style):children(children)
	if ctx.mobile then return pageColumn end
	return div():style(sty():row():wrel(1.0):h(totalHeight):justify("center")):children({ pageColumn })
end

-- Everything the page shows is read from these. Each frame writes them into `probe`; the version
-- the memo is given is replaced only when one of them moved, so a frame of a scroll reuses the
-- page built for the last one instead of making its two hundred elements and their props again.
local VERSION_KEYS = {
	"app", "theme", "mix", "width", "content", "mobile", "tray", "files", "album", "chosen", "reduceMotion",
	"minimizeToTray", "letterKeys", "root", "isMuted", "volume", "pauseForOtherAudio", "batteryProfile",
	"lastfmEnabled", "checkUpdates", "skipped", "errors", "lastfmConnected", "lastfmAuthorizing",
	"lastfmStatus", "backupStatus", "includePlugins", "channel", "updateStatus", "updateProgress",
	"updateOffer", "updateError", "ripple", "privacyMeasured"
}
---@type table<string, unknown>
local probe = {}
---@type table<string, unknown>?
local pageVersion = nil

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow & beat.WindowCalls
---@return wonderland.Element
function settings.view(app, page, window)
	local appearance = app.services.appearance
	local theme = appearance.theme
	local values = app.services.settings.values
	local lastfm = app.services.lastfm.client
	local backup = app.services.backup
	local update = app.services.update
	probe.app, probe.theme, probe.mix, probe.width = app, theme, theme.mix, window.width
	-- The column is the content width, which a collapsed sidebar changes without the window doing so.
	probe.content = metrics.contentWidth(app, window.width)
	probe.mobile, probe.tray = app:ui(window).mobile, window.setTray ~= nil
	probe.files, probe.album, probe.chosen = appearance.files, appearance.albumColour, values.theme
	probe.reduceMotion, probe.minimizeToTray, probe.root = values.reduceMotion, values.minimizeToTray, values.root
	probe.letterKeys = values.letterKeys
	probe.isMuted, probe.volume, probe.pauseForOtherAudio = values.isMuted, values.volume, values.pauseForOtherAudio
	probe.batteryProfile, probe.lastfmEnabled, probe.checkUpdates = values.batteryProfile, values.lastfmEnabled, values.checkUpdates
	probe.skipped, probe.errors = app.services.scan.skipped, app.services.scan.errors
	probe.lastfmConnected, probe.lastfmAuthorizing, probe.lastfmStatus = lastfm:isConnected(), lastfm:isAuthorizing(), lastfm:statusText()
	probe.backupStatus, probe.includePlugins = backup:statusText(), backup.includePlugins
	probe.channel, probe.updateStatus, probe.updateProgress = update:channel(), update.status, update.progress
	probe.updateOffer, probe.updateError = update.offer, update.error
	-- A press starts and ends its ripple by moving the generation: the frame it moves on attaches
	-- or takes off the mark's draw, which only a build does.
	probe.ripple = ripple.generation
	-- The privacy link is measured once a font can say how wide it is; until then the page is built
	-- again so the guess is replaced.
	probe.privacyMeasured = (styles.of(theme, "settingsPrivacy", 0) --[[@as beat.pages.SettingsPrivacyStyles]]).measured == true

	local known = pageVersion
	local moved = known == nil
	if known ~= nil then
		for at = 1, #VERSION_KEYS do
			local key = VERSION_KEYS[at]
			if probe[key] ~= known[key] then moved = true end
		end
	end
	if moved then
		local fresh = {}
		for at = 1, #VERSION_KEYS do
			local key = VERSION_KEYS[at]
			fresh[key] = probe[key]
		end
		pageVersion = fresh
	end

	pageBuild.app, pageBuild.window = app, window
	local element = wonderland.memo("settings.page", pageVersion, buildPage)
	app.services.scroll:setLimit(app.navigator:key(), metrics.pageScrollLimit(app, window, pageBuild.height))
	return element
end

return settings
