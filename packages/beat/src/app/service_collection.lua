-- Builds the app's services from what each one says it needs. The order they are made in, step
-- in and hear each other's signals in is worked out here and never written down by hand: a
-- service is made after everything it needs, and a mistake in what they declare stops the app at
-- start with a message saying which service and what.

--- What answers one kind of message: the service it belongs to, and the message. Which message
--- class a key carries is known only to the handler registered under it, so the registry cannot
--- name the parameter types here: each handler names its own, and the fields it reads are checked.
---@alias beat.Handler fun(self: unknown, message: unknown): unknown # What it answers is ignored

--- A handler that takes every message and narrows it to the one its key names: what a service's
--- map is read through when only the type string is known.
---@alias beat.MessageHandler fun(self: beat.ServiceInstance, message: beat.AnyMessage): unknown

---@class beat.Service: beat.ServiceInstance
---@field needs string[]? # Services, or provided values, this one is made with
---@field on table<string, unknown>? # The message types it answers, each with its handler; each type has one owner. Each service names its handlers' own types on its class, because a handler takes the message class its key names
---@field new fun(...): beat.ServiceInstance? # The instance: its state and its methods
---@field unmet (fun(reason: string))? # An outside plugin's: told of something in `needs` there is none of, which stops the app for one of beat's own
---@field step (fun(self: beat.ServiceInstance, now: number): boolean?, boolean|number?, boolean?)? # For a service that keeps none of its state on the instance

--- What a service's `new` returns. Every field past the state is optional: a service takes only
--- the calls it has something to do for.
---@class beat.ServiceInstance
---@field step (fun(self: beat.ServiceInstance, now: number): boolean?, boolean|number?, boolean?)? # Called every tick, after everything it needs: whether the screen must be built again, whether to come back at the frame rate (true) or after a delay in seconds, and whether only what canvases draw moved (a repaint, no rebuild)
---@field flush (fun(self: beat.ServiceInstance))? # Writes anything deferred before the app goes
---@field discard (fun(self: beat.ServiceInstance))? # Forgets anything deferred: the files it would be written to were just replaced
---@field close (fun(self: beat.ServiceInstance))? # The app is being set up again
---@field release (fun(self: beat.ServiceInstance))? # Gives back what only the process ending would have: threads, a phone session

--- The service a message type is delivered to, and the handler that takes it there.
---@class beat.Owner
---@field service beat.ServiceInstance
---@field handle beat.MessageHandler

--- The calls every service may take part in, made on each in the order they were built.
---@alias beat.ServiceLifecycle "flush"|"discard"|"close"|"release"

---@class beat.ServiceCollection
---@field modules table<string, beat.Service>
---@field provided table<string, unknown>
---@field byName table<string, beat.ServiceInstance>? # What the last build made, by name: the app's `beat.Services`
---@field order beat.ServiceInstance[]? # Every service, each after everything it needs
---@field owners table<string, beat.Owner>? # Who answers each message type, and with what
local Collection = {}
Collection.__index = Collection

---@return beat.ServiceCollection
function Collection.new()
	return setmetatable({ modules = {}, provided = {} }, Collection)
end

---@param name string
---@param module beat.Service
function Collection:add(name, module)
	assert(self.modules[name] == nil and self.provided[name] == nil, name .. " is added twice")
	self.modules[name] = module
end

--- Something that is not a service but can be needed like one: the app's `emit`, or a stand-in
--- in a test.
---@param name string
---@param value unknown
function Collection:provide(name, value)
	assert(self.modules[name] == nil and self.provided[name] == nil, name .. " is added twice")
	self.provided[name] = value
end

--- The handlers a service answers with, kept only where a key names one: a service's map is typed
--- with the message class each key carries, so this is where the dispatch, which knows only the
--- type string, reads it.
---@param module beat.Service
---@return table<string, beat.Handler>
function Collection.handlers(module)
	---@type table<string, beat.Handler>
	local handlers = {}
	local on = module.on
	if on == nil then return handlers end
	for kind, handle in pairs(on) do
		if type(kind) == "string" and type(handle) == "function" then handlers[kind] = handle end
	end
	return handlers
end

--- What a service is made with: exactly what it listed. Asking for anything else is an error
--- naming both, so `needs` cannot drift from what the code uses.
-- The service each set of needs belongs to, so the error a missing dependency raises can name it
-- without a closure made for every service.
---@type table<table, string>
local depsOwner = setmetatable({}, { __mode = "k" })

---@param deps table<string, beat.ServiceInstance>
---@param key unknown
local function missingDependency(deps, key)
	error((depsOwner[deps] or "a service") .. " uses " .. tostring(key) .. " but does not list it in needs", 2)
end

local DEPS_META = { __index = missingDependency }

---@param name string
---@param needs string[]
---@param built table<string, unknown>
---@return table<string, unknown>
local function depsFor(name, needs, built)
	local deps = {}
	for _, dependency in ipairs(needs) do deps[dependency] = built[dependency] end
	depsOwner[deps] = name
	return setmetatable(deps, DEPS_META)
end

--- Makes every service, after everything it needs, and works out who answers each message type.
---@return beat.ServiceCollection
function Collection:build()
	---@type table<string, unknown>
	local built = {}
	for name, value in pairs(self.provided) do built[name] = value end
	---@type table<string, beat.ServiceInstance>
	local instances = {}
	---@type table<string, "making"|"made">
	local state = {}
	local order = {}

	---@param name string
	---@param path string[]
	local function make(name, path)
		if state[name] == "made" or (self.provided[name] ~= nil) then return end
		if state[name] == "making" then
			error("services need each other in a circle: " .. table.concat(path, " -> ") .. " -> " .. name, 0)
		end
		local module = self.modules[name]
		if module == nil then
			error((path[#path] or "the app") .. " needs " .. name .. ", which is not a service or provided", 0)
		end

		state[name] = "making"
		path[#path + 1] = name
		for _, dependency in ipairs(module.needs or {}) do
			local missing = self.modules[dependency] == nil and self.provided[dependency] == nil
			if missing and module.unmet ~= nil then
				module.unmet(name .. " needs " .. dependency .. ", which this version of beat does not have")
			else
				make(dependency, path)
			end
		end
		path[#path] = nil

		local instance = module.new(depsFor(name, module.needs or {}, built))
		built[name] = instance
		if instance ~= nil then
			instances[name] = instance
			order[#order + 1] = instance
		end
		state[name] = "made"
	end

	-- By name, so the same services come out in the same order every time. Two services that do
	-- not need each other have no order anything may rely on.
	local names = {}
	for name in pairs(self.modules) do names[#names + 1] = name end
	table.sort(names)
	for _, name in ipairs(names) do make(name, {}) end

	local owners = {}
	for _, name in ipairs(names) do
		local module = self.modules[name]
		if module ~= nil then
			for kind, handle in pairs(Collection.handlers(module)) do
				if owners[kind] ~= nil then error(kind .. " is handled by two services", 0) end
				local instance = assert(instances[name], name .. " built no instance")
				owners[kind] = { service = instance, handle = handle }
			end
		end
	end

	local byName = {}
	for _, name in ipairs(names) do byName[name] = assert(instances[name], name .. " built no instance") end
	self.byName, self.order, self.owners = byName, order, owners
	return self
end

--- Makes one lifecycle call on every service that takes it, in the order they were built:
---   flush    write what is kept until a moment later, before the app goes or hides
---   discard  forget it: the files it would be written to were just replaced
---   close    the app is being set up again
---   release  the process is leaving: stop threads without waiting for them
---@param call beat.ServiceLifecycle
function Collection:callEach(call)
	for _, service in ipairs(assert(self.order, "services have not been built")) do
		local method = service[call]
		if method ~= nil then method(service) end
	end
end

--- Hands a message to the service that owns its type.
---@param message beat.AnyMessage
---@return boolean handled # False when no service owns the type
function Collection:handle(message)
	local owner = assert(self.owners, "services have not been built")[message.type]
	if owner == nil then return false end
	owner.handle(owner.service, message)
	return true
end

return Collection
