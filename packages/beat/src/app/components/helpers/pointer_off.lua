-- What is shown for as long as the pointer is on something, a playlist's name beside the sidebar or a
-- theme's cross, goes away when the pointer is on anything else. Whatever it can go to asks here.

---@type beat.HoverPlaylistMessage
local PLAYLIST = { type = "hoverPlaylist" }
---@type beat.CustomMessage
local THEME = { type = "themesOver", custom = true }

--- What puts away whatever is shown for where the pointer was, or nil where nothing is.
---@param app beat.App
---@return beat.AnyMessage?
return function(app)
	if app.services.sidebar.hover ~= nil then return PLAYLIST end
	if app.navigator.page.kind == "settings" and app.navigator.page.state.over ~= nil then return THEME end
	return nil
end
