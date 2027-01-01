-- The screen of an old oscilloscope: the sound itself, glowing, with a trail of where it was.
local trail = {}

function draw(v)
	local w, h, px = v.width, v.height, v.scale
	gradient(0, 0, w, h / 2, fade(v.bg, 0), fade(v.accent, 0.05))
	gradient(0, h / 2, w, h / 2, fade(v.accent, 0.05), fade(v.bg, 0))
	local cell = math.max(18 * px, h / 8)
	for x = w / 2 % cell, w, cell do rect(x, 0, px, h, fade(v.accent, 0.07)) end
	for y = h / 2 % cell, h, cell do rect(0, y, w, px, fade(v.accent, 0.07)) end

	-- It starts where the wave goes up through the middle, so that it stands still.
	local start = 1
	for i = 2, 200 do
		if v.wave[i - 1] < 0 and v.wave[i] >= 0 then start = i break end
	end
	local now, points = table.remove(trail, 5) or {}, math.max(1, math.min(150, math.floor(w / (3 * px))))
	for i = 0, points do
		local at = start + math.floor(i / points * 300)
		now[i] = h / 2 - v.wave[at] * h * 0.62
	end
	now.points = points
	table.insert(trail, 1, now)

	for age = #trail, 1, -1 do
		local line_, step = trail[age], w / trail[age].points
		local glow = age == 1 and 1 or 0.22 / age
		for i = 1, line_.points do
			if age == 1 then line((i - 1) * step, line_[i - 1], i * step, line_[i], 7 * px, fade(v.accent, 0.13)) end
			line((i - 1) * step, line_[i - 1], i * step, line_[i], (age == 1 and 2 or 1.5) * px, fade(v.accent, glow))
		end
	end
end
