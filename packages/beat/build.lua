-- Build-time assets. The app icon lives under src/assets, which lde copies into the target before
-- this runs. A compiled app carries no asset directory beside it, so the bytes are written as a
-- Lua string in the package target: `require("beat.app.icon")` works from source and from an
-- `lde compile`d executable alike.
--
-- The version is generated the same way: `require("beat.version")` is "0.1.0" in a release build
-- and "0.1.0-nightly+<short-hash>" in every other build. CI sets BEAT_RELEASE=1 for a release;
-- LDE_RELEASE is still read for local scripts written before the name changed.
local build = require("lde-build")

local BASE_VERSION = "0.1.2"

-- Either flag turns a build into a release. An empty value is not a flag, so a script that sets
-- only one of them still names what it means.
local beatRelease = build:env("BEAT_RELEASE")
local ldeRelease = build:env("LDE_RELEASE")
local release = (beatRelease ~= nil and beatRelease ~= "") or (ldeRelease ~= nil and ldeRelease ~= "")

local commit = not release and build:commit() or nil
local hash = commit and commit:sub(1, 7)

local version
if release then
	version = BASE_VERSION
elseif hash then
	version = BASE_VERSION .. "-nightly+" .. hash
else
	version = BASE_VERSION .. "-dev"
end

build:write("version.lua", string.format("return %q\n", version))

-- BEAT_STORE names the store a build is for, which turns off what the store does not allow (see
-- src/edition.lua). A name nobody handles would be a store build with nothing turned off.
local store = build:env("BEAT_STORE")
if store == "" then store = nil end
if store ~= nil and store ~= "play" then
	error("BEAT_STORE is '" .. store .. "': the only store build is 'play'")
end
-- Play signs its copy with its own key, so it and the APK from GitHub are two apps to Android and have an
-- id each: lde.json has GitHub's. An id is permanent once Play has it, so one is never guessed.
local PLAY_PACKAGE = "dev.bycruz.beat"
if store == "play" and build:env("LDE_ANDROID_PACKAGE") ~= PLAY_PACKAGE then
	error("a Google Play build needs LDE_ANDROID_PACKAGE=" .. PLAY_PACKAGE)
end
build:write("store.lua", store ~= nil and string.format("return %q\n", store) or "return false\n")

local escapes = { [34] = '\\"', [92] = "\\\\", [9] = "\\t", [10] = "\\n", [13] = "\\r" }

--- Escapes the bytes of a binary so they survive as a Lua string literal.
---@param data string
local function toLuaLiteral(data)
	return (data:gsub("[%z\1-\31\\\"]", char -> escapes[char:byte()] or string.format("\\%03d", char:byte())))
end

local icon = build:read("assets/beat-icon-256.png")
build:write("app/icon.lua", "return \"" .. toLuaLiteral(icon) .. "\"\n")

-- The mark on its own, white on nothing, for the sidebar to tint with the theme's accent.
local mark = build:read("assets/beat-mark.png")
build:write("app/mark.lua", "return \"" .. toLuaLiteral(mark) .. "\"\n")

-- The Android media session's Java half (android/build-dex.sh), loaded at run time by
-- `beat.app.services.system.media`: a NativeActivity APK carries no Java code of its own.
local mediaDex = build:read("assets/media.dex")
build:write("app/media_dex.lua", "return \"" .. toLuaLiteral(mediaDex) .. "\"\n")

-- The skins beat comes with, each a folder with a skin.json and what that names. They are in the order they are offered.
local SKINS = {
	{ "mixtape-86", "Mixtape 86", "skin.json", "tape.lua", "reel.lua", "sleeve.lua", "text.ttf", "title.ttf", "OFL-ptsans.txt", "OFL-righteous.txt" },
	{ "stream", "Stream", "skin.json", "page.png", "side.png", "text.ttf", "title.ttf", "OFL.txt" },
	{ "jukebox", "Jukebox", "skin.json", "text.ttf", "title.ttf", "OFL.txt" },
	{ "hive", "Hive", "skin.json", "bee.png", "icons/library.png", "icons/next.png", "icons/pause.png", "icons/play.png", "icons/previous.png", "text.ttf", "title.ttf", "OFL.txt" }
}
-- What is in them is read only when one is put there, so each is a module of its own.
local given = { "return {\n" }
for _, skin in ipairs(SKINS) do
	local held, module = { "return {\n" }, skin[1]:gsub("-", "_")
	local sum = 5381
	for at = 3, #skin do
		local content = build:read("assets/skins/" .. skin[1] .. "/" .. skin[at])
		for byte = 1, #content do sum = (sum * 33 + content:byte(byte)) % 4294967296 end
		held[#held + 1] = string.format("[%q] = { content = \"", skin[at]) .. toLuaLiteral(content) .. "\" },\n"
	end
	held[#held + 1] = "}\n"
	build:write("app/included/" .. module .. ".lua", table.concat(held))
	given[#given + 1] = string.format("{ id = %q, name = %q, version = \"%08x\", files = %q },\n", skin[1], skin[2], sum, "beat.app.included." .. module)
end
given[#given + 1] = "}\n"
build:write("app/included_skins.lua", table.concat(given))

-- What the visualizers of skins run in (src/native/script.c).
local target = build.target
local isWindows = target:find("windows", 1, true) ~= nil or target:find("mingw", 1, true) ~= nil
local isApple = target:find("apple", 1, true) ~= nil or target:find("darwin", 1, true) ~= nil
local library = isWindows and "lscript.dll" or "lscript.so"
-- An error of Lua's goes up through it, which the tables are for.
local args = { "-O2", "-funwind-tables", "-o", library, "native/script.c", isApple and "-dynamiclib" or "-shared" }
if not isWindows then
	args[#args + 1] = "-fPIC"
	args[#args + 1] = "-lm"
end
build:cc(args)
if not build:exists(library) then error("the library for visualizers did not build: " .. library) end
