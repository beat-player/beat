-- How much beat does while nobody is looking, and how hard its background work runs. The frame
-- rate never changes: interaction and animation stay at the display's rate in every profile. What
-- a profile trades is background responsiveness for battery.
local battery = {}

---@alias beat.BatteryProfile "performance"|"balanced"|"saver"

---@class beat.BatteryPolicy
---@field hiddenMediaCommand number # Seconds between media-session command polls while the window is hidden, and the hidden tick's own request
---@field backgroundWake number # Milliseconds the audio thread sleeps between wakes while the window is hidden
---@field coverBusy number # Seconds between cover ticks while covers wait or decode
---@field hiddenCoverRelease number # Seconds a hidden window keeps its cover textures, `math.huge` to keep them
---@field visualiser boolean # Whether the player bar and now-playing screen draw the FFT visualiser

---@type beat.BatteryPolicy
local BALANCED = {
	hiddenMediaCommand = 0.25,
	backgroundWake = 100,
	coverBusy = 1 / 30,
	hiddenCoverRelease = 300,
	visualiser = true
}

---@type table<string, beat.BatteryPolicy>
local POLICIES = {
	performance = {
		hiddenMediaCommand = 0.1,
		backgroundWake = 75,
		coverBusy = 1 / 60,
		hiddenCoverRelease = math.huge,
		visualiser = true
	},
	balanced = BALANCED,
	saver = {
		hiddenMediaCommand = 0.5,
		backgroundWake = 125,
		coverBusy = 1 / 30,
		hiddenCoverRelease = 30,
		visualiser = false
	}
}

---@type beat.BatteryProfile
battery.DEFAULT = "balanced"

--- Whether a value is one of the profiles the settings file may hold.
---@param value unknown
---@return value is beat.BatteryProfile
function battery.isProfile(value)
	return type(value) == "string" and POLICIES[value] ~= nil
end

--- What a profile does. A missing or unknown value -- an older settings file, a stand-in in a
--- test -- takes the balanced default rather than failing.
---@param profile string?
---@return beat.BatteryPolicy
function battery.policy(profile)
	if profile ~= nil then
		local policy = POLICIES[profile]
		if policy ~= nil then return policy end
	end
	return BALANCED
end

return battery
