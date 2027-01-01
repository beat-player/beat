-- A reel, for the song that plays and for what is still being opened.
function draw(v)
	local m = v.width / 2
	if v.place == "playing" then rect(0, 0, v.width, v.height, "#2b2a33b0", v.width * 0.1) end
	local r, turn = m * (v.place == "playing" and 0.66 or 0.9), v.time * (v.place == "playing" and 2.2 or 5)
	circle(m, m, r, "#fbf3e2")
	circle(m, m, r * 0.64, "#1b1a22")
	for tooth = 0, 5 do
		local a = turn + tooth * 1.0472
		line(m + math.cos(a) * r * 0.95, m + math.sin(a) * r * 0.95, m + math.cos(a) * r * 0.36, m + math.sin(a) * r * 0.36, r * 0.2, "#fbf3e2")
	end
	if v.place == "playing" then circle(m, m, r * 0.16, "#e4572e") end
end
