-- The state a skin's visualizer runs in: see `src/native/script.c`, which makes it and keeps it in its place. Where that
-- library can't be loaded there is none, and beat draws its own.
local ffi = require("ffi")
local jit = require("jit")

ffi.cdef([[
	typedef struct beat_script_shape { float at[8]; float radius; uint32_t color; int32_t kind, of, from, length; float part[4]; } beat_script_shape;
	typedef struct beat_script_zone { double x, y, width, height, value; int32_t hasValue; char action[16]; } beat_script_zone;
	typedef struct beat_script_frame {
		double width, height, scale, time, dt, position, duration;
		double left, top, right, bottom;
		int32_t playing, hasCover, place;
		double bands[48];
		const double *power;
		double powerScale;
		const float *ring;
		int32_t ringMask;
		double heard;
		uint32_t colors[8];
		double mouseX, mouseY, originX, originY;
		int32_t mouseDown, mouseInside;
		double scrolled;
		const char *key;
	} beat_script_frame;
	typedef struct beat_script_state beat_script_state;
	beat_script_state *script_new(void *const *api, const char *name, const char *text, size_t length, size_t most);
	void script_free(beat_script_state *state);
	void script_track(beat_script_state *state, const char *title, size_t titleLength, const char *artist, size_t artistLength, const char *album, size_t albumLength);
	int script_draw(beat_script_state *state, const beat_script_frame *frame, double milliseconds);
	const beat_script_shape *script_shapes(const beat_script_state *state);
	const char *script_written(const beat_script_state *state);
	int script_wants(const beat_script_state *state, double *rate);
	int script_sound(const beat_script_state *state, int at, double *volume);
	const double *script_field(const beat_script_state *state);
	const char *script_hint(const beat_script_state *state);
	int script_zones(const beat_script_state *state);
	const beat_script_zone *script_zone_at(const beat_script_state *state, int at);
	int script_enter(const beat_script_state *state);
	int script_tracks(const beat_script_state *state);
	void script_give(beat_script_state *state, const char *name, const char *text, size_t length);
	typedef void (*beat_script_measure)(const char *text, int length, double size, const char *font, double *answer);
	void script_measure(beat_script_measure call);
	const char *script_picture(const beat_script_state *state, int at);
	const char *script_error(const beat_script_state *state);
	const char *script_said(beat_script_state *state);
	size_t script_used(const beat_script_state *state);
]])
-- What the library is told of Lua, in the order of its `script_api`.
local LUA = {
	"luaL_newstate", "lua_getallocf", "lua_setallocf", "lua_close", "luaL_openlibs", "luaJIT_setmode", "lua_sethook", "lua_cpcall", "lua_pcall", "luaL_loadbufferx", "lua_error",
	"lua_gettop", "lua_settop", "lua_pushvalue", "lua_type", "lua_tonumber", "lua_toboolean", "lua_tolstring", "lua_touserdata", "lua_objlen",
	"lua_pushnumber", "lua_pushboolean", "lua_pushlstring", "lua_pushcclosure", "lua_pushlightuserdata", "lua_createtable", "lua_getfield",
	"lua_setfield", "lua_rawgeti", "lua_rawseti", "lua_setfenv"
}

local scriptState = {}

-- How much one can hold, and how long one of its frames can take. A frame that is drawn sixty times a second has
-- sixteen for all of the window; one that takes this long is stopped for good.
local MOST_BYTES = 24 * 1024 * 1024
local MOST_MS = 60

local lib, api ---@type ffi.namespace*?, ffi.cdata*?
local isTried = false

--- How wide words are, which beat's own side sets.
---@type (fun(text: string, size: number, font: string): number, number)?
scriptState.measure = nil

--- Nothing may go wrong in here: what called it is not Lua.
---@param text ffi.cdata*
---@param length number
---@param size number
---@param font ffi.cdata*
---@param into ffi.ptr<number>
local function answer(text, length, size, font, into)
	local measure = scriptState.measure
	if measure == nil then return end
	local ok, width, height = pcall(measure, ffi.string(text, length), size, ffi.string(font))
	if ok then into[0], into[1] = width, height end
end

---@return ffi.namespace*?
local function open()
	if isTried then return lib end
	isTried = true
	local found, loaded = pcall(function() return ffi.load(package.searchpath("beat.lscript", package.cpath) or "beat.lscript") end)
	if not found then
		require("beat.log").write("warn", "skins can't have visualizers of their own: " .. tostring(loaded))
		return nil
	end
	-- In a browser it has found them itself.
	if jit.arch == "wasm32" then
		lib = loaded
		pcall(function() loaded.script_measure(ffi.cast("beat_script_measure", answer)) end)
		return lib
	end
	for _, name in ipairs(LUA) do pcall(ffi.cdef, "void " .. name .. "(void);") end
	local lua = ffi.C
	if not pcall(function() return lua.lua_pcall end) then
		local isPhone, platform = pcall(require, "threading.android")
		if not isPhone then return nil end
		lua = platform.luaLibrary()
	end
	local table_ = ffi.new("void *[?]", #LUA)
	for at, name in ipairs(LUA) do
		local ok, address = pcall(function() return ffi.cast("void *", lua[name]) end)
		if not ok or address == nil then
			require("beat.log").write("warn", "skins can't have visualizers of their own: there is no " .. name)
			return nil
		end
		table_[at - 1] = address
	end
	lib, api = loaded, table_
	-- Where nothing can be called back, as on iOS, a script hears a guess.
	pcall(function() loaded.script_measure(ffi.cast("beat_script_measure", answer)) end)
	return lib
end

---@return beat_script_frame
function scriptState.frame() return ffi.new("beat_script_frame") end

--- Runs a script once, which is when it declares its `draw`.
---@param name string
---@param text string
---@return ffi.cdata*? state
---@return string? problem
function scriptState.new(name, text)
	local library = open()
	if library == nil then return nil, "can't be run here" end
	local handle = library.script_new(api, "=" .. name, text, #text, MOST_BYTES)
	if handle == nil then return nil, "can't be run here" end
	local problem = ffi.string(library.script_error(handle))
	if problem ~= "" then
		library.script_free(handle)
		return nil, problem
	end
	return handle
end

---@param handle ffi.cdata*
function scriptState.free(handle) assert(lib).script_free(handle) end

---@param handle ffi.cdata*
---@param title string
---@param artist string
---@param album string
function scriptState.track(handle, title, artist, album) assert(lib).script_track(handle, title, #title, artist, #artist, album, #album) end

--- What it draws of a frame: how many shapes, and where they are. Less than none is that it is over with it.
---@param handle ffi.cdata*
---@param frame beat_script_frame
---@return number count
---@return ffi.ptr<beat_script_shape> shapes
function scriptState.draw(handle, frame)
	local library = assert(lib)
	return library.script_draw(handle, frame, MOST_MS), library.script_shapes(handle)
end
-- It calls back to measure words, which compiled code can't be in the middle of.
jit.off(scriptState.draw)

--- What it writes, all of it after each other.
---@param handle ffi.cdata*
---@return ffi.cdata*
function scriptState.written(handle) return assert(lib).script_written(handle) end

local rate = ffi.new("double[1]")

--- What it asked for in the frame it drew last.
---@param handle ffi.cdata*
---@return boolean mouse
---@return number? frames # How many a second
---@return boolean library
---@return boolean cursor # It draws one itself
function scriptState.wants(handle)
	local wants = assert(lib).script_wants(handle, rate)
	return wants % 2 == 1, math.floor(wants / 2) % 2 == 1 and rate[0] or nil, math.floor(wants / 4) % 2 == 1, wants >= 8
end

--- A sound it asked for in that frame, by the number of its name.
---@param handle ffi.cdata*
---@param at number # From nought
---@return number? name
---@return number volume
function scriptState.sound(handle, at)
	local name = assert(lib).script_sound(handle, at, rate)
	return name >= 0 and name or nil, rate[0]
end

---@class beat.ScriptField
---@field x number
---@field y number
---@field width number
---@field height number
---@field hint string
---@field size number # Of its text, or 0 for what suits its height

---@class beat.ScriptZone
---@field x number
---@field y number
---@field width number
---@field height number
---@field action string
---@field value number?

--- Where it wants the search field, or nothing where there is none.
---@param handle ffi.cdata*
---@return beat.ScriptField?
function scriptState.field(handle)
	local at = assert(lib).script_field(handle)
	if at == nil then return nil end
	return { x = math.floor(at[0] + 0.5), y = math.floor(at[1] + 0.5), width = math.floor(at[2] + 0.5), height = math.floor(at[3] + 0.5), hint = ffi.string(assert(lib).script_hint(handle)), size = math.max(0, math.min(96, math.floor(at[4] + 0.5))) }
end

--- How many places it said can be pressed in the frame it drew last.
---@param handle ffi.cdata*
---@return number
function scriptState.zones(handle) return assert(lib).script_zones(handle) end

--- One of them, from nought.
---@param handle ffi.cdata*
---@param at number
---@return beat.ScriptZone
function scriptState.zone(handle, at)
	local zone = assert(lib).script_zone_at(handle, at)
	return { x = zone.x, y = zone.y, width = zone.width, height = zone.height, action = ffi.string(zone.action), value = zone.hasValue ~= 0 and zone.value or nil }
end

--- The one the return key is for.
---@param handle ffi.cdata*
---@return beat.ScriptZone?
function scriptState.enter(handle)
	local at = assert(lib).script_enter(handle)
	return at >= 0 and scriptState.zone(handle, at) or nil
end

--- The album whose tracks it asked for last, or nought.
---@param handle ffi.cdata*
---@return number
function scriptState.tracksOf(handle) return assert(lib).script_tracks(handle) end

--- Hands it a table, as the text of one.
---@param handle ffi.cdata*
---@param name string
---@param text string
function scriptState.give(handle, name, text) assert(lib).script_give(handle, name, text, #text) end

--- What a picture it draws is called.
---@param handle ffi.cdata*
---@param at number
---@return string
function scriptState.picture(handle, at) return ffi.string(assert(lib).script_picture(handle, at)) end

---@param handle ffi.cdata*
---@return string
function scriptState.problem(handle) return ffi.string(assert(lib).script_error(handle)) end

--- What it printed since this was last asked.
---@param handle ffi.cdata*
---@return string
function scriptState.said(handle) return ffi.string(assert(lib).script_said(handle)) end

---@param handle ffi.cdata*
---@return number bytes
function scriptState.used(handle) return tonumber(assert(lib).script_used(handle)) --[[@as number]] end

return scriptState
