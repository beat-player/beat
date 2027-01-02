-- Visualizers that came with a skin: what they are handed and draw, and that one which means harm gets nowhere.
require("tests.support.sandbox")
local test = require("lde-test")
local ffi = require("ffi")
local fs = require("fs")
local jit = require("jit")
local path = require("path")
local wonderland = require("wonderland")
local paths = require("beat.paths")
local state = require("beat.app.services.appearance.script_state")

local it = test.it

local function frame()
	local made = state.frame()
	made.width, made.height, made.scale, made.right, made.bottom, made.dt, made.playing = 200, 100, 1, 200, 100, 1 / 60, 1
	made.colors[0], made.colors[1] = 0xff8800ff, 0xffffffff
	return made
end

---@param text string
---@return string # What it printed
---@return string? problem
---@return number count
local function run(text, times)
	local handle, problem = state.new("test.lua", text)
	if handle == nil then return "", problem, 0 end
	local said, made, count = "", frame(), 0
	for _ = 1, times or 1 do
		count = state.draw(handle, made)
		said = said .. state.said(handle)
		if count < 0 then problem = state.problem(handle) break end
	end
	state.free(handle)
	return said, problem, count
end

it("draws shapes where they were asked for, and nothing outside", function()
	local handle = assert(state.new("a.lua", [[
function draw(v)
	rect(10, 20, 30, 40, v.accent, 5)
	rect(-50, 0, 10, 10)
	rect(500, 0, 10, 10)
	triangle(-10, 0, 10, 0, 10, 20, "#0000ff80")
	circle(50, 50, 10, rgb(1, 0, 0))
	line(0, 50, 100, 50, 2, "#00ff00")
end]]))
	local count, shapes = state.draw(handle, frame())
	local first = shapes[0]
	test.equal(first.at[0], 10)
	test.equal(first.at[3], 40)
	test.equal(first.radius, 5)
	test.equal(first.color, 0xff8800ff)
	-- The triangle lost its corner, and what is left has one more.
	test.equal(shapes[1].kind, 1)
	test.equal(shapes[1].color, 0x0000ff80)
	for corner = 0, 3 do test.truthy(shapes[1].at[corner * 2] >= 0) end
	test.equal(shapes[count - 2].color, 0xff0000ff)
	test.equal(shapes[count - 2].radius, 10)
	test.equal(shapes[count - 1].at[1], 49)
	state.free(handle)
end)

it("hears what is played", function()
	local handle = assert(state.new("a.lua", "function draw(v) print(v.title, v.bass > v.treble, v.wave[1], v.wave[512], v.bands[1], v.spectrum[11] > v.spectrum[100], v.beat, v.position) end"))
	local made = frame()
	local ring, power = ffi.new("float[1024]"), ffi.new("double[512]")
	for at = 0, 1023 do ring[at] = at / 1024 end
	power[20] = 100
	made.ring, made.ringMask, made.heard, made.power, made.powerScale, made.position = ring, 1023, 1024 * 5 + 612, power, 0.1, 12
	for band = 0, 9 do made.bands[band] = 0.5 end
	state.track(handle, "A song", "", "")
	test.truthy(state.draw(handle, made) >= 0, state.problem(handle))
	test.equal(state.said(handle), "A song true 0.09765625 0.5966796875 0.5 true 1 12\n")
	state.free(handle)
end)

it("gives a script nothing to leave with", function()
	for _, name in ipairs({
		"io", "os", "ffi", "require", "package", "debug", "jit", "load", "loadstring", "loadfile", "dofile", "module", "getfenv", "setfenv", "newproxy", "collectgarbage",
		"coroutine", "getmetatable", "arg", "beat_env", "beat_frame", "_G._G._G.io", "string.dump", "string.find", "string.gsub", "string.match", "string.gmatch", "('').dump", "('').find", "math.fake", "table.foreach"
	}) do
		local said, problem = run("function draw() print(" .. name .. ") end")
		test.truthy(said == "nil\n" or problem ~= nil, name .. ": " .. said)
	end
	-- Compiled code is taken by nothing.
	local _, problem = state.new("b.lua", string.dump(function() end))
	test.truthy(problem)
end)

it("stops one that goes on forever, however it does", function()
	for _, text in ipairs({
		"while true do end",
		"function draw() while true do end end",
		"function draw() while true do pcall(function() while true do end end) end end",
		"local function again() return again() end function draw() again() end",
		"function draw() pcall(pcall, pcall, function() while true do pcall(error) end end) while true do end end",
		"local t = setmetatable({}, { __index = function(t, k) while true do end end }) function draw() return t.x end",
		"function draw() for i = 1, 1e18 do end end",
		"function draw(v) setmetatable(v, { __newindex = function() while true do end end }) v.bands = nil v.width = nil end",
	}) do
		local started = wonderland.time.now()
		-- It takes three frames in a row, and the last of these is only too slow from its second on.
		local _, problem = run(text, 5)
		test.truthy(problem?.find(problem, "takes too long", 1, true), text .. ": " .. tostring(problem))
		test.truthy(wonderland.time.now() - started < 1, text)
	end
end)

it("goes on with one that was too slow once", function()
	local handle = assert(state.new("slow.lua", "local n = 0 function draw(v) n = n + 1 if n == 2 then while true do end end rect(0, 0, n, 1, v.accent) end"))
	local frame = frame()
	local counts = {}
	for turn = 1, 4 do counts[turn] = (state.draw(handle, frame)) end
	test.deepEqual(counts, { 1, 0, 1, 1 })
	state.free(handle)
end)

it("stops one that takes all the memory, and goes on without it", function()
	for _, text in ipairs({
		"local s = 'x' function draw() while true do s = s .. s .. s .. s end end",
		"local t = {} function draw() while true do t[#t + 1] = { #t, {}, {} } end end",
		"function draw() return string.rep('x', 1e9) end",
		"function draw() local t = {} for i = 1, 1e7 do t[i] = 'abcdefgh' end return table.concat(t, string.rep('x', 65536)) end",
		"function draw() local function deep(n) return 1 + deep(n + 1) end deep(1) end",
		"function draw() return unpack({}, 1, 1e8) end",
		"function draw() return string.format('%99999999d', 1) end",
		"local t = {} for i = 1, 5000 do t[i] = i end function draw() table.sort(t) end",
		"function draw() error({}) end",
		"function draw() error() end",
		"draw = 5",
		"",
		"function draw( end",
	}) do
		local started = wonderland.time.now()
		-- On a slow machine it is over its time before it has all of it, which it has to be three times.
		local _, problem = run(text, 3)
		test.truthy(problem, text)
		test.truthy(wonderland.time.now() - started < 1.5, text)
	end
	local said, problem = run("function draw() print(pcall(string.rep, 'x', 1e9)) print('still here') end")
	test.equal(problem, nil)
	test.truthy(said:find("still here", 1, true))
end)

it("makes nothing of numbers that are none", function()
	local _, problem, count = run([[
function draw(v)
	local nan, inf = 0 / 0, math.huge
	for _, a in ipairs({ nan, inf, -inf, 1e300, -1e300, 0, "x", {}, false }) do
		rect(a, a, a, a) rect(0, 0, a, a, v.accent, a) circle(a, 5, a) line(a, 0, 5, a, a) arc(a, a, a, a, a, a) triangle(a, a, 5, a, a, 5) quad(a, 0, a, 9, 9, a, 3, a) gradient(0, 0, a, a, v.accent, v.text)
		text("x", a, a, a) cover(a, a, a, a) rgb(a, a, a, a) hsv(a, a, a, a) fade(v.accent, a) mix(v.accent, v.text, a)
	end
	for i = 1, 30000 do rect(1, 1, 1, 1) end
end]])
	test.equal(problem, nil)
	test.equal(count, 16384, "there is an end to how much is drawn")
end)

it("keeps nothing of a state that was closed, and takes no more with every frame", function()
	local handle = assert(state.new("a.lua", "function draw(v) for i = 1, #v.bands do rect(i, 0, 1, v.bands[i] * v.height, v.accent) end end"))
	local made = frame()
	local most = 0
	for _ = 1, 30000 do
		state.draw(handle, made)
		most = math.max(most, state.used(handle))
	end
	test.truthy(most < 400000, most)
	state.free(handle)
	for _ = 1, 50 do state.free(assert(state.new("a.lua", "function draw() end"))) end
end)

it("is drawn in the app where the skin says, and beat's own where it fails", function()
	local App = require("beat.app")
	App.uiPlugin = nil
	local folder = paths.file("themes")
	fs.mkdirAll(folder .. "/mine")
	fs.write(folder .. "/mine/one.lua", "function draw(v) rect(0, 0, v.width, 7, '#123456') end")
	fs.write(folder .. "/mine.json", '{ "name": "Mine", "visualizer": "mine/one.lua", "playerBar": { "left": [{ "widget": "visualizer", "width": 50, "script": "mine/two.lua" }] } }')
	App:init({ scan = false })
	App:act({ type = "theme", name = "file:mine" })
	test.equal(App.services.appearance.file?.problem, nil)
	test.equal(App.services.appearance.theme.visualizer, "mine/one.lua")
	local scripts, time = App.services.skinScripts, wonderland.time.now()
	local drawn = {} ---@type number[]
	---@param name string
	local function show(name)
		drawn = {}
		local drawer = scripts:drawer(name, "bar", 96)
		if drawer == nil then return false end
		local canvas = { width = 300, height = 60, store = { left = 0, top = 0, clip = { left = 0, top = 0, right = 300, bottom = 60 }, halfWidth = 150, halfHeight = 30, z = 0, white = 0, batch = {} } }
		function canvas:rect(_, _, width, height) drawn[#drawn + 1] = width * 1000 + height end
		drawer(canvas --[[@as unknown]])
		return true
	end
	test.truthy(show("mine/one.lua"))
	test.equal(drawn[1], 300007)
	test.falsy(show("mine/two.lua"), "one that isn't there")
	scripts:step(time)
	test.equal(App.services.toasts.list[1]?.tone, "error")
	-- Saved again, it is another one.
	require("threading").sleep(1100)
	fs.write(folder .. "/mine/one.lua", "function draw(v) rect(0, 0, 9, 9) end")
	scripts:step(time + 2)
	test.truthy(show("mine/one.lua"))
	test.equal(drawn[1], 9009)
	require("threading").sleep(1100)
	fs.write(folder .. "/mine/one.lua", "function draw(v) nothing() end")
	scripts:step(time + 4)
	show("mine/one.lua")
	test.equal(#drawn, 0)
	test.falsy(show("mine/one.lua"))
	scripts:step(time + 6)
	local said = false
	for _, toast in ipairs(App.services.toasts.list) do said = said or toast.text:find("nothing", 1, true) ~= nil end
	test.truthy(said, "it says what is wrong with it")
	App.services.playback.player:close()
end)

it("draws the pictures of the skin, and parts of them", function()
	local handle = assert(state.new("a.lua", [[
function draw(v)
	picture("girl.png", 1, 2, 30, 40)
	picture("boat.png", 0, 0, 10, 10, 0.5, 3, 0.25, 0, 0.5, 1)
	picture("girl.png", 5, 5, 10)
	picture(nil, 0, 0, 10, 10) picture("gone.png", 0, 0, 0, 10) picture(("x"):rep(200), 0, 0, 9, 9)
	print(v.place)
end]]))
	local made = frame()
	made.place = 8
	local count, shapes = state.draw(handle, made)
	test.equal(count, 3, state.problem(handle))
	test.equal(state.picture(handle, shapes[0].of), "girl.png")
	test.equal(state.picture(handle, shapes[1].of), "boat.png")
	test.equal(shapes[2].of, shapes[0].of)
	test.equal(shapes[1].radius, 3)
	test.equal(shapes[2].at[3], 10)
	test.equal(shapes[1].at[4], 0.25)
	test.equal(shapes[0].at[6], 1)
	test.equal(shapes[1].color, 0xffffff80)
	test.equal(state.picture(handle, 99), "")
	test.equal(state.said(handle), "pause\n")
	state.free(handle)
	-- However many it makes up, there is an end to them.
	local _, problem = run('local at = 0 function draw() for _ = 1, 100 do at = at + 1 picture("p" .. at, 0, 0, 9, 9) end end', 3)
	test.equal(problem, nil)
end)

test.it("a skin says what is over covers, and what of that is wrong", function()
	local files = require("beat.app.services.appearance.files")
	local made = files.parse("a.json", [[{ "pictures": ["sea/boat.png"], "marks": { "playing": "sea/wave.lua", "loading": false, "play": { "file": "sea/shell.png", "size": 48, "at": "center" } } }]])
	test.equal(made.problem, nil)
	test.equal(assert(made.pictures)["boat.png"], "sea/boat.png")
	test.equal(made.marks?.playing?.file, "sea/wave.lua")
	test.equal(made.marks?.loading?.hidden, true)
	test.equal(made.marks?.play?.size, 48)
	local again = files.parse("a.json", '{ "marks": ' .. files.writeMarks(assert(made.marks)) .. " }")
	test.equal(again.problem, nil)
	test.deepEqual(again.marks, made.marks)
	for _, wrong in ipairs({ '"marks": 3', '"marks": { "pause": false }', '"marks": { "play": "../x.png" }', '"marks": { "playing": { "size": 20 } }', '"marks": { "play": { "at": "top" } }', '"pictures": ["../a.png"]' }) do
		test.truthy(files.parse("a.json", "{ " .. wrong .. " }").problem, wrong)
	end
end)

it("writes in any font, and knows how wide that is", function()
	local before = state.measure
	local asked = {}
	state.measure = function(text, size, font) asked[#asked + 1] = text .. "|" .. font return #text * size, size + 1 end
	local handle = assert(state.new("a.lua", [[
function draw(v)
	write("Ünï 夜", 5, 6, 20, "#ff0000", "right", "pop", 90)
	write(12, 0, 0, 10)
	write("", 0, 0, 10) write("x", 0, 0, 0)
	local wide, tall = measure("abc", 10, "pop")
	print(wide, tall)
end]]))
	local count, shapes = state.draw(handle, frame())
	test.equal(count, 2, state.problem(handle))
	local written = state.written(handle)
	test.equal(ffi.string(written + shapes[0].from, shapes[0].length), "Ünï 夜")
	test.equal(ffi.string(written + shapes[1].from, shapes[1].length), "12")
	test.equal(state.picture(handle, shapes[0].of), "pop")
	test.equal(shapes[1].of, -1)
	test.equal(shapes[0].at[3], 2)
	test.equal(shapes[0].at[4], 90)
	test.equal(state.said(handle), "30 11\n")
	test.deepEqual(asked, { "abc|pop" })
	-- What goes wrong in there is not the script's to see.
	state.measure = function() error("no") end
	test.truthy(state.draw(handle, frame()) >= 0)
	for _ = 1, 300 do state.draw(handle, frame()) end
	state.free(handle)
	state.measure = before
	test.equal(select(2, run("function draw() write() end")) ~= nil, true)
end)

it("is told of the mouse, asks for frames, and has the library once it asked", function()
	local handle = assert(state.new("a.lua", [[
function draw(v)
	local x, y, isDown, isInside = mouse()
	local all = library()
	animate(200)
	print(x, y, isDown, isInside, all and #all.albums, v.track and v.track.title, v.left)
end]]))
	local made = frame()
	made.mouseX, made.mouseY, made.mouseInside, made.originX = 3, 4, 1, 50
	state.draw(handle, made)
	test.equal(state.said(handle), "3 4 false true nil nil 50\n")
	test.deepEqual({ state.wants(handle) }, { true, 60, true, false })
	local data = require("beat.app.services.appearance.script_data")
	state.give(handle, "library", data.text({ albums = { { title = "a" }, { title = "b" } } }))
	state.give(handle, "track", data.text({ title = 'So "odd"\n\\ name]]', huge = math.huge, nan = 0 / 0, ["odd key"] = false }))
	state.draw(handle, made)
	test.equal(state.said(handle), '3 4 false true 2 So "odd"\n\\ name]] 50\n')
	state.free(handle)
	test.deepEqual({ (function() local one = assert(state.new("b.lua", "function draw() end")) state.draw(one, frame()) local a, b, c, d = state.wants(one) state.free(one) return a, b, c, d end)() }, { false, nil, false, false })
end)

it("draws any cover, round and see-through", function()
	local handle = assert(state.new("a.lua", "function draw(v) print(cover(0, 0, 50, 50, 0.5, 80, 0, 0, 1, 0.5, 7), cover(0, 0, 10, 10)) end"))
	local count, shapes = state.draw(handle, frame())
	test.equal(count, 1)
	test.equal(shapes[0].of, 7)
	test.equal(shapes[0].radius, 25, "no rounder than round")
	test.equal(shapes[0].at[7], 0.5)
	test.equal(state.said(handle), "true false\n")
	state.free(handle)
end)

test.it("a skin has fonts of several names", function()
	local files = require("beat.app.services.appearance.files")
	local made = files.parse("a.json", [[{ "fonts": { "heading": "pop.ttf", "mono": { "file": "Fira Code" }, "wide": { "file": "a.ttf", "bold": "b.ttf" } }, "coverOpacity": 60, "marks": { "cover": "gloss.png" }, "playerBar": { "left": [{ "widget": "text", "show": "title", "font": "mono" }] } }]])
	test.equal(made.problem, nil)
	test.equal(made.fonts?.heading?.file, "pop.ttf")
	test.equal(made.fonts?.wide?.bold, "b.ttf")
	test.equal(made.coverOpacity, 60)
	test.equal(made.marks?.cover?.file, "gloss.png")
	test.equal(made.playerBar?.left?.[1]?.font, "mono")
	for _, wrong in ipairs({ '"fonts": 3', '"fonts": { "x": 3 }', '"fonts": { "bold": "a.ttf" }', '"fonts": { "x": { "file": "a.ttf", "bold": "../b.ttf" } }', '"coverOpacity": "half"' }) do
		test.truthy(files.parse("a.json", "{ " .. wrong .. " }").problem, wrong)
	end
end)
