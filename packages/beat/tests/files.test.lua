-- The file worker the app's writes and deletes go through: one queue, in order, with a write of a
-- file still waiting merged into the next one, and a close that gives what is queued a bounded
-- moment to land.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local path = require("path")
local files = require("beat.files")
local paths = require("beat.paths")
local App = require("beat.app")

local configDirectory = os.tmpname() .. "-beat-files"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local realDirectory = paths.directory
paths.directory = function() return configDirectory end

test.afterEach(function()
	files.hold(false)
	files.drain()
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
end)

test.afterAll(function()
	files.drain()
	paths.directory = realDirectory
	fs.rmdir(configDirectory)
end)

test.it("writes a file once for a run of saves, and keeps a delete between them in its place", function()
	local file = path.join(configDirectory, "run", "doc.json")
	files.hold(true)
	local answered = 0
	files.write(file, "one", function() answered += 1 end)
	files.write(file, "two", function() answered += 1 end)
	test.equal(files.read(file), "two", "a read sees what the queue will leave")
	test.falsy(fs.exists(file), "nothing reached the disk while the worker was held")

	files.drain()
	test.equal(fs.read(file), "two", "the folder was made and the newest bytes written")
	test.equal(answered, 2, "both callers heard the one write")

	files.hold(true)
	files.write(file, "three")
	files.delete(file)
	files.write(file, "four")
	test.equal(files.read(file), "four")
	files.drain()
	test.equal(fs.read(file), "four", "a write after a delete is not merged across it")
	files.delete(file)
	test.falsy(files.exists(file), "a queued delete reads as gone")
	files.drain()
	test.falsy(fs.exists(file))
end)

test.it("writes what the services queued when the app closes", function()
	App:init({ scan = false })
	local settingsFile = paths.file("settings.json")
	files.drain()
	local before = fs.read(settingsFile)

	-- The disk has not got round to anything since: the close is what has to get it there.
	files.hold(true)
	App:act({ type = "sidebarWidth", width = 333 })
	App.serviceCollection:callEach("flush")
	test.equal(fs.read(settingsFile), before, "the change is queued, not written, while the window closes")

	App.serviceCollection:callEach("release")
	local saved = assert(fs.read(settingsFile))
	test.truthy(saved:find('"sidebarWidth":333', 1, true) ~= nil, "the close wrote the queued settings")
	test.truthy(files.idle(), "nothing was left behind")
end)

test.it("lets the worker go after a quiet while, and starts one again for the next job", function()
	local service = require("beat.app.services.files").new()
	local file = path.join(configDirectory, "quiet.json")
	files.write(file, "one")
	files.drain()
	service:step(100)
	service:step(105)
	test.truthy(files.working(), "it is kept between one write and the next")
	files.write(file, "two")
	files.drain()
	service:step(120)
	test.truthy(files.working(), "a job between two ticks starts the wait again")
	service:step(130)
	test.falsy(files.working(), "and let go once nothing has been asked of it for long enough")

	files.write(file, "three")
	files.drain()
	test.equal(fs.read(file), "three")

	files.open(file, "a")
	files.drain()
	service:step(200)
	service:step(300)
	test.truthy(files.working(), "a stream between its pieces keeps the worker that has it")
	files.append(file, "b")
	files.commit(file, file .. ".done", function() end)
	files.drain()
	test.equal(fs.read(file .. ".done"), "ab")
	service:step(301)
	service:step(312)
	test.falsy(files.working())
end)
