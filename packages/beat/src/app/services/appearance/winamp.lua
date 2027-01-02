-- A skin made for Winamp 2, a `.wsz`, as one of beat's. It is a zip of sheets with every part of its windows at a place
-- that is the same in all of them, so each is cut out of there. Their size is that of a window of 275 by 116 pixels, so a
-- skin is either those windows again, or only its colors are taken and beat draws the rest. Their windows are one over
-- the other, since many a skin is one picture across both, and what beat has is the playlist below and beside them.
-- For threads: nothing here is of the app's.
local json = require("json")
local image = require("image")
local skinArchive = require("beat.app.services.appearance.skin_archive")

local convert = {}

-- How many pixels of the screen one of theirs is outside of their windows.
local GROWN = 2
local BUTTON_WIDTH, BUTTON_HEIGHT = 23, 18
local DIGIT_WIDTH, DIGIT_HEIGHT = 9, 13

---@class beat.winamp.Color
---@field r number # From 0 to 255
---@field g number
---@field b number

---@alias beat.winamp.Sheet image.Image

---@type beat.winamp.Color
local WHITE = { r = 255, g = 255, b = 255 }
---@type beat.winamp.Color
local BLACK = { r = 0, g = 0, b = 0 }

---@param color beat.winamp.Color
---@return string
local function hex(color)
	return ("#%02x%02x%02x"):format(math.floor(color.r + 0.5), math.floor(color.g + 0.5), math.floor(color.b + 0.5))
end

---@param from beat.winamp.Color
---@param to beat.winamp.Color
---@param share number
---@return beat.winamp.Color
local function mix(from, to, share)
	return { r = from.r + (to.r - from.r) * share, g = from.g + (to.g - from.g) * share, b = from.b + (to.b - from.b) * share }
end

---@param channel number
---@return number
local function linear(channel)
	local share = channel / 255
	return share <= 0.03928 and share / 12.92 or ((share + 0.055) / 1.055) ^ 2.4
end

---@param color beat.winamp.Color
---@return number
local function luminance(color)
	return 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b)
end

---@param one beat.winamp.Color
---@param other beat.winamp.Color
---@return number
local function contrast(one, other)
	local light, dark = luminance(one), luminance(other)
	if light < dark then light, dark = dark, light end
	return (light + 0.05) / (dark + 0.05)
end

--- A color that can be read on another: itself, or as far towards white or black as that takes.
---@param color beat.winamp.Color
---@param ground beat.winamp.Color
---@param least number
---@return beat.winamp.Color
local function readable(color, ground, least)
	local to = luminance(ground) > 0.18 and BLACK or WHITE
	for step = 0, 10 do
		local made = mix(color, to, step / 10)
		if contrast(made, ground) >= least then return made end
	end
	return to
end

---@param sheet beat.winamp.Sheet
---@param x number
---@param y number
---@return beat.winamp.Color
local function at(sheet, x, y)
	local pixels, index = assert(sheet.pixels), (y * sheet.width + x) * 4
	return { r = pixels[index], g = pixels[index + 1], b = pixels[index + 2] }
end

--- What a part of a sheet comes to.
---@param sheet beat.winamp.Sheet
---@param x number
---@param y number
---@param width number
---@param height number
---@return beat.winamp.Color
local function average(sheet, x, y, width, height)
	local r, g, b = 0, 0, 0
	for row = y, y + height - 1 do
		for column = x, x + width - 1 do
			local color = at(sheet, column, row)
			r, g, b = r + color.r, g + color.g, b + color.b
		end
	end
	local count = width * height
	return { r = r / count, g = g / count, b = b / count }
end

--- The color there is most of in a part of a sheet: what the rest is drawn on.
---@param sheet beat.winamp.Sheet
---@param x number
---@param y number
---@param width number
---@param height number
---@return beat.winamp.Color
local function common(sheet, x, y, width, height)
	local counts, best, most = {}, at(sheet, x, y), 0 ---@type table<number, number>, beat.winamp.Color, number
	for row = y, y + height - 1 do
		for column = x, x + width - 1 do
			local color = at(sheet, column, row)
			local key = color.r * 65536 + color.g * 256 + color.b
			local count = (counts[key] or 0) + 1
			counts[key] = count
			if count > most then best, most = color, count end
		end
	end
	return best
end

--- The color in a part of a sheet that is furthest from another: what is written on it.
---@param sheet beat.winamp.Sheet
---@param x number
---@param y number
---@param width number
---@param height number
---@param from beat.winamp.Color
---@return beat.winamp.Color
local function furthest(sheet, x, y, width, height, from)
	local best, most = from, 0
	for row = y, y + height - 1 do
		for column = x, x + width - 1 do
			local color = at(sheet, column, row)
			local far = contrast(color, from)
			if far > most then best, most = color, far end
		end
	end
	return best
end

--- A part of a sheet from its top to its bottom, as a gradient of a few colors.
---@param sheet beat.winamp.Sheet
---@param x number
---@param y number
---@param width number
---@param height number
---@param change (fun(color: beat.winamp.Color): beat.winamp.Color)?
---@return string
local function gradient(sheet, x, y, width, height, change)
	local stops, tall = {}, height / 4 ---@type string[], number
	for stop = 1, 4 do
		local top = math.floor(y + (stop - 1) * tall)
		local color = average(sheet, x, top, width, math.max(1, math.floor(tall)))
		stops[stop] = hex(change ~= nil and change(color) or color)
	end
	return table.concat(stops, " > ")
end

--- One picture made of parts of sheets.
---@param width number
---@param height number
---@return image.Image
local function blank(width, height)
	local made = image.new(width, height, 4)
	made:fill(0, 0, 0, 0)
	return made
end

---@param into image.Image
---@param toX number
---@param toY number
---@param sheet beat.winamp.Sheet
---@param x number
---@param y number
---@param width number
---@param height number
local function put(into, toX, toY, sheet, x, y, width, height)
	local from, to = assert(sheet.pixels), assert(into.pixels)
	for row = 0, height - 1 do
		local source, target = ((y + row) * sheet.width + x) * 4, ((toY + row) * into.width + toX) * 4
		for index = 0, width * 4 - 1 do to[target + index] = from[source + index] end
	end
end

---@param sheet beat.winamp.Sheet
---@param x number
---@param y number
---@param width number
---@param height number
---@return image.Image
local function cut(sheet, x, y, width, height)
	local made = blank(width, height)
	put(made, 0, 0, sheet, x, y, width, height)
	return made
end

--- The same with every pixel a square of them.
---@param from image.Image
---@param by number
---@return image.Image
local function grown(from, by)
	if by == 1 then return from end
	local made = blank(from.width * by, from.height * by)
	local source, target = assert(from.pixels), assert(made.pixels)
	for y = 0, made.height - 1 do
		for x = 0, made.width - 1 do
			local index, to = (math.floor(y / by) * from.width + math.floor(x / by)) * 4, (y * made.width + x) * 4
			for channel = 0, 3 do target[to + channel] = source[index + channel] end
		end
	end
	return made
end

---@param said string?
---@return beat.winamp.Color?
local function color(said)
	local r, g, b = (said or ""):match("^%s*#?(%x%x)(%x%x)(%x%x)")
	if r == nil then return nil end
	return { r = assert(tonumber(r, 16)), g = assert(tonumber(g, 16)), b = assert(tonumber(b, 16)) }
end

-- What the bars are drawn in by a skin that says nothing of it.
local METER = { "#188400", "#219400", "#29ad00", "#31bd08", "#39ce10", "#4ade21", "#63e710", "#84ef00", "#b5de31", "#c6b521", "#c69c21", "#d68c21", "#de7300", "#d66600", "#ce5a00", "#ef3110" }

--- The colors of the bars from their floor up. In a skin they are the other way around, after two others.
---@param text string?
---@return string[]
local function meterColors(text)
	local all, made = {}, {} ---@type string[], string[]
	for line in (text or ""):gmatch("[^\r\n]+") do
		local red, green, blue = line:match("^%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)")
		if red ~= nil then all[#all + 1] = ("#%02x%02x%02x"):format(math.min(255, assert(tonumber(red))), math.min(255, assert(tonumber(green))), math.min(255, assert(tonumber(blue)))) end
	end
	if #all < 18 then return METER end
	for at = 18, 3, -1 do made[#made + 1] = assert(all[at]) end
	return made
end

--- What the playlist says of its colors.
---@param text string?
---@return table<string, beat.winamp.Color?>
local function listColors(text)
	local made = {} ---@type table<string, beat.winamp.Color?>
	for key, value in ("\n" .. (text or "")):gmatch("[\r\n]%s*(%w+)%s*=([^\r\n]*)") do made[key:lower()] = color(value) end
	return made
end

--- Reads a bitmap whose rows are packed, which most programs of the time could write and few of today's read.
---@param bytes string
---@return image.Image?
local function unpacked(bytes)
	---@param from number # Counted from nought, as the format is written down
	---@param length number
	local function number(from, length)
		local value = 0
		for index = length, 1, -1 do value = value * 256 + (bytes:byte(from + index) or 0) end
		return value
	end
	if bytes:sub(1, 2) ~= "BM" then return nil end
	local width, height, depth, packing = number(18, 4), number(22, 4), number(28, 2), number(30, 4)
	-- Eight bits a pixel, or four, each packed in the way that goes with it.
	if not (depth == 8 and packing == 1 or depth == 4 and packing == 2) then return nil end
	if width < 1 or height < 1 or width > 2048 or height > 2048 then return nil end
	local made = image.new(width, height, 4)
	local pixels, palette = assert(made.pixels), 14 + number(14, 4)
	local isHalf = depth == 4

	local x, y, from = 0, height - 1, number(10, 4)
	---@param index number
	local function put(index)
		if x < width and y >= 0 then
			local to, color = (y * width + x) * 4, palette + index * 4
			pixels[to], pixels[to + 1], pixels[to + 2] = number(color + 2, 1), number(color + 1, 1), number(color, 1)
		end
		x = x + 1
	end
	made:fill(number(palette + 2, 1), number(palette + 1, 1), number(palette, 1), 255)
	while from + 1 < #bytes and y >= 0 do
		local count, value = number(from, 1), number(from + 1, 1)
		from = from + 2
		if count > 0 then
			-- So many of the same, or of two in turn.
			for at = 0, count - 1 do put(not isHalf and value or at % 2 == 0 and math.floor(value / 16) or value % 16) end
		elseif value == 0 then
			x, y = 0, y - 1
		elseif value == 1 then
			break
		elseif value == 2 then
			x, y, from = x + number(from, 1), y - number(from + 1, 1), from + 2
		else
			-- As many as that says, each by itself.
			for at = 0, value - 1 do
				local held = number(from + (isHalf and math.floor(at / 2) or at), 1)
				put(not isHalf and held or at % 2 == 0 and math.floor(held / 16) or held % 16)
			end
			local length = isHalf and math.ceil(value / 2) or value
			from = from + length + length % 2
		end
	end
	return made
end

---@class beat.winamp.Sheets
---@field main beat.winamp.Sheet?
---@field pledit beat.winamp.Sheet?
---@field cbuttons beat.winamp.Sheet?
---@field posbar beat.winamp.Sheet?
---@field shufrep beat.winamp.Sheet?
---@field titlebar beat.winamp.Sheet?
---@field volume beat.winamp.Sheet?
---@field balance beat.winamp.Sheet?
---@field stereo beat.winamp.Sheet?
---@field letters beat.winamp.Sheet?
---@field playing beat.winamp.Sheet?
---@field equalizer beat.winamp.Sheet?
---@field numbers beat.winamp.Sheet?
---@field minus boolean # Whether the numbers have a minus of their own beside them

--- The sheets a skin has. One that is not there, that is no picture or that is too small for what is on it is left out.
---@param files table<string, string> # By name, in small letters
---@return beat.winamp.Sheets
local function sheets(files)
	---@param name string
	---@param width number # The least it has to be
	---@param height number
	---@return beat.winamp.Sheet?
	local function read(name, width, height)
		local bytes = files[name .. ".bmp"] or files[name .. ".png"]
		if bytes == nil then return nil end
		local ok, made = pcall(image.decode, bytes, { channels = 4 })
		if not ok or made == nil then made = unpacked(bytes) end
		if made == nil then return nil end
		if made.channels ~= 4 then made = made:convert(4) end
		if made.width < width or made.height < height then return nil end
		-- A bitmap that says how much of it can be seen through says nothing: Winamp didn't look.
		local pixels = assert(made.pixels)
		for index = 3, made.width * made.height * 4 - 1, 4 do pixels[index] = 255 end
		return made
	end
	local numbers = read("nums_ex", 108, DIGIT_HEIGHT)
	return {
		main = read("main", 275, 116), pledit = read("pledit", 204, 41), cbuttons = read("cbuttons", 114, 36),
		posbar = read("posbar", 277, 3), shufrep = read("shufrep", 75, 60),
		titlebar = read("titlebar", 302, 14), volume = read("volume", 68, 418), balance = read("balance", 47, 13), stereo = read("monoster", 56, 24), letters = read("text", 155, 18),
		playing = read("playpaus", 9, 9), equalizer = read("eqmain", 275, 116),
		numbers = numbers or read("numbers", 90, DIGIT_HEIGHT), minus = numbers ~= nil
	}
end

--- The numbers one beside the other as beat has them, and the two dots, which in Winamp are part of the window.
---@param numbers beat.winamp.Sheet
---@param hasMinus boolean
---@param ground beat.winamp.Color
---@param ink beat.winamp.Color
---@param hasDots boolean # Drawn, and not left out for those that are in the window
---@return image.Image
local function digits(numbers, hasMinus, ground, ink, hasDots)
	local made = blank(DIGIT_WIDTH * 12, DIGIT_HEIGHT)
	put(made, 0, 0, numbers, 0, 0, DIGIT_WIDTH * 10, DIGIT_HEIGHT)
	for x = DIGIT_WIDTH * (hasDots and 10 or 11), made.width - 1 do
		for y = 0, DIGIT_HEIGHT - 1 do made:setPixel(x, y, ground.r, ground.g, ground.b, 255) end
	end
	for _, y in ipairs(hasDots and { 3, 4, 8, 9 } or {}) do
		for x = 3, 4 do made:setPixel(DIGIT_WIDTH * 10 + x, y, ink.r, ink.g, ink.b, 255) end
	end
	if hasMinus then
		put(made, DIGIT_WIDTH * 11, 0, numbers, 99, 0, DIGIT_WIDTH, DIGIT_HEIGHT)
	else
		for x = 2, 6 do made:setPixel(DIGIT_WIDTH * 11 + x, 6, ink.r, ink.g, ink.b, 255) end
	end
	return made
end

--- Puts a part of a sheet on a window, if the sheet is there and large enough to have it.
---@param into image.Image
---@param toX number
---@param toY number
---@param sheet beat.winamp.Sheet?
---@param x number
---@param y number
---@param width number
---@param height number
local function lay(into, toX, toY, sheet, x, y, width, height)
	if sheet ~= nil and sheet.width >= x + width and sheet.height >= y + height then put(into, toX, toY, sheet, x, y, width, height) end
end

--- The main window with everything on it that beat doesn't draw itself.
---@param own beat.winamp.Sheets
---@param main beat.winamp.Sheet
---@return image.Image
local function mainWindow(own, main)
	local made = cut(main, 0, 0, 275, 116)
	lay(made, 0, 0, own.titlebar, 27, 0, 275, 14)
	lay(made, 10, 22, own.titlebar, 304, 0, 8, 43)
	lay(made, 239, 41, own.stereo, 0, 0, 29, 12)
	lay(made, 212, 41, own.stereo, 29, 12, 27, 12)
	lay(made, 26, 28, own.playing, 0, 0, 9, 9)
	-- Beat has no balance, so it stays in the middle. Many skins have no sheet for it: it is the volume's then.
	local balance = own.balance or own.volume
	lay(made, 177, 57, balance, 9, 0, 38, 13)
	lay(made, 189, 58, balance, 15, 422, 14, 11)
	return made
end

--- The equalizer's window, without what moves in it.
---@param sheet beat.winamp.Sheet
---@return image.Image
local function equalizerWindow(sheet)
	local made = cut(sheet, 0, 0, 275, 116)
	lay(made, 0, 0, sheet, 0, 134, 275, 14)
	lay(made, 14, 18, sheet, 69, 119, 25, 12)
	lay(made, 39, 18, sheet, 35, 119, 33, 12)
	lay(made, 217, 18, sheet, 224, 164, 44, 12)
	lay(made, 86, 17, sheet, 0, 294, 113, 19)
	return made
end

--- The colors of the equalizer's curve from its top down, which are beside its sliders.
---@param sheet beat.winamp.Sheet
---@return string[]?
local function curveColors(sheet)
	if sheet.width < 116 or sheet.height < 313 then return nil end
	local made = {} ---@type string[]
	for line = 0, 18 do made[line + 1] = hex(at(sheet, 115, 294 + line)) end
	return made
end

-- How thick the playlist's frame is, but for its title. It is wider in Winamp, which has the scroll bar and buttons in it.
local FRAME, TITLE = 12, 20

--- The frame of the playlist's window around any size, with a bit of everything between its corners.
---@param body beat.winamp.Sheet
---@param ground beat.winamp.Color
---@param above number # How much of nothing there is over it
---@param top "title"|"none"
---@param floor "edge"|"open"|"none" # What is at its lower end: its edge, only its sides, or nothing
---@param width number
---@return image.Image
local function playlistFrame(body, ground, above, top, floor, width)
	local head = top == "title" and TITLE or FRAME
	local made = image.new(width, above + head + 29 + (floor ~= "none" and FRAME or 0), 4)
	made:fill(ground.r, ground.g, ground.b, 255)
	local right = made.width - FRAME
	---@param y number
	---@param height number
	local function sides(y, height)
		put(made, 0, y, body, 0, 42, FRAME, height)
		-- Without the groove the handle of the scroll bar is in.
		put(made, right, y, body, 31, 42, 5, height)
		put(made, right + 5, y, body, 44, 42, 7, height)
	end
	if top == "title" then
		put(made, 0, above, body, 0, 0, FRAME, TITLE)
		for x = FRAME, right - 1, 25 do put(made, x, above, body, 127, 0, math.min(25, right - x), TITLE) end
		put(made, right, above, body, 153 + 25 - FRAME, 0, FRAME, TITLE)
		-- One as wide as in Winamp has its name in it.
		if above == 0 and width == 275 then
			put(made, 0, above, body, 0, 0, 25, TITLE)
			put(made, 87, above, body, 26, 0, 100, TITLE)
			put(made, 250, above, body, 153, 0, 25, TITLE)
		end
	else
		sides(above, FRAME)
	end
	sides(above + head, 29)
	if floor == "open" then sides(above + head + 29, FRAME) end
	if floor == "edge" then
		local y = above + head + 29
		put(made, 0, y, body, 0, 72 + 38 - FRAME, FRAME, FRAME)
		for x = FRAME, right - 1, 25 do put(made, x, y, body, 179, 38 - FRAME, math.min(25, right - x), FRAME) end
		put(made, right, y, body, 126 + 150 - FRAME, 72 + 38 - FRAME, FRAME, FRAME)
	end
	return made
end

-- Where the buttons are on their sheet, from the left.
local BUTTONS = { previous = 0, play = 23, pause = 46, stop = 69, next = 92 }
local MODES = { shuffle = { 28, 47 }, ["repeat"] = { 0, 28 } }
local STATES = { [""] = 0, Pressed = 15, On = 30, OnPressed = 45 }

---@alias beat.winamp.Style "original"|"double"|"redrawn"

--- What a skin comes to.
---@param files table<string, string> # Every file in it by its name, in small letters
---@param title string
---@param style beat.winamp.Style # Its own windows, those at twice their size, or beat's shapes in its colors
---@return table<string, unknown>? skin # As beat's own file says it
---@return table<string, string>|string pictures # Every picture it draws with, by its name; or why there is no skin
function convert.skin(files, title, style)
	local isOriginal, size = style ~= "redrawn", style == "double" and 2 or 1
	local own = sheets(files)
	local body, buttons = own.pledit, own.cbuttons
	if body == nil or buttons == nil then return nil, "That isn't a classic Winamp skin" end

	local said = listColors(files["pledit.txt"])
	local ground = said.normalbg or BLACK
	local ink = readable(said.normal or { r = 0, g = 255, b = 0 }, ground, 5)
	local current = readable(said.current or WHITE, ground, 3)
	local selected = said.selectedbg or mix(ground, ink, 0.3)
	-- One that is the same as the rest of the list shows nothing.
	if contrast(selected, ground) < 1.12 then selected = mix(ground, ink, 0.22) end
	-- And what is written on it is written in the same color as the rest.
	for _ = 1, 8 do
		if contrast(ink, selected) >= 3 then break end
		selected = mix(selected, ground, 0.25)
	end

	-- The bottom of the playlist is as wide as that is: the one part of a skin that is meant to be any width.
	local frame = average(body, 183, 6, 17, 28)
	---@param color beat.winamp.Color
	local function panel(color)
		-- What is written on the bars has the color of the list, so they are as far towards what that is on as it takes.
		for _ = 1, 10 do
			if contrast(ink, color) >= 3.4 then break end
			color = mix(color, ground, 0.2)
		end
		return color
	end
	local face = average(buttons, 27, 3, 3, 12)
	local mark = readable(furthest(buttons, 30, 4, 9, 9, face), face, 4.5)
	---@param color beat.winamp.Color
	local function calm(color)
		for _ = 1, 10 do
			if contrast(mark, color) >= 3.5 then break end
			color = mix(color, face, 0.25)
		end
		return color
	end

	local display, displayInk = ground, ink
	if own.numbers ~= nil then
		display = common(own.numbers, 0, 0, DIGIT_WIDTH * 10, DIGIT_HEIGHT)
		displayInk = furthest(own.numbers, 0, 0, DIGIT_WIDTH * 10, DIGIT_HEIGHT, display)
	end

	-- A skin can have its numbers on white in a window that is dark.
	local field = (luminance(display) > 0.18) == (luminance(ground) > 0.18) and display or mix(ground, BLACK, 0.15)
	local lineLight, lineDark = mix(frame, WHITE, 0.45), mix(frame, BLACK, 0.65)
	local skin = {
		name = title,
		mobile = false,
		tags = { "Winamp" },
		base = luminance(ground) > 0.3 and "day" or "night",
		border = 1, density = 0.75, press = "sink", sidebar = 210, compactLists = true,
		corners = 0.4,
		panels = { edge = "raised", gap = 6 },
		buttons = { edge = "raised" }, play = { edge = "raised" }, menus = { edge = "raised" }, dialogs = { edge = "raised" },
		scrollbars = { width = 14, arrows = true }, scrollText = true,
		controls = { edge = "sunken" }, fields = { edge = "sunken", corners = "square" }, cards = { edge = "sunken" },
		colors = {
			accent = hex(current), playing = hex(readable(said.current or WHITE, ground, 1.4)), bg = hex(ground), text = hex(ink),
			muted = hex(readable(mix(ink, ground, 0.2), ground, 4)), faint = hex(readable(mix(ink, ground, 0.35), ground, 3)),
			surface = hex(mix(ground, panel(frame), 0.25)), elevated = hex(mix(ground, panel(frame), 0.5)), menu = hex(mix(ground, panel(frame), 0.5)),
			sidebar = hex(mix(ground, panel(frame), 0.15)),
			frame = hex(frame),
			topbar = gradient(body, 183, 4, 17, 32, panel), bar = gradient(body, 183, 4, 17, 32, panel),
			button = gradient(buttons, 26, 2, 3, 14, calm), buttonHover = gradient(buttons, 26, 2, 3, 14, |color| -> mix(calm(color), WHITE, 0.12)),
			buttonText = hex(mark), play = hex(ink),
			field = hex(field), current = hex(selected), hover = hex(mix(ground, selected, 0.6)), active = hex(selected),
			stripe = hex(mix(ground, ink, 0.04)), border = hex(mix(ground, ink, 0.25)),
			display = hex(display), displayText = hex(readable(displayInk, display, 3)),
			edgeLight = hex(lineLight) .. "a0", edgeDark = hex(lineDark) .. "d0"
		}
	} ---@type table<string, unknown>

	-- Every page is a list as the playlist was, and that is what there is first.
	if isOriginal and own.main ~= nil then
		-- Its buttons are no circles.
		skin.play = { edge = "raised", corners = "square" }
		skin.colors.play = hex(face)
		---@param name string
		---@param more table<string, unknown>?
		---@return table<string, unknown>
		local function part(name, more)
			local made = { widget = "part", part = name } ---@type table<string, unknown>
			for field, value in pairs(more or {}) do made[field] = value end
			return made
		end
		---@param second table<string, unknown>
		---@return table<string, unknown>
		local function head(second)
			return { widget = "row", gap = 12, items = {
				part("cover", { width = 88 }),
				{ widget = "stack", gap = 2, items = { part("title", { size = "lg", weight = "bold" }), second, part("meta", { size = "sm" }) } },
				part("actions", { width = 210, align = "end" })
			} }
		end
		local lines = part("tracks", { lines = true })
		skin.pages = {
			home = { gap = 0, items = { part("queue") } },
			album = { gap = 10, items = { head(part("artist", { size = "base", weight = "regular" })), lines } },
			playlist = { gap = 10, items = { head(part("artist", { size = "base", weight = "regular" })), lines } },
			artist = { gap = 10, items = { head(part("label", { size = "sm", weight = "regular" })), lines, part("albums") } },
			search = { gap = 10, items = { part("status"), part("filter"), lines, part("artists"), part("albums", { rows = 1 }) } }
		}
	end
	local font = files["pledit.txt"] ~= nil and files["pledit.txt"]:match("[\r\n]%s*[Ff]ont%s*=%s*([^\r\n]-)%s*[\r\n]") or nil
	if isOriginal and font ~= nil and font ~= "" and #font < 60 then skin.font = font end

	local pictures = {} ---@type table<string, string>
	local failed ---@type string?
	---@param name string
	---@param made image.Image
	---@return string
	local function keep(name, made)
		local bytes, problem = made:encode("png")
		if bytes == nil then failed = problem or "A picture in it could not be written" else pictures[name] = bytes end
		return name
	end

	local clock = { widget = "text", show = "{position}", size = "xxl", color = "displayText", width = 130 } ---@type table<string, unknown>
	local keys = { widget = "controls", buttons = { "previous", "play", "next" }, size = 36, playSize = 36, keyWidth = 46, gap = 0, keys = true } ---@type table<string, unknown>
	local modes = { widget = "controls", buttons = { "shuffle", "repeat" }, size = 28, keyWidth = 44, gap = 2, keys = true } ---@type table<string, unknown>

	local main = own.main
	local window ---@type table<string, unknown>?
	if isOriginal then
		local images = {} ---@type table<string, unknown>
		local isWhole = main ~= nil
		-- In its window everything is as large as that is; without one the buttons are as large as beat's.
		local by = isWhole and size or GROWN
		local drawn = {} ---@type table<string, string>
		for name, x in pairs(BUTTONS) do
			local wide = name == "next" and 22 or BUTTON_WIDTH
			drawn[name] = keep(name .. ".png", grown(cut(buttons, x, 0, wide, BUTTON_HEIGHT), by))
			drawn[name .. "Pressed"] = keep(name .. "-down.png", grown(cut(buttons, x, BUTTON_HEIGHT, wide, BUTTON_HEIGHT), by))
		end
		keys.pictures = drawn
		local shown = {} ---@type table<string, string>
		if own.shufrep ~= nil then
			for name, place in pairs(MODES) do
				for state, y in pairs(STATES) do
					shown[name .. state] = keep(name .. state:lower() .. ".png", grown(cut(own.shufrep, assert(place[1]), y, assert(place[2]), 15), by))
				end
			end
			modes = {
				widget = "row", gap = 0, items = {
					{ widget = "controls", buttons = { "shuffle" }, size = 30, keyWidth = 94, pictures = shown },
					{ widget = "controls", buttons = { "repeat" }, size = 30, keyWidth = 56, pictures = shown }
				}
			}
		end
		if main ~= nil then
			-- The title is written in the color of the skin's own letters.
			local titleInk = displayInk
			if own.letters ~= nil then titleInk = furthest(own.letters, 0, 0, 150, 6, common(own.letters, 0, 0, 150, 6)) end
			---@param name string
			---@param x number
			---@param y number
			---@param width number
			---@param height number
			---@param look table<string, string>
			---@return table<string, unknown>
			local function key(name, x, y, width, height, look)
				return { widget = "controls", buttons = { name }, x = x * size, y = y * size, size = height * size, playSize = height * size, keyWidth = width * size, gap = 0, pictures = look }
			end
			local inside = {
				{ widget = "visualizer", colors = meterColors(files["viscolor.txt"]), x = 24 * size, y = 43 * size, width = 76 * size, height = 16 * size },
				{ widget = "text", show = "{artist} - {title}", letters = own.letters ~= nil or nil, x = 111 * size, y = (own.letters ~= nil and 27 or 23) * size + (own.letters == nil and (size - 1) * 5 or 0), width = 154 * size, size = size == 1 and "xs" or "md", color = hex(readable(titleInk, average(main, 111, 24, 154, 12), 3)) },
				key("previous", 16, 88, 23, 18, drawn), key("play", 39, 88, 23, 18, { play = assert(drawn.play), playPressed = assert(drawn.playPressed) }), key("pause", 62, 88, 23, 18, drawn),
				key("stop", 85, 88, 23, 18, drawn), key("next", 108, 88, 22, 18, drawn)
			} ---@type table<string, unknown>[]
			if buttons.width >= 136 and buttons.height >= 32 then
				inside[#inside + 1] = key("library", 136, 89, 22, 16, {
					library = keep("open.png", grown(cut(buttons, 114, 0, 22, 16), size)), libraryPressed = keep("open-down.png", grown(cut(buttons, 114, 16, 22, 16), size))
				})
			end
			if own.letters ~= nil then inside[#inside + 1] = { widget = "text", show = "{khz}", letters = true, size = "xs", color = "displayText", x = 156 * size, y = 43 * size, width = 12 * size } end
			if own.shufrep ~= nil then
				inside[#inside + 1] = key("shuffle", 164, 89, 47, 15, shown)
				inside[#inside + 1] = key("repeat", 210, 89, 28, 15, shown)
				if own.shufrep.width >= 92 and own.shufrep.height >= 85 then
					inside[#inside + 1] = key("equalizer", 219, 58, 23, 12, { equalizer = keep("eq.png", grown(cut(own.shufrep, 0, 73, 23, 12), size)), equalizerPressed = keep("eq-down.png", grown(cut(own.shufrep, 46, 73, 23, 12), size)) })
					inside[#inside + 1] = key("home", 242, 58, 23, 12, { home = keep("pl.png", grown(cut(own.shufrep, 23, 73, 23, 12), size)), homePressed = keep("pl-down.png", grown(cut(own.shufrep, 69, 73, 23, 12), size)) })
				end
			end
			if own.posbar ~= nil then
				local tall = 10 * size + 2
				inside[#inside + 1] = { widget = "progress", x = 16 * size, y = 77 * size - math.max(12, tall) / 2, width = 248 * size, thickness = tall }
			end
			if own.volume ~= nil then
				-- One picture for each step of it. They are fifteen apart, and the last two of those are not seen.
				local steps = blank(68, 13 * 28)
				for step = 0, 27 do lay(steps, 0, step * 13, own.volume, 0, step * 15, 68, 13) end
				images.volumeTrack = { file = keep("volume.png", steps), slice = 0, frames = 28, scale = size, pixels = true }
				-- A skin can leave its handle out by ending the sheet before it.
				images.volumeThumb = { file = keep("volume-thumb.png", own.volume.height >= 433 and cut(own.volume, 15, 422, 14, 11) or blank(14, 11)), scale = size, pixels = true }
				local tall = math.max(18, 13 * size)
				inside[#inside + 1] = { widget = "volume", slider = "open", icon = false, x = 107 * size, y = math.floor(57 * size - (tall - 13 * size) / 2), width = 68 * size, size = tall }
			end
			if own.numbers ~= nil then
				inside[#inside + 1] = { widget = "text", show = "{position}", digits = true, gap = 3 * size, align = "end", x = 48 * size, y = 26 * size, width = 51 * size }
			else
				inside[#inside + 1] = { widget = "text", show = "{position}", align = "end", color = "displayText", size = size == 1 and "base" or "xl", x = 40 * size, y = 26 * size, width = 59 * size }
			end
			local moving = {} ---@type table<string, unknown>[] # What the equalizer has
			-- The two are one picture, as one was drawn over both.
			local tall = own.equalizer ~= nil and 232 or 116
			-- And the title of the list under them, so that it stays over that however low the window is.
			local head = body.width >= 276 and body.height >= 110 and TITLE or 0
			local picture = blank(275, tall + head)
			if head > 0 then put(picture, 0, tall, playlistFrame(body, ground, tall, "title", "edge", 275), 0, tall, 275, TITLE) end
			put(picture, 0, 0, mainWindow(own, main), 0, 0, 275, 116)
			if own.equalizer ~= nil then put(picture, 0, 116, equalizerWindow(own.equalizer), 0, 0, 275, 116) end
			local equalizer = own.equalizer
			if equalizer ~= nil then
				if equalizer.width >= 223 and equalizer.height >= 292 then
					-- One picture for each step of it, from the lowest up, in two lines on the sheet.
					local steps = blank(14, 63 * 28)
					for step = 0, 27 do lay(steps, 0, step * 63, equalizer, 13 + step % 14 * 15, 164 + math.floor(step / 14) * 65, 14, 63) end
					images.faderTrack = { file = keep("fader.png", steps), slice = 0, frames = 28, scale = size, pixels = true }
					images.faderThumb = { file = keep("fader-thumb.png", cut(equalizer, 0, 164, 11, 11)), scale = size, pixels = true }
				end
				for band = 0, 10 do
					moving[#moving + 1] = { widget = "fader", band = band, x = (band == 0 and 21 or 60 + band * 18) * size, y = (116 + 38) * size, width = 14 * size, height = 63 * size }
				end
				moving[#moving + 1] = { widget = "curve", colors = curveColors(equalizer), x = 86 * size, y = (116 + 17) * size, width = 113 * size, height = 19 * size }
				if equalizer.width >= 213 and equalizer.height >= 131 then
					local power = {} ---@type table<string, string>
					for state, x in pairs({ [""] = 10, On = 69, Pressed = 128, OnPressed = 187 }) do power["equalizerPower" .. state] = keep("eq-power" .. state:lower() .. ".png", grown(cut(equalizer, x, 119, 26, 12), size)) end
					moving[#moving + 1] = key("equalizerPower", 14, 116 + 18, 26, 12, power)
				end
				if equalizer.width >= 268 and equalizer.height >= 188 then
					moving[#moving + 1] = key("equalizer", 217, 116 + 18, 44, 12, {
						equalizer = keep("presets.png", grown(cut(equalizer, 224, 164, 44, 12), size)), equalizerPressed = keep("presets-down.png", grown(cut(equalizer, 224, 176, 44, 12), size))
					})
				end
			end
			window = { widget = "free", file = keep("main.png", grown(picture, size)), width = 275 * size, height = (tall + head) * size, items = inside }

			skin.sidebar = 275 * size
			skin.sidebarLayout = {
				padding = 0, gap = 0, isFixed = true, top = {
					window, { widget = "spacer", width = 6 }, { widget = "row", pad = (FRAME + 2) * size, items = { { widget = "search" } } },
					{ widget = "tree", pad = (FRAME + 2) * size }
				}
			}
			skin.playerBar = { isHidden = true }
			if body.width >= 276 and body.height >= 110 then
				images.sidebar = { file = keep("list.png", playlistFrame(body, ground, tall, "title", "edge", 275)), slice = { FRAME, tall + TITLE, FRAME, FRAME }, scale = size, pixels = true, tile = true }
				images.page = { file = keep("page.png", playlistFrame(body, ground, 0, "title", "open", FRAME * 2 + 25)), slice = { FRAME, TITLE, FRAME, FRAME }, scale = size, pixels = true, tile = true }
				images.pageTitle = { file = keep("page-title.png", cut(body, 26, 0, 100, TITLE)), scale = size, pixels = true }
				skin.panels = { edge = "flat", gap = FRAME * size, head = (TITLE - FRAME) * size }
				-- The end of the window with the playlist's buttons, which do here what is nearest to what they did there.
				local foot = blank(125 + 25 + 150, 38)
				put(foot, 0, 0, body, 0, 72, 125, 38)
				put(foot, 125, 0, body, 179, 0, 25, 38)
				put(foot, 150, 0, body, 126, 72, 150, 38)
				images.topbar = { file = keep("foot.png", foot), slice = { 125, 0, 150, 0 }, scale = size, pixels = true, tile = "across" }
				---@param name string
				---@param x number
				---@param y number
				---@param width number
				---@param height number
				---@return table<string, unknown>
				local function press(name, x, y, width, height)
					return { widget = "controls", buttons = { name }, isHidden = true, x = x * size, y = y * size, size = height * size, playSize = height * size, keyWidth = math.max(8, width * size), gap = 0 }
				end
				local written = own.letters ~= nil or nil
				skin.topbarLayout = {
					height = 38 * size, padding = 0, gap = 0, isBelow = true,
					left = { { widget = "free", width = 125 * size, height = 38 * size, items = {
						press("folder", 14, 8, 22, 18), press("clear", 43, 8, 22, 18), press("library", 72, 8, 22, 18), press("settings", 101, 8, 22, 18)
					} } },
					center = { { widget = "back", size = 24 }, { widget = "forward", size = 24 }, { widget = "tasks", size = 24 } },
					right = { { widget = "free", width = 150 * size, height = 38 * size, items = {
						{ widget = "text", show = "{position}/{duration}", letters = written, color = "displayText", size = "xs", x = 7 * size, y = 10 * size, width = 90 * size },
						press("previous", 4, 22, 9, 9), press("play", 13, 22, 10, 9), press("pause", 23, 22, 10, 9), press("stop", 33, 22, 9, 9), press("next", 42, 22, 9, 9), press("folder", 51, 22, 10, 9),
						press("playlists", 106, 8, 22, 18),
						{ widget = "drag", edge = "corner", x = 131 * size, y = 19 * size, width = 19 * size, height = 19 * size }
					} } }
				}
				table.insert(inside --[[@as table<string, unknown>[] ]], 1, { widget = "drag", x = 0, y = 0, width = 275 * size, height = tall * size })
				for _, one in ipairs(moving) do inside[#inside + 1] = one end
				inside[#inside + 1] = press("minimize", 244, 3, 9, 9)
				inside[#inside + 1] = press("maximize", 254, 3, 9, 9)
				inside[#inside + 1] = press("close", 264, 3, 9, 9)
				skin.titleBar = false
			end
		else
			images.bar = { file = keep("bar.png", cut(body, 179, 0, 25, 38)), slice = { 0, 4, 0, 6 }, scale = size, pixels = true, tile = "across" }
		end
		if own.posbar ~= nil then
			images.sliderTrack = { file = keep("track.png", cut(own.posbar, 0, 0, 248, math.min(10, own.posbar.height))), slice = { 6, 0, 6, 0 }, scale = isWhole and size or 1, pixels = true }
			images.sliderThumb = { file = keep("thumb.png", cut(own.posbar, 248, 0, 29, math.min(10, own.posbar.height))), scale = isWhole and size or 1, pixels = true }
			-- Winamp doesn't fill what was played.
			images.sliderFill = keep("nothing.png", blank(3, 3))
		end
		if own.letters ~= nil then images.letters = { file = keep("letters.png", cut(own.letters, 0, 0, 155, 18)), scale = isWhole and size or 1, pixels = true } end
		if own.numbers ~= nil then
			images.digits = { file = keep("digits.png", digits(own.numbers, own.minus, display, displayInk, not isWhole)), scale = by, pixels = true }
			clock.digits = true
		end
		skin.images = images
	end
	if failed ~= nil then return nil, failed end

	if window ~= nil then return skin, pictures end
	skin.playerBar = {
		height = 96, gap = 10, padding = 14, apart = 14,
		left = {
			{
				widget = "row", gap = 12, pad = 8, width = 380, fill = "display", edge = "sunken", items = {
					clock,
					{
						widget = "stack", gap = 3, items = {
							{ widget = "text", show = "{artist} - {title}", color = "displayText", width = 215 },
							{ widget = "text", show = "{album}", color = "displayText", size = "xs", width = 215 },
							{ widget = "visualizer", width = 215, height = 20 }
						}
					}
				}
			}
		},
		center = {
			{
				widget = "stack", gap = 8, align = "start", items = {
					{ widget = "progress", width = "36%", thickness = 8 },
					{ widget = "row", gap = 12, items = { keys, modes } }
				}
			}
		},
		right = {
			{ widget = "row", gap = 6, pad = 4, fill = "display", edge = "sunken", items = { { widget = "volume", slider = "open", width = 150 }, "open" } },
			{ widget = "cover", size = 64 }
		}
	}
	return skin, pictures
end

--- Opens one into the skins folder.
---@param from string
---@param folder string
---@param name string # What its file would be called, without `.json`
---@param style beat.winamp.Style
---@return string? file # The name of the skin's file
---@return string? err
function convert.unpack(from, folder, name, style)
	local entries, problem = skinArchive.open(from)
	if entries == nil then return nil, problem end
	local files = {} ---@type table<string, string>
	for entry, held in pairs(entries) do
		if held.content ~= nil then files[assert(entry:match("([^/\\]*)$")):lower()] = held.content end
	end
	local skin, pictures = convert.skin(files, name, style)
	if skin == nil then return nil, pictures --[[@as string]] end
	return skinArchive.save(folder, name, function(own)
		local names = {} ---@type table<string, string>
		for picture in pairs(pictures --[[@as table<string, string>]]) do names[picture] = own .. "/" .. picture end
		return skinArchive.renamed(json.encode(skin, { indent = 2 }), names)
	end, pictures --[[@as table<string, string>]])
end

return convert
