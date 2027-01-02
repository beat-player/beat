-- Lyrics as they are sung: the line that is on is in the middle and bright, word by word where that is known, and the others
-- pass it by. All of it is on a canvas, so a song that goes on draws that again and nothing else. Without times they stand
-- still and are scrolled. In a place with room for one line there is only the one that is on.
local bit = require("bit")
local wonderland = require("wonderland")
local battery = require("beat.app.battery")
local canvasText = require("beat.app.components.helpers.canvas_text")

local div, sty, time = wonderland.div, wonderland.sty, wonderland.time

-- Before the scale: how large they are if nothing is said, which depends on the room there is.
local LEAST_SIZE, MOST_SIZE, SHARE = 13, 38, 0.06
local LINE, BETWEEN = 1.28, 0.62
-- How bright what is not sung now is, what was, and what of this line is still to come.
local AHEAD, BEHIND, UNSUNG = 0.42, 0.26, 0.4
-- How fast the line that is on gets to the middle, and how long one that was scrolled to is left alone.
local SPEED, LEFT_ALONE = 7, 4
-- Where in the height the line that is on is.
local MIDDLE = 0.42
local DOTS = 3

---@class beat.LyricsRow
---@field text string
---@field y number # From the top of all of them
---@field width number
---@field line number
---@field from number[]? # When each word of it starts and ends
---@field to number[]?
---@field left number[]? # And where
---@field right number[]?

---@class beat.components.LyricsLook
---@field size number?
---@field font string?
---@field weight string?
---@field align string?
---@field color string?

--- One place that shows them.
---@class beat.components.LyricsPlace
---@field app beat.App
---@field look beat.components.LyricsLook
---@field style wonderland.StyleBuilder?
---@field width number
---@field height number
---@field draw fun(canvas: wonderland.Canvas)
---@field press beat.AnyMessage
---@field scroll fun(by: number?, to: number?): nil
---@field hover fun(x: number, y: number): nil
---@field lyrics beat.Lyrics? # What the rows were made of
---@field theme beat.Theme?
---@field mix unknown
---@field hasFont boolean
---@field rows beat.LyricsRow[]
---@field tops number[] # Of the lines
---@field bottoms number[]
---@field total number
---@field size number
---@field offset number # How far down the top of the window is
---@field isSettled boolean
---@field drawnAt number
---@field aloneUntil number # Somebody scrolled
---@field top number # Where it is in the window
---@field pointerY number?
---@field ink number # Its color, without how bright it is
---@field family string
---@field weight number

local lyricsView = {}

---@type table<string, beat.components.LyricsPlace>
local known = {}

---@param app beat.App
---@return beat.LyricsService?
local function serviceOf(app) return app.services.lyrics end

---@param color string
---@return number
local function packed(color)
	local red, green, blue = color:match("^#(%x%x)(%x%x)(%x%x)")
	return (tonumber(red, 16) or 255) + (tonumber(green, 16) or 255) * 256 + (tonumber(blue, 16) or 255) * 65536
end

---@param ink number
---@param alpha number
---@return number
local function lit(ink, alpha) return bit.tobit(ink + math.floor(math.max(0, math.min(1, alpha)) * 255 + 0.5) * 16777216) end

--- The pieces a line can be broken between, and when each is sung.
---@param line beat.LyricsLine
---@return string[] pieces
local function piecesOf(line)
	local pieces = {} ---@type string[]
	if line.words ~= nil then
		for at, word in ipairs(line.words) do pieces[at] = word.text end
	else
		for piece in line.text:gmatch("%S+%s*") do pieces[#pieces + 1] = piece end
		-- Languages without spaces are broken between letters.
		if pieces[2] == nil and #line.text > 30 and line.text:find("[\227-\237]") then
			pieces = {}
			for letter in line.text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do pieces[#pieces + 1] = letter end
		end
	end
	return pieces
end

--- Breaks the lines for the room there is.
---@param place beat.components.LyricsPlace
---@param lyrics beat.Lyrics
local function arrange(place, lyrics)
	local app, size = place.app, place.size
	local rows, tops, bottoms, y = {}, {}, {}, 0 ---@type beat.LyricsRow[], number[], number[], number
	local function measure(said) return (canvasText.measure(app, place.family, place.weight, size, said)) end
	local space = math.max(0, measure("a a") - measure("aa"))
	local tall, between = math.floor(size * LINE + 0.5), math.floor(size * BETWEEN + 0.5)
	for at, line in ipairs(lyrics.lines) do
		tops[at] = y
		local row ---@type beat.LyricsRow?
		for index, piece in ipairs(piecesOf(line)) do
			local bare = piece:gsub("%s+$", "")
			local wide = measure(bare)
			if row == nil or row.width + wide > place.width and row.text ~= "" then
				if row ~= nil then y += tall end
				row = { text = "", y = y, width = 0, line = at }
				if line.words ~= nil then row.from, row.to, row.left, row.right = {}, {}, {}, {} end
				rows[#rows + 1] = row
			end
			if line.words ~= nil then
				local word, count = assert(line.words[index]), #assert(row.from) + 1
				assert(row.from)[count], assert(row.to)[count] = word.at, word.ends or word.at
				assert(row.left)[count], assert(row.right)[count] = row.width, row.width + wide
			end
			row.text ..= piece
			row.width += wide + (bare ~= piece and space or 0)
		end
		if row ~= nil then
			y += tall
		else
			y += lyrics.isSynced and tall or math.floor(tall * 0.5)
		end
		bottoms[at] = y
		y += between
	end
	for _, row in ipairs(rows) do
		row.text = row.text:gsub("%s+$", "")
		row.width = measure(row.text)
	end
	place.rows, place.tops, place.bottoms, place.total = rows, tops, bottoms, math.max(0, y - between)
end

---@param place beat.components.LyricsPlace
---@param lyrics beat.Lyrics
---@param width number
---@param height number
local function prepare(place, lyrics, width, height)
	local app, theme, look = place.app, place.app.services.appearance.theme, place.look
	local hasFont = app.renderPlugin?.sharedResources?.fontManager ~= nil
	if place.lyrics == lyrics and place.theme == theme and place.mix == theme.mix and place.width == width and place.height == height and place.hasFont == hasFont then return end
	local isOther = place.lyrics ~= lyrics or place.width ~= width or place.height ~= height
	place.lyrics, place.theme, place.mix, place.width, place.height, place.hasFont = lyrics, theme, theme.mix, width, height, hasFont
	local own = type(look.size) == "number" and theme:px(look.size) or nil
	place.size = math.max(6, math.floor((own or math.max(theme:px(LEAST_SIZE), math.min(theme:px(MOST_SIZE), width * SHARE, height * 0.5))) + 0.5))
	place.family = look.font ~= nil and theme.fonts[look.font] or theme.fontFamily
	place.weight = look.weight == "regular" and 400 or look.weight == "medium" and 500 or look.weight == "semibold" and 600 or 700
	local color = look.color or "text"
	place.ink = packed(color:sub(1, 1) == "#" and color or theme:color(color --[[@as string]]))
	arrange(place, lyrics)
	if isOther then
		place.offset, place.isSettled, place.aloneUntil = 0, false, 0
		-- Whether it can be scrolled is only known now.
		local service = serviceOf(app)
		if service ~= nil then service.revision += 1 end
	end
end

---@param look beat.components.LyricsLook
---@return number # 0, 1 or 2
local function sideOf(look) return look.align == "center" and 1 or look.align == "end" and 2 or 0 end

---@param place beat.components.LyricsPlace
---@param canvas wonderland.Canvas
---@param said string
local function saying(place, canvas, said)
	local theme = place.app.services.appearance.theme
	local size, side = math.min(theme:type("base"), math.floor(canvas.height * 0.7)), sideOf(place.look)
	canvasText.draw(canvas, place.app, theme.fontFamily, 500, said, canvas.width * side / 2, math.floor((canvas.height - size * 1.25) / 2), size, lit(packed(theme:color("muted")), 1), side, canvas.width)
end

--- Three dots that fill while nobody sings.
---@param canvas wonderland.Canvas
---@param place beat.components.LyricsPlace
---@param y number
---@param share number # How much of it is over
---@param alpha number
---@param color string
local function dots(canvas, place, y, share, alpha, color)
	local size = math.max(3, math.floor(place.size * 0.26))
	local step = math.floor(size * 2.1)
	local side = sideOf(place.look)
	local x = (canvas.width - step * (DOTS - 1) - size) * side / 2
	for at = 0, DOTS - 1 do
		local own = math.max(0, math.min(1, share * DOTS - at))
		canvas:rect(math.floor(x + at * step), math.floor(y + place.size * LINE / 2 - size / 2), size, size, ("%s%02x"):format(color, math.floor(alpha * (0.3 + 0.7 * own) * 255 + 0.5)), size / 2)
	end
end

--- How far a row is sung, in pixels.
---@param row beat.LyricsRow
---@param seconds number
---@return number
local function sungOf(row, seconds)
	local from, to, left, right = assert(row.from), assert(row.to), assert(row.left), assert(row.right)
	local sung = 0
	for at = 1, #from do
		local starts, begins = assert(from[at]), assert(left[at])
		if seconds < starts then break end
		local long = assert(to[at]) - starts
		local share = long > 0 and math.min(1, (seconds - starts) / long) or 1
		sung = begins + (assert(right[at]) - begins) * share
	end
	return sung
end

---@param place beat.components.LyricsPlace
---@param canvas wonderland.Canvas
local function paint(place, canvas)
	local app = place.app
	local service = serviceOf(app)
	if service == nil then return end
	place.top = canvas.store.top
	local entry = service:current()
	if entry == nil then return saying(place, canvas, "Nothing is playing") end
	local lyrics = entry.lyrics
	if entry.state ~= "found" or lyrics == nil then
		if entry.retryAt ~= nil then service:drawAt(entry.retryAt) end
		return saying(place, canvas, entry.state == "looking" and "Looking for lyrics…" or entry.state == "instrumental" and "Instrumental" or entry.state == "offline" and "Could not reach any source of lyrics" or "No lyrics found")
	end
	prepare(place, lyrics, canvas.width, canvas.height)

	local now, player, values = time.now(), app.services.playback.player, app.services.settings.values
	local since = math.min(0.1, math.max(0, now - place.drawnAt))
	place.drawnAt = now
	local isStill = app.services.motion.clock.reduce or not battery.policy(values.batteryProfile).visualiser
	local width, height, size, side = canvas.width, canvas.height, place.size, sideOf(place.look)
	local lines, tops, bottoms = lyrics.lines, place.tops, place.bottoms
	local tall = size * LINE
	local isSingle = lyrics.isSynced and height < tall * 2.3
	local seconds, on = 0, 0
	if lyrics.isSynced then
		seconds = service:position(entry)
		on = service.lineAt(lines, seconds)
	end

	local isAlone = now < place.aloneUntil
	if not lyrics.isSynced then
		place.offset = math.max(0, math.min(math.max(0, place.total - height), place.offset))
	elseif isAlone then
		service:drawAt(place.aloneUntil)
	else
		local at = math.max(1, on)
		local line, first, last = assert(lines[at]), assert(tops[at]), assert(bottoms[at])
		local middle = (first + last) / 2
		local wanted = middle - height * (isSingle and 0.5 or MIDDLE)
		if isSingle and last - first > height then
			-- One that is broken goes by with its own rows.
			local own = math.max(0, math.min(1, (seconds - line.at) / math.max(0.1, line.ends - line.at)))
			local count = math.floor((last - first) / tall + 0.5)
			wanted = first + math.min(count - 1, math.floor(own * count)) * tall + tall / 2 - height / 2
		end
		if not place.isSettled or isStill or isSingle or math.abs(wanted - place.offset) > height * 1.5 then
			place.offset, place.isSettled = wanted, true
		else
			place.offset += (wanted - place.offset) * (1 - math.exp(-since * SPEED))
			if math.abs(wanted - place.offset) < 0.4 then place.offset = wanted else service:drawAt(now) end
		end
	end

	local offset, fade = place.offset, isSingle and 1 or math.min(height * 0.2, tall * 2)
	local hovered = 0
	if place.pointerY ~= nil and lyrics.isSynced and not isSingle then
		local y = place.pointerY + offset
		for at = 1, #lines do
			if y >= assert(tops[at]) and y <= assert(bottoms[at]) then hovered = at end
		end
	end
	local clip, left = canvas.store.clip, canvas.store.left
	local right = clip.right
	local color = ("#%06x"):format(bit.band(bit.rshift(bit.bswap(place.ink), 8), 0xFFFFFF))
	for index = 1, #place.rows do
		local row = assert(place.rows[index])
		local y = row.y - offset
		if y > height then break end
		if y + tall > 0 and (not isSingle or row.line == on) then
			-- They come and go at the edges, so nothing is cut through.
			local middle = y + tall / 2
			local edge = isSingle and 1 or math.max(0, math.min(1, middle / fade, (height - middle) / fade))
			if not lyrics.isSynced then edge = math.max(edge, (offset <= 0 and middle < height / 2 or offset >= place.total - height and middle > height / 2) and 1 or 0) end
			local alpha = not lyrics.isSynced and 0.9 or row.line == on and 1 or row.line == hovered and 0.8 or row.line < on and BEHIND or AHEAD
			if row.line == on and row.from ~= nil and not isStill then
				local sung = sungOf(row, seconds)
				local x = (width - row.width) * side / 2
				if sung < row.width then canvasText.draw(canvas, app, place.family, place.weight, row.text, width * side / 2, y, size, lit(place.ink, UNSUNG * edge), side, nil) end
				if sung > 0 then
					clip.right = math.min(right, left + x + (sung >= assert(row.right)[#row.right] and width or sung))
					canvasText.draw(canvas, app, place.family, place.weight, row.text, width * side / 2, y, size, lit(place.ink, edge), side, nil)
					clip.right = right
				end
			else
				canvasText.draw(canvas, app, place.family, place.weight, row.text, width * side / 2, y, size, lit(place.ink, alpha * edge), side, nil)
			end
		end
	end
	if not lyrics.isSynced then return end
	for at = math.max(1, on - 3), math.min(#lines, on + 8) do
		local line = assert(lines[at])
		local y = assert(tops[at]) - offset
		if line.text == "" and y + tall > 0 and y < height and (not isSingle or at == on) then
			local share = at < on and 1 or at > on and 0 or (seconds - line.at) / math.max(0.1, line.ends - line.at)
			local middle = y + tall / 2
			local edge = isSingle and 1 or math.max(0, math.min(1, middle / fade, (height - middle) / fade))
			dots(canvas, place, y, share, edge * (at == on and 1 or AHEAD), color)
		end
	end

	if not player:isPlaying() then return end
	local line, following = lines[on], lines[on + 1]
	if not isStill and line ~= nil and (line.words ~= nil or line.text == "") and seconds < line.ends then
		service:drawAt(now)
	elseif isSingle and line ~= nil and assert(bottoms[on]) - assert(tops[on]) > height then
		service:drawAt(now + 0.1)
	end
	if following ~= nil then service:drawAt(now + math.max(0, following.at - seconds)) end
end

--- Goes to the line that is pressed.
---@param app beat.App
---@param key string
---@return beat.AnyMessage? # What that is
function lyricsView.pressed(app, key)
	local place, service = known[key], serviceOf(app)
	local entry = service ~= nil and service:current() or nil
	local pointer = app.layoutPlugin ~= nil and app.window ~= nil and app.layoutPlugin:pointer(app.window) or nil
	local lyrics = entry?.lyrics
	if place == nil or entry == nil or lyrics == nil or lyrics ~= place.lyrics or not lyrics.isSynced or pointer == nil then return nil end
	local y, near = pointer.y - place.top + place.offset, place.size * 0.3
	for at, line in ipairs(lyrics.lines) do
		if y >= assert(place.tops[at]) - near and y <= assert(place.bottoms[at]) + near then
			place.aloneUntil = 0
			return { type = "seek", seconds = math.max(0, line.at + entry.offset) } --[[@as beat.AnyMessage]]
		end
	end
	return nil
end

---@param app beat.App
---@param key string
---@return beat.components.LyricsPlace
local function placeOf(app, key)
	local place = known[key]
	if place ~= nil and place.app == app then return place end
	local made ---@type beat.components.LyricsPlace
	made = {
		app = app, look = {}, width = 0, height = 0, hasFont = false, rows = {}, tops = {}, bottoms = {}, total = 0, size = 0, offset = 0, isSettled = false, drawnAt = 0, aloneUntil = 0, top = 0,
		ink = 0, family = "", weight = 700, press = { type = "lyrics:press", custom = true, key = key } --[[@as beat.AnyMessage]],
		draw = function(canvas) paint(made, canvas) end,
		scroll = function(by, to)
			made.offset = math.max(-made.height * MIDDLE, math.min(made.total - made.height * 0.5, to or made.offset + (by or 0)))
			made.aloneUntil = time.now() + LEFT_ALONE
			app:refresh()
			return nil
		end,
		-- A canvas is drawn again when the pointer moves on it, so that is all there is to do.
		hover = function(_, y)
			made.pointerY = y
			return nil
		end
	}
	known[key] = made
	return made
end

---@param app beat.App
---@param look beat.components.LyricsLook
---@param width number
---@param height number
---@param key string # Which place this is
---@return wonderland.Element
function lyricsView.view(app, look, width, height, key)
	local place = placeOf(app, key)
	place.look = look
	if place.style == nil or place.width ~= width or place.height ~= height then place.style = sty():w(width):h(height) end
	local layout, window = app.layoutPlugin, app.window
	local pointer = layout ~= nil and window ~= nil and layout:pointer(window) or nil
	if place.pointerY ~= nil and (pointer == nil or pointer.y < place.top or pointer.y > place.top + height) then place.pointerY = nil end
	local made = div():style(place.style):canvas(place.draw):onMouseMove(place.hover):onClick(place.press)
	-- What fits is not to take the wheel from the page it is on.
	local lyrics = place.lyrics
	if lyrics ~= nil and place.total > height and height > place.size * LINE * 2.3 then made:scroll(0):onScroll(place.scroll) end
	return made
end

return lyricsView
