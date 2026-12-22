-- Keeps the accent on the cover that is playing, for a listener who asked for that. The colour is worked
-- out where the cover is decoded; this only watches which cover it is.
---@class beat.AlbumAccentService: beat.Service
---@field settings beat.SettingsService
---@field app beat.App
local AlbumAccent = {}
AlbumAccent.__index = AlbumAccent
AlbumAccent.needs = { "settings", "app" }

-- How soon to look again for a cover that is still being decoded.
local WAITING = 0.1

---@param deps { settings: beat.SettingsService, app: beat.App }
---@return beat.AlbumAccentService
function AlbumAccent.new(deps)
	return setmetatable({ settings = deps.settings, app = deps.app }, AlbumAccent)
end

---@param _now number
---@return boolean changed
---@return boolean|number busy
function AlbumAccent:step(_now)
	if self.settings.values.accent ~= "album" then return false, false end
	local services = self.app.services
	local playback, library = services.playback, services.library
	if playback == nil or library == nil or library.current == nil then return false, false end
	local track = playback:current()
	local album = track ~= nil and library.current:album(track.albumId) or nil
	if album == nil then return false, false end

	-- The player bar draws the cover, so it is asked for already.
	local colour = services.covers:colourOf(album)
	if colour == nil or colour.accent == nil then return false, album.coverCache ~= nil and WAITING or false end
	return services.appearance:setAlbumColour(colour.accent), false
end

return AlbumAccent
