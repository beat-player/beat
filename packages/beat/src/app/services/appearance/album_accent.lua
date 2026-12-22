-- Tells the theme what is playing: the color of its cover, and how loud its bass, its mids and its
-- treble are, for the themes that are made from them. The colour is worked out where the cover is
-- decoded and the levels where the visualiser's are; this only passes them on.
local battery = require("beat.app.battery")

---@class beat.AlbumAccentService: beat.Service
---@field settings beat.SettingsService
---@field app beat.App
---@field album beat.Album? # The one whose color was passed on last
local AlbumAccent = {}
AlbumAccent.__index = AlbumAccent
AlbumAccent.needs = { "settings", "app" }

-- How soon to look again for a cover that is still being decoded.
local WAITING = 0.1

-- Which of the meter's bands are the bass, up to 170 Hz, and the mids, up to 4 kHz.
local BASS, MIDS = 11, 35

---@param deps { settings: beat.SettingsService, app: beat.App }
---@return beat.AlbumAccentService
function AlbumAccent.new(deps)
	return setmetatable({ settings = deps.settings, app = deps.app }, AlbumAccent)
end

--- How high a run of bands is, between its mean and its highest: one kick is a hit without the whole
--- run of them being one.
---@param bands number[]
---@param first number
---@param last number
---@return number
local function height(bands, first, last)
	local sum, top = 0, 0
	for at = first, last do
		local value = bands[at] or 0
		sum = sum + value
		if value > top then top = value end
	end
	return (sum / (last - first + 1) + top) / 2
end

---@param playback beat.PlaybackService
---@param appearance beat.AppearanceService
function AlbumAccent:levels(playback, appearance)
	local wanted = appearance.moves ~= nil and battery.policy(self.settings.values.batteryProfile).visualiser
	playback.levelsWanted = wanted
	if appearance.moves == nil then return end
	local bands = playback.spectrum:values()
	local bass, mids, treble = 0, 0, 0
	if wanted then
		bass, mids, treble = height(bands, 1, BASS), height(bands, BASS + 1, MIDS), height(bands, MIDS + 1, #bands)
	end
	appearance:signal("bass", bass)
	appearance:signal("mids", mids)
	appearance:signal("treble", treble)
	appearance:signal("level", (bass + mids + treble) / 3)
end

---@param _now number
---@return boolean changed
---@return boolean|number busy
function AlbumAccent:step(_now)
	local services = self.app.services
	local playback, library = services.playback, services.library
	if playback == nil or library == nil or library.current == nil then return false, false end
	self:levels(playback, services.appearance)

	local track = playback:current()
	local album = track ~= nil and library.current:album(track.albumId) or nil
	if album == nil or album == self.album then return false, false end

	-- The player bar draws the cover, so it is asked for already.
	local colour = services.covers:colourOf(album)
	if colour == nil or colour.accent == nil then return false, album.coverCache ~= nil and WAITING or false end
	self.album = album
	return services.appearance:setAlbumColour(colour.accent), false
end

return AlbumAccent
