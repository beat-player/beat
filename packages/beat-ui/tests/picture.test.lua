-- A picture is as many quads whatever shows of it: a frame in which only a canvas is drawn again keeps which quads are
-- of which picture, so one fewer would draw the ones after it with the wrong one.
local test = require("lde-test")

local Canvas = require("wonderland.canvas")
local QuadBatch = require("wonderland.util.quad_batch")
local picture = require("beat-ui.picture")

---@type beat.ui.Picture
local look = { texture = 7, u0 = 0, v0 = 0, u1 = 1, v1 = 1, width = 12, height = 12, left = 4, top = 4, right = 4, bottom = 4, scale = 1 }

test.it("a picture is the same number of quads whatever is seen of it", function()
	local batch = QuadBatch.new(64)
	batch:setViewport(200, 100)
	local clip = { left = 0, top = 0, right = 100, bottom = 50 }

	---@param width number
	---@param height number
	---@param most number?
	---@param left number?
	local function quads(width, height, most, left)
		batch:reset()
		picture.nine(Canvas.new():draw(batch, clip, 200, 100, left or 0, 0, 100, 50, 0.5, 0), look, 0, 0, width, height, nil, most)
		return batch.quads
	end

	for most = 0, 60 do test.equal(quads(60, 12, most), 9, "filled up to " .. most) end
	test.equal(quads(8, 8), 9, "with no room for a middle")
	test.equal(quads(0, 0), 9)
	test.equal(quads(60, 12, nil, 80), 9, "cut off")
	test.equal(quads(60, 12, nil, 300), 9, "outside of what is seen")
	test.equal(batch.runCount, 1)
end)
