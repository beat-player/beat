-- What Discord shows of the song that plays, as the settings have it. The picture of it in the settings is drawn from the
-- same thing that is sent, so the two can't differ.
local presence = {}

-- The icon of beat's application, for a song without a cover.
presence.LOGO = "https://cdn.discordapp.com/app-icons/1588296043391615058/6645398064be01f46fe4bd71e7318546.png?size=512"

---@class beat.discord.Settings
---@field name "app"|"top"|"second" # What it says beside the person's name in a list
---@field top string
---@field second string
---@field coverText string # While the pointer is on the cover
---@field cover "album"|"logo"|"none"
---@field time "bar"|"elapsed"|"none"
---@field paused "hide"|"show"
---@field button "none"|"youtube"|"lastfm"|"own"
---@field buttonLabel string
---@field buttonUrl string
---@field application string # Someone's own, instead of beat's

---@type beat.discord.Settings
presence.DEFAULTS = {
	name = "top", top = "{title}", second = "{artist}", coverText = "{album}", cover = "album", time = "bar", paused = "hide",
	button = "none", buttonLabel = "", buttonUrl = "", application = ""
}

--- What is shown, in words.
---@class beat.discord.Shown
---@field top string?
---@field second string?
---@field coverText string?
---@field cover string? # The address of a picture
---@field startedAt number? # In seconds since 1970
---@field endsAt number?
---@field button { label: string, url: string }?
---@field name "app"|"top"|"second"

local LEAST, MOST, MOST_LABEL, MOST_URL = 2, 128, 32, 512

--- A text no longer than so many bytes, with no letter cut in half.
---@param text string
---@param most number
---@return string
local function cut(text, most)
	if #text <= most then return text end
	local to = most - 3
	while to > 0 and assert(text:byte(to + 1)) >= 0x80 and assert(text:byte(to + 1)) < 0xC0 do to = to - 1 end
	return text:sub(1, to) .. "…"
end

--- Discord takes nothing for a line that is one letter, which some songs are.
---@param text string
---@return string?
local function line(text)
	local trimmed = text:match("^%s*(.-)%s*$") or ""
	if trimmed == "" then return nil end
	if #trimmed < LEAST then trimmed = trimmed .. "\226\128\139" end
	return cut(trimmed, MOST)
end

--- A text with what is known of the song put in. What was around something that isn't known goes with it: "by {artist}" is
--- nothing without an artist.
---@param template string
---@param track beat.Track
---@return string
function presence.fill(template, track)
	local known = { title = track.title, artist = track.artist, album = track.album, year = track.year ~= nil and tostring(track.year) or "" } ---@type table<string, string?>
	local hasField, hasAny = false, false
	local said = template:gsub("{(%a+)}", function(name)
		local value = known[name]
		if value == nil then return nil end
		hasField = true
		hasAny = hasAny or value ~= ""
		return value
	end)
	return hasField and not hasAny and "" or said
end

---@param text string
---@return string
local function encoded(text) return (text:gsub("[^%w%-_%.~]", |letter| -> ("%%%02X"):format(assert(letter:byte())))) end

---@param values beat.discord.Settings
---@param track beat.Track
---@return { label: string, url: string }?
local function buttonOf(values, track)
	local label, url = "", ""
	if values.button == "youtube" then
		label, url = "Find it on YouTube", "https://www.youtube.com/results?search_query=" .. encoded(track.artist .. " " .. track.title)
	elseif values.button == "lastfm" then
		label, url = "See it on Last.fm", "https://www.last.fm/music/" .. encoded(track.artist) .. "/_/" .. encoded(track.title)
	elseif values.button == "own" then
		label, url = "Open", values.buttonUrl:match("^%s*(.-)%s*$") or ""
	end
	if values.buttonLabel:find("%S") then label = values.buttonLabel end
	if not url:match("^https?://[^%s/]+") or #url > MOST_URL then return nil end
	return { label = cut(label, MOST_LABEL), url = url }
end

--- What there is to show of a song, or nothing when it is paused and that is to be hidden.
---@param values beat.discord.Settings
---@param track beat.Track
---@param isPlaying boolean
---@param startedAt number # When it would have begun, to be where it is now
---@param cover string? # Where its cover can be seen, once that is known
---@return beat.discord.Shown?
function presence.of(values, track, isPlaying, startedAt, cover)
	if not isPlaying and values.paused ~= "show" then return nil end
	local second = line(presence.fill(values.second, track))
	if not isPlaying then second = cut(second ~= nil and "Paused · " .. second or "Paused", MOST) end
	local isTimed = isPlaying and values.time ~= "none"
	return {
		name = values.name,
		top = line(presence.fill(values.top, track)),
		second = second,
		coverText = values.cover ~= "none" and line(presence.fill(values.coverText, track)) or nil,
		-- The one of the application until there is one of the album.
		cover = values.cover == "album" and (cover or presence.LOGO) or values.cover == "logo" and presence.LOGO or nil,
		startedAt = isTimed and startedAt or nil,
		endsAt = isTimed and values.time == "bar" and track.duration > 0 and startedAt + track.duration or nil,
		button = buttonOf(values, track)
	}
end

local NAMES = { app = 0, second = 1, top = 2 }

--- The same as Discord is told it.
---@param shown beat.discord.Shown
---@return table<string, unknown>
function presence.activity(shown)
	local name = NAMES[shown.name] or 0
	-- One that isn't there can't be the one beside the name.
	if name == 2 and shown.top == nil or name == 1 and shown.second == nil then name = 0 end
	return {
		-- Listening, rather than playing a game.
		type = 2,
		status_display_type = name,
		details = shown.top,
		state = shown.second,
		assets = shown.cover ~= nil and { large_image = shown.cover, large_text = shown.coverText } or nil,
		timestamps = shown.startedAt ~= nil and { start = math.floor(shown.startedAt) * 1000, ["end"] = shown.endsAt ~= nil and math.floor(shown.endsAt) * 1000 or nil } or nil,
		buttons = shown.button ~= nil and { shown.button } or nil
	}
end

return presence
