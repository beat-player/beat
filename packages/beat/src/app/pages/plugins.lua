-- The plugins page: beat's own plugins, the installed user plugins, and the ways to add another
-- one. A switch records what the next start should load -- plugins are part of the app from its
-- first frame, so changing them means starting it again -- and the row says so until then.
-- Installing, importing, dropping and removing are messages a service answers by downloading or
-- copying the bundle, deleting it, and rebuilding the app.
local wonderland = require("wonderland")
local path = require("path")
local ui = require("beat-ui")
local cache = require("beat-ui.cache")
local styles = require("beat.app.components.helpers.styles")
local metrics = require("beat.app.components.helpers.metrics")
local measure = require("beat.app.components.helpers.measure")
local settingsList = require("beat.app.components.settings_list")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

-- A plugin's settings card padding, and the space between its title and the plugin's own view: the
-- card's height is worked out from them.
local PAD = 18
local SETTINGS_TITLE = 24

local STATE = {
	loaded = { label = "Loaded", tone = "success" },
	off = { label = "Off", tone = "muted" },
	failed = { label = "Failed", tone = "danger" },
	["doesn't fit"] = { label = "Doesn't fit", tone = "danger" },
	["switched off"] = { label = "Switched off", tone = "danger" }
}

-- The Install button asks the page to install what the field holds. Click handlers are message
-- values in wonderland; a function is silently ignored, and the URL is the page's state rather
-- than a field a constant message could carry.
---@type beat.CustomMessage
local INSTALL = { type = "pluginsInstall", custom = true }
---@type beat.PluginPickMessage
local IMPORT = { type = "pluginPick" }
---@type beat.OpenPluginsFolderMessage
local OPEN_FOLDER = { type = "openPluginsFolder" }

---@type beat.PageSurface
local plugins = {}

---@class beat.PluginsState: beat.PageState
---@field installUrl string # What the install field holds, until the form is submitted

---@param _app beat.App
---@return beat.PluginsState
function plugins.new(_app)
	return { installUrl = "" }
end

--- The install field's handlers, made once per app: they read the page the frame drew, which the
--- app already holds, so neither closure is made per frame.
---@class beat.PluginsFormHandlers
---@field input fun(value: string)
---@field submit fun(): beat.PluginInstallMessage

---@type table<beat.App, beat.PluginsFormHandlers>
local formHandlers = setmetatable({}, { __mode = "k" })

---@param app beat.App
---@return beat.PluginsFormHandlers
local function handlersFor(app)
	local pair = formHandlers[app]
	if pair == nil then
		pair = {
			---@param value string
			input = function(value)
				local state = app.page.state
				if state ~= nil then state.installUrl = value end
			end,
			---@return beat.PluginInstallMessage
			submit = function()
				local state = app.page.state
				local url = ""
				if state ~= nil then
					local value = state.installUrl
					if type(value) == "string" then url = value end
				end
				return { type = "pluginInstall", url = url }
			end
		}
		formHandlers[app] = pair
	end
	return pair
end

---@param app beat.App
---@param page beat.PageInstance
---@param message beat.AnyMessage
---@return boolean
function plugins.update(app, page, message)
	if message.type == "pluginsInstall" then
		local state = page.state
		local url = ""
		if state ~= nil then
			local value = state.installUrl
			if type(value) == "string" then url = value end
		end
		app:act({ type = "pluginInstall", url = url })
		return true
	elseif message.type == "pluginInstall" then
		local state = page.state
		if state ~= nil then state.installUrl = "" end
	end
	return false
end

--- The key a switch for this entry acts on. A built-in is named by its plugin name; a plugin from
--- the folder by its file name, which is what the loader reads before the file runs. A plugin a
--- caller supplied has neither and cannot be switched off here.
---@param entry beat.PluginStatus
---@return string?
local function keyOf(entry)
	if entry.builtin then return entry.name end
	if entry.file == nil then return nil end
	return path.basename(entry.file)
end

---@param values beat.Settings
---@param entry beat.PluginStatus
---@return boolean
local function isOff(values, entry)
	local key = keyOf(entry)
	if key == nil then return false end
	for _, disabled in ipairs(values.disabledPlugins) do
		if disabled == key then return true end
	end
	return false
end

--- What a switch changed that the running app has not taken yet, or nil when there is nothing
--- waiting for the next start.
---@param entry beat.PluginStatus
---@param values beat.Settings
local function pending(entry, values)
	local off = isOff(values, entry)
	if entry.state == "off" and not off then return "on after restart" end
	if (entry.state == "loaded" or entry.state == "switched off") and off then return "off after restart" end
	return nil
end

--- The line under the name: what state it is in, and anything else worth knowing. Who made it
--- sits next to the name as the row's badge instead, and a pending switch has its own note beside
--- the switch, so neither is repeated here.
---@param entry beat.PluginStatus
---@return string
local function meta(entry)
	local state = STATE[entry.state] or STATE.failed
	local parts = {}
	parts[#parts + 1] = state.label
	local key = keyOf(entry)
	if key ~= nil and not entry.builtin then parts[#parts + 1] = key end
	if entry.reason ~= nil then parts[#parts + 1] = entry.reason end
	return table.concat(parts, " · ")
end

--- The one line under a plugin's name: what state it is in, and what it adds.
---@param entry beat.PluginStatus
---@return string
local function describe(entry)
	local line = meta(entry)
	if entry.description ~= nil then line = line .. " · " .. entry.description end
	return line
end

--- The small badge a row shows after its name: its version and who made it, in faint small text.
--- A plugin that says neither has no badge.
---@param app beat.App
---@param entry beat.PluginStatus
---@return wonderland.Element?
---@return number?
local function pluginBadge(app, entry)
	local parts = {}
	if entry.version ~= nil then parts[#parts + 1] = "v" .. entry.version end
	if entry.author ~= nil then parts[#parts + 1] = "by " .. entry.author end
	if #parts == 0 then return nil, nil end
	local theme = app.services.appearance.theme
	local label = table.concat(parts, " · ")
	local style = theme:s():text(theme:type("xs")):fg(theme:color("faint"))
	local element = text(label):style(style)
	local measured = measure.width(app, label, style)
	return element, (measured ~= nil and (measured + 1)) or theme:px(40)
end

--- A built-in plugin's row: its name with version and maker after it, what it is and does
--- underneath, and on the right either the switch that turns an optional one off or a badge saying
--- it cannot be switched.
---@param app beat.App
---@param entry beat.PluginStatus
---@param width number # The settings column's width
---@param core boolean? # Drawn quieter, with the badge that says why it has no switch
---@return beat.components.SettingsItem
local function entryRow(app, entry, width, core)
	local theme = app.services.appearance.theme
	local values = app.services.settings.values
	local key = keyOf(entry)
	---@type beat.components.SettingsRowProps
	local props = {
		label = entry.name,
		description = describe(entry),
		width = width,
		dim = core
	}
	local badge, badgeWidth = pluginBadge(app, entry)
	if badge ~= nil then
		props.badge = badge
		props.badgeWidth = badgeWidth
	end
	if core then
		local coreBadge, coreBadgeWidth = settingsList.badge(app, "Core")
		props.control = coreBadge
		props.controlWidth = coreBadgeWidth
		props.controlHeight = theme:px(20)
	elseif key ~= nil and not entry.required then
		local toggle, toggleWidth = settingsList.toggle(app, {
			on = not isOff(values, entry),
			onClick = { type = "pluginEnabled", file = key, enabled = isOff(values, entry) }
		})
		if pending(entry, values) ~= nil then
			-- The switch has already been recorded, but this app was built before it: say so where
			-- the switch is, since that is what someone looking at it just pressed.
			local label = "Needs restart"
			local gap = theme:px(10)
			local noteWidth = math.ceil(measure.width(app, label, theme:s():text(theme:type("xs")):weight("semibold")) or theme:px(72)) + 1
			local controlWidth = noteWidth + gap + toggleWidth
			props.control = div()
				:style(sty():row():w(controlWidth):h(theme:px(32)):gap(gap):align("center"))
				:children({
					text(label):style(
						theme:s():w(noteWidth):text(theme:type("xs")):weight("semibold"):fg(theme:color("warning"))
					),
					toggle
				})
			props.controlWidth = controlWidth
		else
			props.control = toggle
			props.controlWidth = toggleWidth
		end
	end
	return settingsList.row(app, props)
end

--- A user plugin's row: its name and version, its state and description, and Remove. These are
--- only the plugins in the plugins folder; built-ins live in the lists above.
---@param app beat.App
---@param ctx beat.ui.Context
---@param entry beat.PluginStatus
---@param width number
---@return beat.components.SettingsItem
local function installedRow(app, ctx, entry, width)
	local theme = app.services.appearance.theme
	local file = entry.file ~= nil and path.basename(entry.file) or nil
	---@type beat.components.SettingsRowProps
	local props = {
		label = entry.name,
		description = describe(entry),
		width = width
	}
	local badge, badgeWidth = pluginBadge(app, entry)
	if badge ~= nil then
		props.badge = badge
		props.badgeWidth = badgeWidth
	end
	if file ~= nil then
		local buttonWidth = theme:px(84)
		props.control = ui.button(
			ctx,
			{
				label = "Remove",
				variant = "quiet",
				onClick = { type = "pluginRemove", file = file },
				height = theme:px(32),
				width = buttonWidth
			}
		)
		props.controlWidth = buttonWidth
		props.controlHeight = theme:px(32)
	end
	return settingsList.row(app, props)
end

--- The installed list's row when there is nothing in the plugins folder.
---@param app beat.App
---@param width number
---@return beat.components.SettingsItem
local function noPluginsRow(app, width)
	return settingsList.row(app, {
		label = "No plugins installed",
		description = "Use Add a plugin above, or put a .lua file in the plugins folder.",
		width = width
	})
end

--- The heading over one section of the page, such as the cards a plugin asked to show.
---@param app beat.App
---@param title string
---@param width number
---@return wonderland.Element
---@return number
local function sectionHeading(app, title, width)
	local theme = app.services.appearance.theme
	local headingHeight = math.floor(theme:type("sm") * 1.4)
	local kept = styles.of(theme, "pluginsSectionHeading", width) --[[@as { style: wonderland.StyleBuilder? }]]
	if kept.style == nil then
		kept.style = theme:s():w(width):h(headingHeight):text(theme:type("sm")):weight("semibold"):fg(theme:color("muted")):ellipsis()
	end
	return text(title):style(assert(kept.style)), headingHeight
end

---@class beat.pages.PluginsAddRowStyles
---@field row wonderland.StyleBuilder
---@field words wonderland.StyleBuilder
---@field label wonderland.StyleBuilder
---@field description wonderland.StyleBuilder?
---@field height number

--- One row inside the Add a plugin card: words on the left and a control on the right, or under
--- them on a narrow card.
---@param ctx beat.ui.Context
---@param width number
---@param controlWidth number
---@param controlHeight number
---@param stacked boolean
---@param hasDescription boolean
---@return beat.pages.PluginsAddRowStyles
local function addRowStyles(ctx, width, controlWidth, controlHeight, stacked, hasDescription)
	local gap = ctx:px(16)
	local stackGap = ctx:px(10)
	local textWidth = stacked and width or math.max(ctx:px(80), width - controlWidth - gap)
	local labelHeight = math.floor(ctx:type("base") * 1.35)
	local descriptionHeight = hasDescription and math.floor(ctx:type("sm") * 1.4) or 0
	local textHeight = labelHeight + (hasDescription and (ctx:px(2) + descriptionHeight) or 0)
	local height = stacked and (textHeight + stackGap + controlHeight) or math.max(textHeight, controlHeight)
	local row = stacked and sty():column():w(width):h(height):gap(stackGap)
		or sty():row():w(width):h(height):gap(gap):align("center"):justify("space-between")
	local words = sty():column():w(textWidth):h(textHeight):gap(ctx:px(2))
	local label = ctx:s():w(textWidth):h(labelHeight):text(ctx:type("base")):weight("medium"):fg(ctx:color("text")):ellipsis()
	local description = hasDescription
			and ctx:s():w(textWidth):h(descriptionHeight):text(ctx:type("sm")):fg(ctx:color("muted")):ellipsis()
		or nil
	return { row = row, words = words, label = label, description = description, height = height }
end

---@param ctx beat.ui.Context
---@param width number
---@param stacked boolean
---@param title string
---@param description string?
---@param control wonderland.Element
---@param controlWidth number
---@param controlHeight number
---@return wonderland.Element
---@return number
local function addRow(ctx, width, stacked, title, description, control, controlWidth, controlHeight)
	local kept = cache.of(ctx, addRowStyles, "pluginsAddRow", width, controlWidth, controlHeight, stacked, description ~= nil) --[[@as beat.pages.PluginsAddRowStyles]]
	local words = div():style(kept.words):children({ text(title):style(kept.label) })
	if description ~= nil and kept.description ~= nil then
		words:children(text(description):style(kept.description))
	end
	return div():style(kept.row):children({ words, control }), kept.height
end

---@class beat.pages.PluginsDropStyles
---@field box wonderland.StyleBuilder
---@field words wonderland.StyleBuilder
---@field title wonderland.StyleBuilder
---@field copy wonderland.StyleBuilder
---@field height number

--- The drop target on the Add a plugin card. winit reports a drop but no drag enter/move/leave,
--- so the target is shown on the page itself rather than only while a file hovers the window.
---@param ctx beat.ui.Context
---@param width number
---@return beat.pages.PluginsDropStyles
local function dropStyles(ctx, width)
	local pad = ctx:px(14)
	local icon = ctx:px(22)
	local gap = ctx:px(12)
	local titleHeight = math.floor(ctx:type("sm") * 1.4)
	local copyHeight = math.floor(ctx:type("xs") * 1.4)
	local wordsHeight = titleHeight + ctx:px(2) + copyHeight
	local height = pad * 2 + math.max(icon, wordsHeight)
	local wordsWidth = math.max(ctx:px(80), width - pad * 2 - icon - gap)
	return {
		box = sty()
			:w(width):h(height):row():pad(pad):gap(gap):align("center"):radius(ctx:radius("md"))
			:bg(ctx:color("accent", 0.08)):border(ctx:px(1), ctx:color("accent", 0.35)),
		words = sty():column():w(wordsWidth):h(wordsHeight):gap(ctx:px(2)),
		title = ctx:s():w(wordsWidth):h(titleHeight):text(ctx:type("sm")):weight("semibold"):fg(ctx:color("text")):ellipsis(),
		copy = ctx:s():w(wordsWidth):h(copyHeight):text(ctx:type("xs")):fg(ctx:color("muted")):ellipsis(),
		height = height
	}
end

---@class beat.pages.PluginsUrlControlStyles
---@field style wonderland.StyleBuilder
---@field gap number

---@class beat.pages.PluginsFolderControlStyles
---@field style wonderland.StyleBuilder
---@field label wonderland.StyleBuilder
---@field gap number

--- The "Add a plugin" card: a URL to download, a local bundle to import or drop, and the plugins
--- folder. It sits apart from the installed list, which only lists plugins that are already in
--- the folder.
---@param app beat.App
---@param ctx beat.ui.Context
---@param width number
---@param state beat.PageState
---@return wonderland.Element
---@return number
local function addCard(app, ctx, width, state)
	local theme = app.services.appearance.theme
	local inner = width - theme:px(PAD) * 2
	local stacked = settingsList.stacked(app, inner)
	local handlers = handlersFor(app)

	local gap = theme:px(8)
	local installWidth = theme:px(88)
	-- Beside the words the field keeps a bounded width so the description still has room; when
	-- stacked under them it fills the card.
	local fieldWidth = math.max(theme:px(120), inner - gap - installWidth)
	if not stacked then
		fieldWidth = math.min(theme:px(360), math.max(theme:px(120), inner - gap - installWidth - theme:px(180)))
	end
	local urlControlWidth = fieldWidth + gap + installWidth
	local urlControlHeight = theme:px(34)
	local urlKeeper = styles.of(theme, "pluginsUrlControl", urlControlWidth) --[[@as beat.pages.PluginsUrlControlStyles]]
	if urlKeeper.style == nil or urlKeeper.gap ~= gap then
		urlKeeper.gap = gap
		urlKeeper.style = sty():row():w(urlControlWidth):h(urlControlHeight):gap(gap):align("center")
	end
	local urlControl = div()
		:style(assert(urlKeeper.style))
		:children({
			ui.field(
				ctx,
				{
					name = "pluginInstallUrl",
					value = state.installUrl or "",
					placeholder = "https://example.com/plugin.lua",
					oninput = handlers.input,
					onsubmit = handlers.submit,
					width = fieldWidth
				}
			),
			ui.button(
				ctx,
				{
					label = "Install",
					variant = "primary",
					onClick = INSTALL,
					height = theme:px(32),
					width = installWidth
				}
			)
		})
	local urlRow, urlHeight = addRow(
		ctx,
		inner,
		stacked,
		"Install from URL",
		"A link to a .lua plugin bundle",
		urlControl,
		urlControlWidth,
		urlControlHeight
	)

	local importWidth = theme:px(134)
	local importRow, importHeight = addRow(
		ctx,
		inner,
		stacked,
		"Import from a file",
		"Choose a .lua plugin bundle from this device",
		ui.button(
			ctx,
			{
				label = "Import file…",
				icon = "folder",
				onClick = IMPORT,
				height = theme:px(32),
				width = importWidth
			}
		),
		importWidth,
		theme:px(32)
	)

	local folderLabelWidth = theme:px(80)
	local folderSize = theme:px(32)
	local folderGap = theme:px(6)
	local folderWidth = folderLabelWidth + folderGap + folderSize
	local folderKeeper = styles.of(theme, "pluginsFolderControl", folderWidth) --[[@as beat.pages.PluginsFolderControlStyles]]
	if folderKeeper.style == nil or folderKeeper.gap ~= folderGap then
		folderKeeper.gap = folderGap
		folderKeeper.style = sty():row():w(folderWidth):h(folderSize):gap(folderGap):align("center")
		folderKeeper.label = theme:s():w(folderLabelWidth):h(folderSize):text(theme:type("xs")):fg(theme:color("muted")):ellipsis()
	end
	local folderControl = div()
		:style(assert(folderKeeper.style))
		:children({
			text("Open folder"):style(assert(folderKeeper.label)),
			ui.iconButton(
				ctx,
				{
					name = "folder",
					size = folderSize,
					onClick = OPEN_FOLDER,
					key = "pluginsFolder"
				}
			)
		})
	local folderRow, folderHeight = addRow(
		ctx,
		inner,
		stacked,
		"Plugins folder",
		"Where beat keeps installed plugin files",
		folderControl,
		folderWidth,
		folderSize
	)

	local dropKept = cache.of(ctx, dropStyles, "pluginsDrop", inner) --[[@as beat.pages.PluginsDropStyles]]
	local drop = div()
		:style(dropKept.box)
		:children({
			ui.icon(ctx, { name = "add", size = theme:px(22), colour = theme:color("accent") }),
			div()
				:style(dropKept.words)
				:children({
					text("Drop to install plugin"):style(dropKept.title),
					text("Drop a .lua file anywhere on this page"):style(dropKept.copy)
				})
		})

	local cardGap = theme:space(12)
	local cardPad = theme:px(PAD)
	local cardHeight = cardPad * 2 + theme:px(24) + cardGap * 4 + urlHeight + importHeight + folderHeight + dropKept.height
	local card = ui.card(
		ctx,
		{
			title = "Add a plugin",
			children = { urlRow, importRow, folderRow, drop },
			height = cardHeight,
			padding = cardPad,
			gap = cardGap
		}
	)
	return card, cardHeight
end

---@param app beat.App
---@return beat.PluginStatus[]
local function builtinPlugins(app)
	local found = {}
	for _, entry in ipairs(app.pluginStates) do
		if entry.builtin then found[#found + 1] = entry end
	end
	return found
end

--- The user plugins installed in the plugins folder, in the order the loader lists them.
---@param app beat.App
---@return beat.PluginStatus[]
local function installedPlugins(app)
	local found = {}
	for _, entry in ipairs(app.pluginStates) do
		if not entry.builtin and entry.file ~= nil then found[#found + 1] = entry end
	end
	return found
end

--- One plugin's settings card: its title and the view it returned, at the height it asked for.
--- A view or height that raises switches the plugin off the same way any other hook does, and the
--- card is left out of this frame.
---@param app beat.App
---@param uiCtx beat.ui.Context
---@param entry beat.PluginSettings
---@param width number # The inner width the plugin's view is given
---@return wonderland.Element?
---@return number height
local function settingsCard(app, uiCtx, entry, width)
	local theme = app.services.appearance.theme
	local plugin = entry.plugin

	---@type beat.PluginSettingsContext
	local ctx = {
		plugin = plugin.name,
		values = app.services.settings:plugin(plugin.name),
		width = width,
		set = |key, value| -> { type = "pluginSetting", plugin = plugin.name, key = key, value = value }
	}

	local okHeight, height = pcall(entry.height, app, ctx)
	if not okHeight then
		app.registry:disable(plugin, tostring(height))
		return nil, 0
	end
	if type(height) ~= "number" or height ~= height or height < 0 then
		app.registry:disable(plugin, "settings height must be a size")
		return nil, 0
	end

	local okView, view = pcall(entry.view, app, ctx)
	if not okView then
		app.registry:disable(plugin, tostring(view))
		return nil, 0
	end
	if view == nil then
		app.registry:disable(plugin, "settings view returned nothing")
		return nil, 0
	end

	local titleHeight = theme:px(SETTINGS_TITLE)
	local gap = theme:space(12)
	local cardHeight = theme:px(PAD * 2) + titleHeight + gap + height
	local card = ui.card(
		uiCtx,
		{
			title = entry.title,
			children = { view },
			height = cardHeight,
			padding = theme:px(PAD),
			gap = gap
		}
	)

	return card, cardHeight
end

--- The banner under the title when a switch is waiting for the next start, with the button that
--- starts it again now. Returns the element and the height it takes in the page.
---@param app beat.App
---@param ctx beat.ui.Context
---@param width number
---@return wonderland.Element
---@return number
local function restartBanner(app, ctx, width)
	local theme = app.services.appearance.theme
	local padY = theme:px(12)
	local padX = theme:px(16)
	local buttonWidth = theme:px(96)
	local buttonHeight = theme:px(32)
	local gap = theme:px(12)
	local textHeight = math.floor(theme:type("sm") * 1.4)
	local height = padY * 2 + math.max(textHeight, buttonHeight)
	local textWidth = math.max(theme:px(80), width - padX * 2 - buttonWidth - gap)

	local button = ui.button(
		ctx,
		{
			label = "Restart",
			variant = "primary",
			onClick = { type = "restartApp" },
			height = buttonHeight,
			width = buttonWidth
		}
	)
	local element = div()
		:style(
			sty()
				:row():w(width):h(height):pad(padY, padX, padY, padX):gap(gap):align("center"):justify("space-between")
				:radius(theme:radius("md")):bg(theme:color("warning", 0.12))
		)
		:children({
			text("Restart beat to apply plugin changes"):style(
				theme:s():w(textWidth):h(textHeight):text(theme:type("sm")):fg(theme:color("text")):ellipsis()
			),
			button
		})
	return element, height
end

---@param app beat.App
---@param page beat.PageInstance
---@param window wonderland.RenderWindow
---@return wonderland.Element
function plugins.view(app, page, window)
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local mobile = metrics.mobile(app, window.width)
	local column = settingsList.columnWidth(app, metrics.contentWidth(app, window.width))
	local titleHeight = math.floor(theme:type("xxl") * 1.25)
	local gap = theme:px(28)

	-- The built-ins that cannot be off, then the built-ins that can, and then the user plugins.
	local core, optional = {}, {}
	for _, entry in ipairs(builtinPlugins(app)) do
		if entry.required or keyOf(entry) == nil then
			core[#core + 1] = entry
		else
			optional[#optional + 1] = entry
		end
	end
	local installed = installedPlugins(app)

	-- A switch is only real on the next start, so the page says when one is waiting for it.
	local restarting = false
	for _, entry in ipairs(app.pluginStates) do
		if pending(entry, app.services.settings.values) ~= nil then
			restarting = true
			break
		end
	end

	local children = {}
	local totalHeight = titleHeight

	local title = text("Plugins"):style(
		theme:s():h(titleHeight):text(theme:type("xxl")):weight("bold"):fg(theme:color("text"))
	)
	if mobile then
		children[#children + 1] = title
	else
		local back = ui.button(
			ctx,
			{
				label = "Back to settings",
				onClick = { type = "navigate", page = { kind = "settings" } },
				height = theme:px(32),
				width = theme:px(140)
			}
		)
		children[#children + 1] = div()
			:style(sty():row():w(column):h(titleHeight):align("center"):justify("space-between"))
			:children({ title, back })
	end

	if restarting then
		local banner, bannerHeight = restartBanner(app, ctx, column)
		children[#children + 1] = banner
		totalHeight += gap + bannerHeight
	end

	---@param heading string
	---@param rows beat.components.SettingsItem[]
	local function addGroup(heading, rows)
		if #rows == 0 then return end
		local element, height = settingsList.group(app, { title = heading, rows = rows, width = column })
		children[#children + 1] = element
		totalHeight += gap + height
	end

	local coreRows = {}
	for _, entry in ipairs(core) do
		coreRows[#coreRows + 1] = entryRow(app, entry, column, true)
	end
	addGroup("Core plugins", coreRows)

	local optionalRows = {}
	for _, entry in ipairs(optional) do
		optionalRows[#optionalRows + 1] = entryRow(app, entry, column)
	end
	addGroup("Built-in", optionalRows)

	local state = page.state
	local add, addHeight = addCard(app, ctx, column, state)
	children[#children + 1] = add
	totalHeight += gap + addHeight

	local installedRows = {}
	for _, entry in ipairs(installed) do
		installedRows[#installedRows + 1] = installedRow(app, ctx, entry, column)
	end
	if #installed == 0 then installedRows[1] = noPluginsRow(app, column) end
	addGroup("Installed plugins", installedRows)

	-- A section of its own for the cards plugins asked the page to show.
	local inner = column - theme:px(PAD) * 2
	local cards = {}
	local cardsHeight = 0
	local cardGap = theme:px(16)
	for _, entry in ipairs(app.registry:settings()) do
		local card, height = settingsCard(app, ctx, entry, inner)
		if card ~= nil then
			if #cards > 0 then cardsHeight += cardGap end
			cards[#cards + 1] = card
			cardsHeight += height
		end
	end
	if #cards > 0 then
		local heading, headingHeight = sectionHeading(app, "Plugin Settings", column)
		local headingGap = theme:px(8)
		local sectionHeight = headingHeight + headingGap + cardsHeight
		local cardsColumn = div():style(sty():column():w(column):h(cardsHeight):gap(cardGap)):children(cards)
		local section = div()
			:style(sty():column():w(column):h(sectionHeight):gap(headingGap))
			:children({ heading, cardsColumn })
		children[#children + 1] = section
		totalHeight += gap + sectionHeight
	end

	local body = div():style(sty():column():w(column):h(totalHeight):gap(gap)):children(children)
	app.services.scroll:setLimit(app:pageKey(), metrics.pageScrollLimit(app, window, totalHeight))

	if mobile then return body end
	return div()
		:style(sty():row():wrel(1.0):h(totalHeight):justify("center"))
		:children({ body })
end

return plugins
