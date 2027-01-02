-- Bringing folders of music into the music folder: how much there is, and the copying. For a thread: nothing here is of
-- the app's. What was there stays as it is, and nothing that is there already is written over.
local fs = require("fs")
local path = require("path")

local copy = {}

local SONGS = { flac = true, mp3 = true, opus = true, ogg = true, wav = true, m4a = true }
-- What belongs to them: covers and lyrics.
local BESIDE = { jpg = true, jpeg = true, png = true, webp = true, lrc = true }
local DEEPEST = 32

---@class beat.MusicCopyFile
---@field from string
---@field to string # Under the folder it goes to
---@field isSong boolean

---@class beat.MusicCopyResult
---@field folders string[] # What is new in the music folder
---@field songs number # That were copied
---@field failed number

---@param folder string
---@param under string
---@param files beat.MusicCopyFile[]
---@param depth number
local function collect(folder, under, files, depth)
	local entries = depth <= DEEPEST and fs.readdir(folder) or nil
	if entries == nil then return end
	for entry in entries do
		local name, from = entry.name, path.join(folder, entry.name)
		local kind = entry.type
		if kind == "unknown" then kind = fs.stat(from)?.type or kind end
		if name:sub(1, 1) == "." then
			-- Hidden ones are somebody else's.
		elseif kind == "dir" then
			collect(from, path.join(under, name), files, depth + 1)
		elseif kind == "file" then
			local ending = (name:match("%.(%w+)$") or ""):lower()
			if SONGS[ending] or BESIDE[ending] then files[#files + 1] = { from = from, to = path.join(under, name), isSong = SONGS[ending] == true } end
		end
	end
end

--- How many songs are in some folders.
---@param folders string[]
---@return number
function copy.count(folders)
	local songs = 0
	for _, folder in ipairs(folders) do
		local files = {} ---@type beat.MusicCopyFile[]
		collect(folder, "", files, 1)
		for _, file in ipairs(files) do songs += file.isSong and 1 or 0 end
	end
	return songs
end

--- Copies folders into another, each under a name that isn't taken there.
---@param folders string[]
---@param into string
---@param stop threading.Channel<boolean>? # Anything in it ends the copying after the file it is at
---@return beat.MusicCopyResult
function copy.run(folders, into, stop)
	local result = { folders = {}, songs = 0, failed = 0 } ---@type beat.MusicCopyResult
	for _, folder in ipairs(folders) do
		local files = {} ---@type beat.MusicCopyFile[]
		collect(folder, "", files, 1)
		local name = path.basename((folder:gsub("[/\\]+$", "")))
		if name == "" then name = "Music" end
		local target, number = path.join(into, name), 1
		while fs.exists(target) do
			number += 1
			target = path.join(into, name .. " " .. number)
		end
		local hasAny = false
		for _, file in ipairs(files) do
			if stop ~= nil and stop:pop() ~= nil then return result end
			local to = path.join(target, file.to)
			fs.mkdirAll(path.dirname(to))
			if fs.copyAtomic(file.from, to) then
				hasAny = true
				if file.isSong then result.songs += 1 end
			elseif file.isSong then
				result.failed += 1
			end
		end
		if hasAny then result.folders[#result.folders + 1] = target end
	end
	return result
end

--- Whether a folder is another one, or somewhere in it.
---@param folder string
---@param root string
---@return boolean
function copy.isUnder(folder, root)
	local inner, outer = path.normalize(folder):gsub("[/\\]+$", ""), path.normalize(root):gsub("[/\\]+$", "")
	return inner == outer or inner:sub(1, #outer + 1):gsub("\\", "/") == outer:gsub("\\", "/") .. "/"
end

return copy
