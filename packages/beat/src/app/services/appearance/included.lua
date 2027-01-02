-- The skins beat comes with. They are put in the folder of skins once, as if somebody had added them. One that is changed
-- there is somebody's own: when beat comes with a newer one, theirs is kept beside it under another name. One that was deleted
-- stays that, and any other is replaced.
local fs = require("fs")
local json = require("json")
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
local FIRST = { ["46837cacf44fbab0696a22ded44189b3"] = true, ["53a79ea685b35647a47a998c4546a4ee"] = true, ["829b6ed8531d4171a5344c84c53c4f9e"] = true, ["65b3e9a461649e72bfc947978602e762"] = true } ---@type table<string, true?>

--- All a value says, the same however its file is written: the editor of skins puts it in another order.
---@param value unknown
---@param into string[]
local function spell(value, into)
	if type(value) ~= "table" then
		into[#into + 1] = type(value) .. ":" .. (type(value) == "number" and ("%.6g"):format(value) or tostring(value))
		return
	end
	local names, fields = {}, value --[[@as table<unknown, unknown>]]
	for name in pairs(fields) do names[#names + 1] = name end
	table.sort(names, function(a, b)
		if type(a) == "number" and type(b) == "number" then return a < b end
		return tostring(a) < tostring(b)
	end)
	into[#into + 1] = "{"
	for _, name in ipairs(names) do
		into[#into + 1] = tostring(name)
		spell(fields[name], into)
	end
	into[#into + 1] = "}"
end

--- A sum over a skin in the folder: what its file says, and all that lies in its own folder.
---@param id string
---@param asWritten boolean? # Over the file as it is, which is what was kept before
---@return string?
local function sumOf(id, asWritten)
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
	if not asWritten then
		local ok, said = pcall(function() return json.decode(text):unpack() end)
		if ok and type(said) == "table" then
			local words = {} ---@type string[]
			spell(said, words)
			parts[1] = table.concat(words, "\0")
		end
	end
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

--- Every text in a value, as what each is to become.
---@param value unknown
---@param each fun(said: string)
local function texts(value, each)
	if type(value) == "string" then each(value) elseif type(value) == "table" then
		for _, field in pairs(value --[[@as table<unknown, unknown>]]) do texts(field, each) end
	end
end

--- Gives one that somebody changed another name, with all it draws with, so that there is room for the newer one.
---@param skin beat.IncludedSkin
---@return string? id # What it is now
local function setAside(skin)
	local folder = files.folder()
	local text = fs.read(path.join(folder, skin.id .. ".json"))
	local ok, said = pcall(function() return json.decode(assert(text)):unpack() end)
	if text == nil or not ok or type(said) ~= "table" then return nil end
	local id, number = skin.id .. "-yours", 1
	while fs.exists(path.join(folder, id .. ".json")) or fs.exists(path.join(folder, id)) do
		number = number + 1
		id = skin.id .. "-yours-" .. number
	end
	local names, start = {}, skin.id .. "/" ---@type table<string, string>, string
	texts(said, function(value)
		if value:sub(1, #start) == start then names[value] = id .. "/" .. value:sub(#start + 1) end
	end)
	local name = (said --[[@as table<string, unknown>]]).name
	if type(name) == "string" then names[name] = name .. " (yours" .. (number > 1 and " " .. number or "") .. ")" end
	local own = path.join(folder, skin.id)
	if fs.isdir(own) and not os.rename(own, path.join(folder, id)) then return nil end
	if not fs.write(path.join(folder, id .. ".json"), skinArchive.renamed(text, names)) then
		os.rename(path.join(folder, id), own)
		return nil
	end
	fs.delete(path.join(folder, skin.id .. ".json"))
	return id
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
			local now, written = sumOf(skin.id), sumOf(skin.id, true)
			local isOurs = now ~= nil and written ~= nil and (now == sum or written == sum or FIRST[now] == true or FIRST[written] == true) and replace(skin)
			if now ~= nil and not isOurs then
				local kept = setAside(skin)
				if kept ~= nil then
					-- Who wears theirs goes on wearing it.
					for name, value in pairs(values --[[@as table<string, unknown>]]) do
						if value == "file:" .. skin.id then (values --[[@as table<string, unknown>]])[name] = "file:" .. kept end
					end
					isOurs = place(skin) ~= nil
				end
			end
			values.skinsPlaced[skin.id] = skin.version .. " " .. (isOurs and sumOf(skin.id) or "")
			isChanged = true
		end
	end
	return isChanged
end

return included
