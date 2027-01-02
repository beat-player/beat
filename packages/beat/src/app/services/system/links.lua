-- Opening a URL in whatever browser the desktop uses, or a folder in its file manager. The
-- commands are the same ones the Last.fm authorization page uses; only http(s) is accepted so a
-- message cannot reach a shell otherwise.
local command = require("beat.app.services.system.command")
local fs = require("fs")
local paths = require("beat.paths")
local AndroidApi = require("beat.app.services.system.android_api")

local links = {}

local isAndroid = rawget(_G, "LDE_ANDROID_APP") ~= nil
local isIos = rawget(jit, "ios") == true
local isWeb = jit.arch == "wasm32"

--- Ask Android to show a URL in whatever activity handles it: the browser, or the app that
--- registered the scheme. The activity is the app's, so the intent needs no new task of its own.
---@param url string
local function openAndroid(url)
	local android = AndroidApi.load()
	if android == nil then return false end

	local jni = android.jni
	local activity = android.activity()
	if activity == nil then return false end

	local started = jni.frame(function()
		local intent = jni.new("android/content/Intent", "(Ljava/lang/String;)V",
			jni.string("android.intent.action.VIEW"))
		local uri = jni.callStatic("android/net/Uri", "parse", "(Ljava/lang/String;)Landroid/net/Uri;", jni.string(url))
		if uri == nil then return false end
		jni.call(intent, "android/content/Intent", "setData", "(Landroid/net/Uri;)Landroid/content/Intent;", "object", uri)
		jni.call(activity.clazz, "android/app/Activity", "startActivity", "(Landroid/content/Intent;)V", "void", intent)
		return true
	end)

	return started == true
end

--- Shows the plugins folder in the phone's Files app. It is in the app's private storage, where no
--- file manager reaches it by its path: android/beat/PluginsProvider.java serves it as a document,
--- and Android throws when the build's manifest has no such provider or nothing handles a folder.
local function openAndroidPlugins()
	local android = AndroidApi.load()
	if android == nil then return false end

	local jni = android.jni
	local activity = android.activity()
	if activity == nil then return false end

	local started, err = jni.frame(function()
		local package = jni.tostring(
			jni.call(activity.clazz, "android/content/Context", "getPackageName", "()Ljava/lang/String;", "object")
		)
		local uri = jni.callStatic("android/provider/DocumentsContract", "buildDocumentUri",
			"(Ljava/lang/String;Ljava/lang/String;)Landroid/net/Uri;", jni.string(package .. ".documents"), jni.string("plugins"))
		local intent = jni.new("android/content/Intent", "(Ljava/lang/String;)V",
			jni.string("android.intent.action.VIEW"))
		jni.call(intent, "android/content/Intent", "setDataAndType",
			"(Landroid/net/Uri;Ljava/lang/String;)Landroid/content/Intent;", "object", uri, jni.string("vnd.android.document/directory"))
		jni.call(activity.clazz, "android/app/Activity", "startActivity", "(Landroid/content/Intent;)V", "void", intent)
		return true
	end)
	if err ~= nil then require("beat.log").write("warn", "could not show the plugins folder: " .. tostring(err)) end
	return started == true
end

--- What beat calls of objcapi, an optional dependency that only an iOS build carries.
---@class beat.ObjcApi
---@field available boolean
---@field class fun(name: string): unknown
---@field string fun(text: string): unknown
---@field define fun(name: string, params: string[], returns: string): fun(target: unknown, ...: unknown): unknown
---@field signature fun(params: string[], returns: string): unknown
---@field callOnMain fun(target: unknown, name: string, signature: unknown, ...: unknown)
---@field pool fun(body: fun(): boolean): boolean?, string?

--- Ask iOS to show a URL in whatever app handles it. UIKit only answers on the main thread and beat
--- runs on one of its own, so the call is handed over and whether an app took it is not reported.
---@param url string
local function openIos(url)
	local ok, module = pcall(require, "objcapi")
	if not ok or type(module) ~= "table" then return false end
	local objc = module --[[@as beat.ObjcApi]]
	if not objc.available then return false end

	local asked = objc.pool(function()
		local text = objc.string(url)
		local urlWith = objc.define("URLWithString:", { "object" }, "object")
		local target = text ~= nil and urlWith(objc.class("NSURL"), text) or nil
		if target == nil then return false end
		local app = objc.define("sharedApplication", {}, "object")(objc.class("UIApplication"))
		local options = objc.define("dictionary", {}, "object")(objc.class("NSDictionary"))
		-- The last is a block to call when it is done, which nil leaves out.
		local open = objc.signature({ "object", "object", "object" }, "void")
		objc.callOnMain(app, "openURL:options:completionHandler:", open, target, options, nil)
		return true
	end)
	return asked == true
end

---@param value string
local function quote(value)
	if jit.os == "Windows" then return '"' .. value:gsub('"', '\\"') .. '"' end
	return "'" .. value:gsub("'", "'\\''") .. "'"
end

---@param url string
---@return boolean
function links.open(url)
	if type(url) ~= "string" or not url:match("^https?://") then return false end

	if isWeb then
		require("beat.app.services.system.browser").files().open(url)
		return true
	end
	if isAndroid then return openAndroid(url) end
	if isIos then return openIos(url) end

	local target = quote(url)
	local osName = jit.os or ""

	if osName == "Windows" then
		return command.run('start "" ' .. target) ~= nil
	elseif osName == "OSX" then
		return os.execute("open " .. target .. " >/dev/null 2>&1 &") == 0
	end

	return os.execute(
		"(xdg-open " .. target .. " >/dev/null 2>&1 || gio open " .. target .. " >/dev/null 2>&1 || sensible-browser " .. target .. " >/dev/null 2>&1) &"
	) == 0
end

--- Opens a directory in the desktop's file manager. Only a path is accepted, never an arbitrary
--- command, and it must point at a directory so a typo cannot launch something else.
---@param dir string
---@return boolean
function links.openFolder(dir)
	-- An iOS app cannot run another program, and no app opens a folder it is handed. A page's folders
	-- are only its own.
	if isIos or isWeb or type(dir) ~= "string" or not fs.isdir(dir) then return false end
	-- Of the app's own folders Android is only shown the plugins.
	if isAndroid then return dir == paths.file("plugins") and openAndroidPlugins() end

	local target = quote(dir)
	local osName = jit.os or ""

	if osName == "Windows" then
		return command.run("explorer " .. target) ~= nil
	elseif osName == "OSX" then
		return os.execute("open " .. target .. " >/dev/null 2>&1 &") == 0
	end

	return os.execute("(xdg-open " .. target .. " >/dev/null 2>&1 || gio open " .. target .. " >/dev/null 2>&1) &") == 0
end

return links
