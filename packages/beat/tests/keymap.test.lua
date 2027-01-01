-- Which key does what: each template says things that exist, one key says one thing, and somebody's own keys are kept.
require("tests.support.sandbox")
local test = require("lde-test")
local App = require("beat.app")
local keymap = require("beat.app.services.keyboard.keymap")

test.it("keys: every template names actions there are, and no key twice", function()
	for _, template in ipairs(keymap.templates) do
		local seen = {} ---@type table<string, string>
		for action, keys in pairs(template.keys) do
			test.truthy(keymap.actions[action], template.id .. " has " .. action)
			for _, key in ipairs(keys) do
				test.equal(seen[key], nil, ("%s: %s is for %s and %s"):format(template.id, key, tostring(seen[key]), action))
				seen[key] = action
			end
		end
		-- Nobody is left without a way to the keys, or to play.
		test.truthy(template.keys.keys ~= nil and template.keys.togglePlay ~= nil and template.keys.search ~= nil, template.id)
		-- One that begins a pair can't be one by itself.
		for start in pairs(keymap.compile(template.id).starts) do test.equal(seen[start], nil, template.id .. ": " .. start) end
	end
end)

test.it("keys: a press is written as what is typed, with what is held", function()
	---@param key string
	---@param held table?
	---@param typed string?
	local function written(key, held, typed) return keymap.written({ name = "keyPress", key = key, modifiers = held or {}, text = typed } --[[@as beat.AppEvent]]) end
	test.equal(written("n", nil, "n"), "n")
	test.equal(written("n", { shift = true }, "N"), "N")
	test.equal(written("n", { lock = true }, "N"), "n", "Caps Lock is not Shift")
	test.equal(written("/", { shift = true }, "?"), "?")
	test.equal(written("7", { shift = true }, "/"), "/", "as on a German keyboard")
	test.equal(written("right", { ctrl = true }), "ctrl+right")
	test.equal(written("s", { ctrl = true, shift = true }, "\19"), "ctrl+shift+s")
	test.equal(written("space", nil, " "), "space")
	test.equal(keymap.name("ctrl+shift+left"):gsub("Cmd", "Ctrl"), "Ctrl+Shift+←")
	test.equal(keymap.name("g h"), "G then H")
	test.equal(keymap.name("N"), "Shift+N")
	test.equal(keymap.name("+"), "+")
end)

---@param key string
---@param held table?
---@param typed string?
local function press(key, held, typed)
	local event = { name = "keyPress", key = key, modifiers = held or {}, text = typed } --[[@as beat.AppEvent]]
	if not assert(App.services.keyboard):take(event) then App:event(event) end
end

test.it("keys: another template is other keys, and one's own are kept in each", function()
	App:init({ scan = false })
	local service = assert(App.services.keyboard)
	local sent = {} ---@type string[]
	App.services.playback.player.toggle = function() end
	local act = App.act
	App.act = function(self, message)
		sent[#sent + 1] = message.type
		return act(self, message)
	end
	local ok, err = pcall(function()
		press("b", nil, "b")
		test.equal(#sent, 0, "a letter by itself does nothing at first")
		App:act({ type = "keyTemplate", value = "winamp" })
		sent = {}
		press("b", nil, "b")
		test.equal(sent[1], "next")
		local before = App.services.settings.values.volume
		press("down")
		test.truthy(App.services.settings.values.volume < before, "an arrow is the volume, as there")

		-- What had it goes without.
		App:act({ type = "keyWait", action = "mute" })
		press("left-shift")
		test.equal(service.waiting, "mute", "a key that is only held is waited past")
		press("b", nil, "b")
		test.equal(service.waiting, nil)
		test.deepEqual(service.map.keys.mute, { "b" })
		test.deepEqual(service.map.keys.next, {})
		App:act({ type = "keyWait", action = "mute" })
		press("escape")
		test.deepEqual(service.map.keys.mute, { "b" }, "Esc leaves it")

		App:act({ type = "keyTemplate", value = "spotify" })
		test.deepEqual(service.map.keys.next, { "ctrl+right" })
		App:act({ type = "keyTemplate", value = "winamp" })
		test.deepEqual(service.map.keys.mute, { "b" })
		App:act({ type = "keyReset" })
		test.deepEqual(service.map.keys.next, { "b" })
		test.deepEqual(service.map.keys.mute, {})
	end)
	App.act = act
	App.services.playback.player:close()
	if not ok then error(err, 0) end
end)

test.it("keys: without the plugin the few there always were are left", function()
	App:init({ scan = false })
	App:act({ type = "pluginEnabled", file = "keyboard", enabled = false })
	App:act({ type = "restartApp" })
	test.equal(App.keyNav, nil)
	local sought
	App.services.playback.seek = function() sought = true end
	App.navigator:go({ kind = "library" })
	App:event({ name = "keyPress", key = ",", modifiers = { ctrl = true } } --[[@as beat.AppEvent]])
	test.equal(App.navigator.page.kind, "settings")
	App:event({ name = "keyPress", key = "escape", modifiers = {} } --[[@as beat.AppEvent]])
	test.equal(App.navigator.page.kind, "library")
	App:act({ type = "pluginEnabled", file = "keyboard", enabled = true })
	App:act({ type = "restartApp" })
	test.truthy(App.keyNav ~= nil)
	App.services.playback.player:close()
end)
