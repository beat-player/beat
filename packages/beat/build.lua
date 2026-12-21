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
local beatRelease = os.getenv("BEAT_RELEASE")
local ldeRelease = os.getenv("LDE_RELEASE")
local release = (beatRelease ~= nil and beatRelease ~= "") or (ldeRelease ~= nil and ldeRelease ~= "")

local hash
if not release then
	-- io.popen shells out through cmd.exe on Windows, so the redirect differs.
	local null = jit.os == "Windows" ? "2>nul" : "2>/dev/null"
	local handle = io.popen("git rev-parse --short=7 HEAD " .. null)
	if handle then
		local out = handle:read("*l")
		handle:close()
		if out and out:match("^%x+$") then
			hash = out
		end
	end
end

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
local store = os.getenv("BEAT_STORE")
if store == "" then store = nil end
if store ~= nil and store ~= "play" then
	error("BEAT_STORE is '" .. store .. "': the only store build is 'play'")
end
-- Play signs its copy with its own key, so it and the APK from GitHub are two apps to Android and have an
-- id each: lde.json has GitHub's. An id is permanent once Play has it, so one is never guessed.
local PLAY_PACKAGE = "dev.bycruz.beat"
if store == "play" and os.getenv("LDE_ANDROID_PACKAGE") ~= PLAY_PACKAGE then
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
