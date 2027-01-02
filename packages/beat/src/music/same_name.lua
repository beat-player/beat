-- Names as catalogs on the web are asked for them, and whether what they answer with is the same one.
local sameName = {}

-- What isn't a letter either, and Lua takes for one.
local MARKS = { "’", "‘", "“", "”", "～", "〜", "！", "？", "・", "…", "–", "—", "‐", "‑", "　", "（", "）", "、", "。", "：" }

--- Two names that are written a little differently are the same: "Rio (2009 Remaster)" is Rio.
---@param name string
---@return string
function sameName.plain(name)
	local bare = name:lower():gsub("%b()", ""):gsub("%b[]", ""):gsub("%s+%-%s+.*$", ""):gsub("&", "and")
	for _, mark in ipairs(MARKS) do bare = bare:gsub(mark, "") end
	bare = bare:gsub("[%p%s]+", "")
	return bare ~= "" and bare or name:lower()
end

--- The one a song or an album is by, without who else is on it.
---@param artist string
---@return string
function sameName.first(artist)
	local lower = artist:lower()
	local at = lower:find("%s+feat%.?%s") or lower:find("%s+ft%.?%s")
	return at ~= nil and at > 1 and artist:sub(1, at - 1) or artist
end

--- It is found less by the name of an edition than by that of the album.
---@param album string
---@return string
function sameName.short(album)
	local bare = album:gsub("%s*%b()", ""):gsub("%s*%b[]", "")
	return bare ~= "" and bare or album
end

-- What catalogs write with the keys there are, and tags often don't.
local KEYS = { ["’"] = "'", ["‘"] = "'", ["‐"] = "-", ["‑"] = "-" } ---@type table<string, string>

--- Words as a catalog is asked for them.
---@param words string
---@return string
function sameName.typed(words)
	for mark, key in pairs(KEYS) do words = words:gsub(mark, key) end
	return words
end

---@param words string
---@return string
function sameName.encoded(words) return (words:gsub("[^%w%-_%.~]", |letter| -> ("%%%02X"):format(assert(letter:byte())))) end

return sameName
