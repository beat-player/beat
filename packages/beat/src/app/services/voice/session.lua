-- Listens: for the wake word, or for what is asked for. It gets sound from anywhere and says what it heard, so a test can
-- give it a recording.
local ffi = require("ffi")
local threading = require("threading")
local Matcher = require("beat.app.services.voice.matcher")
local speech = require("beat.app.services.voice.platform").speech()
local wake = require("beat.app.services.voice.wake")

local Floats = ffi.typeof("float[?]")

-- How long the model stays in memory after it was used, and how long it can take to load before that is an error.
local KEEP_SECONDS = 60
-- What is kept of the sound before the wake word was recognised, to write down what was said there.
local BEFORE_SECONDS = 2
local MAX_SECONDS = 15
-- How long it waits for somebody who said the wake word and nothing else yet.
local WAIT_SECONDS = 7
-- Where a word starts is known in steps of this. When the same sound is heard again, it can be a step or two off.
local WORD_STEP = 0.04
-- When it was said again, it was over at least this long before the silence after it was noticed.
local AGAIN_ENDS = 0.6
-- The wake word is looked for in steps this small, to know when it was said.
local WAKE_STEP = 480
-- Microphones are often far quieter than what the models learned from. Too loud does not matter to them: of quiet speech,
-- they got 38 % of the words wrong without this, and 3 % with it.
local GAIN = 8
-- How often somebody says the wake word to teach it.
local TAKES = 4
-- How much sound one level is about.
local LEVEL_SECONDS = 0.05

---@alias beat.voice.Event
--- | { type: "level", level: number }
--- | { type: "partial", text: string }
--- | { type: "woke" }
--- | { type: "nothing" }
--- | { type: "result", text: string, match: beat.voice.Match?, options: beat.voice.Match[], choice: number? }
--- | { type: "taught", count: number, of: number }
--- | { type: "learned", phrases: string[], threshold: number, caught: number, of: number }
--- | { type: "error", text: string }

---@class beat.voice.Session
---@field mode "off"|"wake"|"listen"|"teach"
---@field private dir string
---@field private send fun(event: beat.voice.Event)
---@field private matcher beat.voice.Matcher
---@field private wantsWake boolean
---@field private spotter beat.voice.Spotter?
---@field private recognizer beat.voice.Recognizer?
---@field private loader threading.Handle?
---@field private usedAt number
---@field private waiting { samples: ffi.cdata*, count: number }[] # Heard while the model was loading, or before the wake word
---@field private waitingCount number
---@field private heardCount number
---@field private levelSum number
---@field private levelCount number
---@field private text string
---@field private louder ffi.cdata*
---@field private take { samples: ffi.cdata*, count: number }[] # The parts of the one being said
---@field private takes { samples: ffi.cdata*, count: number }[]
---@field private options beat.voice.Match[]? # What the user was asked
---@field private wake string[]
---@field private wokenAt number # When the wake word was recognised, in seconds of what the recognizer hears
---@field private from number? # Words that start before this are the wake word. Nil if there was none
local Session = {}
Session.__index = Session

---@param dir string
---@param commands beat.voice.Command[]
---@param send fun(event: beat.voice.Event)
---@return beat.voice.Session
function Session.new(dir, commands, send)
	return setmetatable({
		mode = "off", dir = dir, send = send, matcher = Matcher.new(commands), wantsWake = false,
		usedAt = 0, waiting = {}, waitingCount = 0, heardCount = 0, levelSum = 0, levelCount = 0, text = "", louder = Floats(speech.RATE), take = {}, takes = {}, wake = {}, wokenAt = 0, from = nil
	}, Session)
end

---@param names beat.voice.Name[]
---@param learned { said: string, kind: string, name: string }[]
function Session:setNames(names, learned) self.matcher:setNames(names, learned) end

---@param commands beat.voice.Command[]
function Session:setCommands(commands) self.matcher:setCommands(commands) end

function Session:isListening() return self.mode ~= "off" end

---@param phrases string[]? # Nil for none
---@param threshold number
function Session:setWake(phrases, threshold)
	if self.spotter ~= nil then self.spotter:close() end
	self.spotter, self.wantsWake, self.wake = nil, phrases ~= nil, phrases or {}
	if phrases ~= nil then
		local spotter, err = speech.spotter(self.dir, phrases, threshold)
		if spotter == nil then
			self.wantsWake = false
			self.send({ type = "error", text = err or "The wake word does not work" })
		end
		self.spotter = spotter
		-- It is needed to be sure, and small enough to stay.
		if spotter ~= nil and self.recognizer == nil and self.loader == nil then
			self.recognizer = speech.recognizer(self.dir, speech.loadRecognizer(self.dir))
		end
	end
	if self.mode ~= "listen" and self.mode ~= "teach" then self:rest() end
end

--- Goes back to the wake word, or stops.
function Session:rest()
	self.mode = self.spotter ~= nil and "wake" or "off"
	self.waiting, self.waitingCount = {}, 0
end

---@param now number
---@param options beat.voice.Match[]? # What it asks about, if it is the answer to a question
---@param wokenAt number? # When the wake word was recognised, in seconds of the sound that waits
---@param from number? # Where the last word of it starts
function Session:listen(now, options, wokenAt, from)
	self.wokenAt, self.from = wokenAt or 0, from
	self.takes = {}
	self:open(now, "listen", options)
end

--- Listens to how the user says the wake word.
---@param now number
function Session:teach(now)
	self.takes, self.take, self.waiting, self.waitingCount, self.from = {}, {}, {}, 0, nil
	self:open(now, "teach")
end

---@param now number
---@param mode "listen"|"teach"
---@param options beat.voice.Match[]?
function Session:open(now, mode, options)
	self.mode, self.options, self.text, self.heardCount, self.usedAt = mode, options, "", 0, now
	if self.recognizer ~= nil then
		self.recognizer:start()
	elseif speech.loadsHere then
		self.recognizer = speech.recognizer(self.dir, speech.loadRecognizer(self.dir))
		self.recognizer:start()
	elseif self.loader == nil then
		-- What is said until it is there waits, so nobody has to.
		self.loader = threading.spawn(function(dir)
			return require("beat.app.services.voice.speech").loadRecognizer(dir)
		end, self.dir)
	end
end

function Session:cancel()
	if self.mode == "listen" or self.mode == "teach" then self:rest() end
end

---@param samples ffi.cdata*
---@param count number
---@return { samples: ffi.cdata*, count: number }
local function copyOf(samples, count)
	local copy = Floats(count)
	ffi.copy(copy, samples, count * 4)
	return { samples = copy, count = count }
end

---@param samples ffi.cdata*
---@param count number
---@return ffi.cdata* # Until the next call
function Session:amplify(samples, count)
	local louder = self.louder
	for at = 0, count - 1 do louder[at] = samples[at] * GAIN end
	return louder
end

--- Where the wake word is in a sound, if the model writes it for that.
---@param parts { samples: ffi.cdata*, count: number }[]
---@param phrases string[]
---@return number? from # The last word of it starts there, in seconds, and all later ones after it
function Session:findWake(parts, phrases)
	local recognizer, count = assert(self.recognizer), 0
	recognizer:start()
	for _, part in ipairs(parts) do
		recognizer:hear(self:amplify(part.samples, part.count), part.count)
		count += part.count
	end
	recognizer:finish()
	local rest = wake.after(recognizer:text(), phrases)
	if rest == nil then return nil end
	local from = 0
	while from * speech.RATE < count and recognizer:text(from) ~= rest do from += WORD_STEP end
	return from + WORD_STEP * 2
end

---@param samples ffi.cdata*
---@param count number
function Session:keep(samples, count)
	self.waiting[#self.waiting + 1] = copyOf(samples, count)
	self.waitingCount += count
end

--- What was said is over.
function Session:finish()
	local recognizer = self.recognizer
	if self.mode == "teach" then return self:finishTake() end
	if self.mode ~= "listen" or recognizer == nil then return end
	recognizer:finish()
	local text, options = recognizer:text(self.from), self.options
	local matches = {} ---@type beat.voice.Match[]
	if self.from ~= nil then
		matches, text = self.matcher:matchAfter(text, self.wake)
		if Matcher.decide(matches).match == nil then
			-- Heard again, a word can start a little earlier than before.
			local all, rest = self.matcher:matchAfter(recognizer:text(), self.wake)
			if Matcher.decide(all).match ~= nil then matches, text = all, rest end
		end
	elseif options == nil then
		matches = self.matcher:match(text)
	end
	self:rest()
	if text == "" then
		self.send({ type = "nothing" })
		return
	end
	local choice = options ~= nil and self.matcher:choose(text, options) or nil
	local decision = Matcher.decide(matches)
	self.send({ type = "result", text = text, match = decision.match, options = decision.options, choice = choice })
end

---@param now number
---@param samples ffi.cdata* # float*, 16000 a second, from -1 to 1
---@param count number
function Session:hear(now, samples, count)
	local spotter = self.spotter
	if self.mode == "wake" and spotter ~= nil then
		-- Without the other one, which may still be loading, it can't be sure.
		if self.recognizer == nil then return end
		self:keep(samples, count)
		while #self.waiting > 1 and self.waitingCount - assert(self.waiting[1]).count > BEFORE_SECONDS * speech.RATE do
			self.waitingCount -= table.remove(self.waiting, 1).count
		end
		local louder = self:amplify(samples, count)
		for at = 0, count - 1, WAKE_STEP do
			local size = math.min(WAKE_STEP, count - at)
			if spotter:hear(louder + at, size) then
				local from = self:findWake(self.waiting, self.wake)
				if from ~= nil then
					self.send({ type = "woke" })
					self:listen(now, nil, self.waitingCount / speech.RATE, from)
					break
				end
				-- What is louder was written over by that.
				louder = self:amplify(samples, count)
			end
		end
		return
	end
	if self.mode ~= "listen" and self.mode ~= "teach" then return end

	self.usedAt = now
	self.heardCount += count
	if self.mode == "teach" then self.take[#self.take + 1] = copyOf(samples, count) end
	local sum, mean = 0, 0
	for at = 0, count - 1 do mean += samples[at] end
	mean = mean / count
	for at = 0, count - 1 do sum += (samples[at] - mean) ^ 2 end
	self.levelSum += sum
	self.levelCount += count
	if self.levelCount >= LEVEL_SECONDS * speech.RATE then
		self.send({ type = "level", level = math.sqrt(self.levelSum / self.levelCount) })
		self.levelSum, self.levelCount = 0, 0
	end

	local recognizer = self.recognizer
	if recognizer == nil then
		self:keep(samples, count)
		return
	end
	recognizer:hear(self:amplify(samples, count), count)
	self:check()
end

--- One more time the wake word was said.
function Session:finishTake()
	local recognizer, count = assert(self.recognizer), 0
	for _, part in ipairs(self.take) do count += part.count end
	recognizer:finish()
	local isAnything = recognizer:text() ~= ""
	local take, at = Floats(count), 0
	for _, part in ipairs(self.take) do
		ffi.copy(take + at, part.samples, part.count * 4)
		at += part.count
	end
	self.take, self.heardCount, self.text = {}, 0, ""
	recognizer:start()
	if isAnything then
		self.takes[#self.takes + 1] = { samples = take, count = count }
		self.send({ type = "taught", count = #self.takes, of = TAKES })
	end
	if #self.takes == TAKES then
		local takes = self.takes
		self.takes = {}
		self:rest()
		self:learnWake(takes)
	end
end

--- Finds out what the model for the wake word hears when this user says it, and waits for that as well.
---@param takes { samples: ffi.cdata*, count: number }[]
function Session:learnWake(takes)
	local writer = assert(self.recognizer)
	local phrases, isKnown = {}, {} ---@type string[], table<string, true?>
	for _, phrase in ipairs(wake.WAKE_PHRASES) do isKnown[phrase] = true end
	for _, take in ipairs(takes) do
		writer:start()
		for at = 0, take.count - 1, speech.RATE do
			local size = math.min(speech.RATE, take.count - at)
			writer:hear(self:amplify(take.samples + at, size), size)
		end
		writer:finish()
		local text = writer:text():lower():gsub("[^%a ]", ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
		if not isKnown[text] and Matcher.isLikeWake(text, wake.WAKE_PHRASES) then
			isKnown[text] = true
			phrases[#phrases + 1] = text
		end
	end

	-- As strict as it can be while it still hears every one of them.
	local best, bestCaught = assert(wake.WAKE_THRESHOLDS[1]), -1
	for _, threshold in ipairs(wake.WAKE_THRESHOLDS) do
		local caught = 0
		local all = wake.wakePhrases(phrases)
		local spotter = speech.spotter(self.dir, all, threshold)
		if spotter ~= nil then
			for _, take in ipairs(takes) do
				local isHeard, parts = false, {} ---@type boolean, { samples: ffi.cdata*, count: number }[]
				for at = 0, take.count - 1, speech.RATE do
					local size = math.min(speech.RATE, take.count - at)
					parts[#parts + 1] = { samples = take.samples + at, count = size }
					isHeard = spotter:hear(self:amplify(take.samples + at, size), size) or isHeard
				end
				if (spotter:hearSilence() or isHeard) and self:findWake(parts, all) ~= nil then caught += 1 end
			end
			spotter:close()
		end
		if caught > bestCaught then best, bestCaught = threshold, caught end
		if caught == #takes then break end
	end
	self.send({ type = "learned", phrases = phrases, threshold = best, caught = bestCaught, of = #takes })
end

--- Whether there are new words, or no more of them.
function Session:check()
	local recognizer = assert(self.recognizer)
	local text = recognizer:text(self.from)
	if text ~= self.text then
		self.text = text
		self.send({ type = "partial", text = text })
	end
	-- After the wake word, people wait for a sign that somebody listens.
	local isWaiting = self.from ~= nil and self.heardCount < WAIT_SECONDS * speech.RATE
	if isWaiting and text == "" then return end
	if not recognizer:isEnd() and self.heardCount <= MAX_SECONDS * speech.RATE then return end
	if isWaiting then
		local _, rest = self.matcher:matchAfter(text, self.wake)
		if rest == "" then
			-- The wake word once more. What comes next may have begun already.
			self.from = self.wokenAt + self.heardCount / speech.RATE - AGAIN_ENDS
			return
		end
	end
	self:finish()
end

--- Has to be called from time to time.
---@param now number
function Session:step(now)
	local loader = self.loader
	if loader ~= nil and loader:done() then
		self.loader = nil
		local ok, address = pcall(loader.join, loader)
		if not ok or address == nil then
			self:rest()
			self.send({ type = "error", text = "The speech model could not be loaded: " .. tostring(address) })
			return
		end
		local recognizer = speech.recognizer(self.dir, address)
		self.recognizer = recognizer
		recognizer:start()
	end
	local recognizer = self.recognizer
	if recognizer == nil then return end
	if (self.mode == "listen" or self.mode == "teach") and #self.waiting > 0 then
		local waiting = self.waiting
		self.waiting, self.waitingCount = {}, 0
		for _, part in ipairs(waiting) do recognizer:hear(self:amplify(part.samples, part.count), part.count) end
		self:check()
	elseif self.mode ~= "listen" and self.mode ~= "teach" and self.spotter == nil and now - self.usedAt > KEEP_SECONDS then
		recognizer:close()
		self.recognizer = nil
		speech.trim()
	end
end

--- Whether it still has something to do without any sound.
function Session:isBusy() return self.loader ~= nil or self.recognizer ~= nil end

function Session:close()
	if self.loader ~= nil then
		local ok, address = pcall(self.loader.join, self.loader)
		if ok and address ~= nil then speech.recognizer(self.dir, address):close() end
	end
	if self.recognizer ~= nil then self.recognizer:close() end
	if self.spotter ~= nil then self.spotter:close() end
	self.loader, self.recognizer, self.spotter, self.mode = nil, nil, nil, "off"
end

return Session
