-- Finds what was meant: everything that can be said, with every name in the library in its place, is compared with what
-- was heard, and what sounds most like it wins. The speech model never has to know a name.
local sound = require("beat.app.services.voice.sound")

-- Below the first, it is done. Below the second, the user is asked.
local SURE, MAYBE = 0.33, 0.5
-- How much closer the best has to be than the next, or the user is asked, too.
local AHEAD = 0.08
local MAX_OPTIONS = 3
-- "play" is what is said most, and so short that it is often misheard. All other words before a name have to fit.
local OFTEN, WORDS_FIT = "play", 0.34
-- A long enough name which fits this well is enough by itself.
local NAME_FITS, NAME_WEIGHT = 0.18, 3.5
-- A name has to fit by itself, and not only the words around it.
local NAME_COUNTS = 0.8
-- And how much of the first word before free text may be wrong.
local VERB_FITS = 0.5

---@alias beat.voice.Kind "artist"|"album"|"playlist"|"track"

---@class beat.voice.Name
---@field kind string
---@field id number
---@field name string
---@field by string? # Who it is by

---@class beat.voice.Entry: beat.voice.Name
---@field key string
---@field weight number
---@field same number # How many letters it starts with that the one before it has as well

---@class beat.voice.Match
---@field id string # The command
---@field score number # 0 is what was heard
---@field name beat.voice.Name?
---@field isClear boolean? # Whether the name is, whatever was before it
---@field text string?
---@field said string? # What was heard where the name should be
---@field message beat.AnyMessage?

---@class beat.voice.Phrase
---@field command beat.voice.Command
---@field before string
---@field after string
---@field afterWords number
---@field slot string?
---@field beforeKey string
---@field beforeWeight number
---@field afterKey string
---@field afterWeight number
---@field isLoose boolean # Whether the words before the name may be anything

---@class beat.voice.Matcher
---@field phrases beat.voice.Phrase[]
---@field lists table<string, beat.voice.Entry[]>
---@field heard beat.voice.Table
---@field tail beat.voice.Table
local Matcher = {}
Matcher.__index = Matcher

-- Of two which sound the same, "play Weezer" is the artist rather than the album.
local FIRST = { command = 0, artist = 0.004, playlist = 0.006, album = 0.008, track = 0.012 }
local ANY = { "artist", "playlist", "album", "track" }

---@param entries beat.voice.Entry[]
---@return beat.voice.Entry[]
local function sorted(entries)
	table.sort(entries, |a, b| -> a.key < b.key)
	local before = ""
	for _, entry in ipairs(entries) do
		local same, most = 0, math.min(#before, #entry.key)
		while same < most and before:byte(same + 1) == entry.key:byte(same + 1) do same += 1 end
		entry.same, before = same, entry.key
	end
	return entries
end

---@param into beat.voice.Entry[]
---@param name beat.voice.Name
---@param said string
local function add(into, name, said)
	local key = sound.key(sound.words(said))
	-- A name in another script has nothing left here.
	if #key < 2 then return end
	into[#into + 1] = { kind = name.kind, id = name.id, name = name.name, by = name.by, key = key, weight = sound.weight(key), same = 0 }
end

--- What a title is called: nobody says "(2011 Remaster)" or "(feat. Someone)".
---@param title string
---@return string
local function shortTitle(title)
	local short = title:gsub("%s*[%(%[].-[%)%]]", ""):gsub("%s+%-%s+.*$", ""):gsub("%s+[Ff]eat%..*$", ""):gsub("%s+[Ff]t%..*$", "")
	return short:find("%w") and short or title
end

--- Numbers and lengths of time are names as well.
---@return table<string, beat.voice.Entry[]>
local function fixedLists()
	local percent, duration = {}, {} ---@type beat.voice.Entry[], beat.voice.Entry[]
	for value = 0, 100 do
		local name = { kind = "percent", id = value, name = value .. "%" }
		add(percent, name, sound.number(value))
		add(percent, name, sound.number(value) .. " percent")
	end
	add(percent, { kind = "percent", id = 100, name = "100%" }, "maximum")
	add(percent, { kind = "percent", id = 50, name = "50%" }, "half")
	---@param seconds number
	---@param said string
	local function length(seconds, said) add(duration, { kind = "duration", id = seconds, name = said }, said) end
	for value = 1, 90 do
		local unit = value == 1 and "" or "s"
		length(value, sound.number(value) .. " second" .. unit)
		length(value * 60, sound.number(value) .. " minute" .. unit)
	end
	for value = 1, 12 do length(value * 3600, sound.number(value) .. " hour" .. (value == 1 and "" or "s")) end
	length(60, "a minute")
	length(3600, "an hour")
	length(1800, "half an hour")
	length(1800, "half hour")
	return { percent = sorted(percent), duration = sorted(duration) }
end

---@param commands beat.voice.Command[]
---@return beat.voice.Matcher
function Matcher.new(commands)
	local self = setmetatable({ phrases = {}, lists = fixedLists(), heard = sound.table(), tail = sound.table() }, Matcher)
	for _, kind in ipairs(ANY) do self.lists[kind] = {} end
	self:setCommands(commands)
	return self
end

---@param commands beat.voice.Command[]
function Matcher:setCommands(commands)
	self.phrases = {}
	for _, command in ipairs(commands) do
		for _, phrase in ipairs(command.phrases) do
			local before, slot, after = phrase:match("^(.-)%s*{(%w+)}%s*(.*)$")
			before, after = sound.words(before or phrase), sound.words(after or "")
			local beforeKey, afterKey = sound.key(before), sound.key(after)
			local _, spaces = after:gsub(" ", "")
			self.phrases[#self.phrases + 1] = {
				command = command, before = before, after = after, slot = slot, afterWords = after == "" and 0 or spaces + 1,
				beforeKey = beforeKey, beforeWeight = sound.weight(beforeKey), afterKey = afterKey, afterWeight = sound.weight(afterKey),
				isLoose = before == OFTEN
			}
		end
	end
end

--- The names of the library, and what the user meant earlier by something that sounds like none of them.
---@param names beat.voice.Name[]
---@param learned { said: string, kind: string, name: string }[]?
function Matcher:setNames(names, learned)
	local lists = { artist = {}, album = {}, playlist = {}, track = {} } ---@type table<string, beat.voice.Entry[]>
	local byName = {} ---@type table<string, beat.voice.Name>
	for _, name in ipairs(names) do
		local list = lists[name.kind]
		if list ~= nil then
			byName[name.kind .. ":" .. name.name] = name
			local short = shortTitle(name.name)
			add(list, name, short)
			if short ~= name.name and #name.name < 40 then add(list, name, name.name) end
			if name.by ~= nil and (name.kind == "track" or name.kind == "album") then add(list, name, short .. " by " .. name.by) end
		end
	end
	for _, one in ipairs(learned or {}) do
		local name = byName[one.kind .. ":" .. one.name]
		local list = lists[one.kind]
		if name ~= nil and list ~= nil then add(list, name, one.said) end
	end
	for kind, list in pairs(lists) do self.lists[kind] = sorted(list) end
end

---@param best beat.voice.Match[] # The best first
---@param match beat.voice.Match
local function keep(best, match)
	for at, other in ipairs(best) do
		local same = other.id == match.id and other.text == match.text
			and (other.name == match.name or other.name ~= nil and match.name ~= nil and other.name.kind == match.name.kind and other.name.id == match.name.id)
		if same then
			if other.score <= match.score then return end
			table.remove(best, at)
			break
		end
	end
	local at = #best + 1
	while at > 1 and assert(best[at - 1]).score > match.score do at -= 1 end
	table.insert(best, at, match)
	best[7] = nil
end

--- The last words of what was heard, as a phrase may go on after the name: "play Weezer next".
---@param words string
---@param count number
---@return string? front
---@return string? last
local function split(words, count)
	local at = #words + 1
	for _ = 1, count do
		at = words:sub(1, at - 1):match("^.*() ")
		if at == nil then return nil, nil end
	end
	return words:sub(1, at - 1), words:sub(at + 1)
end

--- What is left without the words around the name.
---@param words string
---@param phrase beat.voice.Phrase
---@return string?
local function saidFor(words, phrase)
	local rest = words
	if phrase.afterWords > 0 then rest = split(words, phrase.afterWords) or "" end
	for _ in phrase.before:gmatch("%S+") do rest = rest:match("^%S+%s+(.*)$") or "" end
	return rest ~= "" and rest or nil
end

---@param self beat.voice.Matcher
---@param heard beat.voice.Table
---@param phrase beat.voice.Phrase
---@param entries beat.voice.Entry[]
---@param weight number # Of what was heard
---@param extra number # What the words after the name are off by
---@param words string
---@param best beat.voice.Match[]
local function matchNames(self, heard, phrase, entries, weight, extra, words, best)
	local start = sound.extend(heard, 0, phrase.beforeKey, 1)
	local rows, length = heard.rows, heard.length
	local before = math.huge
	for column = 0, length do before = math.min(before, rows[start][column]) end
	if not phrase.isLoose and before > phrase.beforeWeight * WORDS_FIT then return end
	-- Even a perfect name would not make up for the words before it.
	if (before + extra) / math.max(weight, phrase.beforeWeight) > MAYBE then return end

	local around = phrase.beforeWeight + phrase.afterWeight
	local limit = best[6] ~= nil and best[6].score or MAYBE + 0.1
	for _, entry in ipairs(entries) do
		local row = sound.extend(heard, start + entry.same, entry.key, entry.same + 1)
		local off = rows[row][length]
		local fit = (off - before) / entry.weight
		local score = math.max((off + extra) / math.max(weight + extra, around + entry.weight), NAME_COUNTS * fit) + (FIRST[entry.kind] or 0)
		if score < limit then
			keep(best, { id = phrase.command.id, score = score, name = { kind = entry.kind, id = entry.id, name = entry.name, by = entry.by }, isClear = fit <= NAME_FITS and entry.weight >= NAME_WEIGHT, said = saidFor(words, phrase), message = phrase.command.message })
			limit = best[6] ~= nil and best[6].score or limit
		end
	end
end

--- {text} takes what the words around it leave over.
---@param words string
---@param phrase beat.voice.Phrase
---@param best beat.voice.Match[]
local function matchText(words, phrase, best)
	local rest, off = words, 0
	if phrase.afterWords > 0 then
		local front, last = split(words, phrase.afterWords)
		if front == nil or last == nil then return end
		rest, off = front, sound.distance(sound.key(last), phrase.afterKey)
	end
	-- What there is to do is the first word. "Play the album" is far from "download the album", though most of it is the same.
	local verb = sound.key(phrase.before:match("^%S*") or "")
	if sound.distance(sound.key(rest:match("^%S*") or ""), verb) > VERB_FITS * sound.weight(verb) then return end
	-- The model may hear one word more or less there.
	local first, at, count = math.huge, 0, 0
	local _, wanted = phrase.before:gsub(" ", "")
	for word in rest:gmatch("()%f[%A]") do
		count += 1
		if count > wanted + 2 then break end
		local distance = sound.distance(sound.key(rest:sub(1, word - 1)), phrase.beforeKey)
		if distance < first then first, at = distance, word end
	end
	local text = rest:sub(at + 1)
	if text == "" then return end
	local score = (first + off) / (phrase.beforeWeight + phrase.afterWeight)
	if score > SURE then return end
	-- What says more about the text around it is more likely meant: "from youtube" is not a part of the title.
	keep(best, { id = phrase.command.id, score = score * 0.5 + 0.12 / (1 + phrase.afterWords + wanted), text = text, message = phrase.command.message })
end

--- What was most likely meant, the best first.
---@param text string
---@return beat.voice.Match[]
function Matcher:match(text)
	local words = sound.words(text)
	local key = sound.key(words)
	local best = {} ---@type beat.voice.Match[]
	if key == "" then return best end
	local heard, weight = self.heard, sound.weight(key)
	sound.hear(heard, key)

	for _, phrase in ipairs(self.phrases) do
		if phrase.slot == nil then
			local row = sound.extend(heard, 0, phrase.beforeKey, 1)
			local score = heard.rows[row][heard.length] / math.max(weight, phrase.beforeWeight)
			if score < MAYBE then keep(best, { id = phrase.command.id, score = score, message = phrase.command.message }) end
		elseif phrase.slot == "text" then
			matchText(words, phrase, best)
		else
			local rows, extra, rest = heard, 0, weight
			local isPossible = true
			if phrase.afterWords > 0 then
				local front, last = split(words, phrase.afterWords)
				isPossible = front ~= nil and last ~= nil
				if front ~= nil and last ~= nil then
					local lastKey = sound.key(last)
					extra = sound.distance(lastKey, phrase.afterKey)
					isPossible = extra <= phrase.afterWeight * SURE
					local frontKey = sound.key(front)
					rows, rest = self.tail, sound.weight(frontKey) + sound.weight(lastKey)
					if isPossible then sound.hear(rows, frontKey) end
				end
			end
			if isPossible then
				if phrase.slot == "any" then
					for _, kind in ipairs(ANY) do matchNames(self, rows, phrase, self.lists[kind] or {}, rest, extra, words, best) end
				else
					matchNames(self, rows, phrase, self.lists[phrase.slot] or {}, rest, extra, words, best)
				end
			end
		end
	end
	return best
end

-- What says nothing about which one it is.
---@type table<string, true?>
local FILLERS = { play = true, the = true, a = true, i = true, meant = true, mean = true, yes = true, yeah = true, no = true, by = true, please = true, one = true, it = true, was = true, said = true, of = true }

local CHOICES = {
	{ "yes", "yeah", "yep", "sure", "ok", "okay", "right", "correct", "the first one", "first", "first one", "one", "number one", "that one", "the first" },
	{ "the second one", "second", "second one", "two", "number two", "the second" },
	{ "the third one", "third", "third one", "three", "number three", "the third", "the last one" },
	[0] = { "no", "nope", "none", "none of them", "neither", "cancel", "never mind", "nevermind", "forget it", "no thanks", "wrong" }
}

-- An answer this far from all of them is about something else.
local ANSWER_FITS = 0.6
-- One or two words are hardly about anything else, if one of the options is clearly the closest.
local SHORT_FITS, SHORT_AHEAD = 0.85, 0.12

--- The answer to "did you mean". Only one of the options can be meant, so a single word of its name is enough.
---@param text string
---@param options beat.voice.Match[]
---@return number? # Which of them, 0 for none of them, or nil if it is no answer
function Matcher:choose(text, options)
	local words = sound.words(text)
	local key = sound.key(words)
	local best, choice = SURE, nil ---@type number, number?
	for index = 0, #options do
		for _, said in ipairs(CHOICES[index] or {}) do
			local other = sound.key(said)
			local score = sound.distance(key, other) / math.max(sound.weight(key), sound.weight(other), 1)
			if score < best then best, choice = score, index end
		end
	end
	if best == 0 then return choice end

	local fits, nearest, next, near = ANSWER_FITS, SHORT_FITS, math.huge, nil ---@type number, number, number, number?
	for index, option in ipairs(options) do
		local name = option.name
		local called = sound.words(name ~= nil and shortTitle(name.name) .. (name.by ~= nil and " " .. name.by or "") or option.text or option.id)
		local whole = sound.key(sound.words(name ~= nil and shortTitle(name.name) or called))
		local score = sound.distance(key, whole) / math.max(sound.weight(key), sound.weight(whole), 1)
		-- Or how well each word that was said fits one of the name, the longer the more it says.
		local off, all, count = 0, 0, 0
		for word in words:gmatch("%S+") do
			local heard = sound.key(word)
			local weight, least = sound.weight(heard), 1
			for other in called:gmatch("%S+") do
				local known = sound.key(other)
				least = math.min(least, sound.distance(heard, known) / math.max(weight, sound.weight(known), 1))
			end
			if not FILLERS[word] then off, all, count = off + least * weight, all + weight, count + 1 end
		end
		if all > 0 then
			local byWords = off / all
			-- Of several words, all of them together count as well.
			score = byWords > 0.05 and count > 1 and (score + byWords) / 2 or byWords
		end
		if score < fits and score < best then fits, choice = score, index end
		if score < nearest then
			nearest, next, near = score, nearest, index
		else
			next = math.min(next, score)
		end
	end
	if choice == nil and not words:find(" .* ") and next - nearest >= SHORT_AHEAD then return near end
	return choice
end

-- How much the wake word may be off. Whoever said it has been recognised already, by another model.
local WAKE_FITS = 0.5

--- What was said after the wake word, or as if there was none: whichever makes more sense.
---@param text string
---@param wake string[]
---@return beat.voice.Match[] matches
---@return string rest # What is left of the text
function Matcher:matchAfter(text, wake)
	local words = sound.words(text)
	local best, rest = self:match(words), words
	-- With nothing after it, all of it was the wake word.
	for at in (words .. " "):gmatch("()%s") do
		local key = sound.key(words:sub(1, at - 1))
		local fits = false
		for _, phrase in ipairs(wake) do
			local other = sound.key(sound.words(phrase))
			fits = fits or sound.distance(key, other) <= WAKE_FITS * sound.weight(other)
		end
		if fits then
			local after = words:sub(at + 1)
			if after == "" and (best[1] == nil or best[1].score > SURE) then return {}, "" end
			local matches = self:match(after)
			local first, known = matches[1], best[1]
			if first ~= nil and (known == nil or first.score < known.score) or first == nil and known == nil then best, rest = matches, after end
		end
	end
	return best, rest
end

---@type table<string, true?>
local ORDINARY = { a = true, he = true, she = true, they = true, we = true, the = true, i = true, it = true, you = true }

--- Whether this may be how somebody says the wake word, so that it does not wait for "the" afterwards.
---@param text string
---@param wake string[]
---@return boolean
function Matcher.isLikeWake(text, wake)
	local key = sound.key(sound.words(text))
	-- "he beat" and the like are in what people say all day.
	if #text < 4 or not text:find(" ") or ORDINARY[text:match("^%S+")] then return false end
	for _, phrase in ipairs(wake) do
		local other = sound.key(phrase)
		if sound.distance(key, other) <= 0.7 * math.max(sound.weight(key), sound.weight(other)) then return true end
	end
	return false
end

---@class beat.voice.Decision
---@field match beat.voice.Match? # Nil if nothing fits
---@field options beat.voice.Match[] # To ask about, if it is not clear

--- Whether to do it, to ask, or to give up.
---@param matches beat.voice.Match[]
---@return beat.voice.Decision
function Matcher.decide(matches)
	local first = matches[1]
	if first == nil or first.score > MAYBE then return { options = {} } end
	-- What sounds the same is only offered once: nobody could say which of them it is.
	local options, isKnown = {}, {} ---@type beat.voice.Match[], table<string, true>
	for _, match in ipairs(matches) do
		if #options == MAX_OPTIONS or match.score > MAYBE or match.score > first.score + 0.2 then break end
		local name = match.name
		local key = name ~= nil and sound.key(sound.words(shortTitle(name.name))) or match.id
		if not isKnown[key] and match.id ~= "cancel" then
			isKnown[key] = true
			options[#options + 1] = match
		end
	end
	local second = options[2]
	local isAhead = second == nil or second.score - first.score >= AHEAD or first.score < 0.08
	if (first.score <= SURE or first.isClear) and isAhead then return { match = first, options = options } end
	return { options = options }
end

return Matcher
