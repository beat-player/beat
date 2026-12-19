-- Where a component keeps the styles it builds, so a frame hands the same builders over again
-- instead of making and interning them anew: a view is built on every pointer move. The table
-- belongs to the theme as it draws now (`Theme:cache`), so a new theme, scale or crossfade step
-- starts empty. A cached builder is never changed after it is stored.
local styles = {}

--- What one component's corner of the theme cache holds: records by the keys they were built for.
---@param value unknown
---@return value is table<beat.ui.CacheKey, unknown>
local function isSlotMap(value)
	return type(value) == "table"
end

--- The styles one component keeps for one key: a width, a size, or nothing. The caller fills it
--- the first time it sees it empty, and reads it from then on.
---@param theme beat.Theme
---@param name string
---@param key beat.ui.CacheKey?
---@return table<beat.ui.CacheKey, unknown>
function styles.of(theme, name, key)
	-- The theme cache is a slot tree; a component's records are plain maps under its name.
	local cache = theme:cache()
	local byKey = cache[name]
	if not isSlotMap(byKey) then
		---@type table<beat.ui.CacheKey, unknown>
		local fresh = {}
		cache[name] = fresh
		byKey = fresh
	end
	key = key == nil and 0 or key
	local found = byKey[key]
	if isSlotMap(found) then return found end
	---@type table<beat.ui.CacheKey, unknown>
	local record = {}
	byKey[key] = record
	return record
end

return styles
