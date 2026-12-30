-- Finds the plugin bundles in the config directory's `plugins` folder and runs one.
--
-- A bundle is a single Lua file made with `lde bundle`: it puts every module of the plugin
-- package, and of its dependencies, into `package.preload`, then ends by calling the loader of
-- its entry module and returning the plugin table. Running it is how a plugin is read.
--
-- The bundle must not take over a module beat already has. A bundle carries copies of everything
-- it was built against -- wonderland, json, winit -- and those copies are older or simply
-- different from the ones the running app was compiled with. Before the file runs, the global
-- `package` is replaced with a stand-in whose `preload` refuses such names; only the plugin's own
-- modules reach the real `package.preload`, and only when no plugin has already put a module
-- there. The real table comes back when the file is done, however it ends.
--
-- A bundle may also find its modules lazily, through a metatable it sets on the `preload` it was
-- given -- which replaces the stand-in's own and so never writes them through. The real
-- `package.preload` asks each such file on a miss, in load order, so the first plugin to provide a
-- name still keeps it and the host's modules are never taken; a module found that way is owned
-- and released like one the file wrote.
--
-- How the host's modules are known depends on how beat is running. Under `lde run` they are files
-- on `package.path` and `package.cpath` (target/ holds beat and every dependency), so a name that
-- resolves there is the host's. In an `lde compile` binary they are not on disk at all:
-- `package.preload` finds each of them when it is asked for its name, but does not list them, so
-- going through the table is not enough. Both ways are tried for every name, which covers a source
-- run that also has a few preloaded modules and a compiled binary whose module happened to be
-- loaded already.
local fs = require("fs")
local json = require("json")
local path = require("path")
local paths = require("beat.paths")
local files = require("beat.files")
local Log = require("beat.log")

local PluginFiles = {}

--- Module names the plugin files in this process provided, by the file name that provided them.
--- A clash names its provider, and releasing a file drops the modules it owns.
---@type table<string, string>
local owners = {}

--- The release closures of the plugin files the last run loaded. They are called before the next
--- run so a reinstalled bundle provides its modules afresh instead of clashing with its own old
--- copies; failed files may already have released themselves, and a release is one-shot.
---@type fun()[]
local activeReleases = {}

--- One file in the plugins folder after it was run. `error` is set when the file could not be
--- loaded or raised; otherwise `module` is what it returned, valid or not.
---@class beat.PluginFile
---@field name string # The file name, and what a file that never became a plugin is called
---@field file string
---@field module unknown # The plugin table the file returned, when it could be run
---@field error string?
---@field clashes string[]? # Modules another plugin already provided
---@field release fun()? # Undoes the preload entries the file added
---@field disabled boolean? # Switched off in Settings: this file was not run
---@field duplicate string? # Another file declaring the same plugin name was loaded instead: its file name

-- The host's modules as they stood before any plugin file ran. A plugin loaded later cannot add
-- to these, so a name found here is never the plugin's to provide.
---@type table<string, boolean>
local HOST_PRELOAD = {}
---@type table<string, boolean>
local HOST_LOADED = {}
for name in pairs(package.preload) do HOST_PRELOAD[name] = true end
for name in pairs(package.loaded) do HOST_LOADED[name] = true end

-- The real `package.preload`: while a plugin file runs, the global `package` is its stand-in.
local PRELOAD = package.preload

--- Whether a module template (`target/?.lua`, `target/?/init.lua`, ...) finds this name on disk.
---@param template string
---@param modulePath string
---@return boolean
local function templateFinds(template, modulePath)
	if template:find("?", 1, true) == nil then return false end
	local candidate = template:gsub("%?", || -> modulePath)
	local file = io.open(candidate, "rb")
	if file == nil then return false end
	file:close()
	return true
end

-- What `hostProvides` has answered already. The host's modules are the ones that stood before any
-- plugin file ran, and they never grow, so an answer cannot change from one plugin file to the
-- next; a launch with several bundles otherwise asks the filesystem about every module they carry,
-- once per bundle.
---@type table<string, boolean>
local hostProvided = {}

--- Whether beat, or one of the packages it ships, already provides this module.
---@param name string
---@return boolean
local function hostProvides(name)
	local answered = hostProvided[name]
	if answered ~= nil then return answered end
	answered = false

	-- The first bundle with this name asks before it adds its own, so what is found is the host's.
	if HOST_PRELOAD[name] or HOST_LOADED[name] or PRELOAD[name] ~= nil then
		answered = true
	else
		local modulePath = name:gsub("%.", "/")
		for template in package.path:gmatch("[^;]+") do
			if templateFinds(template, modulePath) then
				answered = true
				break
			end
		end
		if not answered then
			for template in package.cpath:gmatch("[^;]+") do
				if templateFinds(template, modulePath) then
					answered = true
					break
				end
			end
		end
	end

	hostProvided[name] = answered
	return answered
end

-- Whether the host provides a module does not change between launches of the same program, but
-- finding out costs a `io.open` per package template: a bundle carries hundreds of modules, and a
-- launch asked the filesystem about every one of them before the first frame. The answers are
-- kept in the config directory, keyed by a signature of the host's modules and package paths, so
-- a different build probes again rather than trusting what another one found. A bundle's file
-- stamp groups the answers this launch asked while running it; the answer itself is the host's,
-- not the bundle's, so a changed bundle only means its names are asked once more.
local CACHE_VERSION = 1

---@param text string
---@return number
local function hashOf(text)
	local value = 5381
	for at = 1, #text do value = (value * 33 + text:byte(at)) % 16777213 end
	return value
end

--- What the host looked like when the answers were found: its preloaded and loaded modules (by
--- count and an order-free sum of their names) and the paths a source run searches.
---@return string
local function hostSignature()
	local preloadCount, preloadSum = 0, 0
	for name in pairs(HOST_PRELOAD) do
		preloadCount += 1
		preloadSum = (preloadSum + hashOf(name)) % 16777213
	end
	local loadedCount, loadedSum = 0, 0
	for name in pairs(HOST_LOADED) do
		loadedCount += 1
		loadedSum = (loadedSum + hashOf(name)) % 16777213
	end
	return table.concat({
		hashOf(package.path or ""),
		hashOf(package.cpath or ""),
		preloadCount,
		preloadSum,
		loadedCount,
		loadedSum
	}, ":")
end

local function cacheFile()
	return paths.file("plugin_files.json")
end

--- The plugin a file declared the last time it ran: a switched-off file is not run, and an install
--- under another file name still has to find the copy it replaces.
---@class beat.PluginIdentity
---@field name string
---@field version string?

---@class beat.PluginHostCache
---@field host string
---@field bundles table<string, table<string, boolean>>
---@field plugins table<string, beat.PluginIdentity> # By file name

local cacheLoaded = false
local cacheBytes = nil
---@type beat.PluginHostCache?
local cache = nil

---@return beat.PluginHostCache
local function loadCache()
	if cacheLoaded then return assert(cache) end
	cacheLoaded = true
	local host = hostSignature()
	local bytes = files.read(cacheFile())
	cacheBytes = bytes
	local identities = {}
	if bytes ~= nil then
		local ok, decoded = pcall(function() return json.decode(bytes):unpack() end)
		if ok and type(decoded) == "table" and decoded.version == CACHE_VERSION then
			-- Which plugin a file declared does not depend on the host, so it outlives a new build.
			if type(decoded.plugins) == "table" then
				for file, identity in pairs(decoded.plugins) do
					if type(file) == "string" and type(identity) == "table" and type(identity.name) == "string" then
						identities[file] = {
							name = identity.name,
							version = type(identity.version) == "string" and identity.version or nil
						}
					end
				end
			end
			if decoded.host == host and type(decoded.bundles) == "table" then
				cache = { host = host, bundles = decoded.bundles, plugins = identities }
				return cache
			end
		end
	end
	cache = { host = host, bundles = {}, plugins = identities }
	return cache
end

--- What a bundle file is now, as a key the answers can be kept under: its name, size and
--- modification time.
---@param name string # The file name
---@param stat { modifyTime: number, size: number }
---@return string
local function bundleKey(name, stat)
	return name .. ":" .. tostring(stat.modifyTime) .. ":" .. tostring(stat.size)
end

--- Fills in what earlier launches found for this bundle before it runs, so its modules are not
--- looked for on disk again. That a compiled program does not have a module is not taken from
--- there when it does: the answer may be of another build.
---@param key string
local function preseed(key)
	local kept = loadCache().bundles[key]
	if kept == nil then return end
	for name, provided in pairs(kept) do
		if type(name) == "string" and type(provided) == "boolean" and hostProvided[name] == nil then
			if provided or package.preload[name] == nil then hostProvided[name] = provided end
		end
	end
end

--- Keeps what this launch asked while running one bundle.
---@param key string
---@param asked table<string, boolean>
local function remember(key, asked)
	loadCache().bundles[key] = asked
end

--- Writes the answers down, dropping the ones for bundle files that are no longer here.
---@param seen table<string, boolean>
---@param present table<string, boolean> # File names in the plugins folder
local function saveCache(seen, present)
	if not cacheLoaded or cache == nil then return end
	local bundles = {}
	for key, answers in pairs(cache.bundles) do
		if seen[key] then bundles[key] = answers end
	end
	cache.bundles = bundles
	local identities = {}
	for file, identity in pairs(cache.plugins) do
		if present[file] then identities[file] = identity end
	end
	cache.plugins = identities

	local ok, encoded = pcall(
		json.encode,
		{ version = CACHE_VERSION, host = cache.host, bundles = bundles, plugins = identities }
	)
	if not ok or encoded == cacheBytes then return end
	cacheBytes = encoded
	-- Through the file worker: the app is being built while this is written, and a config folder
	-- on a network home must not hold its first frame.
	files.write(cacheFile(), encoded)
end

--- Drops the modules a bundle added to `package.preload` and the ones it already loaded into
--- `package.loaded`, so a later run of the same bundle adds its own copies again and runs its own
--- code. The provided-module owner is forgotten with them.
---@param added table<string, fun(...): unknown>
---@param owner string
local function release(added, owner)
	for name, loader in pairs(added) do
		if package.preload[name] == loader then package.preload[name] = nil end
		if package.loaded[name] ~= nil then package.loaded[name] = nil end
		if owners[name] == owner then owners[name] = nil end
	end
end

--- A plugin file's stand-in `preload`, which the real one asks on a miss once the file set its own
--- metatable on it or wrote to it past the stand-in's.
---@class beat.PluginPreload
---@field owner string # The file name
---@field preload table # The stand-in the file was given
---@field meta table # The stand-in's own metatable
---@field added table<string, fun(...): unknown> # The modules the file provided, by name

---@type beat.PluginPreload[]
local lazySources = {}

--- Names being looked up through the plugin files: a bundle's lookup falls back to the stand-in's,
--- which asks the real preload again.
---@type table<string, boolean>
local resolving = {}

---@param index unknown # A metatable's `__index`
---@param self table
---@param name string
---@return unknown
local function lookUp(index, self, name)
	if type(index) == "function" then return index(self, name) end
	if type(index) == "table" then return index[name] end
	return nil
end

--- The loader the first plugin file that has this module gives, recorded as that file's own.
---@param name string
---@return (fun(...): unknown)?
local function fromPluginFiles(name)
	if hostProvides(name) then return nil end
	for _, source in ipairs(lazySources) do
		local loader = rawget(source.preload, name)
		local meta = getmetatable(source.preload)
		if loader == nil and meta ~= nil and meta ~= source.meta then
			loader = lookUp(meta.__index, source.preload, name)
		end
		if loader ~= nil then
			source.added[name] = loader
			owners[name] = source.owner
			rawset(PRELOAD, name, loader)
			return loader
		end
	end
	return nil
end

local hooked = false

--- Makes the real `package.preload` ask the plugin files for a module neither it nor the lookup
--- it already had (a compiled program's) finds.
local function hookPreload()
	if hooked then return end
	hooked = true
	local meta = getmetatable(PRELOAD)
	if meta == nil then
		meta = {}
		setmetatable(PRELOAD, meta)
	end
	local host = meta.__index
	meta.__index = function(self, name)
		local found = lookUp(host, self, name)
		if found ~= nil or type(name) ~= "string" or resolving[name] or #lazySources == 0 then return found end
		resolving[name] = true
		local ok, loader = pcall(fromPluginFiles, name)
		resolving[name] = nil
		if not ok then error(loader, 0) end
		return loader
	end
end

--- Moves the cpath templates a bundle added behind the host's own, so a C module beat already
--- provides still resolves from beat first. A generated bundle prepends its `.lde-native`
--- directory; the plugin's own libraries are found only when the host has no earlier match.
---@param before string
---@param after string
---@return string?
local function demoteAddedCpath(before, after)
	if before == after or before == "" then return nil end

	local old = {}
	local oldSet = {}
	for entry in before:gmatch("[^;]+") do
		old[#old + 1] = entry
		oldSet[entry] = true
	end

	local added = {}
	-- The bundle generator prepends its templates to the cpath it found, leaving the old ones
	-- as a suffix; keep the host's list and append only what it brought.
	if #after > #before and after:sub(-#before) == before then
		local prefix = after:sub(1, #after - #before)
		for entry in prefix:gmatch("[^;]+") do
			if not oldSet[entry] then
				oldSet[entry] = true
				added[#added + 1] = entry
			end
		end
		if #added == 0 then return before end
		old[#old + 1] = table.concat(added, ";")
		return table.concat(old, ";")
	end

	-- A bundle that rewrote the whole cpath: keep the entries the host had first.
	local kept = {}
	for entry in after:gmatch("[^;]+") do
		if oldSet[entry] then
			kept[#kept + 1] = entry
		else
			added[#added + 1] = entry
		end
	end
	if #added == 0 then return nil end
	for _, entry in ipairs(added) do kept[#kept + 1] = entry end
	return table.concat(kept, ";")
end

--- A LuaJIT bytecode bundle only loads under the LuaJIT that wrote it. The first bytes say so
--- before the loader does, which lets the error name the likely cause instead of only quoting it.
---@param file string
local function isBytecode(file)
	local bytes = fs.read(file)
	return bytes ~= nil and bytes:sub(1, 3) == "\27LJ"
end

--- Runs one bundle with the stand-in package in place.
---@param chunk fun(...): unknown
---@param file string
---@param asked table<string, boolean>? # Where each module's answer is kept for the next launch
---@return unknown module
---@return string? error
---@return string[] clashes # Modules another plugin already provided; the first plugin keeps them
---@return fun()? release # Undoes the preload entries this file added
local function runIsolated(chunk, file, asked)
	local real = package
	local owner = path.basename(file)
	local beforeCpath = real.cpath
	local before = {}
	for name in pairs(real.preload) do before[name] = true end

	local added = {}
	local clashes = {}
	local meta = {
		__index = |_, name| -> real.preload[name],
		__newindex = function(_, name, loader)
			if type(name) ~= "string" or added[name] ~= nil then return end
			-- A bundle's copy of something the app already has is dropped, not reported: every
			-- bundle carries one, and an app built from source and a compiled one disagree about
			-- where the copy came from.
			local provided = hostProvides(name)
			if asked ~= nil then asked[name] = provided end
			if provided then return end
			if before[name] or real.loaded[name] ~= nil then
				-- Another plugin put its module here first. First one wins, and the person is
				-- told which module and which other file provided it rather than one plugin
				-- quietly changing the module another one uses.
				local other = owners[name]
				clashes[#clashes + 1] = name
					.. (other ~= nil and (" (already provided by " .. other .. ")") or " (already provided by another plugin)")
				return
			end
			added[name] = loader
			owners[name] = owner
			real.preload[name] = loader
		end
	}
	local preload = setmetatable({}, meta)
	hookPreload()
	---@type beat.PluginPreload
	local source = { owner = owner, preload = preload, meta = meta, added = added }
	lazySources[#lazySources + 1] = source

	-- Only `preload` is the stand-in; everything else, including the `cpath` write a bundle makes
	-- while extracting its native libraries, reaches the real package.
	local standIn = setmetatable({ preload = preload }, {
		__index = real,
		__newindex = function(_, key, value) real[key] = value end
	})

	local previous = rawget(_G, "package")
	_G.package = standIn
	local ok, result = pcall(chunk)
	_G.package = previous
	local cpath = demoteAddedCpath(beforeCpath, real.cpath)
	if cpath ~= nil then real.cpath = cpath end

	local undone = false
	local function undo()
		if undone then return end
		undone = true
		for at = #lazySources, 1, -1 do
			if lazySources[at] == source then table.remove(lazySources, at) end
		end
		release(added, owner)
	end
	if not ok then
		undo()
		return nil, tostring(result), clashes, nil
	end
	return result, nil, clashes, undo
end

--- Loads and runs one plugin file.
---@param file string
---@param key string? # The file's stamp, under which what it asked is kept
---@return beat.PluginFile
local function runFile(file, key)
	local name = path.basename(file)
	---@type table<string, boolean>?
	local asked
	if key ~= nil then asked = {} end
	local chunk, loadError = loadfile(file)
	if chunk == nil then
		if key ~= nil and asked ~= nil then remember(key, asked) end
		local reason = tostring(loadError)
		if isBytecode(file) or reason:find("bytecode", 1, true) ~= nil then
			reason = reason .. " (the file is LuaJIT bytecode; build the bundle again under the same LuaJIT, or without --bytecode)"
		end
		return { name = name, file = file, error = reason }
	end

	local module, runError, clashes, undo = runIsolated(chunk, file, asked)
	if key ~= nil and asked ~= nil then remember(key, asked) end
	return { name = name, file = file, module = module, error = runError, clashes = clashes, release = undo }
end

--- Releases the modules every plugin file loaded from the plugins folder provided, clearing their
--- `package.preload` and `package.loaded` entries. The app calls this when it is rebuilt, before
--- any bundle runs again, so an upgraded or reinstalled file gets its own modules instead of
--- clashing with the copies its previous load left behind.
---@return boolean released
function PluginFiles.release()
	local list = activeReleases
	activeReleases = {}
	for at = 1, #list do pcall(list[at]) end
	return #list > 0
end

--- Which plugin file the code of a stack frame came from: a module of its bundle, whose chunk is
--- named after it, or the file itself.
---@param source string # As `debug.getinfo` says it
---@return string? name # The file's name
function PluginFiles.ownerOf(source)
	local name = source:gsub("^[@=]", "")
	local owner = owners[name]
	if owner ~= nil then return owner end
	local folder = paths.file("plugins")
	if name:sub(1, #folder) == folder then return path.basename(name) end
	return nil
end

--- The plugin this file in the plugins folder declared the last time it ran, if it ever did.
---@param name string # The file name
---@return beat.PluginIdentity?
function PluginFiles.identity(name)
	return loadCache().plugins[name]
end

--- The plugin name a file's result declares, when it is one a plugin table can have.
---@param candidate beat.PluginFile
---@return string?
local function declaredName(candidate)
	local module = candidate.module
	if candidate.error ~= nil or type(module) ~= "table" then return nil end
	local name = module.name
	if type(name) ~= "string" or name == "" then return nil end
	return name
end

--- Files that declare the same plugin name -- an update installed under another file name, left
--- over from before installing replaced the old copy -- cannot both load: the second would only
--- clash with the first's modules and name. The newest file by modification time is kept and the
--- others are marked as skipped duplicates, their modules released so the kept one owns its own.
---@param found beat.PluginFile[]
---@param stamps table<string, number> # Modification time by file name
local function resolveDuplicates(found, stamps)
	---@type table<string, beat.PluginFile[]>
	local groups = {}
	---@type { name: string, files: beat.PluginFile[] }[]
	local order = {}
	for _, candidate in ipairs(found) do
		local name = declaredName(candidate)
		if name ~= nil then
			local group = groups[name]
			if group == nil then
				group = {}
				groups[name] = group
				order[#order + 1] = { name = name, files = group }
			end
			group[#group + 1] = candidate
		end
	end

	for _, entry in ipairs(order) do
		local name, group = entry.name, entry.files
		if #group > 1 then
			-- Ties go to the later file name, so the pick is the same on every launch.
			local winner = assert(group[1])
			for at = 2, #group do
				local other = group[at]
				if (stamps[other.name] or 0) >= (stamps[winner.name] or 0) then winner = other end
			end
			for _, candidate in ipairs(group) do
				if candidate ~= winner then
					if candidate.release ~= nil then candidate.release() end
					candidate.release = nil
					candidate.clashes = nil
					candidate.duplicate = winner.name
					Log.write(
						"warn",
						"plugin " .. name .. ": skipped " .. candidate.name .. ", a newer copy (" .. winner.name .. ") is loaded"
					)
				end
			end
			-- The kept file ran after an older copy that took its modules: run it again now that
			-- they are released, so it uses its own code rather than the copy's.
			if winner.clashes ~= nil and #winner.clashes > 0 then
				if winner.release ~= nil then winner.release() end
				local stat = fs.stat(winner.file)
				local again = runFile(winner.file, stat ~= nil and bundleKey(winner.name, stat) or nil)
				winner.module, winner.error, winner.clashes, winner.release = again.module, again.error, again.clashes, again.release
			end
		end
	end
end

--- Every `*.lua` file directly in the plugins folder, in file-name order so that which plugin
--- provides a duplicated module is the same on every launch. A missing folder is no plugins.
---
--- Releases the files the previous run loaded before running them again: the previous run's
--- modules belong to those files and not to another plugin. A file named in `disabled` is
--- returned without being loaded at all: the switch is keyed by file name exactly so that a
--- switched-off bundle cannot run its top level, and so a file that would not load can still be
--- switched off.
---@param dir string? # The plugins folder; the config directory's when absent
---@param disabled string[]? # File names switched off in Settings
---@return beat.PluginFile[]
function PluginFiles.found(dir, disabled)
	PluginFiles.release()
	local folder = dir or paths.file("plugins")
	local found = {}
	if not fs.isdir(folder) then return found end

	local off = {}
	for _, name in ipairs(disabled or {}) do off[name] = true end

	local names = {}
	for entry in fs.readdir(folder) do
		if entry.name:sub(-4) == ".lua" then
			local file = path.join(folder, entry.name)
			local isFile = entry.type == "file" or (entry.type ~= "dir" and fs.isfile(file))
			if isFile then names[#names + 1] = entry.name end
		end
	end
	table.sort(names)

	local seen = {}
	local present = {}
	---@type table<string, number>
	local stamps = {}
	for _, name in ipairs(names) do
		present[name] = true
		local file = path.join(folder, name)
		if off[name] then
			found[#found + 1] = { name = name, file = file, disabled = true }
		else
			local stat = fs.stat(file)
			local key = nil
			if stat ~= nil then
				stamps[name] = stat.modifyTime
				key = bundleKey(name, stat)
				seen[key] = true
				preseed(key)
			end
			found[#found + 1] = runFile(file, key)
		end
	end
	resolveDuplicates(found, stamps)

	local identities = loadCache().plugins
	for _, candidate in ipairs(found) do
		if candidate.release ~= nil then activeReleases[#activeReleases + 1] = candidate.release end
		local declared = declaredName(candidate)
		local module = candidate.module
		if declared ~= nil and type(module) == "table" then
			local version = module.version
			identities[candidate.name] = { name = declared, version = type(version) == "string" and version or nil }
		end
	end
	saveCache(seen, present)
	return found
end

return PluginFiles
