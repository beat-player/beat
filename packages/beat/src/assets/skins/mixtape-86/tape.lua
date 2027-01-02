-- A cassette. One reel empties into the other as the song goes on, and both turn as tape does: the thinner the faster.
-- The first half of an album is on side A and the rest on B, and it is turned over between them.
local turn = { 0, 0 }
local side, title, last -- What is on the side that is up
local flip -- How far it is turned over, from 0 to 1
local middle, wide = 0, 1 -- What it turns about, and how wide it is seen
local SECONDS = 0.75

local function X(x) return middle + (x - middle) * wide end

local function box(x, y, w, h, color, radius) rect(X(x), y, w * wide, h, color, (radius or 0) * wide) end

local function disc(x, y, r, color)
	if wide > 0.99 then return circle(x, y, r, color) end
	local cx, rx = X(x), r * wide
	for i = 0, 11 do
		local a, b = -1.5708 + i * 0.2618, -1.5708 + (i + 1) * 0.2618
		local top, bottom, one, two = y + math.sin(a) * r, y + math.sin(b) * r, math.cos(a) * rx, math.cos(b) * rx
		quad(cx - one, top, cx + one, top, cx + two, bottom, cx - two, bottom, color)
	end
end

local function reel(x, y, hub, tape, angle)
	disc(x, y, tape, "#3a2a22")
	if wide > 0.99 then for ring = 1, 3 do arc(x, y, hub + (tape - hub) * ring / 4, 0, 6.3, 1, "#ffffff10") end end
	disc(x, y, hub, "#f2ead9")
	disc(x, y, hub * 0.62, "#1b1a22")
	for tooth = 0, 5 do
		local a = angle + tooth * 1.0472
		line(X(x + math.cos(a) * hub * 0.95), y + math.sin(a) * hub * 0.95, X(x + math.cos(a) * hub * 0.42), y + math.sin(a) * hub * 0.42, hub * 0.2 * math.max(0.3, wide), "#f2ead9")
	end
end

function draw(v)
	-- A phone's player has its own things where the tape would be.
	if v.place == "bar" or v.place == "player" then return end
	local h = math.min(v.height * 0.98, v.width / 1.62)
	local w = h * 1.58
	local x, y = (v.width - w) / 2, (v.height - h) / 2
	local at = v.duration > 0 and math.min(1, v.position / v.duration) or 0

	local now = v.track and v.track.side or side or "A"
	if side == nil or v.app and v.app.still then side, flip = now, nil end
	if now ~= side and flip == nil then flip = 0 end
	if flip ~= nil then
		flip = flip + v.dt / SECONDS
		animate(60)
		-- Halfway round the other side comes up.
		if flip >= 0.5 then side = now end
		if flip >= 1 then flip = nil end
	end
	local isBefore = flip ~= nil and flip < 0.5
	if not isBefore then title, last = v.title, at end
	at = last or at
	local eased = flip ~= nil and flip * flip * (3 - 2 * flip) or 0
	middle, wide = v.width / 2, math.max(0.02, math.abs(math.cos(eased * math.pi)))

	-- Its edge, which is beside the one side and then beside the other.
	local edge = h * 0.15 * math.sin(eased * math.pi)
	if edge > 1 then
		middle = middle + (math.cos(eased * math.pi) > 0 and -edge or edge) / 2
		local from = math.cos(eased * math.pi) > 0 and middle + w * wide / 2 or middle - w * wide / 2 - edge
		rect(from, y + h * 0.03, edge, h * 0.94, "#1f1e27")
		rect(from, y + h * 0.46, edge, h * 0.08, "#3b3a46")
	end
	box(x, y, w, h, "#e9dfc9", h * 0.07)
	box(x + h * 0.02, y + h * 0.02, w - h * 0.04, h - h * 0.04, "#2b2a33", h * 0.06)
	box(x + w * 0.07, y + h * 0.08, w * 0.86, h * 0.66, "#fbf3e2", h * 0.03)
	for i, color in ipairs({ "#17b2a6", "#ffd166", "#e4572e" }) do box(x + w * 0.07, y + h * (0.6 + (i - 1) * 0.046), w * 0.86, h * 0.046, color) end
	box(x + w * 0.11, y + h * 0.235, w * 0.78, math.max(1, h * 0.006), "#2b2a3340")
	-- Written on the label, as large as the tape is. What is seen from the side can't be read.
	box(x + w * 0.11, y + h * 0.125, h * 0.095, h * 0.095, side == "B" and "#17b2a6" or "#e4572e", h * 0.02)
	if wide > 0.8 then
		local ink = math.min(1, (wide - 0.8) / 0.15)
		write(side, X(x + w * 0.11 + h * 0.0475), y + h * 0.117, h * 0.11, fade("#fbf3e2", ink), "center", "bold")
		write(title == "" and "Nothing yet" or title, X(x + w * 0.2), y + h * 0.1, h * 0.135, fade("#2b2a33", ink), "left", "bold", w * 0.68 * wide)
	end
	box(x + w * 0.2, y + h * 0.3, w * 0.6, h * 0.27, "#1b1a22", h * 0.135)
	local hub, most = h * 0.095, h * 0.21
	local one, two = hub + (most - hub) * math.sqrt(1 - at), hub + (most - hub) * math.sqrt(at)
	-- It is out of the player while it is turned over.
	local speed = v.playing and flip == nil and v.dt * h * 0.34 or 0
	turn[1], turn[2] = turn[1] + speed / one, turn[2] + speed / two
	local cy = y + h * 0.435
	box(x + w * 0.42, y + h * 0.335, w * 0.16, h * 0.2, "#4b3a30")
	reel(x + w * 0.31, cy, hub, math.min(one, h * 0.13), turn[1])
	reel(x + w * 0.69, cy, hub, math.min(two, h * 0.13), turn[2])
	quad(X(x + w * 0.2), y + h * 0.98, X(x + w * 0.24), y + h * 0.8, X(x + w * 0.76), y + h * 0.8, X(x + w * 0.8), y + h * 0.98, "#3b3a46")
	for _, hole in ipairs({ 0.28, 0.38, 0.62, 0.72 }) do disc(x + w * hole, y + h * 0.9, h * 0.025, "#14131a") end
	-- How loud it is, on the edge where the heads are.
	for i = 1, flip == nil and 16 or 0 do
		local level = v.bands[i * 3]
		rect(x + w * (0.42 + i * 0.0094), y + h * (0.965 - level * 0.13), w * 0.006, h * level * 0.13, "#ffd166")
	end
end
