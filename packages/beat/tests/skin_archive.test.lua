-- A skin with pictures: what its file may say of them, that they are drawn, and that it goes into one file and out of it.
require("tests.support.sandbox")
local test = require("lde-test")
local Canvas = require("wonderland.canvas")
local QuadBatch = require("wonderland.util.quad_batch")
local fs = require("fs")
local path = require("path")
local Archive = require("archive")
local wonderland = require("wonderland")
local picture = require("beat-ui.picture")
local files = require("beat.app.services.appearance.files")
local skinArchive = require("beat.app.services.appearance.skin_archive")

local root = os.tmpname() .. "-beat-skins"
os.remove(root)
local folder, other, out = root .. "/themes", root .. "/other", root .. "/out"
for _, made in ipairs({ folder .. "/pictures", folder .. "/glossy", other, out }) do fs.mkdirAll(made) end
test.afterAll(function() fs.rmdir(root) end)

---@param contents table<string, string>
---@return string
local function zipped(contents)
	local file = root .. "/made.zip"
	fs.delete(file)
	assert(Archive.new(contents):save(file))
	return file
end

test.it("reads what a skin draws with, and writes it as it was read", function()
	local made = files.parse("a.json", [[{ "images": {
		"buttons": { "file": "pictures/a.png", "pressed": "pictures/b.png", "slice": [1, 2, 3, 4], "scale": 2, "pixels": true },
		"sidebar": "b.png", "cards": { "file": "c.png", "slice": 5 }
	} }]])
	test.equal(made.problem, nil)
	local again = files.parse("a.json", '{ "images": ' .. files.writeImages(assert(made.images)) .. " }")
	test.equal(again.problem, nil)
	test.equal(again.images?.buttons?.pressed, "pictures/b.png")
	test.equal(again.images?.buttons?.slice?.[4], 4)
	test.equal(again.images?.buttons?.pixels, true)
	test.equal(again.images?.cards?.slice?.[3], 5)
	test.equal(files.parse("a.json", '{ "images": { "window": "a.png" } }').problem, 'Nothing called "window" can have an image')
	test.truthy(files.parse("a.json", '{ "images": { "bar": "../../secret.png" } }').problem)
	test.truthy(files.parse("a.json", '{ "images": { "bar": "/etc/a.png" } }').problem)
	test.equal(files.parse("a.json", '{ "images": { "bar": "../a.png" } }').images?.bar, nil)
end)

test.it("goes into one file with all it draws with, and comes out the same somewhere else", function()
	fs.write(folder .. "/pictures/button.png", "one")
	fs.write(folder .. "/button.png", "two")
	fs.write(folder .. "/glossy/play.png", "three")
	fs.write(folder .. "/pictures/unused.png", "four")
	-- What is called the same as the thing it is said of is not to be mixed up with it.
	fs.write(folder .. "/mine.json", [[{
	"name": "Mine é",
	"icons": "glossy",
	"note": "kept as it is",
	"images": { "buttons": { "file": "pictures/button.png", "pressed": "button.png" }, "bar": "gone.png" },
	"playerBar": { "left": [{ "widget": "picture", "file": "pictures\/button.png" }] }
}]])
	local target = assert(skinArchive.pack(folder, "mine.json", out, "Mine / é"))
	test.equal(target, path.join(out, "Mine.zip"))
	test.equal(skinArchive.pack(folder, "mine.json", out, "Mine"), path.join(out, "Mine 2.zip"), "nothing is written over")

	local entries = assert(Archive.new(assert(fs.read(target))):_decode())
	local count = 0
	for _ in pairs(entries) do count = count + 1 end
	test.equal(count, 4, "the skin and the three it draws with, and nothing else of the folder")

	test.equal(skinArchive.unpack(target, other, "Mine"), "Mine.json")
	local made = files.parse("Mine.json", assert(fs.read(other .. "/Mine.json")))
	test.equal(made.problem, nil)
	test.equal(made.name, "Mine é")
	test.equal(fs.read(other .. "/" .. assert(made.images?.buttons?.file)), "one")
	test.equal(fs.read(other .. "/" .. assert(made.images?.buttons?.pressed)), "two")
	test.equal(fs.read(other .. "/" .. assert(made.playerBar?.left?.[1]?.file)), "one")
	test.equal(fs.read(other .. "/" .. assert(made.icons) .. "/play.png"), "three")
	-- And once more: that one is there.
	test.deepEqual({ skinArchive.unpack(target, other, "Mine") }, { "Mine.json", nil, true })
	test.deepEqual({ skinArchive.unpack(target, other, "Download (1)") }, { "Mine.json", nil, true }, "whatever its file is called")
	test.falsy(fs.exists(other .. "/Mine-2.json"))
	local back = assert(skinArchive.pack(other, "Mine.json", out, "Back"))
	test.deepEqual({ skinArchive.unpack(back, folder, "Back") }, { "mine.json", nil, true }, "the one it was made of has its pictures elsewhere")
	-- Unless it was worked on, or one of its pictures was.
	fs.write(other .. "/Mine/play.png", "unused")
	fs.write(other .. "/" .. assert(made.icons) .. "/play.png", "mine")
	test.equal(skinArchive.unpack(target, other, "Mine"), "Mine-2.json")
	local second = files.parse("Mine-2.json", assert(fs.read(other .. "/Mine-2.json")))
	test.truthy(assert(second.images?.buttons?.file):match("^Mine%-2/"))
	-- Out of the second it goes as well as out of the first.
	test.truthy(skinArchive.pack(other, "Mine-2.json", out, "Again"))
end)

test.it("takes one that someone zipped themselves, with the folder around it", function()
	local file = zipped({ ["Cool/skin.json"] = '{ "name": "Cool", "images": { "bar": "img/bar.png" } }', ["Cool/img/bar.png"] = "bar", ["Cool/readme.txt"] = "hello" })
	test.equal(skinArchive.unpack(file, other, "Cool"), "Cool.json")
	test.equal(files.parse("Cool.json", assert(fs.read(other .. "/Cool.json"))).images?.bar?.file, "Cool/bar.png")
	test.equal(fs.read(other .. "/Cool/bar.png"), "bar")
	test.falsy(fs.exists(other .. "/Cool/readme.txt"))
end)

test.it("puts nothing anywhere it shouldn't be", function()
	local file = zipped({
		["skin.json"] = '{ "name": "Bad", "icons": "../../up", "picture": "../out.png", "images": { "bar": "run.sh", "cards": "/abs.png" } }',
		["../out.png"] = "x", ["../../up/play.png"] = "x", ["run.sh"] = "x", ["/abs.png"] = "x"
	})
	skinArchive.unpack(file, other, "Bad")
	test.falsy(fs.exists(root .. "/out.png"))
	test.falsy(fs.exists(other .. "/Bad/run.sh"))
	test.falsy(fs.exists(other .. "/Bad"), "none of it is a picture in the file")
	local _, problem = skinArchive.unpack(zipped({ ["a.txt"] = "x" }), other, "None")
	test.equal(problem, "There is no skin.json in that file")
	fs.write(root .. "/cut.zip", (assert(fs.read(file)):sub(1, 60)))
	local cut, reason = skinArchive.unpack(root .. "/cut.zip", other, "Cut")
	test.equal(cut, nil)
	test.truthy(reason)
	fs.write(root .. "/not.zip", "hello")
	test.equal(select(2, skinArchive.unpack(root .. "/not.zip", other, "Not")), "That isn't a skin file")
	-- One that says it comes to more than there is room for is not opened to find out.
	local bytes = assert(fs.read(zipped({ ["skin.json"] = '{ "name": "Huge" }' })))
	local at = assert(bytes:find("PK\1\2", 1, true))
	fs.write(root .. "/huge.zip", bytes:sub(1, at + 23) .. "\255\255\255\127" .. bytes:sub(at + 28))
	test.equal(select(2, skinArchive.unpack(root .. "/huge.zip", other, "Huge")), "That skin is too large")
end)

test.it("cuts a picture in nine and stays inside of the box and the canvas", function()
	---@type { left: number, right: number, top: number, bottom: number, u0: number, u1: number }[]
	local drawn = {}
	local batch = QuadBatch.new(16)
	local request = batch.request
	batch.quadFrom = function()
		drawn[#drawn + 1] = {
			left = (request.left + 1) * 100, right = (request.right + 1) * 100, top = (1 - request.top) * 100, bottom = (1 - request.bottom) * 100,
			u0 = request.uv0 % 65536 / 65535, u1 = request.uv1 % 65536 / 65535
		}
	end
	local canvas = Canvas.new():draw(batch, { left = 0, top = 0, right = 200, bottom = 200 }, 200, 200, 10, 20, 100, 50, 0, 0)
	local look = { texture = 1, uv = { u0 = 0, v0 = 0, u1 = 1, v1 = 1 }, width = 20, height = 20, left = 5, top = 5, right = 5, bottom = 5, scale = 2 } ---@type beat.ui.Picture
	picture.nine(canvas, look, 0, 0, 100, 50)
	test.equal(#drawn, 9)
	local area = 0
	for _, box in ipairs(drawn) do
		area = area + (box.right - box.left) * (box.bottom - box.top)
		test.truthy(box.left >= 9.99 and box.right <= 110.01 and box.top >= 19.99 and box.bottom <= 70.01)
	end
	test.truthy(math.abs(area - 5000) < 0.1, "all of it and none of it twice")
	test.truthy(math.abs(assert(drawn[1]).right - 20) < 0.01, "a corner is as large as it is drawn")
	-- What is filled of a slider is as much of the whole as is played, not a smaller one.
	drawn = {}
	picture.nine(canvas, look, 0, 0, 100, 50, nil, 50)
	local last = 0
	for _, box in ipairs(drawn) do last = math.max(last, box.right) end
	test.truthy(math.abs(last - 60) < 0.01)
	drawn, look.isHollow = {}, true
	picture.nine(canvas, look, 0, 0, 100, 50)
	test.equal(#drawn, 8)
	-- A box with no room for its corners.
	drawn, look.isHollow = {}, false
	picture.nine(canvas, look, 0, 0, 10, 8)
	for _, box in ipairs(drawn) do test.truthy(box.right <= 20.01 and box.bottom <= 28.01) end
end)

test.it("hands a skin of another app to the plugin that knows it", function()
	local ThemeInstall = require("beat.app.services.appearance.theme_install")
	local install = ThemeInstall.new({} --[[@as { app: beat.App, appearance: beat.AppearanceService, http: beat.HttpService, toasts: beat.ToastsService, window: fun(): winit.Window? }]])
	test.falsy(install:isSkinFile("/a/Some Skin.WSZ"))
	local opened ---@type string?
	install.formats.wsz = { open = function(_file, _folder, name) opened = name return {} --[[@as threading.Handle]] end }
	test.truthy(install:isSkinFile("/a/Some Skin.WSZ"))
	test.truthy(install:isSkinFile("/a/skin.zip"))
	test.falsy(install:isSkinFile("/a/song.mp3"))
	test.equal(table.concat(install:extensions(), " "), "zip json wsz")
	install:unpack("https://example.com/Some%20Skin.wsz?raw=1", "/nowhere/Some.wsz")
	test.equal(opened, "Some Skin")
	test.truthy(install.worker)
end)
