-- The skins beat comes with. They are put in the folder of skins once, as if somebody had added them, and are theirs from
-- then on: to change, and to delete for good.
local platform = require("beat.platform")
local files = require("beat.app.services.appearance.files")
local skinArchive = require("beat.app.services.appearance.skin_archive")

local included = {}

---@class beat.IncludedSkin
---@field id string
---@field name string
---@field files table<string, { content: string }>

--- Puts those in the folder that never were.
---@param values beat.Settings
---@return boolean changed
function included.give(values)
	-- A browser can't run what they draw with.
	if platform.web then return false end
	local given, missing = {}, {} ---@type table<string, boolean>, beat.IncludedSkin[]
	for _, id in ipairs(values.skinsGiven) do given[id] = true end
	for _, skin in ipairs(require("beat.app.included_skins") --[[@as beat.IncludedSkin[] ]]) do
		if not given[skin.id] then missing[#missing + 1] = skin end
	end
	if missing[1] == nil then return false end
	local names, isGiven = {}, false ---@type table<string, boolean>, boolean
	for _, known in ipairs((files.read(nil)) or {}) do names[known.name] = true end
	for _, skin in ipairs(missing) do
		-- One by that name is somebody's already.
		if names[skin.name] or skinArchive.place(skin.files, files.folder(), skin.id) ~= nil then
			values.skinsGiven[#values.skinsGiven + 1] = skin.id
			isGiven = true
		end
	end
	return isGiven
end

return included
