-- The settings screen: theme, accent, scale, motion, the window, sidebar, the folder the library is
-- read from, volume, Last.fm, the plugins page, backups and the About section, as rows in grouped
-- lists.
local wonderland = require("wonderland")
local fs = require("fs")
local path = require("path")
local platform = require("beat.platform")
local ui = require("beat-ui")
local format = require("beat.app.components.helpers.format")
local volume = require("beat.app.components.volume")
local metrics = require("beat.app.components.helpers.metrics")
local measure = require("beat.app.components.helpers.measure")
local settingsList = require("beat.app.components.settings_list")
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

local THEME_OPTIONS = {} --[[@as beat.pages.SettingsChoices]]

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
local THEME_LABELS = {}
local THEME_OPTION_NAMES = {}
local SCALE_OPTIONS = {
	{ label = "90%", message = { type = "uiScale", value = 0.9 } },
	{ label = "100%", message = { type = "uiScale", value = 1 } },
	{ label = "125%", message = { type = "uiScale", value = 1.25 } }
} --[[@as beat.pages.SettingsChoices]]
local ROUNDNESS_OPTIONS = {
	{ label = "Square", message = { type = "roundness", value = "square" } },
	{ label = "Soft", message = { type = "roundness", value = "soft" } },
	{ label = "Round", message = { type = "roundness", value = "round" } }
} --[[@as beat.pages.SettingsChoices]]
local SIDEBAR_OPTIONS = {
	{ label = "Narrow", message = { type = "sidebarWidth", width = 220 }, width = 220 },
	{ label = "Balanced", message = { type = "sidebarWidth", width = 264 }, width = 264 },
	{ label = "Wide", message = { type = "sidebarWidth", width = 320 }, width = 320 },
	{ label = "Collapse", message = { type = "toggleSidebar" } }
} --[[@as beat.pages.SettingsChoices]]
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
local OPEN_ACCENT_PICKER = { type = "open", overlay = "accent_picker" }
local ALBUM_ACCENT = { type = "accent", name = "album" }
local CREATE_THEME = { type = "createTheme" }
local OPEN_THEMES = { type = "openThemes" }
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

-- What a theme's swatches are drawn in, written again per page: the icon reads it and keeps
-- nothing, and the swatches are built on every frame.
---@type beat.ui.IconProps
local swatchIconProps = { name = "check", size = 0, colour = "" }

--- The accent swatches as one control. The loop is its own function so it compiles even while
--- the page around it is still being interpreted; the swatches themselves are kept per size.
---@param app beat.App
---@param ctx beat.ui.Context
---@param theme beat.Theme
---@param names string[]
---@param values beat.Settings
---@param size number
---@return wonderland.Element[]
local function buildAccents(app, ctx, theme, names, values, size)
	local swatches = styles.of(theme, "settingsSwatches", size) --[[@as table<string, wonderland.StyleBuilder>]]
	local messages = styles.of(theme, "settingsSwatchMessages") --[[@as table<string, table>]]
	local accents = {}
	for at = 1, #names do
		local name = names[at]
		local swatch = swatches[name]
		if swatch == nil then
			swatch = sty()
				:size(size, size):radius(theme:radius("full"))
				:bg(app.services.appearance:accentColour(name)):align("center"):justify("center")
			swatches[name] = swatch
		end
		local message = messages[name]
		if message == nil then
			message = { type = "accent", name = name }
			messages[name] = message
		end
		local body
		if values.accent == name then
			swatchIconProps.size, swatchIconProps.colour = theme:px(14), app.services.appearance:accentInk(name)
			body = ui.icon(ctx, swatchIconProps --[[@as beat.ui.IconProps]])
		else
			body = div()
		end
		accents[#accents + 1] = div():style(swatch):onClick(message):children(body)
	end
	return accents
end

---@type beat.PageSurface
local settings = {}

--- One of the two accents that are not a swatch, filled in the accent while it is the one that is on.
---@param theme beat.Theme
---@param label string
---@param message table
---@param width number
---@param on boolean
---@return wonderland.Element
local function accentPill(theme, label, message, width, on)
	local kept = styles.of(theme, on and "settingsAccentOn" or "settingsAccentOff", width) --[[@as { box: wonderland.StyleBuilder?, hover: wonderland.StyleBuilder?, text: wonderland.StyleBuilder? }]]
	if kept.box == nil then
		---@param fill string
		local function shape(fill)
			return sty()
				:row():w(width):h(theme:px(32)):radius(theme:radius("full")):bg(fill)
				:border(theme:stroke(), theme:color("border")):align("center"):justify("center")
		end
		kept.box = shape(on and theme:color("accent") or theme:color("bg"))
		kept.hover = shape(on and theme:color("accent") or theme:color("hover"))
		kept.text = theme:s():text(theme:type("sm")):weight("semibold"):fg(on and theme.accentInk or theme:color("text"))
	end
	return div()
		:style(assert(kept.box)):hover(assert(kept.hover)):onClick(message)
		:children(text(label):style(assert(kept.text)))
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

-- Where the rows of theme files keep their records: past every row the page has by number.
local THEME_ROWS = 100

--- The themes a person wrote: a row to start one or open the folder they are in, and one for each.
---@param app beat.App
---@param ctx beat.ui.Context
---@param rows beat.components.SettingsItem[]
---@param column number
---@param narrow boolean
local function addThemeRows(app, ctx, rows, column, narrow)
	local appearance = app.services.appearance
	local theme = appearance.theme
	local height, gap = theme:px(32), theme:px(8)
	local newWidth, openWidth = theme:px(narrow and 96 or 116), theme:px(narrow and 110 or 124)
	local width = newWidth + openWidth + gap
	local buttons = div():style(sty():row():w(width):h(height):gap(gap)):children(
		ui.button(ctx, { label = "New theme", onClick = CREATE_THEME, height = height, width = newWidth }),
		ui.button(ctx, { label = "Open folder", onClick = OPEN_THEMES, height = height, width = openWidth })
	)
	rows[#rows + 1] = settingsList.rowAt(
		app,
		rowSlot(THEME_ROWS),
		column,
		"Theme files",
		"Changes show as you save",
		buttons,
		width,
		height
	)

	local useWidth = theme:px(84)
	for at, file in ipairs(appearance.files) do
		local on = app.services.settings.values.theme == file.id
		rows[#rows + 1] = settingsList.rowAt(
			app,
			rowSlot(THEME_ROWS + at),
			column,
			file.name,
			file.problem or file.file,
			ui.button(ctx, {
				label = on and "In use" or "Use",
				onClick = { type = "theme", name = file.id },
				variant = on and "primary" or "secondary",
				height = height,
				width = useWidth,
				key = file.id
			}),
			useWidth,
			height
		)
	end
end

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow & beat.WindowCalls
---@return wonderland.Element
function settings.view(app, page, window)
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local values = app.services.settings.values
	local narrow = window.width < 560
	local content = metrics.contentWidth(app, window.width)
	local column = settingsList.columnWidth(app, content)
	local inner = column - theme:px(32)
	local stacked = settingsList.stacked(app, column)

	-- A segmented choice is drawn at the width its labels ask for, and fills the room the row
	-- leaves when that is wider than the row can give it.
	local names = app.services.appearance:names()
	for at = 1, #names do
		local name = names[at]
		local option = THEME_OPTIONS[at]
		if option == nil then
			local label = name == "auto" ? "Auto" : (name:sub(1, 1):upper() .. name:sub(2))
			option = { label = label, message = { type = "theme", name = name } }
			THEME_OPTIONS[at] = option
			THEME_LABELS[at] = label
			THEME_OPTION_NAMES[at] = name
		end
		option.selected = values.theme == name
	end
	local themeControl, themeWidth = segmentedControl(app, THEME_OPTIONS, stacked, inner)

	-- The accent swatches and the Custom button share one control, so the row can put them beside
	-- the words or under them as a single piece.
	local accentSize = theme:px(narrow ? 20 : 28)
	local accentGap = theme:px(narrow ? 5 : 8)
	local customWidth = theme:px(narrow and 74 or 92)
	local accentNames = app.services.appearance:accents()
	local accentWidth = #accentNames * accentSize + (#accentNames + 1) * accentGap + customWidth * 2
	if accentWidth > inner then
		accentSize = theme:px(18)
		accentGap = theme:px(4)
		accentWidth = #accentNames * accentSize + (#accentNames + 1) * accentGap + customWidth * 2
	end

	local accents = buildAccents(app, ctx, theme, accentNames, values, accentSize)
	local preset = false
	for _, name in ipairs(accentNames) do preset = preset or values.accent == name end
	accents[#accents + 1] = accentPill(theme, "Album", ALBUM_ACCENT, customWidth, values.accent == "album")
	accents[#accents + 1] = accentPill(
		theme,
		"Custom",
		OPEN_ACCENT_PICKER,
		customWidth,
		not preset and values.accent ~= "album" and values.accent ~= "theme"
	)
	local accentBox = styles.of(theme, "settingsAccentBox", accentWidth) --[[@as { style: wonderland.StyleBuilder?, gap: number? }]]
	if accentBox.style == nil or accentBox.gap ~= accentGap then
		accentBox.gap = accentGap
		accentBox.style = sty():row():w(accentWidth):h(theme:px(32)):gap(accentGap):align("center")
	end
	local accentControl = div():style(assert(accentBox.style)):children(accents)

	for at = 1, #SCALE_OPTIONS do
		local choice = SCALE_OPTIONS[at]
		choice.selected = values.uiScale == choice.message.value
	end
	local scaleControl, scaleWidth = segmentedControl(app, SCALE_OPTIONS, stacked, inner)

	for at = 1, #ROUNDNESS_OPTIONS do
		local choice = ROUNDNESS_OPTIONS[at]
		choice.selected = values.roundness == choice.message.value
	end
	local roundControl, roundWidth = segmentedControl(app, ROUNDNESS_OPTIONS, stacked, inner)
	local artistControl, artistWidth = settingsList.toggle(app, {
		on = values.roundArtists,
		onClick = { type = "roundArtists", value = not values.roundArtists }
	})

	local motionControl, motionWidth = settingsList.toggle(app, {
		on = values.reduceMotion,
		onClick = { type = "reduceMotion", value = not values.reduceMotion }
	})

	local appearanceRows = {
		settingsList.rowAt(
			app,
			rowSlot(1),
			column,
			"Theme",
			-- Only the automatic choice has a rule to explain; a named palette is its own answer.
			values.theme == "auto" ? "Light from 7:00 to 19:00" : nil,
			themeControl,
			themeWidth,
			theme:px(settingsList.SEGMENTED_HEIGHT)
		),
		settingsList.rowAt(
			app,
			rowSlot(2),
			column,
			"Accent",
			values.accent == "album" and "From the cover that's playing" or nil,
			accentControl,
			accentWidth,
			theme:px(32)
		),
		settingsList.rowAt(app, rowSlot(3), column, "Scale", nil, scaleControl, scaleWidth, theme:px(settingsList.SEGMENTED_HEIGHT)),
		settingsList.rowAt(
			app,
			rowSlot(26),
			column,
			"Corners",
			nil,
			roundControl,
			roundWidth,
			theme:px(settingsList.SEGMENTED_HEIGHT)
		),
		settingsList.rowAt(app, rowSlot(27), column, "Round artist pictures", nil, artistControl, artistWidth, theme:px(26)),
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
	if platform.themeFiles then addThemeRows(app, ctx, appearanceRows, column, narrow) end
	local appearance, appearanceHeight = settingsList.group(app, { title = "Appearance", rows = appearanceRows, width = column })

	-- The phone shell has bottom tabs, so a sidebar width means nothing there.
	local sidebar, sidebarHeight
	if not ctx.mobile then
		-- A width is the option in force only while the sidebar is open: collapsing keeps the
		-- chosen width for the next expansion, but the Collapse option is then the one shown as
		-- chosen. (A single `and/or` here cannot say that: `or collapsed` makes every width
		-- option chosen as well once the sidebar is collapsed.)
		for at = 1, #SIDEBAR_OPTIONS do
			local choice = SIDEBAR_OPTIONS[at]
			if choice.width ~= nil then
				choice.selected = values.sidebarCollapsed ~= true and values.sidebarWidth == choice.width
			else
				choice.selected = values.sidebarCollapsed == true
			end
		end
		local sidebarControl, sidebarControlWidth = segmentedControl(app, SIDEBAR_OPTIONS, stacked, inner)
		sidebar, sidebarHeight = settingsList.group(app, {
			title = "Sidebar",
			rows = {
				settingsList.rowAt(app, rowSlot(5), column, "Width", nil, sidebarControl, sidebarControlWidth, theme:px(settingsList.SEGMENTED_HEIGHT))
			},
			width = column
		})
	end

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
	if root ~= checkedRoot then
		checkedRoot = root
		rootMissing = root ~= nil and not fs.isdir(root)
		missingDescription = rootMissing and ("Can't find " .. tostring(root)) or ""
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
	if sidebar ~= nil then
		groupElements[#groupElements + 1] = sidebar
		groupHeights[#groupHeights + 1] = sidebarHeight
	end
	if windowGroup ~= nil then
		groupElements[#groupElements + 1] = windowGroup
		groupHeights[#groupHeights + 1] = windowHeight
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

	app.services.scroll:setLimit(app:pageKey(), metrics.pageScrollLimit(app, window, totalHeight))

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

return settings
