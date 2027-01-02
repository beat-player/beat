-- The skins beat comes with. They are put in the folder of skins once, as if somebody had added them. One that is changed
-- there or deleted is somebody's own from then on; any other is replaced when beat comes with a newer one.
local fs = require("fs")
local path = require("path")
local md5 = require("beat.music.md5")
local files = require("beat.app.services.appearance.files")
local skinArchive = require("beat.app.services.appearance.skin_archive")

local included = {}

---@class beat.IncludedSkin
---@field id string
---@field name string
---@field files string # The module of those, which takes half a megabyte
---@field version string # A sum over its files

-- Ones beat came with before, as nobody changed them: put there before beat kept that, or by hand.
local FIRST = { ["53a79ea685b35647a47a998c4546a4ee"] = true, ["829b6ed8531d4171a5344c84c53c4f9e"] = true, ["65b3e9a461649e72bfc947978602e762"] = true } ---@type table<string, true?>

--- A sum over a skin in the folder: its file, and all that lies in its own folder.
---@param id string
---@return string?
local function sumOf(id)
	local text = fs.read(path.join(files.folder(), id .. ".json"))
	local own = path.join(files.folder(), id)
	if text == nil or not fs.isdir(own) then return nil end
	local names = {} ---@type string[]
	---@param under string
	local function list(under)
		local entries = fs.readdir(path.join(own, under))
		if entries == nil then return end
		for entry in entries do
			if fs.isdir(path.join(own, under .. entry.name)) then list(under .. entry.name .. "/") else names[#names + 1] = under .. entry.name end
		end
	end
	list("")
	table.sort(names)
	local parts = { text }
	for _, name in ipairs(names) do
		parts[#parts + 1] = name
		parts[#parts + 1] = fs.read(path.join(own, name)) or ""
	end
	return md5.sumhexa(table.concat(parts, "\0"))
end

--- Puts one in the folder.
---@param skin beat.IncludedSkin
---@return string? file
local function place(skin)
	local contents = require(skin.files) --[[@as table<string, { content: string }>]]
	package.loaded[skin.files] = nil
	return (skinArchive.place(contents, files.folder(), skin.id))
end

--- Puts the newer one where the older is, which stays if that fails.
---@param skin beat.IncludedSkin
---@return boolean
local function replace(skin)
	local at = path.join(files.folder(), skin.id)
	fs.rmdir(at .. ".old")
	if not os.rename(at, at .. ".old") then return false end
	if not os.rename(at .. ".json", at .. ".old/skin.json") then
		os.rename(at .. ".old", at)
		return false
	end
	if place(skin) ~= nil then
		fs.rmdir(at .. ".old")
		return true
	end
	os.rename(at .. ".old/skin.json", at .. ".json")
	os.rename(at .. ".old", at)
	return false
end

--- Puts those in the folder that never were, and newer ones in the place of those nobody changed.
---@param values beat.Settings
---@return boolean changed
function included.give(values)
	local given, isChanged = {}, false ---@type table<string, boolean>, boolean
	for _, id in ipairs(values.skinsGiven) do given[id] = true end
	local names ---@type table<string, boolean>?
	for _, skin in ipairs(require("beat.app.included_skins") --[[@as beat.IncludedSkin[] ]]) do
		local version, sum = (values.skinsPlaced[skin.id] or ""):match("^(%x+) (%x*)$")
		if not given[skin.id] then
			if names == nil then
				names = {}
				for _, known in ipairs((files.read(nil)) or {}) do names[known.name] = true end
			end
			-- One by that name is somebody's already.
			local file = not names[skin.name] and place(skin) or nil
			if names[skin.name] or file ~= nil then
				values.skinsGiven[#values.skinsGiven + 1] = skin.id
				values.skinsPlaced[skin.id] = skin.version .. " " .. (file == skin.id .. ".json" and sumOf(skin.id) or "")
				isChanged = true
			end
		elseif version ~= skin.version then
			local now = sumOf(skin.id)
			local isOurs = now ~= nil and (now == sum or FIRST[now] == true) and replace(skin)
			values.skinsPlaced[skin.id] = skin.version .. " " .. (isOurs and sumOf(skin.id) or "")
			isChanged = true
		end
	end
	return isChanged
end

return included
