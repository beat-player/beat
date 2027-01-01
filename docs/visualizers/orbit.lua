-- A ring around the middle that the music pushes out, with sparks that fly off with every beat.
local sparks, turn = {}, 0

function draw(v)
	local w, h, px = v.width, v.height, v.scale
	local cx, cy, r = w / 2, h / 2, math.min(w, h) * (0.27 + v.bass * 0.05)
	turn = turn + v.dt * (0.12 + v.level * 0.5)

	for i = 6, 1, -1 do circle(cx, cy, r * (1 + i * 0.16 + v.beat * 0.12), fade(v.accent, 0.022 + v.bass * 0.015)) end
	local count = 96
	for i = 0, count - 1 do
		-- The same on both sides, so that it closes.
		local half = i < count / 2 and i or count - 1 - i
		local level = v.bands[1 + math.floor(half / (count / 2) * 44)]
		local angle = turn + i / count * math.pi * 2
		local c, s, long = math.cos(angle), math.sin(angle), (4 * px + level * r * 0.75)
		line(cx + c * r, cy + s * r, cx + c * (r + long), cy + s * (r + long), math.max(2, r * 0.035), fade(mix(v.accent, v.text, level * 0.7), 0.35 + level * 0.65))
	end
	arc(cx, cy, r - 6 * px, 0, math.pi * 2, 1.5 * px, fade(v.accent, 0.5))

	if v.beat == 1 then
		for _ = 1, 14 do
			local angle = math.random() * math.pi * 2
			sparks[#sparks + 1] = { x = cx + math.cos(angle) * r, y = cy + math.sin(angle) * r, angle = angle, speed = r * (1 + math.random() * 1.6), life = 1 }
		end
	end
	for i = #sparks, 1, -1 do
		local one = sparks[i]
		one.life = one.life - v.dt * 0.9
		if one.life <= 0 then
			table.remove(sparks, i)
		else
			one.x, one.y = one.x + math.cos(one.angle) * one.speed * v.dt, one.y + math.sin(one.angle) * one.speed * v.dt
			circle(one.x, one.y, (1 + one.life * 2) * px, fade(v.text, one.life * 0.7))
		end
	end
end
