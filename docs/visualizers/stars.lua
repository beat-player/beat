-- Flying through the stars, faster the louder it is.
local stars = {}
for i = 1, 260 do stars[i] = { x = math.random() * 2 - 1, y = math.random() * 2 - 1, z = math.random() } end
local speed = 0.1

function draw(v)
	local w, h, px = v.width, v.height, v.scale
	local cx, cy, size = w / 2, h / 2, math.max(w, h) * 0.5
	speed = speed + ((0.05 + v.bass * 0.55 + v.beat * 0.5) - speed) * math.min(1, v.dt * 5)
	for i = 1, 5 do circle(cx, cy, math.min(w, h) * (0.16 * i + v.bass * 0.08), fade(v.accent, 0.018)) end
	for i = 1, #stars do
		local star = stars[i]
		local before = star.z
		star.z = before - speed * v.dt
		if star.z <= 0.03 then
			star.x, star.y, star.z = math.random() * 2 - 1, math.random() * 2 - 1, 1
			before = 1
		end
		local x, y = cx + star.x / star.z * size * 0.35, cy + star.y / star.z * size * 0.35
		local back = math.min(1, before + speed * 0.035)
		local near = 1 - star.z
		line(cx + star.x / back * size * 0.35, cy + star.y / back * size * 0.35, x, y, (0.6 + near * 2.4) * px, fade(i % 5 == 0 and v.accent or v.text, near * 0.9))
	end
end
