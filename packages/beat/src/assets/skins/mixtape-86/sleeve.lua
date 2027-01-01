-- The stripes of a cassette's sleeve, in the corner.
function draw(v)
	rect(0, 0, v.width, v.height, "#fbf3e2")
	local wide, x = v.height * 0.075, v.width * 0.62
	for i, color in ipairs({ "#17b2a6", "#ffd166", "#f08a24", "#e4572e" }) do
		local from = x + (i - 1) * wide
		quad(from, v.height, from + wide, v.height, from + wide + v.height, 0, from + v.height, 0, color)
	end
end
