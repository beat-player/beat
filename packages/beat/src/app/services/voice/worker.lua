-- The thread which has the microphone. It only opens it to listen, and nothing it hears is kept or leaves this computer.
local ffi = require("ffi")
local threading = require("threading")
local time = require("wonderland.time")
local treble = require("treble")
local platform = require("beat.platform")
local Echo = require("beat.app.services.voice.echo")
local Played = require("beat.app.services.voice.played")
local Session = require("beat.app.services.voice.session")
local speech = require("beat.app.services.voice.platform").speech()

local worker = {}

local LISTEN_PAUSE, WAKE_PAUSE, IDLE_PAUSE = 20, 60, 30
-- So that a microphone which comes back is found again.
local RETRY_SECONDS = 3
-- How long what was played can still be in the room.
local RINGS_SECONDS = 0.5
-- How much of what its time is off by is made up for each time something came, and when it is somewhere else.
local FOLLOWS, LOST_SECONDS = 0.02, 0.25
-- A phone takes what it plays out by itself.
local TAKES_OUT = not platform.android and not platform.ios

---@alias beat.voice.Request
--- | { type: "listen", options: beat.voice.Match[]? }
--- | { type: "teach" }
--- | { type: "cancel" }
--- | { type: "finish" }
--- | { type: "wake", phrases: string[]?, threshold: number }
--- | { type: "names", names: beat.voice.Name[], learned: { said: string, kind: string, name: string }[] }
--- | { type: "commands", commands: beat.voice.Command[] }
--- | { type: "played", address: string? }
--- | { type: "close" }

---@param dir string
---@param commands beat.voice.Command[]
---@param requests threading.Channel<beat.voice.Request>
---@param events threading.Channel<beat.voice.Event>
function worker.run(dir, commands, requests, events)
	local session = Session.new(dir, commands, function(event) events:push(event) end)
	local recorder ---@type treble.Recorder?
	local floats = ffi.new("float[?]", speech.RATE)
	-- What beat plays is taken out in pieces of their own length, so some of what was heard waits for the rest.
	local echo, played = nil, nil ---@type beat.voice.Echo?, beat.voice.Played?
	local held, music, holding = ffi.new("float[?]", speech.RATE + Echo.HOP), ffi.new("float[?]", Echo.HOP), 0
	local playedAt = -math.huge
	-- When the last sample was heard. What the system hands over comes in lumps, so this goes by how much there was.
	local heardAt = nil ---@type number?

	---@param now number
	---@param count number # How many of `floats`
	local function hear(now, count)
		if played ~= nil and played:isPlaying() then playedAt = now end
		if played == nil or now - playedAt > RINGS_SECONDS then
			if holding > 0 then
				session:hear(now, held, holding)
				holding = 0
			end
			session:hear(now, floats, count)
			return
		end
		echo = echo or Echo.new()
		ffi.copy(held + holding, floats, count * 4)
		holding = holding + count
		local done = 0
		while holding - done >= Echo.HOP do
			done = done + Echo.HOP
			played:read(music, Echo.HOP, now - (holding - done) / speech.RATE)
			echo:process(held + done - Echo.HOP, music)
		end
		if done == 0 then return end
		session:hear(now, held, done)
		holding = holding - done
		for at = 0, holding - 1 do held[at] = held[at + done] end
	end
	local retryAt = 0

	---@param request beat.voice.Request
	---@return boolean goesOn
	local function handle(request)
		if request.type == "close" then return false end
		if request.type == "listen" then
			session:listen(time.now(), request.options)
			retryAt = 0
		elseif request.type == "teach" then
			session:teach(time.now())
			retryAt = 0
		elseif request.type == "cancel" then
			session:cancel()
		elseif request.type == "finish" then
			session:finish()
		elseif request.type == "wake" then
			session:setWake(request.phrases, request.threshold)
		elseif request.type == "names" then
			session:setNames(request.names, request.learned)
		elseif request.type == "played" then
			played = TAKES_OUT and request.address ~= nil and Played.new(request.address) or nil
			if played ~= nil then played:want(recorder ~= nil) end
		elseif request.type == "commands" then
			session:setCommands(request.commands)
		end
		return true
	end

	while true do
		-- Nothing to do at all until somebody asks for something.
		local request = nil ---@type beat.voice.Request?
		if session:isListening() or session:isBusy() then request = requests:pop() else request = requests:take() end
		if request == nil and not session:isListening() and not session:isBusy() then break end
		while request ~= nil do
			if not handle(request) then
				if recorder ~= nil then recorder:close() end
				session:close()
				return
			end
			request = requests:pop()
		end

		local now = time.now()
		if not session:isListening() then
			if recorder ~= nil then
				recorder:close()
				recorder, holding, heardAt = nil, 0, nil
				if played ~= nil then played:want(false) end
			end
		elseif recorder == nil and now >= retryAt then
			local err
			-- A beat whose treble is from before recordings has everything else the plugin needs.
			local canRecord = treble.record ~= nil
			if canRecord then recorder, err = treble.record({ sampleRate = speech.RATE, isVoice = true }) end
			if recorder ~= nil and played ~= nil then played:want(true) end
			if recorder == nil then
				retryAt = now + RETRY_SECONDS
				if session.mode ~= "wake" then
					session:cancel()
					events:push({ type = "error", text = canRecord and "There is no microphone. " .. (err or "") or "This beat can't record. It needs a newer one." })
				end
			end
		end

		session:step(now)
		if recorder ~= nil then
			while session:isListening() do
				local samples, count = recorder:read()
				if count == 0 then break end
				for at = 0, count - 1 do floats[at] = samples[at] / 32768 end
				heardAt = (heardAt or now - count / speech.RATE) + count / speech.RATE
				hear(heardAt, count)
			end
			if heardAt ~= nil then
				local late = now - heardAt
				heardAt = math.abs(late) > LOST_SECONDS and now or heardAt + late * FOLLOWS
			end
			if recorder:isBroken() then
				recorder:close()
				recorder, holding, heardAt, retryAt = nil, 0, nil, now + RETRY_SECONDS
			end
		end
		threading.sleep((session.mode == "listen" or session.mode == "teach") and LISTEN_PAUSE or session.mode == "wake" and WAKE_PAUSE or IDLE_PAUSE)
	end
end

return worker
