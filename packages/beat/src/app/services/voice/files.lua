-- What the plugin needs besides itself: the library which runs the models, and the models. They are downloaded once, and
-- every byte is checked, as one of them is a program.
local fs = require("fs")
local path = require("path")
local paths = require("beat.paths")
local platform = require("beat.platform")

local files = {}

-- Names with a fixed version: what is behind them does not change.
local RUNTIME = "https://registry.npmjs.org/sherpa-onnx-%s/-/sherpa-onnx-%s-1.13.8.tgz"
local BROWSER = "https://cdn.jsdelivr.net/npm/sherpa-onnx@1.13.8/"
-- What the models are and how they were made is written there.
local MODELS = "https://huggingface.co/beat-player/beat-voice-models/resolve/1a3515fd56eaa03313197379697282167996260a/"
local ANDROID = "https://pub.dev/api/archives/sherpa_onnx_android_%s-1.13.8.tar.gz"

---@class beat.voice.Download
---@field url string
---@field sha256 string
---@field size number
---@field file string # Where it goes
---@field unpack table<string, string>? # Which files of the archive are needed, and where they go

---@param url string
---@param size number
---@param sum string
---@param file string
---@return beat.voice.Download
local function one(url, size, sum, file) return { url = url, size = size, sha256 = sum, file = file } end

--- The library is in an archive, which is a third of its size.
---@param url string
---@param size number
---@param sum string
---@param from string # The folder in the archive
---@param names string[]
---@return beat.voice.Download[]
local function packed(url, size, sum, from, names)
	local unpack = {} ---@type table<string, string>
	for _, name in ipairs(names) do unpack[from .. name] = "runtime/" .. name end
	return { { url = url, size = size, sha256 = sum, file = "runtime/engine.tar.gz", unpack = unpack } }
end

local LINUX, MAC = { "libonnxruntime.so", "libsherpa-onnx-c-api.so" }, { "libonnxruntime.dylib", "libsherpa-onnx-c-api.dylib" }

---@param arch string
---@param folder string
---@param size number
---@param sum string
---@return beat.voice.Download[]
local function android(arch, folder, size, sum)
	return packed(ANDROID:format(arch), size, sum, "android/src/main/jniLibs/" .. folder .. "/", LINUX)
end

---@param name string
---@param size number
---@param sum string
---@param names string[]
---@return beat.voice.Download[]
local function desktop(name, size, sum, names) return packed(RUNTIME:format(name, name), size, sum, "package/", names) end

local isAndroid = os.getenv("ANDROID_ROOT") ~= nil

---@type table<string, beat.voice.Download[]?>
local RUNTIMES = isAndroid and {
	["Linux-arm64"] = android("arm64", "arm64-v8a", 10474637, "29db5572735afb1bc29f0f95ab160f7fb38b4b3f926f48e9113457fd740264f4"),
	["Linux-x64"] = android("x86_64", "x86_64", 11442128, "d20c06c0edc92286609f256d04c295cad510bbb270068c0c79877f4a10f00581")
} or {
	["Linux-x64"] = desktop("linux-x64", 11089653, "13291bcd825da5858ca27a35443e9a2c229a40616c0910086de2db12c5c9312c", LINUX),
	["Linux-arm64"] = desktop("linux-arm64", 13910679, "e1671ad6e94e51947229a5736d06022780f3fba967da8d917173cd9765902ee8", LINUX),
	["OSX-arm64"] = desktop("darwin-arm64", 10047754, "e1abc1d9676478996574de922e55714d80b4500b860bc4e7349aa01cd0ea4929", MAC),
	["OSX-x64"] = desktop("darwin-x64", 11191481, "3e583d3423160cb8a0f9316008e293ad9a6b66c63e1966ad399a88300390fbaa", MAC),
	["Windows-x64"] = desktop("win-x64", 8894875, "fe522f02a5c113c2567a43982107ef41ae517f9a431931e90731e7e4d4341073", { "onnxruntime.dll", "sherpa-onnx-c-api.dll" }),
	["Other-wasm32"] = {
		one(BROWSER .. "sherpa-onnx-wasm-nodejs.js", 102175, "2c34f48ed8906a63cbdc24496b539e655f9383b3c49b3bda70b461d7157f2106", "engine/sherpa-onnx-wasm-nodejs.js"),
		one(BROWSER .. "sherpa-onnx-wasm-nodejs.wasm", 15133706, "a802c2e20151126789e24792b76cfc3ab9d9bda60bcd5c6a514f06eb35131a1a", "engine/sherpa-onnx-wasm-nodejs.wasm"),
		one(BROWSER .. "sherpa-onnx-asr.js", 53867, "d51ae8e8b756ee5e53423ffada0c9702973f154f561aca7984fe0b12f4060178", "engine/sherpa-onnx-asr.js"),
		one(BROWSER .. "sherpa-onnx-kws.js", 9925, "03b44e372795fd907e84eecd29419e1d052dc6704ac06935c9bf9fe19b3e3434", "engine/sherpa-onnx-kws.js"),
		one(BROWSER .. "sherpa-onnx-tts.js", 33227, "b9cb4782010b22d64be31298a3e407170d2b8f5def471ea6011c42a921577e8f", "engine/sherpa-onnx-tts.js")
	}
}

--- What is in the archive of the models, and where it goes: under the same names.
---@type table<string, string>
local CONTENTS = {}
for name in ([[
	speech/encoder.onnx speech/decoder.onnx speech/joiner.onnx speech/tokens.txt
	speak/model.onnx speak/voices.bin speak/tokens.txt
	speak/espeak-ng-data/phontab speak/espeak-ng-data/phonindex speak/espeak-ng-data/phondata speak/espeak-ng-data/intonations
	speak/espeak-ng-data/en_dict speak/espeak-ng-data/lang/gmw/en speak/espeak-ng-data/lang/gmw/en-US
]]):gmatch("%S+") do CONTENTS[name] = name end

---@type beat.voice.Download[]
files.models = { { url = MODELS .. "models-2.tar.gz", size = 16185135, sha256 = "50ec96167da99448653c8f6eb1238d9ac24e8ff38c6dedef117b7a90d131c503", file = "models.tar.gz", unpack = CONTENTS } }

---@return string
function files.directory() return path.join(paths.directory(), "voice") end

---@return beat.voice.Download[]?
local function runtime() return RUNTIMES[jit.os .. "-" .. jit.arch] end

--- Why the plugin cannot work here, or nil if it can.
---@return string?
function files.problem()
	-- iOS only runs code which came with the app.
	if platform.ios then return "Voice control does not work on iPhones and iPads" end
	if runtime() == nil then return "Voice control does not work on this kind of device yet" end
	return nil
end

--- Says that one of the downloads is there and right. Another version of it has another name.
---@param directory string
---@param download beat.voice.Download
---@return string
local function marker(directory, download)
	return path.join(directory, "done", (download.file:gsub("/", "-")) .. "-" .. download.sha256:sub(1, 8))
end

--- What is not there yet.
---@return beat.voice.Download[]
function files.downloads()
	local list = {} ---@type beat.voice.Download[]
	local directory = files.directory()
	for _, group in ipairs({ runtime() or {}, files.models }) do
		for _, download in ipairs(group) do
			if not fs.isfile(marker(directory, download)) then list[#list + 1] = download end
		end
	end
	return list
end

---@return boolean
function files.areThere() return files.problem() == nil and #files.downloads() == 0 end

--- Notes that all of it is there.
---@param directory string
---@param downloads beat.voice.Download[]
---@return string? err
function files.note(directory, downloads)
	for _, download in ipairs(downloads) do
		local done = marker(directory, download)
		fs.mkdirAll(path.dirname(done))
		if not fs.write(done, "") then return "Could not write to " .. directory end
	end
	return nil
end

--- Checks what was downloaded. This takes a while, so it is for a thread.
---@param directory string
---@param downloads beat.voice.Download[]
---@return string? err
function files.finish(directory, downloads)
	for _, download in ipairs(downloads) do
		local file = path.join(directory, download.file)
		if require("beat.app.services.voice.sha256").file(file) ~= download.sha256 then
			fs.delete(file)
			return "The download of " .. download.file .. " is damaged. Try it again"
		end
		if download.unpack ~= nil then
			-- All of it at once: each time it is asked for one file, it unpacks everything.
			local entries = require("archive").new(file):_decode() or {}
			for from, to in pairs(download.unpack) do
				local content, into = entries[from]?.content, path.join(directory, to)
				fs.mkdirAll(path.dirname(into))
				if content == nil or not fs.write(into, content) then return "Could not unpack " .. to end
			end
			fs.delete(file)
		end
		local done = marker(directory, download)
		fs.mkdirAll(path.dirname(done))
		if not fs.write(done, "") then return "Could not write to " .. directory end
	end
	-- Earlier versions had a model of its own for the wake word.
	fs.rmdir(path.join(directory, "wake"))
	return nil
end

function files.remove() fs.rmdir(files.directory()) end

return files
