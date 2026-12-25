-- Tells the theme the color of the cover that is playing, for the colors that are made from it. The colour
-- is worked out where the cover is decoded; this only watches which cover it is.
local artwork = require("beat.music.artwork")
local Session = require("beat.app.services.playback.session")

---@class beat.AlbumAccentService: beat.Service
---@field app beat.App
---@field album beat.Album? # The one whose color was passed on last
local AlbumAccent = {}
AlbumAccent.__index = AlbumAccent
AlbumAccent.needs = { "app" }

---@param deps { app: beat.App }
---@return beat.AlbumAccentService
function AlbumAccent.new(deps)
	return setmetatable({ app = deps.app }, AlbumAccent)
end

---@param _now number
---@return boolean changed
---@return boolean|number busy
function AlbumAccent:step(_now)
	local services = self.app.services
	local playback, library = services.playback, services.library
	if playback == nil or library == nil or library.current == nil then return false, false end
	local track = playback:current()
	local album = track ~= nil and library.current:album(track.albumId) or nil
	if album == nil or album == self.album then return false, false end

	local colour, isComing = services.covers:accentOf(album)
	if colour == nil then return false, isComing end
	self.album = album
	return services.appearance:setAlbumColour(colour), false
end

--- Takes the color of what was playing when the last session ended, before the first frame: the window
--- would be drawn in another one until the library is read and says what is playing.
function AlbumAccent:resume()
	local appearance = self.app.services.appearance
	if not appearance.fromAlbum then return end
	local cover = Session.cover()
	local colour = cover ~= nil and artwork.accentOf(cover) or nil
	if colour ~= nil then appearance:setAlbumColour(colour) end
end

return AlbumAccent
