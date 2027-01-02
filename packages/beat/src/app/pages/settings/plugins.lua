-- The plugins among the settings: the ones somebody added, beat's own, and the ways to add another
-- one. What every beat has is folded away under them. A switch records what the next start should load -- plugins are part of the app from its
-- first frame, so changing them means starting it again -- and the row says so until then.
-- Installing, importing, dropping and removing are messages a service answers by downloading or
-- copying the bundle, deleting it, and rebuilding the app.
local wonderland = require("wonderland")
local fs = require("fs")
local path = require("path")
local ui = require("beat-ui")
local cache = require("beat-ui.cache")
local styles = require("beat.app.components.helpers.styles")
local measure = require("beat.app.components.helpers.measure")
local settingsList = require("beat.app.components.settings_list")
local sections = require("beat.app.pages.settings.sections")
local edition = require("beat.edition")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

-- The padding of the card another one is added with, which its height is worked out from.
local PAD = 18

local STATE = {
	loaded = { label = "Loaded", tone = "success" },
	off = { label = "Off", tone = "muted" },
	failed = { label = "Failed", tone = "danger" },
	["doesn't fit"] = { label = "Doesn't fit", tone = "danger" },
	["switched off"] = { label = "Switched off", tone = "danger" },
	skipped = { label = "Skipped", tone = "muted" }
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

---@class beat.pages.PluginsPart
local plugins = {}

local PLUGIN_DROP = { icon = "add", title = "Drop to install plugin", copy = "Release to add it to beat" }

---@return beat.DropHint
function plugins.dropHint() return PLUGIN_DROP end

--- A plugin bundle dropped on this page is installed.
---@param app beat.App
---@param _page beat.PageInstance
---@param paths string[]
---@return boolean
function plugins.drop(app, _page, paths)
	for _, dropped in ipairs(paths) do
		if fs.isfile(dropped) and dropped:sub(-4) == ".lua" then
			app:act({ type = "pluginImport", path = dropped })
			return true
		end
	end
	app:act({ type = "toast", text = "Drop a .lua plugin bundle to install it", tone = "error" })
	return true
end

---@class beat.PluginsState: beat.PageState
---@field installUrl string # What the install field holds, until the form is submitted
---@field hasCore boolean? # Whether the ones that are part of beat are shown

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
				local state = app.navigator.page.state
				if state ~= nil then state.installUrl = value end
			end,
			---@return beat.PluginInstallMessage
			submit = function()
				local state = app.navigator.page.state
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
	if message.type == "pluginsCore" then
		page.state.hasCore = not page.state.hasCore
		app:refresh()
		return true
	elseif message.type == "pluginsInstall" then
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

--- What a plugin is called among the settings, or what it calls itself.
---@param app beat.App
---@param entry beat.PluginStatus
---@return string
local function nameOf(app, entry)
	local own = app.registry.settingsByName[entry.name]
	return own ~= nil and own.title ~= entry.name and own.title or entry.name:sub(1, 1):upper() .. entry.name:sub(2)
end

--- The line under the name: what state it is in, and anything else worth knowing. Who made it
--- sits next to the name as the row's badge instead, and a pending switch has its own note beside
--- the switch, so neither is repeated here.
---@param entry beat.PluginStatus
---@return string
local function meta(entry)
	local state = STATE[entry.state] or STATE.failed
	local parts = {}
	-- The switch says what is on, and the rest is what somebody has to know.
	local isQuiet = entry.state == "loaded" or entry.state == "off"
	if not isQuiet then parts[#parts + 1] = state.label end
	local key = keyOf(entry)
	if key ~= nil and not entry.builtin then parts[#parts + 1] = key end
	if entry.reason ~= nil and not isQuiet then parts[#parts + 1] = entry.reason end
	return table.concat(parts, " · ")
end

--- The one line under a plugin's name: what state it is in, and what it adds.
---@param entry beat.PluginStatus
---@return string
local function describe(entry)
	local line = meta(entry)
	if entry.description == nil then return line end
	return line ~= "" and line .. " · " .. entry.description or entry.description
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

---@type beat.CustomMessage
local TOGGLE_CORE = { type = "pluginsCore", custom = true }

--- The way to a plugin's own section, before whatever else its row has.
---@param app beat.App
---@param ctx beat.ui.Context
---@param entry beat.PluginStatus
---@param props beat.components.SettingsRowProps
local function addSettings(app, ctx, entry, props)
	-- Last.fm is beat's own to draw.
	if app.registry.settingsByName[entry.name] == nil and entry.name ~= "lastfm" or entry.state ~= "loaded" then return end
	local theme = app.services.appearance.theme
	local size, gap = theme:px(32), theme:px(8)
	local button = ui.iconButton(ctx, { name = "settings", size = size, onClick = { type = "settingsSection", id = "plugin:" .. entry.name }, key = "plugins.settings." .. entry.name })
	local control, width = props.control, props.controlWidth or 0
	if control == nil then
		props.control, props.controlWidth, props.controlHeight = button, size, size
		return
	end
	props.controlWidth, props.controlHeight = width + gap + size, math.max(size, props.controlHeight or size)
	props.control = div():style(sty():row():w(props.controlWidth):h(props.controlHeight):gap(gap):align("center")):children(button, control)
end

--- A built-in plugin's row: its name with version and maker after it, what it is and does
--- underneath, and on the right either the switch that turns an optional one off or a badge saying
--- it cannot be switched.
---@param app beat.App
---@param ctx beat.ui.Context
---@param entry beat.PluginStatus
---@param width number # The settings column's width
---@param core boolean? # Drawn quieter, with the badge that says why it has no switch
---@return beat.components.SettingsItem
local function entryRow(app, ctx, entry, width, core)
	local theme = app.services.appearance.theme
	local values = app.services.settings.values
	local key = keyOf(entry)
	---@type beat.components.SettingsRowProps
	local props = {
		label = core and entry.name or nameOf(app, entry),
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
	addSettings(app, ctx, entry, props)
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
		label = nameOf(app, entry),
		description = describe(entry),
		width = width
	}
	local badge, badgeWidth = pluginBadge(app, entry)
	if badge ~= nil then
		props.badge = badge
		props.badgeWidth = badgeWidth
	end
	if file ~= nil then
		local buttonWidth = math.max(ui.buttonWidth(ctx, "Remove", false, theme:px(84)), ui.buttonWidth(ctx, "Details"))
		local remove = ui.button(
			ctx,
			{
				label = "Remove",
				variant = "quiet",
				onClick = {
					type = "open", overlay = "confirm_action", title = "Remove " .. nameOf(app, entry) .. "?",
					lines = { "Its file, " .. file .. ", is deleted from your plugins folder. This cannot be undone." },
					label = "Remove", sends = { type = "pluginRemove", file = file }
				},
				height = theme:px(32),
				width = buttonWidth
			}
		)
		props.control, props.controlWidth, props.controlHeight = remove, buttonWidth, theme:px(32)
		if entry.trace ~= nil then
			local gap = theme:px(8)
			local details = ui.button(ctx, {
				label = "Details",
				variant = "secondary",
				onClick = { type = "open", overlay = "crash", name = entry.name },
				height = theme:px(32),
				width = buttonWidth
			})
			props.controlWidth = buttonWidth * 2 + gap
			props.control = div():style(sty():row():w(props.controlWidth):h(theme:px(32)):gap(gap)):children({ details, remove })
		end
	end
	addSettings(app, ctx, entry, props)
	return settingsList.row(app, props)
end

--- The installed list's row when there is nothing in the plugins folder.
---@param app beat.App
---@param width number
---@return beat.components.SettingsItem
local function noPluginsRow(app, width)
	return settingsList.row(app, {
		label = "No plugins installed",
		description = "Add one below, or drop a .lua file here.",
		width = width
	})
end

---@class beat.pages.PluginsAddRowStyles
---@field row wonderland.StyleBuilder
---@field words wonderland.StyleBuilder
---@field label wonderland.StyleBuilder
---@field description wonderland.StyleBuilder?
---@field slot wonderland.StyleBuilder
---@field height number

--- One row inside the Add a plugin card: words on the left and a control on the right, or under
--- them on a narrow card. The control sits in a slot of its own height so every row is the same
--- height and the controls share a right edge.
---@param ctx beat.ui.Context
---@param width number
---@param controlWidth number
---@param slotHeight number
---@param stacked boolean
---@param hasDescription boolean
---@return beat.pages.PluginsAddRowStyles
local function addRowStyles(ctx, width, controlWidth, slotHeight, stacked, hasDescription)
	local gap = ctx:px(16)
	local stackGap = ctx:px(10)
	local textWidth = stacked and width or math.max(ctx:px(80), width - controlWidth - gap)
	local labelHeight = math.floor(ctx:type("base") * 1.35)
	local descriptionHeight = hasDescription and math.floor(ctx:type("sm") * 1.4) or 0
	local textHeight = labelHeight + (hasDescription and (ctx:px(2) + descriptionHeight) or 0)
	local height = stacked and (textHeight + stackGap + slotHeight) or math.max(textHeight, slotHeight)
	local row = stacked and sty():column():w(width):h(height):gap(stackGap)
		or sty():row():w(width):h(height):gap(gap):align("center"):justify("space-between")
	local slot = stacked
			and sty():row():w(width):h(slotHeight):align("center"):justify("end")
		or sty():row():w(controlWidth):h(slotHeight):align("center"):justify("end")
	local words = sty():column():w(textWidth):h(textHeight):gap(ctx:px(2))
	local label = ctx:s():w(textWidth):h(labelHeight):text(ctx:type("base")):weight("medium"):fg(ctx:color("text")):ellipsis()
	local description = hasDescription
			and ctx:s():w(textWidth):h(descriptionHeight):text(ctx:type("sm")):fg(ctx:color("muted")):ellipsis()
		or nil
	return { row = row, words = words, label = label, description = description, slot = slot, height = height }
end

---@param ctx beat.ui.Context
---@param width number
---@param stacked boolean
---@param title string
---@param description string?
---@param control wonderland.Element
---@param controlWidth number
---@param slotHeight number
---@return wonderland.Element
---@return number
local function addRow(ctx, width, stacked, title, description, control, controlWidth, slotHeight)
	local kept = cache.of(ctx, addRowStyles, "pluginsAddRow", width, controlWidth, slotHeight, stacked, description ~= nil) --[[@as beat.pages.PluginsAddRowStyles]]
	local words = div():style(kept.words):children({ text(title):style(kept.label) })
	if description ~= nil and kept.description ~= nil then
		words:children(text(description):style(kept.description))
	end
	local slot = div():style(kept.slot):children({ control })
	return div():style(kept.row):children({ words, slot }), kept.height
end

---@class beat.pages.PluginsUrlControlStyles
---@field style wonderland.StyleBuilder
---@field gap number

--- The "Add a plugin" card: a URL to download, a local bundle to import, and the plugins folder.
--- Dropping a .lua bundle anywhere on the page is handled by the shell's full-page drag overlay.
--- It sits apart from the installed list, which only lists plugins that are already in the folder.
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
	local installWidth = ui.buttonWidth(ctx, "Install", false, theme:px(88))
	-- Beside the words the field keeps a bounded width so the description still has room; when
	-- stacked under them it fills the card.
	local fieldWidth = math.max(theme:px(120), inner - gap - installWidth)
	if not stacked then
		fieldWidth = math.min(theme:px(360), math.max(theme:px(120), inner - gap - installWidth - theme:px(180)))
	end
	local urlControlWidth = fieldWidth + gap + installWidth
	local slotHeight = theme:px(34)
	local urlKeeper = styles.of(theme, "pluginsUrlControl", urlControlWidth) --[[@as beat.pages.PluginsUrlControlStyles]]
	if urlKeeper.style == nil or urlKeeper.gap ~= gap then
		urlKeeper.gap = gap
		urlKeeper.style = sty():row():w(urlControlWidth):h(slotHeight):gap(gap):align("center")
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
		slotHeight
	)

	local importWidth = math.max(ui.buttonWidth(ctx, "Import file…", true, theme:px(134)), ui.buttonWidth(ctx, "Open folder", true))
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
		slotHeight
	)

	local folderRow, folderHeight = addRow(
		ctx,
		inner,
		stacked,
		"Plugins folder",
		"Where beat keeps installed plugin files",
		ui.button(
			ctx,
			{
				label = "Open folder",
				icon = "folder",
				onClick = OPEN_FOLDER,
				height = theme:px(32),
				width = importWidth
			}
		),
		importWidth,
		slotHeight
	)

	local cardGap = theme:space(12)
	local cardPad = theme:px(PAD)
	local cardHeight = cardPad * 2 + theme:px(24) + cardGap * 3 + urlHeight + importHeight + folderHeight
	local card = ui.card(
		ctx,
		{
			title = "Add a plugin",
			children = { urlRow, importRow, folderRow },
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
	local buttonWidth = ui.buttonWidth(ctx, "Restart", false, theme:px(96))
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
				:radius(theme:radius("md", "cards")):bg(theme:color("warning", 0.12))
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
---@param column number
---@return wonderland.Element
---@return number height
function plugins.body(app, page, window, column)
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local stack = sections.stack(column, theme:px(28))

	-- The built-ins that cannot be off are parts of beat, and the others are extras.
	local core, optional = {}, {} ---@type beat.PluginStatus[], beat.PluginStatus[]
	for _, entry in ipairs(builtinPlugins(app)) do
		if entry.required or keyOf(entry) == nil then core[#core + 1] = entry else optional[#optional + 1] = entry end
	end
	table.sort(optional, |a, b| -> a.name < b.name)

	-- A switch is only real on the next start, so the page says when one is waiting for it.
	for _, entry in ipairs(app.pluginStates) do
		if pending(entry, app.services.settings.values) ~= nil then
			stack:add(restartBanner(app, ctx, column))
			break
		end
	end

	---@param heading string?
	---@param rows beat.components.SettingsItem[]
	local function addGroup(heading, rows)
		if #rows > 0 then stack:add(settingsList.group(app, { title = heading, rows = rows, width = column })) end
	end

	if edition.outsidePlugins then
		local rows = {} ---@type beat.components.SettingsItem[]
		for _, entry in ipairs(installedPlugins(app)) do rows[#rows + 1] = installedRow(app, ctx, entry, column) end
		if #rows == 0 then rows[1] = noPluginsRow(app, column) end
		addGroup("Installed plugins", rows)
	end
	local rows = {} ---@type beat.components.SettingsItem[]
	for at, entry in ipairs(optional) do rows[at] = entryRow(app, ctx, entry, column) end
	addGroup("Built-in", rows)
	if edition.outsidePlugins then stack:add(addCard(app, ctx, column, page.state)) end

	local isOpen, size = page.state.hasCore == true, theme:px(18)
	local parts = { settingsList.row(app, {
		label = "Parts of beat", description = #core .. " more that it can't do without", width = column, dim = true, onClick = TOGGLE_CORE,
		control = ui.icon(ctx, { name = isOpen and "chevronUp" or "chevronDown", size = size, colour = theme:color("muted") }), controlWidth = size, controlHeight = size
	}) }
	if isOpen then
		for _, entry in ipairs(core) do parts[#parts + 1] = entryRow(app, ctx, entry, column, true) end
	end
	addGroup(nil, parts)
	return stack:view()
end

return plugins
