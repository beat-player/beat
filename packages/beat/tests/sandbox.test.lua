-- The sandbox only protects the developer's real config, data and cache directories when every
-- test file requires it before anything from beat; this fails a new file that forgets.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local path = require("path")
local paths = require("beat.paths")

local here = assert(debug.getinfo(1, "S").source:sub(2):match("^(.*)[/\\]"))
local REQUIRE = 'require("tests.support.sandbox")'

test.it("resolves the config directory inside the sandbox", function()
	local root = assert(os.getenv("BEAT_TEST_SANDBOX"))
	test.equal(paths.directory():sub(1, #root + 1), root .. path.separator)
end)

test.it("has every test file require the sandbox before beat", function()
	local missing = {}
	for relative in fs.scan(here, "**" .. path.separator .. "*.test.lua") do
		local source = assert(fs.read(path.join(here, relative)))
		local sandbox = source:find(REQUIRE, 1, true)
		local beat = source:find('require%("beat[%.")]')
		if sandbox == nil or (beat ~= nil and beat < sandbox) then
			missing[#missing + 1] = relative
		end
	end
	table.sort(missing)
	test.equal(table.concat(missing, ", "), "")
end)
