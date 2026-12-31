-- The thread which talks. Making the sound takes a moment, so the app cannot do it itself.
local ffi = require("ffi")
local threading = require("threading")
local time = require("wonderland.time")
local treble = require("treble")
local chime = require("beat.app.services.voice.chime")
local platform = require("beat.app.services.voice.platform")
local Speaker, speech = platform.speaker(), platform.speech()

local talker = {}

local PLAY_PAUSE, IDLE_PAUSE = 10, 30
-- How long the model stays in memory after it was used.
local KEEP_SECONDS = 60
local PEAK = 0.7

---@alias beat.voice.Say
--- | { type: "load" }
--- | { type: "say", id: number, text: string, voice: number, volume: number }
--- | { type: "chime", volume: number }
--- | { type: "stop" }
--- | { type: "close" }

---@alias beat.voice.Said
--- | { type: "spoken", id: number }
--- | { type: "failed", id: number, text: string }

--- The sound as a WAV file in memory, all at the same loudness.
---@param sound beat.voice.Sound
---@return ffi.cdata* bytes
---@return number size
local function toWav(sound)
	local peak = 0.01
	for at = 0, sound.n - 1 do peak = math.max(peak, math.abs(sound.samples[at])) end
	local samples = ffi.new("float[?]", sound.n)
	for at = 0, sound.n - 1 do samples[at] = sound.samples[at] * PEAK / peak end
	return chime.toWav(samples, sound.n, sound.sample_rate)
end

---@param dir string
---@param requests threading.Channel<beat.voice.Say>
---@param events threading.Channel<beat.voice.Said>
function talker.run(dir, requests, events)
	local speaker ---@type beat.voice.Speaker?
	local player ---@type treble.Player?
	local bytes ---@type ffi.cdata*?
	local ringing, tone, toneSize ---@type treble.Player?, ffi.cdata*?, number?
	local id, usedAt = 0, 0

	--- That it listens now.
	---@param volume number
	local function ring(volume)
		if ringing ~= nil then ringing:close() end
		if tone == nil then tone, toneSize = chime.make() end
		local source = treble.Audio.fromMemory(tone, assert(toneSize))
		if source == nil then return end
		ringing = treble.Player.new()
		ringing:setVolume(volume)
		ringing:enqueue(source)
		ringing:play()
	end

	local function stop()
		if player ~= nil then player:close() end
		player, bytes = nil, nil
	end

	---@return beat.voice.Speaker?
	---@return string? err
	local function load()
		usedAt = time.now()
		if speaker ~= nil then return speaker, nil end
		local err
		speaker, err = Speaker.new(dir)
		return speaker, err
	end

	---@param request { id: number, text: string, voice: number, volume: number }
	---@return string? err
	local function say(request)
		stop()
		id = request.id
		local voice, err = load()
		if voice == nil then return err end
		local sound = voice:say(request.text, request.voice, 1)
		if sound == nil then return "This could not be said: " .. request.text end
		local size
		bytes, size = toWav(sound)
		voice:free(sound)
		local source, problem = treble.Audio.fromMemory(bytes, size)
		if source == nil then return problem end
		player = treble.Player.new()
		player:setVolume(request.volume)
		player:enqueue(source)
		player:play()
		return nil
	end

	while true do
		if ringing ~= nil then
			ringing:update()
			if ringing:isFinished() then
				ringing:close()
				ringing = nil
			end
		end
		local request ---@type beat.voice.Say?
		if player ~= nil or speaker ~= nil or ringing ~= nil then request = requests:pop() else request = requests:take() end
		if request == nil and player == nil and speaker == nil and ringing == nil then break end
		if request ~= nil then
			if request.type == "close" then break end
			if request.type == "chime" then
				ring(request.volume)
			elseif request.type == "load" then
				load()
			elseif request.type == "stop" then
				stop()
			elseif request.type == "say" then
				local err = say(request)
				if err ~= nil then
					stop()
					events:push({ type = "failed", id = id, text = err })
				end
			end
		elseif player ~= nil then
			player:update()
			usedAt = time.now()
			if player:isFinished() then
				stop()
				events:push({ type = "spoken", id = id })
			end
		elseif speaker ~= nil and time.now() - usedAt > KEEP_SECONDS then
			speaker:close()
			speaker = nil
			speech.trim()
		end
		if request == nil then threading.sleep((player ~= nil or ringing ~= nil) and PLAY_PAUSE or IDLE_PAUSE) end
	end
	stop()
	if ringing ~= nil then ringing:close() end
	if speaker ~= nil then speaker:close() end
end

return talker
