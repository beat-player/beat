require("tests.support.sandbox")
local test = require("lde-test")
local sha256 = require("beat.app.services.voice.sha256")

test.it("makes the right sum at each length around the end of a block", function()
	local file = os.tmpname()
	---@param content string
	---@return string?
	local function sum(content)
		local out = assert(io.open(file, "wb"))
		out:write(content)
		out:close()
		return sha256.file(file)
	end
	test.equal(sum(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
	test.equal(sum("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
	test.equal(sum(("a"):rep(55)), "9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318")
	test.equal(sum(("a"):rep(64)), "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb")
	os.remove(file)
	test.equal(sha256.file(file), nil)
end)
