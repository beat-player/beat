-- The settings page is built again on every frame it scrolls, and nothing on it changes between
-- those frames: the page is kept and reused until something it shows moves, and a change to one
-- of its settings is on the next frame.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local element = require("wonderland.element")
local paths = require("beat.paths")
local App = require("beat.app")
local settingsPage = require("beat.app.pages.settings")

local configDirectory = os.tmpname() .. "-beat-settings-page"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local realDirectory = paths.directory
paths.directory = || -> configDirectory

test.afterAll(function()
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
	paths.directory = realDirectory
	fs.rmdir(configDirectory)
end)

--- Whether a text with this value is somewhere under `root`, walked with a stack.
---@param root wonderland.Element
---@param value string
---@return boolean
local function hasText(root, value)
	local stack, top = { root }, 1
	while top > 0 do
		local node = stack[top]
		top = top - 1
		if element.textOf(node) == value then return true end
		local child = node.childFirst
		while child ~= 0 do
			top = top + 1
			stack[top] = element.at(child)
			child = element.at(child).nextSibling
		end
	end
	return false
end

test.it("a frame with nothing new reuses the page, and a changed setting shows on the next", function()
	App:init({ scan = false })
	App.navigator.page = App.navigator:pageFor({ kind = "settings", section = "audio" })
	local window = { width = 1080, height = 2400 } --[[@as wonderland.RenderWindow & beat.WindowCalls]]
	local values = App.services.settings.values
	values.volume, values.isMuted = 0.5, false

	-- Two frames to settle: the first measures what it can and the second uses it.
	for _ = 1, 2 do
		element.beginFrame()
		settingsPage.view(App, App.navigator.page, window)
	end

	-- The page that was built is a few hundred elements and their props; reusing it is a copy.
	element.beginFrame()
	collectgarbage()
	-- A trace compiled meanwhile is kept on the same heap and would be counted as garbage.
	local compiling = jit.status()
	jit.off()
	collectgarbage("stop")
	local before = collectgarbage("count")
	local root = settingsPage.view(App, App.navigator.page, window)
	local allocated = collectgarbage("count") - before
	collectgarbage("restart")
	if compiling then jit.on() end
	test.truthy(allocated < 3, "a frame with nothing new allocated " .. allocated .. " KiB")
	test.truthy(hasText(root, "50%"), "the reused page still shows the volume")

	values.volume = 0.37
	element.beginFrame()
	root = settingsPage.view(App, App.navigator.page, window)
	test.truthy(hasText(root, "37%"), "the changed volume is on the next frame")
	test.falsy(hasText(root, "50%"), "and the old one is gone")
end)
