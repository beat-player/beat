-- The voices of the model which talks, by the names its makers gave them.
local voices = {}

---@class beat.voice.Voice
---@field id number
---@field name string
---@field kind "woman"|"man"

voices.list = {
	{ id = 2, name = "Bruno", kind = "man" }, { id = 1, name = "Bella", kind = "woman" }, { id = 0, name = "Jasper", kind = "man" }, { id = 3, name = "Luna", kind = "woman" },
	{ id = 5, name = "Rosie", kind = "woman" }, { id = 4, name = "Hugo", kind = "man" }, { id = 7, name = "Kiki", kind = "woman" }, { id = 6, name = "Leo", kind = "man" }
} --[[@as beat.voice.Voice[] ]]

--- The first one is the default.
---@param name unknown
---@return beat.voice.Voice
---@return number index
function voices.find(name)
	for at, voice in ipairs(voices.list) do
		if voice.name == name then return voice, at end
	end
	return assert(voices.list[1]), 1
end

---@param name unknown
---@return beat.voice.Voice
function voices.after(name)
	local _, at = voices.find(name)
	return assert(voices.list[at % #voices.list + 1])
end

return voices
