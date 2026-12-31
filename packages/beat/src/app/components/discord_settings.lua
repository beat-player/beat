-- What there is to say about Discord: what it shows of a song, with that as it will look there over the settings, which
-- changes as they are typed.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local cover = require("beat.app.components.cover")
local logo = require("beat.app.components.logo")
local settingsList = require("beat.app.components.settings_list")
local format = require("beat.app.components.helpers.format")
local presence = require("beat.app.services.discord.presence")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

-- Discord's own colors, in which it is seen whatever skin is on here.
local CARD, LIST, INK, SOFT, FAINT, LINE, BUTTON, ONLINE = "#232428", "#2b2d31", "#f2f3f5", "#dbdee1", "#949ba4", "#4e5058", "#4e5058", "#23a55a"
local PAD, ART, CARD_HEIGHT, WITH_BUTTON, CARD_WIDTH, LIST_WIDTH, LIST_HEIGHT = 14, 72, 128, 172, 340, 250, 56
local ROW, GAP, LABEL, STATUS, NOTE = 34, 10, 130, 40, 18
local NOTES = {
	"Lines can have {title}, {artist}, {album} and {year}.",
	"Album covers are looked up on Apple Music.",
	"Discord doesn't show you your own button. Others see it."
}

-- Nothing plays: what is shown all the same, so that there is something to see.
---@type beat.Track
local SAMPLE = {
	id = -3, title = "Song title", artist = "Artist", album = "Album", path = "", albumId = -1, duration = 215, artistId = -1, albumArtist = "Artist", disc = 1, format = "",
	sampleRate = 0, channels = 0, modified = 0, size = 0, hasPicture = false
}
local SAMPLE_AT = 83

---@param key string
---@param value unknown
---@return beat.PluginSettingMessage
local function set(key, value) return { type = "pluginSetting", plugin = "discord", key = key, value = value } end

-- One for each of the fields: a function made in the view is another one every frame.
local typed = {} ---@type table<string, fun(value: string): beat.PluginSettingMessage>
for _, key in ipairs({ "top", "second", "coverText", "buttonLabel", "buttonUrl", "application" }) do
	---@param value string
	typed[key] = function(value) return set(key, value) end
end
local function submitted() return nil end

---@type beat.OpenURLMessage
local OPEN_PORTAL = { type = "openURL", url = "https://discord.com/developers/applications" }

---@param service beat.DiscordService
---@return string
local function statusText(service)
	local status = service.status
	if status == "connected" then return "Connected" .. (service.person ~= nil and " as " .. service.person or "") end
	if status == "connecting" then return "Connecting…" end
	if status == "refused" then return "Discord doesn't know this application ID" end
	if status == "setup" then return "Add an application ID below to connect" end
	return "Discord isn't open, or nothing is playing"
end

---@param theme beat.Theme
---@param width number
---@param size number
---@param color string
---@param weight "regular"|"medium"|"semibold"|"bold"
---@return wonderland.StyleBuilder
local function ink(theme, width, size, color, weight) return theme:s():w(width):text(theme:px(size)):weight(weight):fg(color):ellipsis() end

--- Someone's profile, with the song in it.
---@param app beat.App
---@param theme beat.Theme
---@param shown beat.discord.Shown
---@param track beat.Track
---@param position number
---@param width number
---@param height number
---@return wonderland.Element
local function profile(app, theme, shown, track, position, width, height)
	local pad, art, gap = theme:px(PAD), theme:px(ART), theme:px(12)
	local hasCover = shown.cover ~= nil
	local room = width - pad * 2 - (hasCover and art + gap or 0)
	local lines = div():style(sty():column():w(room):h(art):gap(theme:px(3)):justify("center"))
	if shown.top ~= nil then lines:children(text(shown.top):style(ink(theme, room, 14, INK, "semibold"))) end
	if shown.second ~= nil then lines:children(text(shown.second):style(ink(theme, room, 13, SOFT, "regular"))) end
	if shown.startedAt ~= nil then
		local clock = theme:s():text(theme:px(11)):fg(FAINT)
		if shown.endsAt ~= nil then
			local wide, thick = theme:px(34), theme:px(3)
			local bar = math.max(1, room - (wide + theme:px(6)) * 2)
			local played = math.max(0, math.min(1, position / math.max(1, track.duration)))
			lines:children(div():style(sty():row():w(room):h(theme:px(16)):gap(theme:px(6)):align("center")):children(
				div():style(sty():row():w(wide)):children(text(format.clock(position)):style(clock)),
				div():style(sty():w(bar):h(thick)):canvas(function(canvas)
					canvas:rect(0, 0, canvas.width, canvas.height, LINE, canvas.height / 2)
					canvas:rect(0, 0, canvas.width * played, canvas.height, INK, canvas.height / 2)
				end),
				div():style(sty():row():w(wide):justify("end")):children(text(format.clock(track.duration)):style(clock))
			))
		else
			lines:children(text(format.clock(position)):style(theme:s():text(theme:px(12)):weight("semibold"):fg(ONLINE)))
		end
	end

	local body = div():style(sty():row():w(width - pad * 2):h(art):gap(gap):align("center"))
	if hasCover then
		local library = app.services.library.current
		local album = shown.cover ~= "beat" and library ~= nil and library:album(track.albumId) or nil
		-- Until the cover is found out there, or without one, it is the picture of the application.
		local values = app.services.settings:plugin("discord")
		if album == nil and values.cover == "album" and library ~= nil then album = library:album(track.albumId) end
		body:children(album ~= nil and cover.view(app, { album = album, size = art, radius = theme:px(8) })
			or div():style(sty():row():size(art, art):radius(theme:px(8)):bg("#101012"):align("center"):justify("center")):children(logo.view(app, { size = theme:px(38), colour = "#c6f135" })))
	end
	body:children(lines)

	local card = div():style(sty():column():w(width):h(height):pad(pad):gap(theme:px(8)):radius(theme:px(8)):bg(CARD)):children(
		text("Listening to beat"):style(theme:s():h(theme:px(16)):text(theme:px(12)):weight("bold"):fg(SOFT)),
		body
	)
	if shown.button ~= nil then
		card:children(div():style(sty():row():w(width - pad * 2):h(theme:px(34)):radius(theme:px(4)):bg(BUTTON):align("center"):justify("center")):children(
			text(shown.button.label):style(theme:s():text(theme:px(13)):weight("semibold"):fg(INK))
		))
	end
	return card
end

--- And where they are in a list of people.
---@param theme beat.Theme
---@param name string
---@param shown beat.discord.Shown?
---@param width number
---@return wonderland.Element
local function member(theme, name, shown, width)
	local pad, size, gap = theme:px(10), theme:px(34), theme:px(10)
	local room = width - pad * 2 - size - gap
	local said = "beat"
	if shown?.name == "top" and shown?.top ~= nil then said = assert(shown?.top) elseif shown?.name == "second" and shown?.second ~= nil then said = assert(shown?.second) end
	local words = div():style(sty():column():w(room):h(theme:px(LIST_HEIGHT)):gap(theme:px(2)):justify("center")):children(text(name):style(ink(theme, room, 14, INK, "medium")))
	if shown ~= nil then words:children(text("Listening to " .. said):style(ink(theme, room, 12, FAINT, "regular"))) end
	local letter = name:match("^[%z\1-\127\194-\244][\128-\191]*") or "?"
	return div():style(sty():row():w(width):h(theme:px(LIST_HEIGHT)):pad(0, pad, 0, pad):gap(gap):align("center"):radius(theme:px(8)):bg(LIST)):children(
		div():style(sty():row():size(size, size):radius(size / 2):bg("#5865f2"):align("center"):justify("center")):children(
			text(letter:upper()):style(theme:s():text(theme:px(15)):weight("bold"):fg(INK)),
			div():style(sty():size(theme:px(12), theme:px(12)):offset(size - theme:px(10), size - theme:px(10)):radius(theme:px(6)):bg(ONLINE):border(theme:px(2), LIST))
		),
		words
	)
end

---@param values beat.discord.Settings
---@param hasApplication boolean
---@return string[]
local function rowsOf(values, hasApplication)
	local rows = { "top", "second", "name", "cover" } ---@type string[]
	if values.cover ~= "none" then rows[#rows + 1] = "coverText" end
	rows[#rows + 1] = "time"
	rows[#rows + 1] = "paused"
	rows[#rows + 1] = "button"
	if values.button ~= "none" then rows[#rows + 1] = "buttonLabel" end
	if values.button == "own" then rows[#rows + 1] = "buttonUrl" end
	-- Without one of beat's own nothing works before this is said.
	table.insert(rows, hasApplication and #rows + 1 or 1, "application")
	return rows
end

---@type table<string, string>
local LABELS = {
	top = "Top line", second = "Second line", name = "In the member list", cover = "Picture", coverText = "Picture text", time = "Time", paused = "While paused",
	button = "Button", buttonLabel = "Button text", buttonUrl = "Button link", application = "Application ID"
}
---@type table<string, string>
local HINTS = {
	top = "{title}", second = "{artist}", coverText = "{album}", buttonLabel = "What the button says", buttonUrl = "https://", application = "From Discord's developer page"
}
---@type table<string, string[][]>
local CHOICES = {
	name = { { "Top line", "top" }, { "Second line", "second" }, { "beat", "app" } },
	cover = { { "Album cover", "album" }, { "beat's logo", "logo" }, { "None", "none" } },
	time = { { "Progress bar", "bar" }, { "Time played", "elapsed" }, { "None", "none" } },
	paused = { { "Hide it", "hide" }, { "Say paused", "show" } },
	button = { { "None", "none" }, { "YouTube", "youtube" }, { "Last.fm", "lastfm" }, { "My own", "own" } }
}

---@param theme beat.Theme
---@param width number
---@return boolean isWide # There is room for both pictures beside each other
local function isWide(theme, width) return width >= theme:px(CARD_WIDTH + LIST_WIDTH + 16) end

---@param values beat.discord.Settings
---@return number # Before the scale
local function cardHeight(values) return values.button ~= "none" and WITH_BUTTON or CARD_HEIGHT end

---@param app beat.App
---@return beat.DiscordService
local function serviceOf(app) return (app.services --[[@as table<string, unknown>]]).discord --[[@as beat.DiscordService]] end

---@type beat.PluginSettingsDefinition
return {
	title = "Discord",
	defaults = presence.DEFAULTS --[[@as table<string, unknown>]],
	---@param app beat.App
	---@param ctx beat.PluginSettingsContext
	view = function(app, ctx)
		local theme, uiCtx = app.services.appearance.theme, app:ui(assert(app.window))
		local values, service = ctx.values --[[@as beat.discord.Settings]], serviceOf(app)
		local width, gap, row = ctx.width, theme:px(GAP), theme:px(ROW)

		-- The song that is on, or one made up, as it is when it plays.
		local playback = app.services.playback
		local track, position = playback:current() or SAMPLE, SAMPLE_AT
		if track ~= SAMPLE then
			position = playback.player:position()
			if playback.player:isPlaying() then playback:markClock() end
		end
		local isPlaying = track == SAMPLE or playback.player:isPlaying()
		-- Hidden while it is paused, there is still what it looks like when it isn't.
		local isHidden = not isPlaying and values.paused ~= "show"
		local shown = assert(presence.of(values, track, isPlaying or isHidden, os.time() - position))
		local wide = isWide(theme, width)
		local cardWide, cardTall = math.min(width, theme:px(CARD_WIDTH)), theme:px(cardHeight(values))
		local listWide = wide and math.min(theme:px(LIST_WIDTH), width - cardWide - theme:px(16)) or cardWide
		local list = div():style(sty():column():w(listWide):gap(theme:px(8))):children(member(theme, service.person or "You", shown, listWide))
		local card = profile(app, theme, shown, track, position, cardWide, cardTall)
		local pictures = wide and div():style(sty():row():w(width):h(cardTall):gap(theme:px(16))):children(card, list)
			or div():style(sty():column():w(width):gap(gap)):children(card, list)

		local isOn = service.status == "connected"
		local dot = theme:px(8)
		local note = isHidden and isOn and "Paused, so nothing is shown now" or statusText(service)
		local column = div():style(sty():column():w(width):gap(gap)):children(
			div():style(sty():row():w(width):h(theme:px(STATUS) - gap):gap(theme:px(8)):align("center")):children(
				div():style(sty():size(dot, dot):radius(dot / 2):bg(theme:color(isOn and "success" or service.status == "refused" and "danger" or "faint"))),
				text(note):style(theme:s():w(width - dot - theme:px(8)):text(theme:type("sm")):fg(theme:color("muted")):ellipsis())
			),
			pictures
		)

		local label = math.min(theme:px(LABEL), math.floor(width * 0.35))
		local room = width - label - gap
		for _, key in ipairs(rowsOf(values, service:hasOwnApplication())) do
			local control ---@type wonderland.Element
			local choices = CHOICES[key]
			if choices ~= nil then
				local options = {} ---@type beat.components.SettingsOption[]
				for at, choice in ipairs(choices) do
					options[at] = { label = assert(choice[1]), message = set(key, choice[2]), selected = (values --[[@as table<string, unknown>]])[key] == choice[2] }
				end
				control = settingsList.segmented(app, { width = math.min(room, theme:px(420)), options = options })
			else
				local own = math.min(room, theme:px(420))
				local button = key == "application" and theme:px(120) or 0
				control = div():style(sty():row():w(own):h(row):gap(theme:px(8))):children(ui.field(uiCtx, {
					name = "discord." .. key, value = tostring((values --[[@as table<string, unknown>]])[key] or ""), placeholder = assert(HINTS[key]),
					oninput = assert(typed[key]), onsubmit = submitted, height = row, width = button > 0 and own - button - theme:px(8) or own
				}))
				if button > 0 then control:children(ui.button(uiCtx, { label = "Get one", onClick = OPEN_PORTAL, width = button, height = row })) end
			end
			column:children(div():style(sty():row():w(width):h(row):gap(gap):align("center")):children(
				text(assert(LABELS[key])):style(theme:s():w(label):text(theme:type("sm")):fg(theme:color("text")):ellipsis()), control
			))
		end
		local small = theme:s():w(width):h(theme:px(NOTE)):text(theme:type("xs")):fg(theme:color("faint")):ellipsis()
		local notes = div():style(sty():column():w(width):h(theme:px(NOTE) * #NOTES))
		for _, said in ipairs(NOTES) do notes:children(text(said):style(small)) end
		column:children(notes)
		return column
	end,
	---@param app beat.App
	---@param ctx beat.PluginSettingsContext
	height = function(app, ctx)
		local theme, values = app.services.appearance.theme, ctx.values --[[@as beat.discord.Settings]]
		local gap, rows = theme:px(GAP), #rowsOf(values, serviceOf(app):hasOwnApplication())
		local pictures = theme:px(cardHeight(values)) + (isWide(theme, ctx.width) and 0 or gap + theme:px(LIST_HEIGHT))
		return theme:px(STATUS) + pictures + rows * (theme:px(ROW) + gap) + gap + theme:px(NOTE) * #NOTES
	end
}
