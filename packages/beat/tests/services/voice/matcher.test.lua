require("tests.support.sandbox")
local test = require("lde-test")
local commands = require("beat.app.services.voice.commands") --[[@as beat.voice.Command[] ]]
local Matcher = require("beat.app.services.voice.matcher")

---@param learned { said: string, kind: string, name: string }[]?
local function make(learned)
	local matcher = Matcher.new(commands)
	matcher:setNames({
		{ kind = "artist", id = 1, name = "Daft Punk" }, { kind = "artist", id = 2, name = "Radiohead" }, { kind = "artist", id = 3, name = "Björk" },
		{ kind = "artist", id = 4, name = "Nujabes" }, { kind = "album", id = 5, name = "Discovery (Deluxe Edition)", by = "Daft Punk" },
		{ kind = "track", id = 6, name = "Get Lucky (feat. Pharrell Williams)", by = "Daft Punk" }, { kind = "playlist", id = 7, name = "Road Trip" }
	}, learned)
	return matcher
end

---@param matcher beat.voice.Matcher
---@param said string
---@return string
local function meant(matcher, said)
	local match = Matcher.decide(matcher:match(said)).match
	if match == nil then return "?" end
	return match.id .. (match.name ~= nil and ":" .. match.name.id or "") .. (match.text ~= nil and ":" .. match.text or "")
end

test.it("understands what the speech model gets wrong", function()
	local matcher = make()
	for said, want in pairs({
		["WE DAFF PUNK"] = "play:1", ["THEY RADIO HEAD"] = "play:2", ["PLAY DISCOVERY"] = "play:5", ["PLAY GET LUCKY"] = "play:6",
		["THEY RADIO HAD NEXT"] = "playNext:2", ["ADD THIS SONG TO MY ROAD TRIP PLAYLESS"] = "addToPlaylist:7", ["SHUFFLED BY ALBUM"] = "shuffleAlbums",
		["SAID THE VOLUME TO FIFTY PER CENT"] = "volume:50", ["STOP PLAYING IN TWENTY MINUTES"] = "sleep:1200", ["SKIP THIS SONG"] = "next", ["WHAT SONG IS THIS"] = "nowPlaying"
	}) do test.equal(said .. " -> " .. meant(matcher, said), said .. " -> " .. want) end
end)

test.it("does nothing for what is not a command", function()
	local matcher = make()
	for _, said in ipairs({ "", "I THINK IT IS GOING TO RAIN TOMORROW", "WHERE DID YOU PUT THE KEYS" }) do test.equal(meant(matcher, said), "?") end
end)

test.it("remembers what the user meant", function()
	test.notEqual(meant(make(), "PLAY NEW DRUBEZ"), "play:4")
	test.equal(meant(make({ { said = "new drubez", kind = "artist", name = "Nujabes" } }), "PLAY NEW DRUBEZ"), "play:4")
end)

test.it("takes the wake word away", function()
	local _, rest = make():matchAfter("HAY BEET PLAY DAFT PUNK", { "hey beat" })
	test.equal(rest, "play daft punk")
	_, rest = make():matchAfter("HEY BEAT", { "hey beat" })
	test.equal(rest, "")
end)

test.it("takes one word of a name as the answer to a question", function()
	---@param name string
	---@param by string?
	---@return beat.voice.Match
	local function option(name, by) return { id = "play", score = 0.4, name = { kind = "artist", id = 1, name = name, by = by } } end
	local options = { option("Death King", "Converge"), option("Daft Punk"), option("Breaking Point") }
	local matcher = make()
	for said, want in pairs({
		["PUNK"] = 2, ["PONK"] = 2, ["THE PUNK ONE"] = 2, ["DOUBT PUNK"] = 2, ["DEAF PUNK"] = 2, ["I MEANT DAFT PUNK"] = 2, ["PLAY DAFT PUNK"] = 2, ["KING"] = 1, ["CONVERGE"] = 1,
		["BREAKING"] = 3, ["THE SECOND ONE"] = 2, ["THREE"] = 3, ["NONE OF THEM"] = 0, ["NEVER MIND"] = 0, ["NO"] = 0
	}) do test.equal(said .. " -> " .. tostring(matcher:choose(said, options)), said .. " -> " .. want) end
	test.equal(matcher:choose("IT RAINS TOMORROW", options), nil)
end)
