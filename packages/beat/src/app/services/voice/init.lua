-- The service: it has the thread which listens, does what was asked for, and knows what the panel shows.
local threading = require("threading")
local files = require("beat.app.services.voice.files")
local voicePlatform = require("beat.app.services.voice.platform")
local wake = require("beat.app.services.voice.wake")
local platform = require("beat.platform")
local talkers = require("beat.app.services.voice.voices")
local smart = require("beat.app.services.collections.smart")
local time = require("wonderland.time")

local PLUGIN = "voice"

--- What it can do, which is read once somebody talks to it.
local function actions() return require("beat.app.services.voice.actions") end

local LOWERED = 0.15
local SHORT_SECONDS, ANSWER_SECONDS, ASK_SECONDS = 1.1, 3, 12
local MOST_LEARNED = 200
local AFTER_SECONDS = 0.7
-- How long somebody can take to allow the microphone.
local PERMISSION_SECONDS = 60
local LISTEN_DELAY, WAKE_DELAY = 0.03, 0.1

---@alias beat.voice.Phase "listening"|"asking"|"answer"|"unknown"|"install"|"teaching"|"help"|"welcome"

---@class beat.voice.Install
---@field handles beat.HttpHandle[]
---@field received number[]
---@field left number
---@field total number
---@field task beat.Task
---@field finisher threading.Handle?
---@field progress number
---@field browser beat.voice.web.Installing?
---@field downloads beat.voice.Download[]

---@class beat.voice.Assistant: beat.Service
---@field instance beat.voice.Assistant?
---@field playback beat.PlaybackService
---@field library beat.LibraryService
---@field collections beat.CollectionsService
---@field emit fun(message: beat.AnyMessage)
---@field after beat.AnyMessage? # Sent once the panel is gone
---@field stopsAfterTrack boolean
---@field phase beat.voice.Phase
---@field isOpen boolean
---@field text string # What was heard so far
---@field answer beat.voice.Answer?
---@field taught number # How often the wake word was said to teach it
---@field private askedAgain boolean
---@field options beat.voice.Match[]
---@field levels number[] # The last ones, the newest at the end
---@field level number
---@field install beat.voice.Install?
---@field installError string?
---@field commands beat.voice.Command[]
---@field http beat.HttpService
---@field tasks beat.TasksService
---@field settings beat.SettingsService
---@field app beat.App
---@field registry beat.Registry
---@field extra table<string, beat.voice.Command[]> # By the plugin they are from
---@field isReady boolean # Whether everything it needs is there
---@field private isAwake boolean # Whether the thread waits for the wake word
---@field private sentTaught table?
---@field private isLowered boolean
---@field private changed boolean
---@field private moved boolean # Whether only the level is new
---@field private said threading.Channel<beat.voice.Said>?
---@field private says threading.Channel<beat.voice.Say>?
---@field private talker threading.Handle?
---@field private sayId number
---@field private isTalking boolean
---@field private asked { type: "voice:listen"|"voice:teach", til: number }? # While the system asks for the microphone
---@field private closesAt number?
---@field private sleepAt number?
---@field requests threading.Channel<beat.voice.Request>?
---@field private events threading.Channel<beat.voice.Event>?
---@field private thread threading.Handle?
---@field private sentLibrary number?
---@field private sentPcm string? # Where the thread was told it is
---@field private sentRevision number?
---@field private sentObject beat.Library?
local Assistant = {}
Assistant.__index = Assistant
Assistant.needs = { "playback", "library", "collections", "emit", "http", "tasks", "settings", "app", "registry" }

Assistant.LEVELS = 32

---@param deps {
--- playback: beat.PlaybackService,
--- library: beat.LibraryService,
--- collections: beat.CollectionsService,
--- emit: fun(message: beat.AnyMessage),
--- http: beat.HttpService,
--- tasks: beat.TasksService,
--- settings: beat.SettingsService,
--- app: beat.App,
--- registry: beat.Registry
---}
---@return beat.voice.Assistant
function Assistant.new(deps)
	local self = setmetatable({
		playback = deps.playback, library = deps.library, collections = deps.collections, emit = deps.emit, http = deps.http,
		tasks = deps.tasks, settings = deps.settings, app = deps.app, registry = deps.registry, stopsAfterTrack = false, phase = "listening",
		isOpen = false, text = "", taught = 0, askedAgain = false, options = {}, levels = {}, level = 0, commands = {}, extra = {}, isReady = files.areThere(), changed = false, moved = false, isAwake = false, sayId = 0, isTalking = false,
		isLowered = false
	}, Assistant)
	for at = 1, Assistant.LEVELS do self.levels[at] = 0 end
	Assistant.instance = self
	return self
end

---@return table<string, unknown>
function Assistant:values() return self.settings:plugin(PLUGIN) end

--- What the volume is when it is not lowered to hear better.
function Assistant:volume() return self.settings.values.volume end

--- The commands which can work: those of a plugin only if it is there.
function Assistant:collectCommands()
	local list = {} ---@type beat.voice.Command[]
	for _, command in ipairs(require("beat.app.services.voice.commands")) do
		local needs = assert(command).needs
		if needs == nil or self.registry:hasPlugin(needs) then list[#list + 1] = command end
	end
	for _, more in pairs(self.extra) do
		for _, command in ipairs(more) do list[#list + 1] = command end
	end
	self.commands = list
end

function Assistant:start()
	if self.requests ~= nil then return end
	local requests, events = threading.channel(), threading.channel()
	self:collectCommands()
	self.requests, self.events = requests, events
	-- A slow frame cannot stop it, also in a browser.
	self.thread = threading.isolate(function(dir, list, input, output)
		require("beat.app.services.voice.worker").run(dir, list, input, output)
	end, files.directory(), self.commands, requests, events)
	self.sentLibrary, self.sentRevision, self.isAwake, self.sentPcm = nil, nil, false, nil
	self:sendPcm()
end

--- Tells the thread where what is played is, to take it out of what is heard.
function Assistant:sendPcm()
	local requests, address = self.requests, self.playback.player.pcm?.address
	if requests == nil or address == nil or address == self.sentPcm or threading.isApart() then return end
	self.sentPcm = address
	requests:push({ type = "played", address = address })
end

--- Tells the thread about names, if there are new ones.
function Assistant:sendNames()
	local requests, library = self.requests, self.library.current
	if requests == nil or library == nil then return end
	local revision = self.collections.taxonomy.revision
	if self.sentLibrary == library.version and self.sentRevision == revision and self.sentObject == library then return end
	self.sentLibrary, self.sentRevision, self.sentObject = library.version, revision, library

	local names = {} ---@type beat.voice.Name[]
	for _, artist in ipairs(library.artists) do names[#names + 1] = { kind = "artist", id = artist.id, name = artist.name } end
	for _, album in ipairs(library.albums) do names[#names + 1] = { kind = "album", id = album.id, name = album.title, by = album.artist } end
	for _, track in ipairs(library.tracks) do names[#names + 1] = { kind = "track", id = track.id, name = track.title, by = track.artist } end
	for _, playlist in ipairs(self.collections.taxonomy.playlists) do names[#names + 1] = { kind = "playlist", id = playlist.id, name = playlist.name } end
	for _, playlist in ipairs(smart.all()) do names[#names + 1] = { kind = "playlist", id = playlist.id, name = playlist.name } end
	requests:push({ type = "names", names = names, learned = self:learned() })
end

---@return { said: string, kind: string, name: string }[]
function Assistant:learned()
	local learned = self:values().learned
	return type(learned) == "table" and learned or {}
end

--- Remembers that a name was meant by what did not sound like it.
---@param match beat.voice.Match
function Assistant:learn(match)
	local name, said = match.name, match.said
	if name == nil or said == nil or not (name.kind == "artist" or name.kind == "album" or name.kind == "track" or name.kind == "playlist") then return end
	local list = { { said = said, kind = name.kind, name = name.name } }
	for _, one in ipairs(self:learned()) do
		if one.said ~= said and #list < MOST_LEARNED then list[#list + 1] = one end
	end
	self.emit({ type = "pluginSetting", plugin = PLUGIN, key = "learned", value = list })
	self.sentLibrary = nil
end

--- Makes the thread wait for the wake word, or not any more. What the user taught it changes what it waits for.
function Assistant:updateWake()
	local values = self:values()
	local isWanted = self.isReady and values.wake == true and platform.canRecord()
	local taught = values.taught --[[@as { phrases: string[], threshold: number }?]]
	-- What an earlier model was taught means nothing to this one.
	if taught ~= nil and taught.threshold < assert(wake.WAKE_THRESHOLDS[#wake.WAKE_THRESHOLDS]) then taught = nil end
	if isWanted then self:start() end
	if self.requests == nil or isWanted == self.isAwake and taught == self.sentTaught then return end
	self.isAwake, self.sentTaught = isWanted, taught
	self.requests:push({
		type = "wake", phrases = isWanted and wake.wakePhrases(taught?.phrases) or nil,
		threshold = taught?.threshold or assert(wake.WAKE_THRESHOLDS[1])
	})
end

---@param isLowered boolean
function Assistant:lower(isLowered)
	if isLowered == self.isLowered then return end
	self.isLowered = isLowered
	self.playback.player:setVolume(self:volume() * (isLowered and LOWERED or 1))
end

---@param phase beat.voice.Phase
---@param seconds number? # When it goes away by itself
function Assistant:show(phase, seconds)
	self.phase, self.changed = phase, true
	self.closesAt = seconds ~= nil and time.now() + seconds or nil
	self:lower((phase == "listening" or phase == "teaching" or self.isTalking) and self:values().lower ~= false)
	if not self.isOpen then
		self.isOpen = true
		self.emit({ type = "open", overlay = "voice:listen" })
	end
end

--- Asks for the microphone if that has to be done before.
---@param after "voice:listen"|"voice:teach" # What goes on once the user allowed it
---@return boolean
function Assistant:mayRecord(after)
	if platform.canRecord() then return true end
	platform.requestRecording()
	self.asked = { type = after, til = time.now() + PERMISSION_SECONDS }
	return false
end

---@param options beat.voice.Match[]?
function Assistant:listen(options)
	self:start()
	self:hush()
	-- It is needed in a moment.
	if self:canTalk() then self:tellTalker({ type = "load" }) end
	self:sendNames()
	self.text, self.answer, self.after = "", nil, nil
	if options == nil then self.options = {} end
	assert(self.requests):push({ type = "listen", options = options })
end

--- Whether answers are said as well.
---@return boolean
function Assistant:canTalk()
	return self.isReady and self:values().speak ~= false and not self.playback.player.isMuted and self:volume() > 0
end

---@param request beat.voice.Say
function Assistant:tellTalker(request)
	if self.says == nil then
		local says, said = threading.channel(), threading.channel()
		self.says, self.said = says, said
		self.talker = threading.isolate(function(dir, input, output)
			require("beat.app.services.voice.talker").run(dir, input, output)
		end, files.directory(), says, said)
	end
	assert(self.says):push(request)
end

---@param text string
---@return boolean # Whether it does
function Assistant:say(text)
	if not self:canTalk() then return false end
	self.sayId += 1
	self.isTalking = true
	-- Not as quiet as music can be, or nobody understands it.
	self:tellTalker({
		type = "say", id = self.sayId, volume = math.max(0.25, math.min(1, self:volume() * 1.2)),
		text = actions().spoken(text) or "OK. It's on the screen.", voice = talkers.find(self:values().voice).id
	})
	return true
end

function Assistant:hush()
	if not self.isTalking then return end
	self.isTalking = false
	self:tellTalker({ type = "stop" })
end

--- It said everything, or could not.
---@param said beat.voice.Said
function Assistant:finishedTalking(said)
	if said.type == "failed" then self.emit({ type = "toast", text = said.text, tone = "error" }) end
	if said.id ~= self.sayId or not self.isTalking then return end
	self.isTalking = false
	if not self.isOpen then
		self:lower(false)
	elseif self.phase == "asking" then
		self:hearAnswer()
	else
		self:lower(false)
		self.closesAt = time.now() + AFTER_SECONDS
	end
end

--- A question can be answered by voice as well.
function Assistant:hearAnswer()
	self:lower(self:values().lower ~= false)
	self.closesAt = time.now() + ASK_SECONDS
	assert(self.requests):push({ type = "listen", options = self.options })
end

--- The panel was closed, by anybody.
function Assistant:closed()
	if not self.isOpen then return end
	self.isOpen, self.closesAt = false, nil
	self:hush()
	if self.requests ~= nil and self.phase ~= "answer" then self.requests:push({ type = "cancel" }) end
	self:lower(false)
end

function Assistant:close()
	self.app:close("voice:listen")
	self:closed()
	local after = self.after
	self.after = nil
	if after ~= nil then self.emit(after) end
end

---@param match beat.voice.Match
function Assistant:run(match)
	-- Everything it does is at the real volume.
	self:lower(false)
	self.phase = "answer"
	local answer = actions().run(self, match)
	if answer == nil then
		self:close()
		return
	end
	self.answer = answer
	local isSaid = not answer.isShort and self:say(answer.text)
	self:show("answer", not isSaid and (answer.isShort and SHORT_SECONDS or ANSWER_SECONDS) or nil)
end

---@param seconds number?
function Assistant:sleepIn(seconds) self.sleepAt = seconds ~= nil and time.now() + seconds or nil end

---@param event beat.voice.Event
function Assistant:handle(event)
	if event.type == "level" then
		self.moved = true
		self.level = event.level
		table.remove(self.levels, 1)
		self.levels[#self.levels + 1] = math.min(1, math.max(0, (math.log(event.level + 1e-5) / math.log(10) + 2.6) / 1.9))
		return
	elseif event.type == "woke" then
		self:sendNames()
		self:hush()
		if self:canTalk() then self:tellTalker({ type = "load" }) end
		self.text, self.answer, self.options, self.after = "", nil, {}, nil
		self:tellTalker({ type = "chime", volume = math.max(0.2, math.min(0.6, self:volume())) })
		self:show("listening")
	elseif not self.isOpen and event.type ~= "error" then
		return
	elseif event.type == "partial" then
		self.text = event.text:lower()
	elseif event.type == "nothing" then
		if self.phase == "listening" then self:close() end
	elseif event.type == "result" then
		self.text = event.text:lower()
		if self.phase == "asking" then
			-- Only what was offered can be meant.
			if event.choice == 0 then
				self:close()
			elseif event.choice ~= nil then
				self:choose(event.choice)
			elseif self.askedAgain then
				self.closesAt = time.now() + ASK_SECONDS
			else
				self.askedAgain = true
				if not self:say("Which one of them?") then self:hearAnswer() end
				self:show("asking")
			end
		elseif event.match ~= nil then
			self:run(event.match)
		elseif #event.options > 0 then
			self.options, self.askedAgain = event.options, false
			local names = {} ---@type string[]
			for _, option in ipairs(event.options) do
				-- One that cannot be pronounced is on the screen.
				names[#names + 1] = actions().spoken((actions().describe(option, self.commands):gsub("^Play ", "")))
			end
			local isSaid = self:say(#names > 0 and "Did you mean " .. table.concat(names, ", or ") .. "?" or "Which one of them?")
			self:show("asking")
			if not isSaid then self:hearAnswer() end
		else
			self:say("Sorry, I don't know that one.")
			self:show("unknown", ASK_SECONDS)
		end
	elseif event.type == "taught" then
		self.taught = event.count
	elseif event.type == "learned" then
		self.emit({ type = "pluginSetting", plugin = PLUGIN, key = "taught", value = { phrases = event.phrases, threshold = event.threshold } })
		self.emit({ type = "pluginSetting", plugin = PLUGIN, key = "wake", value = true })
		local text = event.caught == event.of and "Got it. I'll listen for you." or "Got it, but I only recognised " .. event.caught .. " of " .. event.of .. ". Try again closer to the microphone."
		self.phase, self.answer = "answer", { text = text, isProblem = event.caught == 0 }
		self.text = ""
		self:show("answer", not self:say(text) and ANSWER_SECONDS or nil)
	elseif event.type == "error" then
		self.answer = { text = event.text, isProblem = true }
		self:show("answer", ASK_SECONDS)
	end
	self.changed = true
end

---@param index number
function Assistant:choose(index)
	local match = self.options[index]
	if match == nil then return end
	if self.requests ~= nil then self.requests:push({ type = "cancel" }) end
	self:learn(match)
	self:run(match)
end

function Assistant:startInstall()
	if self.install ~= nil or self.isReady or files.problem() ~= nil then return end
	local path = require("path")
	self.installError = nil
	local downloads, total = files.downloads(), 0
	for _, download in ipairs(downloads) do total += download.size end
	---@type beat.voice.Install
	local install = {
		handles = {}, downloads = downloads, received = {}, left = #downloads, progress = 0, total = total,
		task = self.tasks:start({ title = "Voice control", detail = "Downloading", progress = 0, cancel = { type = "voice:cancelInstall", custom = true } })
	}
	self.install = install
	if voicePlatform.isWeb then
		install.browser = require("beat.app.services.voice.web.install").start(downloads)
		return
	end
	for at, download in ipairs(downloads) do
		install.received[at] = 0
		install.handles[at] = self.http:download({
			url = download.url,
			path = path.join(files.directory(), download.file),
			onProgress = function(received)
				install.received[at] = received
				local sum = 0
				for _, one in ipairs(install.received) do sum += one end
				install.progress = math.min(1, sum / total)
				install.task:update({ progress = install.progress })
				self.changed = true
			end,
			onDone = function(ok, err)
				if self.install ~= install then return end
				if not ok then
					self:failInstall("The download failed: " .. (err or "unknown error"))
					return
				end
				install.left -= 1
				if install.left > 0 then return end
				install.task:update({ detail = "Checking" })
				install.finisher = threading.spawn(function(directory, list)
					return require("beat.app.services.voice.files").finish(directory, list)
				end, files.directory(), downloads)
			end
		})
	end
	self.changed = true
end

---@param err string? # Nil if the user stopped it
function Assistant:failInstall(err)
	local install = self.install
	if install == nil or install.finisher ~= nil then return end
	self.install, self.installError, self.changed = nil, err, true
	for _, handle in ipairs(install.handles) do handle:cancel() end
	if install.browser ~= nil then require("beat.app.services.voice.web.install").stop(install.browser) end
	if err ~= nil then install.task:fail(err) else install.task:cancelled() end
end

--- What a browser downloads, it checks and keeps itself.
---@param install beat.voice.Install
function Assistant:stepBrowser(install)
	local bytes, isDone, err = require("beat.app.services.voice.web.install").progress(assert(install.browser))
	local progress = math.min(1, bytes / install.total)
	if progress ~= install.progress then
		install.progress, self.changed = progress, true
		install.task:update({ progress = progress })
	end
	if not isDone then return end
	err = err or files.note(files.directory(), install.downloads)
	if err ~= nil then self:failInstall("The download failed: " .. err) else self:installed() end
end

function Assistant:stepInstall()
	if self.install?.browser ~= nil then return self:stepBrowser(assert(self.install)) end
	local finisher = self.install?.finisher
	if finisher == nil or not finisher:done() then return end
	local install = assert(self.install)
	local ok, err = pcall(finisher.join, finisher)
	install.finisher = nil
	if not ok or err ~= nil then
		self:failInstall(tostring(err))
		return
	end
	self:installed()
end

function Assistant:installed()
	assert(self.install).task:finish("Ready")
	self.install, self.isReady, self.changed = nil, true, true
	if self.isOpen and self.phase == "install" and not self:welcome() and self:mayRecord("voice:listen") then
		self:listen()
		self:show("listening")
	end
	self:updateWake()
end

--- Offers once to learn how the user says the wake word.
---@return boolean # Whether it did
function Assistant:welcome()
	local values = self:values()
	if values.welcomed == true or values.taught ~= nil then return false end
	self.emit({ type = "pluginSetting", plugin = PLUGIN, key = "welcomed", value = true })
	-- The value is only there once the message was delivered.
	values.welcomed = true
	self:show("welcome")
	return true
end

---@param now number
---@return boolean changed
---@return number? delay
---@return boolean repaint
---@return number? hiddenDelay # Also for a window which is not visible
function Assistant:step(now)
	self:stepInstall()
	self:updateWake()
	if self.isAwake then self:sendNames() end
	self:sendPcm()
	local events = self.events
	if events ~= nil then
		local event = events:pop()
		while event ~= nil do
			self:handle(event)
			event = events:pop()
		end
		local thread = self.thread
		if thread ~= nil and thread:done() then
			-- It only ends by itself if something broke.
			local ok, err = pcall(thread.join, thread)
			self.thread, self.requests, self.events, self.isAwake = nil, nil, nil, false
			if not ok then
				self.emit({ type = "pluginSetting", plugin = PLUGIN, key = "wake", value = false })
				self:handle({ type = "error", text = "Listening stopped working: " .. tostring(err) })
			end
		end
	end
	local said = self.said
	if said ~= nil then
		local event = said:pop()
		while event ~= nil do
			self:finishedTalking(event)
			event = said:pop()
		end
		local talker = self.talker
		if talker ~= nil and talker:done() then
			local ok, err = pcall(talker.join, talker)
			self.talker, self.says, self.said = nil, nil, nil
			if not ok then self:finishedTalking({ type = "failed", id = self.sayId, text = "Talking stopped working: " .. tostring(err) }) end
		end
	end
	if self.closesAt ~= nil and now >= self.closesAt then self:close() end
	if self.sleepAt ~= nil and now >= self.sleepAt then
		self.sleepAt = nil
		self.emit({ type = "pause" })
	end
	local asked = self.asked
	if asked ~= nil and platform.canRecord() then
		self.asked = nil
		self.emit({ type = asked.type, custom = true })
	elseif asked ~= nil and now > asked.til then
		self.asked = nil
	end
	local changed, moved = self.changed, self.moved
	self.changed, self.moved = false, false
	local delay = (self.isOpen or self.isTalking or self.install ~= nil) and LISTEN_DELAY or (self.isAwake or self.asked ~= nil) and WAKE_DELAY or self.sleepAt ~= nil and 1 or nil
	return changed, delay, moved, delay
end

Assistant.on = {
	---@param self beat.voice.Assistant
	["voice:listen"] = function(self)
		if files.problem() ~= nil or not self.isReady then
			self:show("install")
			return
		end
		if self:welcome() then return end
		if self.isOpen and self.phase == "listening" then
			-- Pressed again: that was all.
			assert(self.requests):push({ type = "finish" })
			return
		end
		if not self:mayRecord("voice:listen") then return end
		self:listen()
		self:show("listening")
	end,
	---@param self beat.voice.Assistant
	["voice:teach"] = function(self)
		if not self.isReady then return self:show("install") end
		if not self:mayRecord("voice:teach") then return end
		self:start()
		self:hush()
		self.taught, self.text = 0, ""
		assert(self.requests):push({ type = "teach" })
		self:show("teaching")
	end,
	---@param self beat.voice.Assistant
	["voice:help"] = function(self)
		self.after = nil
		self:show("help")
	end,
	---@param self beat.voice.Assistant
	["voice:close"] = function(self) self:close() end,
	---@param self beat.voice.Assistant
	---@param message { index: number }
	["voice:choose"] = function(self, message) self:choose(message.index) end,
	---@param self beat.voice.Assistant
	["voice:install"] = function(self) self:startInstall() end,
	---@param self beat.voice.Assistant
	["voice:nextVoice"] = function(self)
		local voice = talkers.after(self:values().voice)
		self.emit({ type = "pluginSetting", plugin = PLUGIN, key = "voice", value = voice.name })
		-- The value is only there once the message was delivered.
		self:values().voice = voice.name
		self:say("Hi, I'm " .. voice.name .. ".")
	end,
	---@param self beat.voice.Assistant
	["voice:cancelInstall"] = function(self) self:failInstall(nil) end,
	---@param self beat.voice.Assistant
	["voice:forget"] = function(self)
		self.emit({ type = "pluginSetting", plugin = PLUGIN, key = "learned", value = {} })
		self.sentLibrary = nil
	end,
	---@param self beat.voice.Assistant
	["voice:remove"] = function(self)
		if self.isOpen then self:close() end
		self:stop()
		files.remove()
		if voicePlatform.isWeb then require("beat.app.services.voice.web.install").remove() end
		self.isReady, self.changed = false, true
	end,
	---@param self beat.voice.Assistant
	---@param message { text: string }
	["voice:youtube"] = function(self, message) self:run({ id = "youtube", score = 0, text = message.text }) end,
	--- Another plugin adds its own: `{ plugin, commands = { { id, phrases, message } } }`.
	---@param self beat.voice.Assistant
	---@param message { plugin: string, commands: beat.voice.Command[] }
	["voice:commands"] = function(self, message)
		self.extra[message.plugin] = message.commands
		self:collectCommands()
		if self.requests ~= nil then self.requests:push({ type = "commands", commands = self.commands }) end
	end
}

--- The next song has begun.
function Assistant:trackStarted()
	if not self.stopsAfterTrack then return end
	self.stopsAfterTrack = false
	self.emit({ type = "pause" })
	self.emit({ type = "seek", seconds = 0 })
end

function Assistant:stop()
	local thread = self.thread
	if self.requests ~= nil then self.requests:push({ type = "close" }) end
	if thread ~= nil then pcall(thread.join, thread) end
	self.thread, self.requests, self.events, self.isAwake = nil, nil, nil, false
	local talker = self.talker
	if self.says ~= nil then self.says:push({ type = "close" }) end
	if talker ~= nil then pcall(talker.join, talker) end
	self.talker, self.says, self.said, self.isTalking = nil, nil, nil, false
end

function Assistant:release()
	self:lower(false)
	self:stop()
	if Assistant.instance == self then Assistant.instance = nil end
end

return Assistant
