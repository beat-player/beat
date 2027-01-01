local settingsList = require("beat.app.components.settings_list")
local ui = require("beat-ui")
local Assistant = require("beat.app.services.voice")
local files = require("beat.app.services.voice.files")
local voices = require("beat.app.services.voice.voices")

---@param app beat.App
---@param ctx beat.PluginSettingsContext
---@return wonderland.Element
---@return number height
local function build(app, ctx)
	local theme, values = app.services.appearance.theme, ctx.values
	local ground = app:ui(app.window or { width = ctx.width, height = ctx.width })
	local rows = {}
	---@param label string
	---@param description string
	---@param key string
	---@param isOn boolean
	local function toggle(label, description, key, isOn)
		rows[#rows + 1] = settingsList.row(app, {
			label = label, description = description, width = ctx.width, controlWidth = theme:px(48),
			control = settingsList.toggle(app, { on = isOn, onClick = ctx.set(key, not isOn) --[[@as beat.Message]] })
		})
	end
	---@param label string
	---@param description string
	---@param button string
	---@param kind string
	local function press(label, description, button, kind)
		local wide = ui.buttonWidth(ground, button, false, theme:px(96))
		rows[#rows + 1] = settingsList.row(app, {
			label = label, description = description, width = ctx.width, controlWidth = wide,
			control = ui.button(ground, { label = button, onClick = { type = kind, custom = true }, width = wide, height = theme:px(32) })
		})
	end
	local voice = Assistant.instance
	local problem = files.problem()
	if problem ~= nil then
		rows[1] = settingsList.row(app, { label = "Not here yet", description = problem, width = ctx.width })
	elseif voice ~= nil and not voice.isReady then
		local size = 0
		for _, download in ipairs(files.downloads()) do size += download.size end
		local install = voice.install
		press("Speech recognition", install ~= nil and math.floor(install.progress * 100) .. "% downloaded" or string.format("Runs on this device. %d MB to download", size / 1e6),
			install ~= nil and "Cancel" or "Download", install ~= nil and "voice:cancelInstall" or "voice:install")
	elseif voice ~= nil then
		press("Talk to beat", app:ui(app.window or { width = ctx.width, height = ctx.width }).mobile and "Or the microphone in the search field" or "Or press Ctrl+T, or the microphone in the search field", "Talk", "voice:listen")
		press("What you can say", "Play, skip, ask what is playing, and more", "Show", "voice:help")
		toggle("Hey beat", "Keeps the microphone open to wait for “Hey beat” or “Okay beat”", "wake", values.wake == true)
		press("Teach it your voice", values.taught ~= nil and "It knows how you say “Hey beat”" or "If “Hey beat” does not always work", values.taught ~= nil and "Again" or "Teach", "voice:teach")
		toggle("Lower the music while listening", "It hears you better", "lower", values.lower ~= false)
		toggle("Say the answers", "Only shown on the screen otherwise", "speak", values.speak ~= false)
		local talker = voices.find(values.voice)
		if values.speak ~= false then press("Voice", talker.name .. ", a " .. talker.kind, "Next", "voice:nextVoice") end
		local learned = type(values.learned) == "table" and #values.learned or 0
		if learned > 0 then press("Learned names", learned .. (learned == 1 and " name" or " names") .. " you corrected", "Forget", "voice:forget") end
		press("Speech recognition", "Remove what was downloaded", "Remove", "voice:remove")
	end
	return settingsList.group(app, { rows = rows, width = ctx.width })
end

return build
