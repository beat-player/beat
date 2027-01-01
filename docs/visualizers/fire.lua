-- A fire of large pixels that burns where the music is.
local heat, across, down = {}, 0, 0

function draw(v)
	local size = math.max(4, math.floor((v.place == "player" and 12 or 5) * v.scale))
	local w, h = math.ceil(v.width / size), math.min(64, math.ceil(v.height / size))
	w = math.min(w, 200)
	local wide = v.width / w
	if w ~= across or h ~= down then
		heat, across, down = {}, w, h
		for i = 1, w * (h + 1) do heat[i] = 0 end
	end
	for x = 1, w do
		local level = v.bands[1 + math.floor((x - 1) / w * 46)]
		heat[h * w + x] = math.min(1, level * (1.1 + math.random() * 0.5))
	end
	local cool = 1.25 / h
	for y = 1, h do
		for x = 1, w do
			local from = y * w + math.max(1, math.min(w, x + math.random(-1, 1)))
			heat[(y - 1) * w + x] = math.max(0, heat[from] - math.random() * cool)
		end
	end
	for y = 1, h do
		for x = 1, w do
			local value = heat[(y - 1) * w + x]
			if value > 0.06 then
				local color = value < 0.5 and mix(fade(v.accent, 0), v.accent, value * 2) or mix(v.accent, "#fff7d6", (value - 0.5) * 2)
				rect((x - 1) * wide, (y - 1) * size, wide, size, color)
			end
		end
	end
end
