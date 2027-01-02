-- Which side of a cassette a song would be on: the first half of its album is on A and the rest on B.
local sides = {}

---@param library beat.Library?
---@param track beat.Track
---@return "A"|"B" side
---@return number index # Where it is on its album
---@return number count # Of how many
function sides.of(library, track)
	local tracks = library?.albumById[track.albumId]?.tracks
	for at, known in ipairs(tracks or {}) do
		local count = #assert(tracks)
		if known.id == track.id then return at > math.ceil(count / 2) and "B" or "A", at, count end
	end
	return "A", 1, 1
end

return sides
