-- What is on the screen while it listens: how loud it is, what it understood, and what it did or has to ask.
local dialog = require("beat.app.components.dialog")
local measure = require("beat.app.components.helpers.measure")
local ui = require("beat-ui")
local wonderland = require("wonderland")
local actions = require("beat.app.services.voice.actions")
local Assistant = require("beat.app.services.voice")
local files = require("beat.app.services.voice.files")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local WIDTH, WAVE, ROW, BAR = 440, 56, 46, 5
local LISTEN = { type = "voice:listen", custom = true }
local DISMISS = { type = "dismiss" }
local TITLES = { listening = "Listening", asking = "Did you mean", answer = "Voice", unknown = "I don't know that one", install = "Voice control", teaching = "Teach it your voice", help = "What you can say", welcome = "Say “Hey beat”" }

---@type { text: string, needs: string? }[]
local HELP = {
	{ text = "Play Daft Punk · shuffle Radiohead · play something random · play Gorillaz next · play this album" },
	{ text = "Pause · skip · go back · turn it up · volume fifty percent · skip forward thirty seconds" },
	{ text = "Shuffle by album · repeat this song · stop in twenty minutes · stop after this song" },
	{ text = "What song is this? · What's playing next? · How much is left?" },
	{ text = "Show me Pink Floyd · add this song to Road Trip · make a playlist called Summer" },
	{ text = "Download Rick Astley from YouTube", needs = "ytdl" }
}

local panel = { leaves = true }

function panel.new() return {} end

function panel.close()
	if Assistant.instance ~= nil then Assistant.instance:closed() end
end

---@param body beat.components.Dialog
---@param value string
---@param size string
---@param token string
local function words(body, theme, value, size, token)
	local points = theme:type(size)
	local style = theme:s():w(body.inner):text(points):weight("bold"):fg(theme:color(token))
	local lines = measure.wrap(body.app, value, style, points, body.inner, 3)
	local height = math.floor(points * 1.3)
	local block = div():style(sty():column():w(body.inner):h(height * #lines))
	for _, line in ipairs(lines) do block:children(div():style(sty():w(body.inner):h(height)):children(text(line):style(style))) end
	body:add(block, height * #lines)
end

---@param app beat.App
---@param window wonderland.RenderWindow
function panel.view(app, _overlay, window)
	local voice = Assistant.instance
	if voice == nil then return nil end
	local theme, ctx = app.services.appearance.theme, app:ui(window)
	local body = dialog.new(app, window, WIDTH, true)
	local buttons = {}

	local function wave()
		local levels, colour = voice.levels, theme:color("accent")
		local width, height, bar = body.inner, theme:px(WAVE), theme:px(BAR)
		body:add(div():style(sty():w(width):h(height)):canvas(function(canvas)
			local step = (canvas.width - bar) / (#levels - 1)
			for at, level in ipairs(levels) do
				local tall = math.max(bar, level * canvas.height)
				canvas:rect((at - 1) * step, (canvas.height - tall) / 2, bar, tall, colour, bar / 2)
			end
		end), height)
	end
	if voice.phase == "install" then
		local problem, install = files.problem(), voice.install
		if problem ~= nil then
			body:copy(problem .. ".")
			buttons = { dialog.button(app, ctx, "Close", DISMISS) }
		elseif install ~= nil then
			body:copy(install.finisher ~= nil and "Checking what was downloaded" or string.format("Downloading: %d of %d MB", install.progress * install.total / 1e6, install.total / 1e6))
			body:add(ui.progressBar(ctx, { value = install.progress, width = body.inner }), ctx:px(4))
			buttons = { dialog.button(app, ctx, "Cancel", { type = "voice:cancelInstall", custom = true }), dialog.button(app, ctx, "Hide", DISMISS, "secondary") }
		else
			local size = 0
			for _, download in ipairs(files.downloads()) do size += download.size end
			body:copy(string.format("Say what you want to hear. It all happens on this device: nothing you say is saved or sent anywhere. It has to download %d MB first.", size / 1e6))
			if voice.installError ~= nil then body:copy(voice.installError, "danger") end
			buttons = { dialog.button(app, ctx, "Not now", DISMISS), dialog.button(app, ctx, "Download", { type = "voice:install", custom = true }, "primary") }
		end
	elseif voice.phase == "teaching" then
		wave()
		words(body, theme, voice.taught == 0 and "Say “Hey beat”" or voice.taught < 4 and "Again: “Hey beat”" or "One moment", "lg", "text")
		body:copy(voice.taught .. " of 4. Say it the way you would from where you usually sit.")
		buttons = { dialog.button(app, ctx, "Cancel", DISMISS) }
	elseif voice.phase == "welcome" then
		body:copy("beat can wait for you to say “Hey beat”, so you don't have to press anything. Say it four times, and it learns your voice.")
		body:copy("The microphone stays open for that. What it hears never leaves this device, and you can switch it off in the plugin's settings.")
		buttons = { dialog.button(app, ctx, "Just talk", LISTEN), dialog.button(app, ctx, "Teach it", { type = "voice:teach", custom = true }, "primary", "microphone") }
	elseif voice.phase == "help" then
		for _, line in ipairs(HELP) do
			if line.needs == nil or voice.registry:hasPlugin(line.needs) then body:copy(line.text) end
		end
		buttons = { dialog.button(app, ctx, "Close", DISMISS), dialog.button(app, ctx, "Talk", LISTEN, "primary", "microphone") }
	elseif voice.phase == "listening" then
		wave()
		words(body, theme, voice.text ~= "" and voice.text or "What do you want to hear?", "lg", voice.text ~= "" and "text" or "muted")
		buttons = { dialog.button(app, ctx, "Cancel", DISMISS), dialog.button(app, ctx, "Done", LISTEN, "secondary") }
	elseif voice.phase == "asking" then
		body:copy("I heard “" .. voice.text .. "”. Say which one, or press it.")
		for at, match in ipairs(voice.options) do
			local title, detail = actions.describe(match, voice.commands)
			local height = theme:px(ROW)
			local label = theme:s():w(body.inner - theme:px(28)):text(theme:type("base")):weight("bold"):fg(theme:color("text")):ellipsis()
			local row = div():style(sty():column():w(body.inner):h(height):pad(0, theme:px(14), 0, theme:px(14)):justify("center"):radius(theme:radius("md")):bg(theme:color("surface")))
				:hover(sty():bg(theme:color("text", 0.12))):onClick({ type = "voice:choose", custom = true, index = at }):children(text(title):style(label))
			if detail ~= nil then row:children(text(detail):style(theme:s():w(body.inner - theme:px(28)):text(theme:type("sm")):fg(theme:color("muted")):ellipsis())) end
			body:add(row, height)
		end
		buttons = { dialog.button(app, ctx, "Cancel", DISMISS), dialog.button(app, ctx, "Try again", LISTEN, "secondary", "microphone") }
	elseif voice.phase == "unknown" then
		body:copy("I heard “" .. voice.text .. "”.")
		buttons[1] = dialog.button(app, ctx, "Cancel", DISMISS)
		local wanted = voice.text:match("^play%s+(.+)$") or voice.text
		if voice.registry:hasPlugin("ytdl") then
			buttons[2] = dialog.button(app, ctx, "Search YouTube", { type = "voice:youtube", custom = true, text = wanted }, "secondary")
		end
		buttons[#buttons + 1] = dialog.button(app, ctx, "Try again", LISTEN, "primary", "microphone")
	else
		local answer = voice.answer
		if voice.text ~= "" then body:copy("“" .. voice.text .. "”") end
		if answer ~= nil then words(body, theme, answer.text, "lg", answer.isProblem and "danger" or "text") end
	end
	return body:view({ title = TITLES[voice.phase] or "", actions = #buttons > 0 and buttons or nil, closable = #buttons == 0 })
end

return panel
