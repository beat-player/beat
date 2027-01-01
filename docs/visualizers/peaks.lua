-- Bars from the middle out, with caps that hang in the air and fall.
local caps, falling = {}, {}

function draw(v)
	local w, h, px = v.width, v.height, v.scale
	local gap = math.max(1, math.floor(3 * px))
	local count = math.min(48, math.floor(w / (9 * px)))
	local wide = (w - gap * (count - 1)) / count
	local floor_ = v.place == "player" and h * 0.72 or h
	local most = floor_ * 0.9
	for i = 1, count do
		-- The lowest is in the middle, and it gets higher to both sides.
		local away = math.abs(i - (count + 1) / 2) / (count / 2)
		local level = v.bands[1 + math.floor(away * 40)]
		local cap = caps[i] or 0
		if level >= cap then
			cap, falling[i] = level, 0
		else
			falling[i] = (falling[i] or 0) + v.dt * 1.6
			cap = math.max(0, cap - falling[i] * v.dt)
		end
		caps[i] = cap
		local x, tall = (i - 1) * (wide + gap), level * most
		local color = mix(v.accent, v.text, away * 0.5)
		if tall > 1 then
			gradient(x, floor_ - tall, wide, tall, fade(color, 0.75), fade(color, 0.12))
			-- And its reflection, where there is room under it.
			if floor_ < h then gradient(x, floor_ + 2 * px, wide, math.min(h - floor_, tall * 0.35), fade(color, 0.2), fade(color, 0)) end
		end
		rect(x, floor_ - cap * most - 3 * px, wide, 2 * px, fade(v.text, 0.7))
	end
end
