-- Installing, removing and reloading outside plugins: the Plugins page's install field and Remove
-- button reach a service that downloads a bundle with the shared http service, rebuilds the app
-- (the same reload the restart button does), and reports what the bundle became. The download is
-- driven through the http service's curl stand-in, so no network is touched.
local test = require("lde-test")
local fs = require("fs")
local path = require("path")
local paths = require("beat.paths")
local App = require("beat.app")

local configDirectory = os.tmpname() .. "-beat-plugin-install"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local realDirectory = paths.directory
paths.directory = function() return configDirectory end

---@param dir string
local function removeTree(dir)
	if not fs.isdir(dir) then return end
	local iterator = fs.readdir(dir)
	if iterator ~= nil then
		for entry in iterator do
			local full = path.join(dir, entry.name)
			if entry.type == "dir" then
				removeTree(full)
			else
				fs.delete(full)
			end
		end
	end
	fs.rmdir(dir)
end

test.afterEach(function()
	if App.services ~= nil and App.services.playback ~= nil then App.services.playback.player:close() end
	App.layoutPlugin = nil
	removeTree(paths.file("plugins"))
	fs.delete(paths.file("settings.json"))
end)

test.afterAll(function()
	paths.directory = realDirectory
	removeTree(configDirectory)
end)

---@class PluginInstallTest.State
---@field url string
---@field opts { path: string? }
---@field httpStatus number
---@field result { ok: boolean?, status: number?, err: string? }?

---@class PluginInstallTest.Batch
---@field order PluginInstallTest.State[]
---@field content string
local FakeBatch = {}
FakeBatch.__index = FakeBatch

---@param self PluginInstallTest.Batch
---@param url string
---@param opts { path: string? }
---@return number
function FakeBatch:add(url, opts)
	local state = { url = url, opts = opts, httpStatus = 200 }
	self.order[#self.order + 1] = state
	if opts.path ~= nil then fs.write(opts.path, self.content) end
	return #self.order
end

---@param self PluginInstallTest.Batch
---@return number
function FakeBatch:pump() return 0 end

---@param self PluginInstallTest.Batch
function FakeBatch:close() end

---@class PluginInstallTest.Curl
---@field content string
---@field batches PluginInstallTest.Batch[]
---@field batch fun(self: PluginInstallTest.Curl): PluginInstallTest.Batch

---@param content string
---@return PluginInstallTest.Curl
local function fakeCurl(content)
	---@type PluginInstallTest.Curl
	local curl = {
		content = content,
		batches = {},
		---@param self PluginInstallTest.Curl
		batch = function(self)
			---@type PluginInstallTest.Batch
			local batch = setmetatable({ order = {}, content = self.content }, FakeBatch)
			self.batches[#self.batches + 1] = batch
			return batch
		end
	}
	return curl
end

---@param text string
---@return boolean
local function reported(text)
	for _, toast in ipairs(App.services.toasts.list) do
		if toast.text:find(text, 1, true) ~= nil then return true end
	end
	return false
end

---@param file string
---@return beat.PluginStatus?
local function entryAt(file)
	for _, entry in ipairs(App.pluginStates) do
		if entry.file == file then return entry end
	end
	return nil
end

local WINDOW = { width = 1200, height = 720, shouldRedraw = false }

--- The bundle a URL test installs: a plugin table with nothing but a name and a setup.
---@param name string
---@return string
local function bundle(name)
	return table.concat({
		'return {',
		'	name = "' .. name .. '",',
		'	version = "1.0.0",',
		'	setup = function(_handle) end,',
		'}'
	}, "\n")
end

test.it("rejects a URL whose file name is not a .lua file", function()
	App:init({ scan = false })
	local curl = fakeCurl(bundle("ignored"))
	App.services.http.curl = curl

	App:act({ type = "pluginInstall", url = "https://example.test/plugin.zip" })
	App:tick(1, WINDOW)

	test.equal(#curl.batches, 0, "nothing was downloaded")
	test.truthy(reported("must end in a .lua file"), "the refusal was shown as a toast")
	test.falsy(fs.isdir(paths.file("plugins")), "nothing was written to the plugins folder")
end)

test.it("refuses to install over a built-in plugin's name", function()
	App:init({ scan = false })
	local curl = fakeCurl(bundle("core"))
	App.services.http.curl = curl

	App:act({ type = "pluginInstall", url = "https://example.test/core.lua" })
	App:tick(1, WINDOW)

	test.equal(#curl.batches, 0, "the built-in was not replaced")
	test.truthy(reported("built-in plugin core"), "the clash was shown as a toast")
end)

test.it("downloads, installs and loads a bundle from a URL", function()
	App:init({ scan = false })
	local curl = fakeCurl(bundle("where"))
	App.services.http.curl = curl
	local target = path.join(paths.file("plugins"), "where.lua")

	local url = "https://example.test/downloads/where.lua?raw=1"
	App:act({ type = "pluginInstall", url = url })
	test.falsy(fs.isfile(target), "the plugin is not there before the download finishes")

	App:tick(1, WINDOW)
	local batch = assert(curl.batches[1])
	local state = assert(batch.order[1])
	test.equal(state.url, url, "the whole URL, query included, was downloaded")
	test.equal(state.opts.path, target .. ".part", "libcurl writes the part file")
	test.truthy(fs.isfile(target .. ".part"), "the download is in progress")
	test.falsy(fs.isfile(target), "the final name waits for the transfer to finish")

	state.result = { ok = true, status = 200 }
	App:tick(2, WINDOW)

	test.truthy(fs.isfile(target), "the bundle was moved into the plugins folder")
	test.equal(fs.read(target), bundle("where"))
	test.falsy(fs.isfile(target .. ".part"))
	local entry = entryAt(target)
	test.truthy(entry ~= nil, "the app was rebuilt and reads the new bundle")
	if entry == nil then return end
	test.equal(entry.state, "loaded")
	test.equal(entry.name, "where")
	test.truthy(reported("Installed where"), "success was shown as a toast")
end)

test.it("reports a bundle that fails to load after it is installed", function()
	App:init({ scan = false })
	local curl = fakeCurl('error("the bundle exploded")')
	App.services.http.curl = curl
	local target = path.join(paths.file("plugins"), "broken.lua")

	App:act({ type = "pluginInstall", url = "https://example.test/broken.lua" })
	App:tick(1, WINDOW)
	assert(assert(curl.batches[1]).order[1]).result = { ok = true, status = 200 }
	App:tick(2, WINDOW)

	local entry = entryAt(target)
	test.truthy(entry ~= nil, "the failed bundle is listed")
	if entry == nil then return end
	test.equal(entry.state, "failed")
	test.truthy(reported("the bundle exploded"), "the load error was shown as a toast")
end)

test.it("removes a plugin file from the plugins folder and reloads", function()
	local folder = paths.file("plugins")
	fs.mkdirAll(folder)
	local file = path.join(folder, "removable.lua")
	test.truthy(fs.write(file, bundle("removable")))
	App:init({ scan = false })
	test.equal(assert(entryAt(file)).state, "loaded")

	App:act({ type = "pluginRemove", file = "removable.lua" })

	test.falsy(fs.isfile(file), "the Remove message deleted the bundle")
	test.truthy(reported("Removed removable.lua"), "the removal was shown as a toast")
	test.equal(entryAt(file), nil, "the rebuilt app no longer lists the plugin")
end)
