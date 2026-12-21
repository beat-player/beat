-- What this build may do that a store does not allow. A build from GitHub updates itself and runs
-- plugins people install; one made for a store (BEAT_STORE, see build.lua) is updated by the store,
-- whose rules keep an app from running code that did not come with it. Everything that differs asks
-- here, so a store build is the same app with these two answers changed.
local store = require("beat.store")

---@class beat.Edition
---@field store string? # The store the build was made for: "play"
---@field updatesItself boolean # Whether beat looks for new builds and installs them
---@field outsidePlugins boolean # Whether plugins that are not part of beat are installed, loaded and backed up
local edition = {
	store = store or nil,
	updatesItself = store == false,
	outsidePlugins = store == false
}

return edition
