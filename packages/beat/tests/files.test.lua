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
	App:flush()
	test.equal(fs.read(settingsFile), before, "the change is queued, not written, while the window closes")

	App:releaseThreads()
	local saved = assert(fs.read(settingsFile))
	test.truthy(saved:find('"sidebarWidth":333', 1, true) ~= nil, "the close wrote the queued settings")
	test.truthy(files.idle(), "nothing was left behind")
end)
