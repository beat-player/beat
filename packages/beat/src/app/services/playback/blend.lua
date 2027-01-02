-- How one song goes over into the next. The old one ends early, by as much as they are heard together, and what is left of
-- it is mixed into the first of the new one. So for everything else a song just ends and another begins: what plays, its
-- place and the queue are the new one's from the moment it can be heard.
local ffi = require("ffi")

local blend = {}

-- How many frames go by from one step of a volume to the next, which is a line between the two.
local STEP = 64
-- A fade that is shorter than this, in seconds, is none.
local LEAST_SECONDS = 0.1

--- How songs follow each other, as the settings say it.
---@class beat.Blend
---@field seconds number # How long two are heard together
---@field keepsAlbums boolean # Not where one follows the other on an album
---@field skipsSilence boolean

--- What a song begins with.
---@class beat.BlendJoin
---@field source beat.PrefetchSource # The one before it
---@field frames number # How long it takes
---@field done number
---@field isTogether boolean # Otherwise that one is over, and this only gets louder
---@field isOwned boolean? # Nobody else closes that one any more

local scratch, scratchSize = nil, 0 ---@type ffi.ptr<ffi.int16_t>?, number

--- The one before is not heard in this one any more.
---@param source beat.PrefetchSource
function blend.leave(source)
	local join = source.join
	source.join = nil
	if join ~= nil and join.isOwned then join.source:close() end
end

--- Changes the volume of some frames along a quarter of a wave: two songs that go over like that stay as loud together as
--- each is alone.
---@param samples ffi.ptr<ffi.int16_t>
---@param count number
---@param channels number
---@param from number # How many frames of the fade were before these
---@param length number # Of all of it
---@param isIn boolean
---@param with ffi.ptr<ffi.int16_t>? # Another that goes the other way, mixed into it
local function fade(samples, count, channels, from, length, isIn, with)
	local quarter = math.pi / 2
	for block = 0, count - 1, STEP do
		local size = math.min(STEP, count - block)
		local one, two = math.min(1, (from + block) / length) * quarter, math.min(1, (from + block + size) / length) * quarter
		local up, upTo, down, downTo = math.sin(one), math.sin(two), math.cos(one), math.cos(two)
		if not isIn then up, upTo = down, downTo end
		local upStep, downStep = (upTo - up) / size, (downTo - down) / size
		for frame = 0, size - 1 do
			local at = (block + frame) * channels
			local own, other = up + upStep * frame, down + downStep * frame
			if with ~= nil then
				for channel = at, at + channels - 1 do
					samples[channel] = math.max(-32768, math.min(32767, math.floor(samples[channel] * own + with[channel] * other + 0.5)))
				end
			else
				for channel = at, at + channels - 1 do samples[channel] = samples[channel] * own end
			end
		end
	end
end

--- Does to what was just read what comes of where it is in its song.
---@param source beat.PrefetchSource
---@param samples ffi.ptr<ffi.int16_t>
---@param at number # The song's frame it starts with
---@param count number
function blend.shape(source, samples, at, count)
	local channels = source.channels
	local out, cut = source.fadeOut, source.cutAt
	if out ~= nil and cut ~= nil and at + count > cut - out then
		local skip = math.max(0, math.ceil(cut - out - at))
		fade(samples + skip * channels, count - skip, channels, at + skip - (cut - out), out, false)
	end

	local join = source.join
	if join == nil then return end
	local before = join.source
	-- It was sent somewhere else after all.
	if not before.isCut then return blend.leave(source) end
	local own = math.min(count, join.frames - join.done)
	local with ---@type ffi.ptr<ffi.int16_t>?
	if join.isTogether then
		if scratchSize < own * channels then scratch, scratchSize = ffi.new("int16_t[?]", own * channels), own * channels end
		with = assert(scratch)
		local got = 0
		while got < own do
			local frames = before:readOn(with + got * channels, own - got)
			if frames == nil or frames == 0 then break end
			got += frames
		end
		-- One that is shorter than it said is silent for the rest.
		if got < own then ffi.fill(with + got * channels, (own - got) * channels * 2) end
	end
	fade(samples, own, channels, join.done, join.frames, true, with)
	join.done += own
	if join.done >= join.frames then blend.leave(source) end
end

---@param track beat.AudioTrack?
---@param following beat.AudioTrack?
---@return boolean
local function isNextOnAlbum(track, following)
	if track == nil or following == nil or track.album == nil or track.album ~= following.album then return false end
	return track.disc == following.disc and (track.number or 0) + 1 == (following.number or 0) or (track.disc or 0) + 1 == (following.disc or 0) and following.number == 1
end

--- Says where a song ends and how the next begins, which is looked at again until it has: where its sound ends is known
--- late, and the next can be another.
---@param how beat.Blend
---@param source beat.PrefetchSource
---@param following beat.PrefetchSource?
---@param track beat.AudioTrack?
---@param next beat.AudioTrack?
function blend.plan(how, source, following, track, next)
	if source.isCut or source.frameCount <= 0 or source.sampleRate <= 0 then return end
	local rate, at = source.sampleRate, source.readPos
	local finish = source.frameCount
	if how.skipsSilence and source.soundEnd ~= nil and source.soundEnd > source.from and source.soundEnd >= at then finish = source.soundEnd end
	local length = 0
	if how.seconds > 0 and following ~= nil and following.error == nil and following.sampleRate > 0 and following.frameCount > 0 and not (how.keepsAlbums and isNextOnAlbum(track, next)) then
		-- Not more than half of what is heard of either, nor than is left.
		length = math.floor(math.min(how.seconds * rate, (finish - source.from) / 2, following.frameCount / following.sampleRate * rate / 2, finish - at))
		if length < LEAST_SECONDS * rate then length = 0 end
	end
	-- Two that the device plays differently can't be heard at once: one goes out, and then the other comes in.
	local isTogether = following ~= nil and following.sampleRate == rate and following.channels == source.channels
	source.fadeOut = length > 0 and not isTogether and math.floor(length / 2) or nil
	source.cutAt = length > 0 and isTogether and finish - length or finish < source.frameCount and finish or source.fadeOut ~= nil and finish or nil
	if following == nil or following.readPos ~= following.from then return end
	local own = following.join
	if length == 0 then
		if own ~= nil and own.source == source then following.join = nil end
		return
	end
	local frames = isTogether and length or math.max(1, math.floor(length / 2 / rate * following.sampleRate))
	if own == nil or own.source ~= source then
		blend.leave(following)
		own = { source = source, frames = frames, done = 0, isTogether = isTogether }
		following.join = own
	end
	own.frames, own.isTogether = frames, isTogether
end

return blend
