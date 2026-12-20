-- Finding an album's duplicate tracks: copies of the same title under case and whitespace
-- differences. When several copies are in the same group, the one with the fullest tags is kept,
-- then the best audio (lossless before lossy, then the highest bitrate), then the oldest file.
-- The rest are what a duplicate cleanup would delete.
local fs = require("fs")
local names = require("beat.music.names")

local duplicates = {}

local LOSSLESS = {
	FLAC = true,
	WAV = true,
	AIFF = true,
	ALAC = true,
	APE = true,
	WV = true,
	DSF = true,
	DFF = true
}

---@param value unknown
---@return boolean
local function hasText(value)
	return type(value) == "string" and value:match("%S") ~= nil
end

--- A title as duplicates compare it: case-insensitive and whitespace-insensitive. Empty titles
--- do not group: a file with no title is not evidence that it is a copy of another.
---@param title string?
---@return string
local function titleKey(title)
	if title == nil then return "" end
	local folded = names.fold(title):gsub("%s+", " ")
	return (folded:gsub("^ ", ""):gsub(" $", ""))
end

--- How many tag fields a track actually says: a fuller copy is the one kept when duplicates
--- differ in their metadata.
---@param track beat.Track
---@return number
local function completeness(track)
	local score = 0
	if hasText(track.title) then score += 1 end
	if hasText(track.artist) and track.artist ~= "Unknown Artist" then score += 1 end
	if hasText(track.album) then score += 1 end
	if hasText(track.albumArtist) and track.albumArtist ~= "Unknown Artist" then score += 1 end
	if track.number ~= nil then score += 1 end
	if track.disc ~= nil and track.disc > 1 then score += 1 end
	if track.year ~= nil then score += 1 end
	if hasText(track.genre) then score += 1 end
	return score
end

---@param track beat.Track
---@return boolean
local function isLossless(track)
	local format = type(track.format) == "string" and track.format:upper() or ""
	return LOSSLESS[format] == true
end

---@param track beat.Track
---@param stat fs.Stat?
---@return number
local function bitrate(track, stat)
	local duration = track.duration or 0
	if duration > 0 and stat ~= nil and stat.size ~= nil and stat.size > 0 then
		return stat.size * 8 / duration
	end
	-- A file the library knows before its source is on this machine still ranks by its audio
	-- header: a wider sample rate and more channels carry more bits per second.
	return (track.sampleRate or 0) * (track.channels or 0)
end

---@param track beat.Track
---@param stat fs.Stat?
---@return number
local function modified(track, stat)
	if track.modified ~= nil and track.modified > 0 then return track.modified end
	if stat ~= nil and stat.modifyTime ~= nil then return stat.modifyTime end
	return 0
end

--- Whether `candidate` should be kept instead of `current`.
---@param candidate beat.Track
---@param candidateStat fs.Stat?
---@param current beat.Track
---@param currentStat fs.Stat?
---@return boolean
local function better(candidate, candidateStat, current, currentStat)
	local candidateTags, currentTags = completeness(candidate), completeness(current)
	if candidateTags ~= currentTags then return candidateTags > currentTags end

	local candidateLossless, currentLossless = isLossless(candidate), isLossless(current)
	if candidateLossless ~= currentLossless then return candidateLossless end

	local candidateBitrate, currentBitrate = bitrate(candidate, candidateStat), bitrate(current, currentStat)
	if candidateBitrate ~= currentBitrate then return candidateBitrate > currentBitrate end

	local candidateSampleRate, currentSampleRate = candidate.sampleRate or 0, current.sampleRate or 0
	if candidateSampleRate ~= currentSampleRate then return candidateSampleRate > currentSampleRate end

	local candidateChannels, currentChannels = candidate.channels or 0, current.channels or 0
	if candidateChannels ~= currentChannels then return candidateChannels > currentChannels end

	local candidateModified, currentModified = modified(candidate, candidateStat), modified(current, currentStat)
	if candidateModified ~= currentModified then return candidateModified < currentModified end

	return candidate.path < current.path
end

--- The duplicate tracks to delete from a list of one album's tracks, in album order. The first
--- copy of each title is the candidate to keep; every other copy is measured against it with the
--- ordering above. A title that appears once is never touched.
---@param tracks beat.Track[]
---@return beat.Track[] drop
function duplicates.find(tracks)
	---@type string[]
	local keys = {}
	---@type table<string, beat.Track[]>
	local groups = {}
	for at = 1, #tracks do
		local track = tracks[at]
		local key = titleKey(track.title)
		if key ~= "" then
			local group = groups[key]
			if group == nil then
				group = {}
				groups[key] = group
				keys[#keys + 1] = key
			end
			group[#group + 1] = track
		end
	end

	---@type table<beat.Track, boolean>
	local dropSet = {}
	for _, key in ipairs(keys) do
		local group = groups[key]
		if group ~= nil and #group > 1 then
			local kept = group[1]
			local keptStat = fs.stat(kept.path)
			for at = 2, #group do
				local candidate = group[at]
				local candidateStat = fs.stat(candidate.path)
				if better(candidate, candidateStat, kept, keptStat) then
					dropSet[kept] = true
					kept, keptStat = candidate, candidateStat
				else
					dropSet[candidate] = true
				end
			end
		end
	end

	---@type beat.Track[]
	local drop = {}
	for at = 1, #tracks do
		local track = tracks[at]
		if dropSet[track] then drop[#drop + 1] = track end
	end
	return drop
end

return duplicates
