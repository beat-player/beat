-- What the device beat runs on says about the screen and the filesystem: a phone draws at its display
-- density and under its system bars, and keeps music in one folder -- Android's shared Music folder, or
-- the app's own Documents folder on iOS, which the Files app shows. On a desktop every answer is the
-- neutral one.
local ffi = require("ffi")
local path = require("path")
local platform = {}
local AndroidApi = require("beat.app.services.system.android_api")

-- The JNI function table, as androidapi lays it out. Beat declares its own so the cast below does
-- not depend on another package having run a cdef first.
ffi.cdef[[ struct beat_jni_env { void **functions; }; ]]

--- Whether this process is an Android app: the APK's bootstrap hands Lua the native activity.
platform.android = rawget(_G, "LDE_ANDROID_APP") ~= nil

--- Whether this is an iPhone or an iPad. `jit.os` is "OSX" there too, so it cannot tell.
platform.ios = rawget(jit, "ios") == true

--- Whether this is a page in a browser. It has one thread, files that are the browser's, and no other programs.
platform.web = jit.arch == "wasm32"

-- Whether there is a folder a person can keep theme files in and open: a phone app's own is not one.
platform.themeFiles = not platform.android and not platform.ios and not platform.web

-- The largest the interface can be scaled: a phone's screen has no room for one that is larger than it
-- was laid out to be.
platform.maxScale = (platform.android or platform.ios) and 1 or 1.5

---@class beat.platform.Screen
---@field density number # Physical pixels per density-independent pixel (1 on a desktop)
---@field top number # Physical pixels the status bar and camera cutout cover at the top
---@field bottom number # Physical pixels the navigation bar or home indicator covers at the bottom

---@type beat.platform.Screen?
local screen

--- What `platform.readKeyboard` last said while a field had the keyboard, and nought without one.
platform.keyboard = 0

local NEUTRAL = { density = 1, top = 0, bottom = 0 }

---@return beat.platform.Screen
local function readAndroidScreen()
	local android = AndroidApi.load()
	if android == nil then return NEUTRAL end
	local jni = android.jni
	local activity = assert(android.activity()).clazz

	local values, err = jni.frame(function()
		local resources = jni.call(activity, "android/content/Context", "getResources", "()Landroid/content/res/Resources;", "object")
		local metrics = jni.call(resources, "android/content/res/Resources", "getDisplayMetrics", "()Landroid/util/DisplayMetrics;", "object")
		local density = jni.floatField(metrics, "android/util/DisplayMetrics", "density")

		---@param name string
		local function dimension(name)
			local id = jni.call(resources, "android/content/res/Resources", "getIdentifier", "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)I", "int", jni.string(name), jni.string("dimen"), jni.string("android"))
			if id == 0 then return 0 end
			return tonumber(jni.call(resources, "android/content/res/Resources", "getDimensionPixelSize", "(I)I", "int", id)) or 0
		end

		return { density = density, top = dimension("status_bar_height"), bottom = dimension("navigation_bar_height") }
	end)

	if values == nil then
		require("beat.log").write("warn", "could not read the screen's density: " .. tostring(err))
		return NEUTRAL
	end
	return values --[[@as beat.platform.Screen]]
end

--- Takes the density and the bars from the window, which is where iOS and macOS say them: they are
--- not known before it exists, and turning the phone, or another screen, changes them. Asked before every view, so it answers
--- from three comparisons when nothing changed.
---@param window { scale: number?, insets: { top: number, bottom: number }? }
---@return boolean changed
function platform.followWindow(window)
	if jit.os ~= "OSX" and not platform.ios and not platform.web then return false end
	local density, insets = window.scale, window.insets or NEUTRAL
	if density == nil then return false end
	local known = screen
	if known ~= nil and known.density == density and known.top == insets.top and known.bottom == insets.bottom then
		return false
	end
	screen = { density = density, top = insets.top, bottom = insets.bottom }
	return true
end

--- The screen's density and the bars drawn over it: read once on Android, and what the window last
--- said on iOS.
---@return beat.platform.Screen
function platform.screen()
	if screen == nil then
		screen = platform.android and readAndroidScreen() or NEUTRAL
	end
	return screen
end

-- JNIEnv slots for the one number that is read out of an object, and `WindowInsets.Type.ime()`.
local GET_FIELD_ID = 94
local GET_INT_FIELD = 100
local INSETS_IME = 8

---@param jni beat.DexJni
---@param object ffi.cdata*
---@param class string
---@param name string
---@return number
local function intOf(jni, object, class, name)
	local env = ffi.cast("struct beat_jni_env*", jni.env())
	local functions = env.functions
	local fieldId = ffi.cast("void*(*)(void*, void*, const char*, const char*)", functions[GET_FIELD_ID])
	local intField = ffi.cast("int32_t(*)(void*, void*, void*)", functions[GET_INT_FIELD])
	return tonumber(intField(env, object, fieldId(env, jni.class(class), name, "I"))) --[[@as number]]
end

--- How much of the window the on-screen keyboard covers now, from the bottom edge up, in pixels.
---@return number
function platform.readKeyboard()
	if not platform.android then return 0 end
	local android = AndroidApi.load()
	if android == nil then return 0 end
	local jni = android.jni
	local activity = assert(android.activity())

	local height = jni.frame(function()
		local window = jni.call(activity.clazz, "android/app/Activity", "getWindow", "()Landroid/view/Window;", "object")
		local decor = jni.call(window, "android/view/Window", "getDecorView", "()Landroid/view/View;", "object")

		if activity.sdkVersion >= 30 then
			local insets = jni.call(decor, "android/view/View", "getRootWindowInsets", "()Landroid/view/WindowInsets;", "object")
			if insets == nil then return 0 end
			local ime = jni.call(insets, "android/view/WindowInsets", "getInsets", "(I)Landroid/graphics/Insets;", "object", INSETS_IME)
			return intOf(jni, ime, "android/graphics/Insets", "bottom")
		end
		-- Before Android 11 it is only known by what it leaves of the window.
		local frame = jni.new("android/graphics/Rect", "()V")
		jni.call(decor, "android/view/View", "getWindowVisibleDisplayFrame", "(Landroid/graphics/Rect;)V", "void", frame)
		local whole = jni.call(decor, "android/view/View", "getHeight", "()I", "int") --[[@as number]]
		local covered = whole - intOf(jni, frame, "android/graphics/Rect", "bottom")
		return covered > whole * 0.15 and covered or 0
	end)
	return height or 0
end

local UI_MODE_NIGHT_MASK, UI_MODE_NIGHT_YES = 0x30, 0x20

--- Whether the phone is set to dark. Nothing where that can't be read.
---@return boolean?
function platform.readNight()
	local android = AndroidApi.load()
	if android == nil then return nil end
	local jni = android.jni
	local activity = assert(android.activity()).clazz
	local mode = jni.frame(function()
		local resources = jni.call(activity, "android/content/Context", "getResources", "()Landroid/content/res/Resources;", "object")
		local configuration = jni.call(resources, "android/content/res/Resources", "getConfiguration", "()Landroid/content/res/Configuration;", "object")
		return intOf(jni, configuration, "android/content/res/Configuration", "uiMode")
	end)
	if mode == nil then return nil end
	return bit.band(mode, UI_MODE_NIGHT_MASK) == UI_MODE_NIGHT_YES
end

--- The music folder a first launch uses without asking, where the platform has one.
---@return string?
function platform.defaultMusicFolder()
	if platform.android then return "/storage/emulated/0/Music" end
	if platform.ios then return path.join(os.getenv("HOME") or "", "Documents") end
	return nil
end

--- Whether tags can be written to the music and files of it deleted: a browser only lets it be read.
---@return boolean
function platform.changesMusic()
	return not platform.web
end

--- What to call a music folder on the screen. An iPhone's is a path nobody can type or visit; it is
--- named the way the Files app names it.
---@param root string
---@return string
function platform.folderName(root)
	if platform.ios and root == platform.defaultMusicFolder() then return "beat, in the Files app" end
	-- A page only learns what the folder is called.
	if platform.web then return (root:gsub("^/files/", "")) end
	return root
end

-- Android 13 and later name audio files their own permission; before that one permission covers all
-- of shared storage.
local AUDIO_PERMISSION_33 = "android.permission.READ_MEDIA_AUDIO"
local AUDIO_PERMISSION_OLD = "android.permission.READ_EXTERNAL_STORAGE"
local PERMISSION_GRANTED = 0

-- JNIEnv slots androidapi has no wrapper for: `requestPermissions` takes a `String[]`.
local NEW_OBJECT_ARRAY = 172
local SET_OBJECT_ARRAY_ELEMENT = 174

---@return string
local function audioPermission()
	local android = AndroidApi.load()
	if android == nil then return AUDIO_PERMISSION_OLD end
	return assert(android.activity()).sdkVersion >= 33 and AUDIO_PERMISSION_33 or AUDIO_PERMISSION_OLD
end

--- Whether the user allowed the app something. Always true where nobody asks.
---@param name string
---@return boolean
local function isAllowed(name)
	local android = AndroidApi.load()
	if android == nil then return true end
	local jni = android.jni
	local activity = assert(android.activity()).clazz
	local granted = jni.frame(
		|| -> jni.call(activity, "android/content/Context", "checkSelfPermission", "(Ljava/lang/String;)I", "int", jni.string(name))
	)
	return granted == PERMISSION_GRANTED
end

--- Whether the app may read the music folder. Always true on a desktop and on iOS. In a browser a folder
--- of an earlier visit has to be given again, by a click at least.
---@param root string?
---@return boolean
function platform.canReadMusic(root)
	if platform.web then return root == nil or require("beat.app.services.system.browser").files().folder(root) == "here" end
	if not platform.android then return true end
	return isAllowed(audioPermission())
end

local RECORD_PERMISSION = "android.permission.RECORD_AUDIO"

--- Whether a plugin may use the microphone. Other systems than Android ask by themselves once it does.
---@return boolean
function platform.canRecord() return not platform.android or isAllowed(RECORD_PERMISSION) end

-- AudioManager.STREAM_MUSIC: what music is played on, rather than the ringtone the hardware keys
-- change by default when nothing is playing.
local STREAM_MUSIC = 3

--- Points the hardware volume keys at the stream beat plays on. Left alone, a phone changes its
--- ringer volume whenever the keys are pressed and nothing is playing, which is most of a music
--- player's life; the activity's choice stays for as long as it is in front, so this is asked for
--- once at launch. Does nothing off Android.
function platform.useMediaVolumeKeys()
	if not platform.android then return end
	local android = AndroidApi.load()
	if android == nil then return end
	local jni = android.jni
	local activity = assert(android.activity()).clazz

	local _, err = jni.frame(
		|| -> jni.call(activity, "android/app/Activity", "setVolumeControlStream", "(I)V", "void", STREAM_MUSIC)
	)
	if err ~= nil then
		require("beat.log").write("warn", "could not point the volume keys at media: " .. tostring(err))
	end
end

-- ActivityInfo.SCREEN_ORIENTATION_FULL_USER: every rotation, under the system's own rule for it.
local SCREEN_ORIENTATION_FULL_USER = 13

--- Says the screen works in any orientation the person holding the phone allows. The APK's
--- manifest asks for the sensor's orientation, which a phone that keeps rotation to the person's
--- choice ignores -- and then it neither turns the app nor offers the rotate button it shows for
--- other apps. Full-user is the request that does both: auto-rotate turns the app, and with
--- rotation locked the button appears. Does nothing off Android.
function platform.followUserRotation()
	if not platform.android then return end
	local android = AndroidApi.load()
	if android == nil then return end
	local jni = android.jni
	local activity = assert(android.activity()).clazz

	local _, err = jni.frame(
		|| -> jni.call(
			activity,
			"android/app/Activity",
			"setRequestedOrientation",
			"(I)V",
			"void",
			SCREEN_ORIENTATION_FULL_USER
		)
	)
	if err ~= nil then
		require("beat.log").write("warn", "could not allow rotation: " .. tostring(err))
	end
end

--- Shows the system's prompt for something. The answer is not reported back to a NativeActivity.
---@param permission string
local function request(permission)
	local android = AndroidApi.load()
	if android == nil then return end
	local jni = android.jni
	local activity = assert(android.activity()).clazz
	local _, err = jni.frame(function()
		local env = ffi.cast("struct beat_jni_env*", jni.env())
		local functions = env.functions
		local newArray = ffi.cast("void*(*)(void*, int32_t, void*, void*)", functions[NEW_OBJECT_ARRAY])
		local setElement = ffi.cast("void(*)(void*, void*, int32_t, void*)", functions[SET_OBJECT_ARRAY_ELEMENT])
		local name = jni.string(permission)
		local names = newArray(env, 1, jni.class("java/lang/String"), nil)
		setElement(env, names, 0, name)
		jni.call(activity, "android/app/Activity", "requestPermissions", "([Ljava/lang/String;I)V", "void", names, 1)
	end)
	if err ~= nil then require("beat.log").write("warn", "could not ask for " .. permission .. ": " .. tostring(err)) end
end

--- Asks to read audio files; `canReadMusic` says what the answer was once the app is resumed.
function platform.requestMusicAccess()
	if platform.android then request(audioPermission()) end
end

--- Asks for the microphone, and `canRecord` has the answer.
function platform.requestRecording()
	if platform.android then request(RECORD_PERMISSION) end
end

return platform
