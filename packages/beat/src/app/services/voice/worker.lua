-- The thread which has the microphone. It only opens it to listen, and nothing it hears is kept or leaves this computer.
local ffi = require("ffi")
local threading = require("threading")
local time = require("wonderland.time")
local treble = require("treble")
local Session = require("beat.app.services.voice.session")
local speech = require("beat.app.services.voice.platform").speech()

local worker = {}

local LISTEN_PAUSE, WAKE_PAUSE, IDLE_PAUSE = 20, 60, 30
-- So that a microphone which comes back is found again.
local RETRY_SECONDS = 3

---@alias beat.voice.Request
--- | { type: "listen", options: beat.voice.Match[]? }
--- | { type: "teach" }
--- | { type: "cancel" }
--- | { type: "finish" }
--- | { type: "wake", phrases: string[]?, threshold: number }
--- | { type: "names", names: beat.voice.Name[], learned: { said: string, kind: string, name: string }[] }
--- | { type: "commands", commands: beat.voice.Command[] }
--- | { type: "close" }

---@param dir string
---@param commands beat.voice.Command[]
---@param requests threading.Channel<beat.voice.Request>
---@param events threading.Channel<beat.voice.Event>
function worker.run(dir, commands, requests, events)
	local session = Session.new(dir, commands, function(event) events:push(event) end)
	local recorder ---@type treble.Recorder?
	local floats = ffi.new("float[?]", speech.RATE)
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
				recorder = nil
			end
		elseif recorder == nil and now >= retryAt then
			local err
			-- A beat whose treble is from before recordings has everything else the plugin needs.
			local canRecord = treble.record ~= nil
			if canRecord then recorder, err = treble.record({ sampleRate = speech.RATE, isVoice = true }) end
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
				session:hear(now, floats, count)
			end
			if recorder:isBroken() then
				recorder:close()
				recorder, retryAt = nil, now + RETRY_SECONDS
			end
		end
		threading.sleep((session.mode == "listen" or session.mode == "teach") and LISTEN_PAUSE or session.mode == "wake" and WAKE_PAUSE or IDLE_PAUSE)
	end
end

return worker
