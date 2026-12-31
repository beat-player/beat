-- The wake word: what is waited for, and how the model wants it written.
local wake = { RATE = 16000 }

--- What wakes it.
wake.WAKE_PHRASES = { "hey beat", "okay beat" }
-- What the model writes instead of it now and then, and what hardly anybody says.
local HEARD_INSTEAD = { "hey beats", "okay beats", "hey beet", "okay beet", "hay beat", "ok beat" }
--- How sure it has to be to have a closer look, from strict to generous. That alone happens 13 times an hour while people
--- talk about other things: "create a meeting" is close enough. Only when the model also writes that it was the wake word
--- does it wake, which was once in ten hours of that.
wake.WAKE_THRESHOLDS = { 0.1, 0.03 }

---@param taught string[]? # What the model hears from this user
---@return string[]
function wake.wakePhrases(taught)
	local list = {} ---@type string[]
	for _, group in ipairs({ wake.WAKE_PHRASES, taught or {} }) do
		for _, phrase in ipairs(group) do list[#list + 1] = phrase end
	end
	return list
end

--- What the model wrote after the wake word, the last time it is there.
---@param text string
---@param phrases string[] # From `wakePhrases`
---@return string? rest # Nil if there is no wake word in it
function wake.after(text, phrases)
	local words, last = " " .. text .. " ", nil ---@type string, number?
	local lower = words:lower()
	for _, group in ipairs({ phrases, HEARD_INSTEAD }) do
		for _, phrase in ipairs(group) do
			local at = 0
			while at ~= nil do
				local _, to = lower:find(" " .. phrase .. " ", at + 1, true)
				if to ~= nil then last = math.max(last or 0, to) end
				at = to
			end
		end
	end
	return last ~= nil and (words:sub(last + 1):gsub("%s+$", "")) or nil
end

--- How the model for the wake word writes a phrase: in pieces of words, joined in the order in which it learned them.
---@param tokens string # The file with all pieces
---@param phrase string
---@return string? pieces # Nil if it has letters that the model does not know
local function piecesOf(tokens, phrase)
	local rank = {} ---@type table<string, number>
	for line in tokens:gmatch("[^\r\n]+") do
		local token, id = line:match("^(%S+) (%d+)$")
		if token ~= nil then rank[token] = tonumber(id) end
	end
	local all = {} ---@type string[]
	for word in phrase:upper():gmatch("%S+") do
		local parts = { "\226\150\129" }
		-- Some whole words are known, but not what they would be joined from.
		if rank[parts[1] .. word] ~= nil then
			parts[1] = parts[1] .. word
		else
			for letter in word:gmatch(".") do parts[#parts + 1] = letter end
		end
		while true do
			local best, at = math.huge, nil
			for index = 1, #parts - 1 do
				local id = rank[assert(parts[index]) .. assert(parts[index + 1])]
				if id ~= nil and id < best then best, at = id, index end
			end
			if at == nil then break end
			parts[at] = assert(parts[at]) .. assert(table.remove(parts, at + 1))
		end
		for _, part in ipairs(parts) do
			if rank[part] == nil then return nil end
			all[#all + 1] = part
		end
	end
	return #all > 0 and table.concat(all, " ") or nil
end

--- The phrases as the model wants them.
---@param tokens string
---@param phrases string[]
---@return string?
---@return string? err
function wake.keywords(tokens, phrases)
	local lines = {} ---@type string[]
	for _, phrase in ipairs(phrases) do
		local pieces = piecesOf(tokens, phrase)
		if pieces == nil then return nil, "The wake word can only have English letters: " .. phrase end
		lines[#lines + 1] = pieces
	end
	return table.concat(lines, "\n") .. "\n"
end

return wake
