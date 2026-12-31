-- What a plugin, or beat itself in its last run, went down with and where, for whoever is going to
-- fix it: the whole traceback, scrolled, and a button that copies it with the versions it happened on.
local wonderland = require("wonderland")
local scrollBar = require("beat.app.components.helpers.scroll_bar")
local path = require("path")
local dialog = require("beat.app.components.dialog")
local measure = require("beat.app.components.helpers.measure")
local styles = require("beat.app.components.helpers.styles")
local Scroll = require("beat.app.services.scroll")
local crash = require("beat.crash")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local LIST_KEY = "crash:log"
---@type beat.DismissMessage
local CLOSE = { type = "dismiss" }
---@type beat.CopyCrashMessage
local COPY = { type = "copyCrash" }

---@class beat.CrashState: beat.OverlayState
---@field title string
---@field copy string # What is said over the log
---@field report string # What Copy copies
---@field log string
---@field copied boolean
---@field columns number? # How many characters `lines` was broken at
---@field lines string[]
---@field scrollMax number
---@field scrollHandler fun(by: number?, to: number?): table

--- A log broken into lines of so many characters: after a space where the last half of the line has
--- one, or else inside a word, since a path has no better place. What goes on is indented so it does
--- not read as a line of its own.
---@param log string
---@param columns number
---@return string[]
local function broken(log, columns)
	local lines = {}
	for line in (log:gsub("\t", "  ") .. "\n"):gmatch("(.-)\n") do
		local lead = ""
		while #lead + #line > columns do
			local cut = columns - #lead
			local space = line:sub(1, cut):match("^.*() ")
			if space ~= nil and space > cut / 2 then cut = space end
			-- Not between the bytes of one character.
			while cut > 1 and (line:byte(cut + 1) or 0) >= 0x80 and (line:byte(cut + 1) or 0) < 0xC0 do cut -= 1 end
			lines[#lines + 1] = lead .. line:sub(1, cut)
			line, lead = line:sub(cut + 1), "    "
		end
		lines[#lines + 1] = lead .. line
	end
	return lines
end

---@param plugin beat.PluginStatus
---@return string
local function reportOf(plugin)
	local file = plugin.file ~= nil and " (" .. path.basename(plugin.file) .. ")" or ""
	return table.concat({
		crash.build(),
		"plugin " .. plugin.name .. " " .. (plugin.version or "without a version") .. file,
		"",
		plugin.trace or plugin.reason or "no reason was given"
	}, "\n")
end

--- What a crash is shown from: a plugin's by its name, or else beat's own in the run before this one.
---@param app beat.App
---@param name unknown
---@return string? title
---@return string? copy
---@return string? report
local function subject(app, name)
	if name == nil then
		if app.lastCrash == nil then return nil end
		return "beat crashed last time", "Send this along when you report it.", app.lastCrash
	end
	for _, plugin in ipairs(app.pluginStates) do
		if plugin.name == name and plugin.reason ~= nil then
			return plugin.name .. (plugin.state == "switched off" and " crashed" or " was not loaded"),
				"beat goes on without it. Whoever makes the plugin can use this to fix it.", reportOf(plugin)
		end
	end
	return nil
end

---@param app beat.App
---@param params beat.OverlayParams
---@return beat.CrashState?
local function new(app, params)
	local title, copy, report = subject(app, params.name)
	if title == nil or copy == nil or report == nil then return nil end
	app.services.toasts:opened("crash", params.name --[[@as string?]])
	app.services.scroll:reset(LIST_KEY)
	---@type beat.CrashState
	local state
	state = {
		title = title,
		copy = copy,
		report = report,
		-- The versions at the top are for whoever is sent it.
		log = report:match("\n\n(.*)$") or report,
		copied = false,
		lines = {},
		scrollMax = 0,
		scrollHandler = function(by, to)
			return { type = "scroll", key = LIST_KEY, max = state.scrollMax, by = by, to = to }
		end
	}
	return state
end

---@class beat.CrashStyles
---@field box wonderland.StyleBuilder?
---@field row wonderland.StyleBuilder
---@field line wonderland.StyleBuilder

-- What the panel is besides its log.
local AROUND_LOG = 260

---@param app beat.App
---@param state beat.CrashState
---@param body beat.components.Dialog
---@return wonderland.Element
---@return number height
local function logView(app, state, body)
	local theme = app.services.appearance.theme
	local size = theme:type("xs")
	local pad, bar = theme:px(12), scrollBar.width(theme, 6)
	local inner = body.inner - pad * 2 - bar
	local face = sty():font("monospace"):text(size):fg(theme:color("text"))
	local letter = (measure.width(app, ("0"):rep(40), face) or size * 0.62 * 40) / 40
	local columns = math.max(16, math.floor(inner / letter))
	if state.columns ~= columns then state.columns, state.lines = columns, broken(state.log, columns) end

	local lines = state.lines
	local lineHeight = math.ceil(size * 1.5)
	local full = #lines * lineHeight + pad * 2
	local room = math.max(lineHeight * 4, body.window.height - theme:px(AROUND_LOG))
	local height = math.min(full, theme:px(320), room)
	state.scrollMax = math.max(0, full - height)
	local offset = math.min(app.services.scroll:offset(LIST_KEY), state.scrollMax)

	local byHeight = styles.of(theme, "crashOverlay", body.inner)
	local kept = byHeight[height] --[[@as beat.CrashStyles?]]
	if kept == nil then
		kept = {
			box = scrollBar.style(theme, sty()
				:column():w(body.inner):h(height):pad(pad):radius(theme:radius("sm", "fields")):bg(theme:color("bg")), 6, 32),
			row = sty():row():w(inner):h(lineHeight):align("center"),
			line = face:w(inner):h(lineHeight)
		}
		byHeight[height] = kept
	end

	local first, last, place = Scroll.slices(#lines, 1, lineHeight, math.max(0, offset - pad), height)
	---@type wonderland.Element[]
	local rows = {}
	if place > 0 then rows[1] = div():style(sty():w(inner):h(place)) end
	for at = first, last do
		rows[#rows + 1] = div():style(kept.row):children(text(assert(lines[at])):style(kept.line))
	end
	local below = #lines * lineHeight - place - (last - first + 1) * lineHeight
	if below > 0 then rows[#rows + 1] = div():style(sty():w(inner):h(below)) end
	return scrollBar.draw(theme, div():style(assert(kept.box)):scroll(offset):onScroll(state.scrollHandler)):children(rows), height
end

---@type beat.OverlaySurface
local crashOverlay = {
	leaves = true,
	new = new,
	update = function(app, overlay, message)
		local state = overlay.state --[[@as beat.CrashState]]
		if message.type == "copyCrash" then
			if app.clipboard ~= nil then
				app.clipboard:setText(state.report)
				state.copied = true
			end
		elseif message.type == "scroll" and message.key == LIST_KEY then
			app.serviceCollection:handle(message)
		else
			return false
		end
		app:refresh()
		return true
	end,
	view = function(app, overlay, window)
		local state = overlay.state --[[@as beat.CrashState]]
		local ctx = app:ui(window)
		local body = dialog.new(app, window, 640, true)
		body:copy(state.copy)
		body:add(logView(app, state, body))
		local actions = { dialog.button(app, ctx, "Close", CLOSE) }
		if app.clipboard ~= nil then
			actions[2] = dialog.button(app, ctx, state.copied and "Copied" or "Copy", COPY, "primary")
		end
		return body:view({ title = state.title, actions = actions })
	end
}

return crashOverlay
