-- A cassette. One reel empties into the other as the song goes on, and both turn as tape does: the thinner the faster.
local turn = { 0, 0 }

local function reel(x, y, hub, tape, angle)
	circle(x, y, tape, "#3a2a22")
	for ring = 1, 3 do arc(x, y, hub + (tape - hub) * ring / 4, 0, 6.3, 1, "#ffffff10") end
	circle(x, y, hub, "#f2ead9")
	circle(x, y, hub * 0.62, "#1b1a22")
	for tooth = 0, 5 do
		local a = angle + tooth * 1.0472
		line(x + math.cos(a) * hub * 0.95, y + math.sin(a) * hub * 0.95, x + math.cos(a) * hub * 0.42, y + math.sin(a) * hub * 0.42, hub * 0.2, "#f2ead9")
	end
end

function draw(v)
	-- A phone's player has its own things where the tape would be.
	if v.place == "bar" or v.place == "player" then return end
	local h = math.min(v.height * 0.98, v.width / 1.62)
	local w = h * 1.58
	local x, y = (v.width - w) / 2, (v.height - h) / 2
	local at = v.duration > 0 and math.min(1, v.position / v.duration) or 0
	rect(x, y, w, h, "#e9dfc9", h * 0.07)
	rect(x + h * 0.02, y + h * 0.02, w - h * 0.04, h - h * 0.04, "#2b2a33", h * 0.06)
	rect(x + w * 0.07, y + h * 0.08, w * 0.86, h * 0.66, "#fbf3e2", h * 0.03)
	for i, color in ipairs({ "#17b2a6", "#ffd166", "#e4572e" }) do rect(x + w * 0.07, y + h * (0.6 + (i - 1) * 0.046), w * 0.86, h * 0.046, color) end
	rect(x + w * 0.11, y + h * 0.235, w * 0.78, math.max(1, h * 0.006), "#2b2a3340")
	-- Written on the label, as large as the tape is.
	rect(x + w * 0.11, y + h * 0.125, h * 0.095, h * 0.095, "#e4572e", h * 0.02)
	write("A", x + w * 0.11 + h * 0.0475, y + h * 0.117, h * 0.11, "#fbf3e2", "center", "bold")
	write(v.title == "" and "Nothing yet" or v.title, x + w * 0.2, y + h * 0.1, h * 0.135, "#2b2a33", "left", "bold", w * 0.68)
	rect(x + w * 0.2, y + h * 0.3, w * 0.6, h * 0.27, "#1b1a22", h * 0.135)
	local hub, most = h * 0.095, h * 0.21
	local one, two = hub + (most - hub) * math.sqrt(1 - at), hub + (most - hub) * math.sqrt(at)
	local speed = v.playing and v.dt * h * 0.34 or 0
	turn[1], turn[2] = turn[1] + speed / one, turn[2] + speed / two
	local cy = y + h * 0.435
	rect(x + w * 0.42, y + h * 0.335, w * 0.16, h * 0.2, "#4b3a30")
	reel(x + w * 0.31, cy, hub, math.min(one, h * 0.13), turn[1])
	reel(x + w * 0.69, cy, hub, math.min(two, h * 0.13), turn[2])
	quad(x + w * 0.2, y + h * 0.98, x + w * 0.24, y + h * 0.8, x + w * 0.76, y + h * 0.8, x + w * 0.8, y + h * 0.98, "#3b3a46")
	for _, hole in ipairs({ 0.28, 0.38, 0.62, 0.72 }) do circle(x + w * hole, y + h * 0.9, h * 0.025, "#14131a") end
	-- How loud it is, on the edge where the heads are.
	for i = 1, 16 do
		local level = v.bands[i * 3]
		rect(x + w * (0.42 + i * 0.0094), y + h * (0.965 - level * 0.13), w * 0.006, h * level * 0.13, "#ffd166")
	end
end
