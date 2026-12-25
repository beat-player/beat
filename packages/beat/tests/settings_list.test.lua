-- The grouped settings list: a row's inset belongs to the row, so a clickable row lights its
-- padding as well as its words, and a plain row still places its words where a clickable one
-- does. The styles are read back after they are interned, which is what the layout will see.
require("tests.support.sandbox")
local test = require("lde-test")
local fs = require("fs")
local element = require("wonderland.element")
local style = require("wonderland.style")
local paths = require("beat.paths")
local App = require("beat.app")
local Settings = require("beat.app.services.settings")
local Motion = require("beat.app.services.motion")
local Appearance = require("beat.app.services.appearance")
local settingsList = require("beat.app.components.settings_list")

local configDirectory = os.tmpname() .. "-beat-settings-list-config"
os.remove(configDirectory)
fs.mkdirAll(configDirectory)

local realDirectory = paths.directory
paths.directory = function() return configDirectory end

test.afterAll(function()
	paths.directory = realDirectory
	fs.rmdir(configDirectory)
end)

--- An app with the real theme service, which is all a row's styles are built from.
local function app()
	local settings = Settings.new()
	local motion = Motion.new({ settings = settings })
	local clock = motion.clock
	clock.reduce = false
	App:init({ scan = false })
	App.services.appearance = Appearance.new({ settings = settings, motion = motion })
	return App
end

---@param parent wonderland.Element
---@param at number
local function childAt(parent, at)
	local child = element.at(parent.childFirst)
	for _ = 2, at do child = element.at(child.nextSibling) end
	return child
end

---@param el wonderland.Element
local function styleOf(el)
	return style.at(el.baseStyle)
end

test.it("a clickable row's highlight stands clear of the lines around it", function()
	element.beginFrame()
	local instance = app()
	local theme = instance.services.appearance.theme
	local width = theme:px(400)
	---@type beat.KeepMessage
	local click = { type = "keep" }
	local item = settingsList.row(instance, { label = "Plugins", width = width, onClick = click })
	local around = styleOf(item.element)
	local row = childAt(item.element, 1)
	local base = styleOf(row)
	local hover = style.at(row.hoverStyle)

	test.equal(base.widthUnit, style.REL, "the row fills the card")
	test.equal(base.wantWidth, 1.0, "without a width of its own")
	-- The highlight is clear of the card's edge and of the lines between the rows, and the words
	-- are where they are in a row that is not pressed.
	test.equal(around.paddingLeft + base.paddingLeft, theme:px(16), "the words keep the row's inset")
	test.equal(around.paddingRight + base.paddingRight, theme:px(16))
	test.truthy(around.paddingTop > 0 and around.paddingLeft > 0)
	test.equal(around.wantHeight, item.height, "the row height is the shape's")
	test.equal(base.wantHeight + around.paddingTop + around.paddingBottom, item.height)
	test.equal(hover.paddingLeft, base.paddingLeft, "the hover is the same box")
	test.truthy(hover.paint ~= 0, "the hover box is filled")
	test.truthy(hover.bgA > 0, "with a visible colour")

	local content = childAt(row, 1)
	test.equal(styleOf(content).wantWidth, width - theme:px(16) * 2 - theme:stroke() * 2, "content fits inside the padding")
end)

test.it("a plain row reserves the same inset", function()
	element.beginFrame()
	local theme = app().services.appearance.theme
	local item = settingsList.row(app(), { label = "Theme", width = theme:px(400) })
	local base = styleOf(item.element)

	test.equal(base.widthUnit, style.REL, "the row fills the card")
	test.equal(base.paddingLeft, theme:px(16), "with the clickable row's left inset")
	test.equal(base.paddingRight, theme:px(16), "and the same right inset")
end)

test.it("the card leaves the horizontal padding to its rows", function()
	element.beginFrame()
	local theme = app().services.appearance.theme
	local width = theme:px(400)
	local first = settingsList.row(app(), { label = "One", width = width })
	local second = settingsList.row(app(), { label = "Two", width = width })
	local card = settingsList.group(app(), { title = "Group", rows = { first, second }, width = width })

	local group = childAt(card, 2)
	local box = styleOf(group)
	test.equal(box.paddingLeft, 0, "the card has no inset of its own")
	test.equal(box.paddingRight, 0, "on either side")
	test.equal(box.radius, theme:radius("md"), "and keeps its rounded corners")

	local separator = childAt(group, 2)
	local line = styleOf(separator)
	test.equal(line.widthUnit, style.REL, "the hairline takes the card's width")
	test.equal(line.marginLeft, theme:px(16), "stopping short of the left edge")
	test.equal(line.marginRight, theme:px(16), "and the right one")
end)

test.it("groups of different heights each keep the box they are drawn with", function()
	local instance = app()
	local width = instance.services.appearance.theme:px(400)

	---@type beat.components.SettingsGroupProps, beat.components.SettingsGroupProps
	local short, tall = { width = width, rows = {}, title = "Short" }, { width = width, rows = {}, title = "Tall" }

	local nothing = {}

	--- Both groups in one frame, and the bytes that made. Their rows are the frame's own.
	---@return number
	local function draw()
		element.beginFrame()
		short.rows[1] = { element = element.div(), height = 40 }
		tall.rows[1] = { element = element.div(), height = 90 }
		collectgarbage()
		collectgarbage("stop")
		-- A collection halves Lua's stack, and growing it again would count. This makes the room first.
		local _ = select("#", unpack(nothing, 1, 200))
		local before = collectgarbage("count")
		settingsList.group(instance, short)
		settingsList.group(instance, tall)
		local made = (collectgarbage("count") - before) * 1024
		collectgarbage("restart")
		return made
	end

	-- Off while it counts: a trace compiled in the middle is memory of the compiler's.
	jit.off()
	for _ = 1, 3 do draw() end
	local made = draw()
	jit.on()
	test.equal(made, 0, "neither is made again because the other was drawn in between")
end)
