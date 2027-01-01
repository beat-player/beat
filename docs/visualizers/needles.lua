-- Two dials with needles as an amplifier has them: slow to rise, slower to fall, and a light when it is too much.
local left, right = { at = 0, speed = 0 }, { at = 0, speed = 0 }

local function dial(v, x, y, w, h, needle, level, name)
	-- A needle has weight: it is pulled to where it should be and swings past it a little.
	needle.speed = needle.speed + ((level - needle.at) * 130 - needle.speed * 15) * v.dt
	needle.at = math.max(0, math.min(1.05, needle.at + needle.speed * v.dt))
	local px = math.max(1, h / 90)
	rect(x, y, w, h, "#1a120a", 7 * px)
	gradient(x + 3 * px, y + 3 * px, w - 6 * px, h - 6 * px, "#fff0c4", "#e6b866")
	circle(x + w / 2, y + h * 0.45, h * (0.3 + v.level * 0.1), "#ffffff30")
	local cx, cy, r = x + w / 2, y + h * 1.12, h * 0.86
	local from, to = math.pi * 1.5 - 0.72, math.pi * 1.5 + 0.72
	arc(cx, cy, r, from, to - 0.36, 1.5 * px, "#33241a")
	arc(cx, cy, r, to - 0.36, to, 4 * px, "#c2351f")
	for i = 0, 10 do
		local angle, long = from + (to - from) * i / 10, (i % 2 == 0 and 9 or 5) * px
		local c, s = math.cos(angle), math.sin(angle)
		line(cx + c * r, cy + s * r, cx + c * (r + long), cy + s * (r + long), 1.4 * px, i > 7 and "#c2351f" or "#33241a")
	end
	text("VU", x + w / 2 - 5.5 * 1.6 * px, y + h * 0.52, 1.6 * px, "#33241a")
	text(name, x + 9 * px, y + h - 15 * px, px, "#33241a")
	local angle = from + (to - from) * needle.at
	local c, s = math.cos(angle), math.sin(angle)
	line(cx + c * r * 0.2 + 2 * px, cy + s * r * 0.2 + 2 * px, cx + c * r * 1.05 + 2 * px, cy + s * r * 1.05 + 2 * px, 1.6 * px, "#00000030")
	line(cx + c * r * 0.2, cy + s * r * 0.2, cx + c * r * 1.05, cy + s * r * 1.05, 1.6 * px, "#160e08")
	rect(x, y + h - 4 * px, w, 4 * px, "#1a120a", 2 * px)
	circle(x + w - 13 * px, y + 13 * px, 3.5 * px, needle.at > 0.82 and "#ff3b1f" or "#7a3a28")
end

function draw(v)
	local loud, low = 0, 0
	for i = 1, #v.wave, 2 do loud = loud + v.wave[i] * v.wave[i] end
	loud = math.min(1, math.sqrt(loud / 256) * 2.6)
	low = math.min(1, v.bass * 1.15)
	local h = math.min(v.height * 0.86, v.width / 2 * 0.52)
	local w = h * 1.75
	local gap = h * 0.14
	local x, y = v.width / 2 - w - gap / 2, (v.height - h) / 2
	dial(v, x, y, w, h, left, loud, "LEVEL")
	dial(v, x + w + gap, y, w, h, right, low, "BASS")
end
