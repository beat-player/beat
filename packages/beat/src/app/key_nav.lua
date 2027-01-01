-- The app without a mouse: what can be pressed is found in the screen that is laid out, so a page, a plugin or a skin
-- says nothing about it and is reached all the same. A key moves a ring to the nearest thing that way, or along
-- the order they are in, and another presses it as the pointer would. Nothing here runs until such a key is pressed, and
-- a press of the mouse takes the ring away again.
local bit = require("bit")
local wonderland = require("wonderland")
local elements = require("wonderland.element")
local keymap = require("beat.app.services.keyboard.keymap")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local pointers, messages, handlers = elements.pointers, elements.messages, elements.handlers
local TEXT_INPUT, MULTILINE, SLIDE, DRAGS, BLOCKS = elements.TEXT_INPUT, elements.MULTILINE, elements.SLIDE, elements.DRAGS, elements.BLOCKS

-- Over everything else on the screen, a panel over a panel included.
local LAYER_Z = 900
-- What a thing has to show of itself to be gone to, in pixels.
local LEAST_SEEN = 6
-- The part of its way a slider goes with one key.
local SLIDER_STEPS = 20
-- Letters for the labels, the ones under the fingers first.
local HINT_LETTERS = "sadfjklewcmpgh"
-- A style is kept for every place something is drawn at, so labels are put on a grid of these.
local HINT_GRID = 4
-- How many pages are remembered with what the ring was on.
local MAX_PLACES = 40

-- A press on these isn't one of something: the ground behind a panel, the panel itself, and the window's own buttons, which
-- the desktop has keys for.
local PASSED_OVER = { dismiss = "ground", keep = "panel", windowAction = "window" }

---@class beat.KeyNav.Pane # A box that scrolls
---@field left number
---@field top number
---@field right number
---@field bottom number
---@field scroll number
---@field max number # How far it goes, nought where everything is shown
---@field onscroll number

---@class beat.KeyNav.Target
---@field kind "press"|"slider"|"field"
---@field element wonderland.Element
---@field keys beat.KeyNav.Keys?
---@field mark string # What pressing it does, which is what it is known by from one screen to the next
---@field left number
---@field top number
---@field right number
---@field bottom number
---@field radius number
---@field pane beat.KeyNav.Pane?
---@field isSeen boolean # Enough of it is inside of its pane
---@field x number # A point of it that is it, and not something on it
---@field y number
---@field z number
---@field order number

--- What the keys do with something that isn't simply clicked, which it is given as its `data`.
---@class beat.KeyNav.Keys
---@field press beat.AnyMessage
---@field remove beat.AnyMessage?
---@field move (fun(by: number): beat.AnyMessage)? # Up or down among its like

---@class beat.KeyNav.Place # What the ring is on, or was
---@field mark string
---@field x number # Where its middle was last
---@field y number

---@class beat.KeyNav.Scan
---@field frame number # The screen it was made of
---@field targets beat.KeyNav.Target[] # In the order a screen is read in
---@field panes beat.KeyNav.Pane[]

---@class beat.KeyNav.Hint
---@field label string
---@field target beat.KeyNav.Target

---@class beat.KeyNav
---@field app beat.App
---@field keyboard beat.KeyboardService # Which key does what
---@field isShown boolean # Whether the ring is
---@field isLoose boolean # It is on the first thing there is, and nobody has put it there
---@field place beat.KeyNav.Place?
---@field context string? # The page and the panels `place` is on
---@field places table<string, beat.KeyNav.Place>
---@field placeCount number
---@field scanned beat.KeyNav.Scan?
---@field hints beat.KeyNav.Hint[]?
---@field typed string # Of a label
---@field pending string? # The first key of a pair
---@field count string # The number before a key
---@field awaited ("start"|"end"|"seen"|"up"|"down")? # Where a page is gliding to, for the ring to follow once it is there
---@field found { frame: number, target: beat.KeyNav.Target? }? # What the ring is on in this screen
---@field drawing (fun(canvas: wonderland.Canvas))?
local KeyNav = {}
KeyNav.__index = KeyNav

---@param app beat.App
---@param keyboard beat.KeyboardService
---@return beat.KeyNav
function KeyNav.new(app, keyboard)
	return setmetatable({ app = app, keyboard = keyboard, isShown = false, isLoose = false, places = {}, placeCount = 0, typed = "", count = "" }, KeyNav)
end

-- ── what there is ───────────────────────────────────────────────

--- What a message does, in one line: its own values and those of the page it goes to. Two screens make their messages
--- anew, and the same button of both has the same line.
---@param message unknown
---@return string
local function markOf(message)
	if type(message) ~= "table" then return tostring(message) end
	local parts = {}
	for key, value in pairs(message --[[@as table<string, any>]]) do
		local kind = type(value)
		if kind == "string" or kind == "number" then
			parts[#parts + 1] = key .. "=" .. value
		elseif kind == "table" and value.kind ~= nil then
			parts[#parts + 1] = key .. "=(" .. markOf(value) .. ")"
		elseif kind == "table" and value.id ~= nil then
			parts[#parts + 1] = key .. "#" .. tostring(value.id)
		end
	end
	-- A switch says what it is about to be, which is another thing every time it is pressed, so true and false are left out.
	table.sort(parts)
	return table.concat(parts, ";")
end

---@param ctx wonderland.plugin.Layout.Context
---@return beat.KeyNav.Scan
local function scan(ctx)
	local screen = assert(ctx.screen)
	local targets, panes = {}, {} ---@type beat.KeyNav.Target[], beat.KeyNav.Pane[]
	-- Everything that takes a press, which may be on top of something else that does.
	local covers = {} ---@type { left: number, top: number, right: number, bottom: number, z: number, order: number }[]
	local order = 0
	local whole = screen:node(assert(ctx.root))
	local rootArea = whole.width * whole.height

	---@param index number
	---@param parentX number
	---@param parentY number
	---@param parentZ number
	---@param pane beat.KeyNav.Pane?
	local function visit(index, parentX, parentY, parentZ, pane)
		local node = screen:node(index)
		if node.visible == 0 then return end
		order += 1
		local left, top, z = parentX + node.x, parentY + node.y, math.max(node.zIndex, parentZ)
		local right, bottom = left + node.width, top + node.height
		local element = pointers[node.element]
		if element ~= nil then
			local flags = element.flags
			local mark, kind ---@type string?, ("press"|"slider"|"field")?
			if bit.band(flags, TEXT_INPUT) ~= 0 then
				kind, mark = "field", "field:" .. tostring(elements.nameOf(element))
			elseif element.onclick ~= 0 then
				local message = messages[element.onclick]
				local isGround = message ~= nil and PASSED_OVER[(message --[[@as { type: string }]]).type]
				-- A button that closes says the same as the ground behind a panel does.
				if isGround == "ground" and node.width * node.height < rootArea / 8 then isGround = nil end
				if type(message) == "table" and not isGround then kind, mark = "press", markOf(message) end
			elseif bit.band(flags, SLIDE) ~= 0 then
				kind, mark = "slider", "slider"
			end
			local keys = elements.dataOf(element) --[[@as beat.KeyNav.Keys?]]
			if type(keys) ~= "table" or keys.press == nil then keys = nil end
			if keys ~= nil then kind, mark = "press", markOf(keys.press) end
			if kind ~= nil or element.onclick ~= 0 or element.onmousedown ~= 0 or bit.band(flags, bit.bor(BLOCKS, DRAGS)) ~= 0 then
				covers[#covers + 1] = { left = left, top = top, right = right, bottom = bottom, z = z, order = order }
			end
			if kind ~= nil and node.width > 0 and node.height > 0 then
				targets[#targets + 1] = {
					kind = kind, element = element, mark = assert(mark), left = left, top = top, right = right, bottom = bottom, radius = node.radius, keys = keys,
					pane = pane, isSeen = true, x = 0, y = 0, z = z, order = order
				}
			end
		end
		if node.scrolls ~= 0 then
			local bar = screen.bars ~= nil and element ~= nil and element.onscroll ~= 0 and screen.bars[index - 1] or nil
			local inside = {
				left = math.max(left, pane ~= nil and pane.left or 0), top = math.max(top, pane ~= nil and pane.top or 0),
				right = math.min(right, pane ~= nil and pane.right or math.huge), bottom = math.min(bottom, pane ~= nil and pane.bottom or math.huge),
				scroll = node.scroll, max = bar ~= nil and bar.max or 0, onscroll = element ~= nil and element.onscroll or 0
			}
			-- One that only cuts off is part of the one around it, as far as scrolling goes.
			if inside.max <= 0 and pane ~= nil then inside.scroll, inside.max, inside.onscroll = pane.scroll, pane.max, pane.onscroll end
			pane = inside
			panes[#panes + 1] = inside
		end
		for child = 0, node.childCount - 1 do visit(screen.childIndices[node.firstChild + child - 1], left, top, z, pane) end
	end
	visit(assert(ctx.root), 0, 0, 0, nil)

	--- Whether a press at this point would be one of this.
	---@param target beat.KeyNav.Target
	---@param x number
	---@param y number
	---@return boolean
	local function isOnTop(target, x, y)
		for _, cover in ipairs(covers) do
			if (cover.z > target.z or cover.z == target.z and cover.order > target.order)
				and x >= cover.left and x <= cover.right and y >= cover.top and y <= cover.bottom then
				return false
			end
		end
		return true
	end

	local width, height = screen:node(assert(ctx.root)).width, screen:node(assert(ctx.root)).height
	local kept = {} ---@type beat.KeyNav.Target[]
	for _, target in ipairs(targets) do
		local pane = target.pane
		local left, top = math.max(target.left, pane ~= nil and pane.left or 0), math.max(target.top, pane ~= nil and pane.top or 0)
		local right, bottom = math.min(target.right, pane ~= nil and pane.right or width, width), math.min(target.bottom, pane ~= nil and pane.bottom or height, height)
		if right - left >= LEAST_SEEN and bottom - top >= LEAST_SEEN then
			local wide, tall = right - left, bottom - top
			for _, at in ipairs({ 0.5, 0.25, 0.75, 0.06, 0.94 }) do
				for _, down in ipairs({ 0.5, 0.15, 0.85 }) do
					if target.x == 0 and isOnTop(target, left + wide * at, top + tall * down) then target.x, target.y = left + wide * at, top + tall * down end
				end
			end
			if target.x ~= 0 then kept[#kept + 1] = target end
		elseif pane ~= nil and pane.max > 0 and target.right > pane.left and target.left < pane.right and isOnTop(target, (pane.left + pane.right) / 2, (pane.top + pane.bottom) / 2) then
			-- Further along in its list, which goes there when it is next.
			target.isSeen = false
			target.x, target.y = (target.left + target.right) / 2, (target.top + target.bottom) / 2
			kept[#kept + 1] = target
		end
	end
	return { frame = elements.frame(), targets = kept, panes = panes }
end

---@private
---@return beat.KeyNav.Scan?
function KeyNav:scan()
	local layout, window = self.app.layoutPlugin, self.app.window
	local ctx = layout ~= nil and window ~= nil and layout.contexts[window] or nil
	if ctx == nil or ctx.screen == nil or ctx.root == nil then return nil end
	local known = self.scanned
	if known == nil or known.frame ~= elements.frame() then
		known = scan(ctx)
		self.scanned = known
	end
	return known
end

--- The page that is showing and the panels over it, as one name.
---@private
---@return string
function KeyNav:contextName()
	local parts = { self.app.navigator:key() }
	for _, overlay in ipairs(self.app.overlays) do parts[#parts + 1] = overlay.name end
	return table.concat(parts, "|")
end

--- Where the page is: the largest box that scrolls, or the largest there is.
---@param found beat.KeyNav.Scan
---@return beat.KeyNav.Pane?
local function mainPane(found)
	local best, most = nil, 0 ---@type beat.KeyNav.Pane?, number
	for _, pane in ipairs(found.panes) do
		local isReached = false
		for _, target in ipairs(found.targets) do
			if target.pane == pane then isReached = true break end
		end
		local area = (pane.right - pane.left) * (pane.bottom - pane.top)
		if isReached and area > most then best, most = pane, area end
	end
	return best
end

---@param found beat.KeyNav.Scan
---@return beat.KeyNav.Target?
local function firstOf(found)
	local pane = mainPane(found)
	for _, target in ipairs(found.targets) do
		if target.isSeen and target.pane == pane then return target end
	end
	return found.targets[1]
end

---@param target beat.KeyNav.Target
---@return number x
---@return number y
local function middle(target) return (target.left + target.right) / 2, (target.top + target.bottom) / 2 end

--- What the ring is on in the screen as it is now.
---@private
---@return beat.KeyNav.Target?
function KeyNav:current()
	local found = self:scan()
	if found == nil then return nil end
	-- A frame that only moves what is drawn in it is the same screen.
	local known = self.found
	if known ~= nil and known.frame == found.frame then return known.target end
	local target = self:find(found)
	self.found = { frame = found.frame, target = target }
	return target
end

---@private
---@param found beat.KeyNav.Scan
---@return beat.KeyNav.Target?
function KeyNav:find(found)
	local context = self:contextName()
	if context ~= self.context then
		-- Somewhere else: where the ring was the last time, or on the first thing.
		self.context, self.place = context, self.places[context]
		self.isLoose = self.place == nil
	end
	if self.isLoose then
		local first = firstOf(found)
		if first ~= nil then self:put(first, true) end
		return first
	end
	local place = self.place
	if place == nil then return nil end
	local best, least = nil, math.huge ---@type beat.KeyNav.Target?, number
	for _, target in ipairs(found.targets) do
		if target.mark == place.mark then
			local x, y = middle(target)
			local distance = math.abs(x - place.x) + math.abs(y - place.y)
			if distance < least then best, least = target, distance end
		end
	end
	if best == nil then
		-- It is gone: what is where it was.
		for _, target in ipairs(found.targets) do
			local x, y = middle(target)
			local distance = math.abs(x - place.x) + math.abs(y - place.y)
			if target.isSeen and distance < least then best, least = target, distance end
		end
	end
	if best ~= nil then place.mark, place.x, place.y = best.mark, middle(best) end
	return best
end

---@private
---@param target beat.KeyNav.Target
---@param isLoose boolean?
function KeyNav:put(target, isLoose)
	local x, y = middle(target)
	self.place, self.found = { mark = target.mark, x = x, y = y }, nil
	self.isLoose = isLoose == true
	local context = self.context
	if context == nil or self.isLoose then return end
	if self.places[context] == nil then
		if self.placeCount >= MAX_PLACES then self.places, self.placeCount = {}, 0 end
		self.placeCount += 1
	end
	self.places[context] = self.place
end

-- ── going there ─────────────────────────────────────────────────

--- Moves a pane, as far as it goes.
---@private
---@param pane beat.KeyNav.Pane
---@param to number
function KeyNav:scrollTo(pane, to)
	local answer = handlers[pane.onscroll]
	if answer == nil then return end
	local message = answer(nil, math.max(0, math.min(pane.max, to)))
	if type(message) ~= "table" then return end
	-- The keys glide there. What is dragged is there at once.
	if message.type == "scroll" then message.glide = true end
	self.app:act(message)
end

--- Has the pane of this show all of it, with a little of what is next to it.
---@private
---@param target beat.KeyNav.Target
function KeyNav:reveal(target)
	local pane = target.pane
	if pane == nil or pane.max <= 0 then return end
	local room = math.min(40, math.max(0, (pane.bottom - pane.top - (target.bottom - target.top)) / 2))
	local over, under = pane.top + room - target.top, target.bottom - (pane.bottom - room)
	if over > 0 then
		self:scrollTo(pane, pane.scroll - over)
	elseif under > 0 then
		self:scrollTo(pane, pane.scroll + math.min(under, target.top - pane.top))
	end
end

---@alias beat.KeyNav.Way "left"|"right"|"up"|"down"

--- The next thing that way: near first, and then level with this. Something of about the same size wins over what is around or
--- inside of it, so down from a button in a row is the same button of the next row. What is on a card is for Tab and labels.
---@param targets beat.KeyNav.Target[]
---@param from beat.KeyNav.Target
---@param way beat.KeyNav.Way
---@return beat.KeyNav.Target?
local function nextOf(targets, from, way)
	local isAcross = way == "left" or way == "right"
	local isForward = way == "right" or way == "down"
	-- As if it were always to the right, of a box with a start and an end that way, and a top and a bottom across it.
	---@param target beat.KeyNav.Target
	local function box(target)
		local first, last, low, high = target.left, target.right, target.top, target.bottom
		if not isAcross then first, last, low, high = low, high, first, last end
		if not isForward then first, last = -last, -first end
		return first, last, low, high
	end
	local first, last, low, high = box(from)
	local best, least = nil, math.huge ---@type beat.KeyNav.Target?, number
	for _, target in ipairs(targets) do
		if target ~= from and (target.isSeen or target.pane == from.pane or not from.isSeen) then
			local one, two, under, over = box(target)
			local isInside = one >= first and two <= last and under >= low and over <= high
			-- Into what is on it from the side it starts at, and otherwise past where it ends.
			-- Only a row is gone into: the play button on a cover is not what is next to that cover.
			local isEntered = isInside and isAcross and last - first > (high - low) * 3
			local distance = isInside and one - first or one - last
			if isEntered or not isInside and (one + two > first + last and one >= last - math.min(two - one, last - first) * 0.4) then
				local aside = math.max(0, under - high, low - over)
				local off = math.abs((under + over) - (low + high)) / 2
				local size = math.abs((over - under) - (high - low))
				local score = math.max(0, distance) + aside * 3 + off * (isAcross and 0.6 or 0.15) + size * (isAcross and 0 or 0.12)
				-- A list is gone through before it is left.
				if target.pane ~= from.pane then score += 60 end
				if score < least then best, least = target, score end
			end
		end
	end
	return best
end

KeyNav.nextOf = nextOf
KeyNav.markOf = markOf

--- Moves a list on that only has the rows that are seen, where there are more of them that way. The ring goes to the next
--- one once it is there.
---@private
---@param from beat.KeyNav.Target
---@param way beat.KeyNav.Way
---@return boolean
function KeyNav:scrollOn(from, way)
	local pane = from.pane
	if pane == nil or pane.max <= 0 then return false end
	local tall = math.max(24, from.bottom - from.top)
	if way == "up" and pane.scroll > 0.5 then
		self:scrollTo(pane, pane.scroll - tall * 1.5)
	elseif way == "down" and pane.scroll < pane.max - 0.5 then
		self:scrollTo(pane, pane.scroll + tall * 1.5)
	else
		return false
	end
	self.awaited = way
	return true
end

---@private
---@param way beat.KeyNav.Way
---@param count number
function KeyNav:move(way, count)
	local from = self:current()
	local found = self:scan()
	if found == nil then return end
	if from == nil or not self.isShown or not from.isSeen and from.pane == nil then
		-- The first of these keys shows where it is.
		self.isShown = true
		if from == nil or not from.isSeen then
			local first = firstOf(found)
			if first ~= nil then self:put(first) end
		else
			self.isLoose = false
			self:put(from)
		end
		self.app:refresh()
		return
	end
	for _ = 1, count do
		local target = nextOf(found.targets, from, way)
		if (target == nil or target.pane ~= from.pane) and self:scrollOn(from, way) then break end
		if target == nil then
			-- Nothing more to press, and still something to see.
			local pane = from.pane
			if pane ~= nil and pane.max > 0 and (way == "up" or way == "down") then self:scrollTo(pane, pane.scroll + (way == "down" and 1 or -1) * 120) end
			break
		end
		from = target
	end
	self:put(from)
	self:reveal(from)
	self.app:refresh()
end

--- Along the order they are in, and round.
---@private
---@param by number
function KeyNav:step(by)
	local from, found = self:current(), self:scan()
	if found == nil or #found.targets == 0 then return end
	local target = firstOf(found)
	if from ~= nil and self.isShown then
		for at, one in ipairs(found.targets) do
			if one == from then target = found.targets[(at - 1 + by) % #found.targets + 1] end
		end
		if from.isSeen and (target == nil or target.pane ~= from.pane) and self:scrollOn(from, by > 0 and "down" or "up") then return end
		-- Round, in a list that only has what is seen.
		local pane = from.pane
		if target ~= nil and pane ~= nil and target.pane == pane and (target.order < from.order) == (by > 0) and pane.max > 0 then
			self:goToEnd(by < 0)
			return
		end
	end
	if target == nil then return end
	self.isShown = true
	self:put(target)
	self:reveal(target)
	-- A field that is come to this way is typed in, as everywhere.
	if target.kind == "field" and target.isSeen then self:press(target, 1) end
	self.app:refresh()
end

--- To the first or the last thing of the page.
---@private
---@param isEnd boolean
function KeyNav:goToEnd(isEnd)
	local found = self:scan()
	if found == nil then return end
	local from = self:current()
	local pane = from ~= nil and self.isShown and from.pane or mainPane(found)
	if pane == nil then return end
	self.isShown = true
	self:scrollTo(pane, isEnd and pane.max or 0)
	-- What is there is drawn once the page has come to it, so the ring is put where the page ends.
	local last ---@type beat.KeyNav.Target?
	for _, target in ipairs(found.targets) do
		if target.pane == pane and (isEnd or last == nil) then last = target end
	end
	if last ~= nil then self:put(last) end
	if pane.max > 0 then self.awaited = isEnd and "end" or "start" end
	self.app:refresh()
end

--- Presses it, as the pointer would: with what is over it, and with all that a press does besides.
---@private
---@param target beat.KeyNav.Target
---@param button number
function KeyNav:press(target, button)
	local app, keys = self.app, target.keys
	if keys ~= nil then
		if button == 1 then app:act(keys.press) end
		return
	end
	local layout, window = app.layoutPlugin, app.window
	local ctx = layout ~= nil and window ~= nil and layout.contexts[window] or nil
	if layout == nil or window == nil or ctx == nil then return end
	local pointer = ctx.pointer
	local before = pointer ~= nil and { x = pointer.x, y = pointer.y, pressed = pointer.pressed } or nil
	---@param name string
	local function send(name)
		---@type wonderland.Event
		local event = { name = name --[[@as "mousePress"]], window = window --[[@as winit.Window]], x = target.x, y = target.y, button = button }
		local message = layout:event(event)
		if type(message) == "table" and message.type ~= "_inputRefresh" then app:update(message, window --[[@as winit.Window]]) end
	end
	send("mousePress")
	send("mouseRelease")
	-- The pointer is still where it was, and a second press of the key is no double click.
	ctx.pointer, ctx.lastPressTime = before, nil
	app:refresh()
end

--- Moves the slider the ring is on.
---@private
---@param target beat.KeyNav.Target
---@param by number # In steps, to the right or down
---@return boolean
function KeyNav:slide(target, by)
	local element = target.element
	local change = handlers[element.onchange]
	if change == nil then return false end
	local value = math.max(element.min, math.min(element.max, element.sliderValue + by * (element.max - element.min) / SLIDER_STEPS))
	local message = change(value)
	if type(message) == "table" then self.app:update(message, self.app.window --[[@as winit.Window?]]) end
	self.app:refresh()
	return true
end

-- ── labels ──────────────────────────────────────────────────────

--- Puts a label on everything there is to press.
---@private
function KeyNav:showHints()
	local found = self:scan()
	if found == nil then return end
	local seen = {} ---@type beat.KeyNav.Target[]
	for _, target in ipairs(found.targets) do
		if target.isSeen then seen[#seen + 1] = target end
	end
	local letters = #HINT_LETTERS
	local length = 1
	while letters ^ length < #seen do length += 1 end
	local hints = {} ---@type beat.KeyNav.Hint[]
	for at, target in ipairs(seen) do
		local label, rest = "", at - 1
		for _ = 1, length do
			local letter = rest % letters
			label = label .. HINT_LETTERS:sub(letter + 1, letter + 1)
			rest = math.floor(rest / letters)
		end
		hints[at] = { label = label, target = target }
	end
	self.hints, self.typed = hints, ""
	self.app:refresh()
end

---@private
---@param key string
---@param hasShift boolean
function KeyNav:typeHint(key, hasShift)
	local hints = self.hints
	if hints == nil then return end
	if key == "backspace" and self.typed ~= "" then
		self.typed = self.typed:sub(1, -2)
	elseif #key == 1 and HINT_LETTERS:find(key, 1, true) ~= nil then
		self.typed = self.typed .. key
		local left = 0
		for _, hint in ipairs(hints) do
			if hint.label == self.typed then
				self.hints = nil
				self.context = self:contextName()
				self:put(hint.target)
				self.isShown = true
				-- With Shift it is the menu.
				self:press(hint.target, hasShift and 3 or 1)
				return
			elseif hint.label:sub(1, #self.typed) == self.typed then
				left += 1
			end
		end
		if left == 0 then self.hints = nil end
	else
		self.hints = nil
	end
	self.app:refresh()
end

-- ── keys ────────────────────────────────────────────────────────

---@type table<string, beat.KeyNav.Way>
local WAYS = { left = "left", right = "right", up = "up", down = "down" }
-- The ones that are as often as a number before them says.
local REPEATED = { next = true, previous = true }

---@param template beat.AnyMessage
---@return beat.AnyMessage
local function copyOf(template)
	local message = {}
	for key, value in pairs(template) do message[key] = value end
	return message --[[@as beat.AnyMessage]]
end

--- Tab, which the screen would take for going through its fields, and the way out of a field.
---@param event beat.AppEvent
---@return boolean # Whether the key was for this
function KeyNav:before(event)
	local app = self.app
	local layout, window = app.layoutPlugin, app.window
	if layout == nil or window == nil or app.navigator == nil then return false end
	local key, modifiers = event.key, event.modifiers
	-- The settings wait for a key to be pressed, whichever it is.
	if self.keyboard:take(event) then
		app:refresh()
		return true
	end
	if key ~= "tab" and key ~= "down" then return false end
	local field = layout:getFocusedId(window)
	if key == "down" then
		if field == nil then return false end
		-- From a field of one line, as a search is, down is what was found.
		local element = layout:getCaret(window)
		if element == nil or bit.band(element.flags, MULTILINE) ~= 0 then return false end
	end
	local found = self:scan()
	if found == nil then return false end
	if field ~= nil then
		for _, target in ipairs(found.targets) do
			if target.mark == "field:" .. field then
				self.context = self:contextName()
				self:put(target)
				self.isShown = true
			end
		end
		layout:setFocus(window, nil)
	end
	self.hints, self.pending, self.count = nil, nil, ""
	if key == "down" then self:move("down", 1) else self:step(modifiers ~= nil and modifiers.shift and -1 or 1) end
	return true
end

--- Does what a key is for. Answers whether it did: what the ring is needed for does nothing without one.
---@private
---@param action string
---@param count number
---@return boolean
function KeyNav:run(action, count)
	local app = self.app
	local way = WAYS[action]
	if way ~= nil then return self:go(way, count) end
	if action == "volumeUp" or action == "volumeDown" then
		app:act({ type = "volume", value = math.max(0, math.min(1, app.services.settings.values.volume + (action == "volumeUp" and 0.05 or -0.05))) })
	elseif action == "labels" then
		self:showHints()
	elseif action == "first" or action == "last" then
		self:goToEnd(action == "last")
	elseif action == "halfDown" or action == "halfUp" then
		self:page(action == "halfDown" and 0.5 or -0.5)
	elseif action == "queue" then
		-- It is a panel of what is playing.
		if app:overlay("now_playing") == nil then app:act({ type = "open", overlay = "now_playing" }) end
		app:act({ type = "toggleQueue" })
	elseif action == "press" or action == "menu" then
		local target = self.isShown and self:current() or nil
		if target == nil or not target.isSeen then return false end
		self:press(target, action == "press" and 1 or 3)
	elseif action == "remove" or action == "moveUp" or action == "moveDown" then
		local target = self.isShown and self:current() or nil
		local keys = target ~= nil and target.keys or nil
		if keys == nil then return false end
		if action == "remove" then
			if keys.remove ~= nil then app:act(keys.remove) end
		elseif keys.move ~= nil then
			app:act(keys.move(action == "moveDown" and 1 or -1))
		end
	else
		local message = assert(keymap.actions[action]).message
		if message == nil then return false end
		for _ = 1, REPEATED[action] and math.min(count, 50) or 1 do app:act(copyOf(message)) end
	end
	return true
end

--- Moves the ring, or the slider it is on.
---@private
---@param way beat.KeyNav.Way
---@param count number
---@return boolean
function KeyNav:go(way, count)
	local target = self.isShown and self:current() or nil
	if target ~= nil and target.kind == "slider" then
		local isSideways = way == "left" or way == "right"
		local isAcross = target.right - target.left >= target.bottom - target.top
		if isAcross == isSideways and self:slide(target, ((way == "right" or way == "down") and 1 or -1) * count) then return true end
	end
	self:move(way, count)
	return true
end

--- Scrolls by a part of what is seen, down or up.
---@private
---@param by number
function KeyNav:page(by)
	local found = self:scan()
	local from = self:current()
	local pane = found ~= nil and (from ~= nil and self.isShown and from.pane or mainPane(found)) or nil
	if pane == nil or pane.max <= 0 then return end
	self:scrollTo(pane, pane.scroll + (pane.bottom - pane.top) * by)
	self.awaited = "seen"
	self.app:refresh()
end

--- A key nothing else took.
---@param event beat.AppEvent
---@return boolean # Whether it was for this
function KeyNav:key(event)
	local app = self.app
	local key, modifiers = event.key --[[@as string]], event.modifiers
	local hasShift = modifiers ~= nil and modifiers.shift == true
	if self.hints ~= nil then
		if not keymap.isModifier(key) then self:typeHint(key:lower(), hasShift) end
		return true
	end
	if keymap.isModifier(key) then return false end

	local map = self.keyboard.map
	local written = keymap.written(event)
	local pending = self.pending
	local count = math.max(1, math.min(500, tonumber(self.count) or 1))
	if pending ~= nil then
		self.pending, self.count = nil, ""
		local action = map.actions[pending .. " " .. written]
		if action ~= nil then
			-- Where it goes to is gone through by keys too.
			self.isShown = true
			self:run(action, count)
		end
		return true
	end
	if map.template.counts and written:find("^%d$") ~= nil and (written ~= "0" or self.count ~= "") then
		self.count = (self.count .. written):sub(-3)
		return true
	end
	self.count = ""

	-- An arrow is the template's until there is a ring, and the ring's from then on.
	local isArrow = WAYS[written] ~= nil
	local action = map.actions[written]
	if action ~= nil and not (isArrow and self.isShown) then
		-- A plugin somebody added has asked for a key of its own, unless they gave it to something else themselves.
		if self.keyboard:changed()[action] == nil and app.registry:hasOwnKey(written) then return false end
		return self:run(action, count)
	end
	if map.starts[written] then
		self.pending = written
		return true
	end
	if isArrow then
		-- Without one, those to the sides are for the song.
		if not self.isShown and (written == "left" or written == "right") then return false end
		return self:go(assert(WAYS[written]), count)
	elseif written == "return" and self.isShown then
		local target = self:current()
		if target == nil then return false end
		self.isLoose = false
		self:put(target)
		if not target.isSeen then self:reveal(target) return true end
		self:press(target, 1)
		return true
	elseif written == "return" and #app.overlays == 0 and not self:isInField() then
		app:act({ type = "openSearch" })
		return true
	elseif written == "menu" or written == "shift+f10" then
		return self:run("menu", 1)
	elseif written == "escape" and self.isShown and map.hasArrows and #app.overlays == 0 then
		self:pressed()
		return true
	elseif written == "page-down" or written == "page-up" then
		self:page(written == "page-down" and 0.9 or -0.9)
		return true
	elseif written == "home" or written == "end" then
		self:goToEnd(written == "end")
		return true
	elseif map.isTyping and #app.overlays == 0 and not app.registry:hasOwnKey(written) then
		return self:type(event)
	end
	return false
end

---@private
---@return boolean
function KeyNav:isInField()
	local layout, window = self.app.layoutPlugin, self.app.window
	return layout ~= nil and window ~= nil and layout:getFocusedId(window) ~= nil
end

--- Something typed where nothing takes it is the start of a search.
---@private
---@param event beat.AppEvent
---@return boolean # Whether it was something to write
function KeyNav:type(event)
	local app, typed, modifiers = self.app, event.text, event.modifiers
	local layout, window = app.layoutPlugin, app.window
	if typed == nil or typed:byte() == nil or typed:byte() <= 32 or typed:byte() == 127 or layout == nil or window == nil then return false end
	if modifiers ~= nil and (modifiers.ctrl or modifiers.alt or modifiers.super) then return false end
	local page = app.navigator.page
	-- What was searched for the last time makes way for it, unless that is what is on the screen.
	local isOpen = page.kind == "search" or app.registry:page(page.kind).search ~= nil
	app:act({ type = "openSearch" })
	-- The field may only be there from now on, and it is the one to take the letter.
	layout:refreshView(window)
	page = app.navigator.page
	local search = app.registry:page(page.kind).search
	local length = search ~= nil and #search.value(app, page) or #app.services.search.query
	if isOpen then layout:setCaret(window, 0, length) else layout:setCaret(window, 0, length, 0, 0) end
	app:act(layout:key(window, event.key --[[@as string]], modifiers, typed))
	return true
end

--- The pointer is in use.
function KeyNav:pressed()
	self.pending, self.count = nil, ""
	if not self.isShown and self.hints == nil then return end
	self.isShown, self.hints = false, nil
	self.app:refresh()
end

-- ── what is drawn ───────────────────────────────────────────────

--- A line around a box with round corners.
---@param canvas wonderland.Canvas
---@param left number
---@param top number
---@param right number
---@param bottom number
---@param radius number
---@param thickness number
---@param colour string|wonderland.Color
local function outline(canvas, left, top, right, bottom, radius, thickness, colour)
	radius = math.max(0, math.min(radius, (right - left) / 2, (bottom - top) / 2))
	canvas:rect(left + radius, top, right - left - radius * 2, thickness, colour)
	canvas:rect(left + radius, bottom - thickness, right - left - radius * 2, thickness, colour)
	canvas:rect(left, top + radius, thickness, bottom - top - radius * 2, colour)
	canvas:rect(right - thickness, top + radius, thickness, bottom - top - radius * 2, colour)
	if radius <= 0 then return end
	local middleOf, steps = radius - thickness / 2, math.max(3, math.min(10, math.ceil(radius / 3)))
	for corner = 0, 3 do
		local x, y = (corner == 0 or corner == 3) and right - radius or left + radius, corner < 2 and bottom - radius or top + radius
		local lastX, lastY = x + math.cos(corner * math.pi / 2) * middleOf, y + math.sin(corner * math.pi / 2) * middleOf
		for at = 1, steps do
			local angle = (corner + at / steps) * math.pi / 2
			local nextX, nextY = x + math.cos(angle) * middleOf, y + math.sin(angle) * middleOf
			canvas:line(lastX, lastY, nextX, nextY, thickness, colour)
			lastX, lastY = nextX, nextY
		end
	end
end

--- The ring where its thing is now, which is asked while the frame is drawn: a page that glides takes it along.
---@private
---@param canvas wonderland.Canvas
function KeyNav:draw(canvas)
	if not self.isShown or self.hints ~= nil then return end
	local target = self:current()
	if target == nil then return end
	local theme = self.app.services.appearance.theme
	local thickness = math.max(2, theme:px(2))
	local out = thickness + math.max(1, theme:px(1))
	local pane = target.pane
	local left = math.max(target.left - out, pane ~= nil and pane.left or 0)
	local top = math.max(target.top - out, pane ~= nil and pane.top or 0)
	local right = math.min(target.right + out, pane ~= nil and pane.right or canvas.width, canvas.width)
	local bottom = math.min(target.bottom + out, pane ~= nil and pane.bottom or canvas.height, canvas.height)
	if right - left < thickness * 2 or bottom - top < thickness * 2 then return end
	local radius = math.min(target.radius, (target.bottom - target.top) / 2, (target.right - target.left) / 2)
	-- One of the ground under the accent's, which shows on something that is of the accent's color itself.
	outline(canvas, left, top, right, bottom, radius + out, thickness + math.max(1, theme:px(1)), theme:color("bg"))
	outline(canvas, left, top, right, bottom, radius + out, thickness, theme:color("accent"))
end

--- The screen with the ring or the labels over it.
---@param screen wonderland.Element
---@return wonderland.Element
function KeyNav:over(screen)
	local theme = self.app.services.appearance.theme
	local root = div():style(sty():fill()):children(screen)
	local hints = self.hints
	if hints == nil then
		local draw = self.drawing
		if draw == nil then
			draw = function(canvas) self:draw(canvas) end
			self.drawing = draw
		end
		return root:children(div():style(sty():fill():offset(0, 0):z(LAYER_Z)):canvas(draw))
	end
	local size = theme:type("xs")
	local left = #hints > 0 and #assert(hints[1]).label - #self.typed or 1
	local wide, tall = math.ceil(left * size * 0.85) + theme:px(8), size + theme:px(6)
	local look = sty():row():align("center"):justify("center"):size(wide, tall):radius(theme:px(4)):bg(theme:color("accent")):border(1, theme:color("bg"))
	local words = theme:s():text(size):weight("bold"):fg(theme.accentInk)
	local layer = div():style(sty():fill():offset(0, 0):z(LAYER_Z))
	for _, hint in ipairs(hints) do
		if hint.label:sub(1, #self.typed) == self.typed then
			local target = hint.target
			local x, y = math.floor(math.max(0, target.left) / HINT_GRID) * HINT_GRID, math.floor(math.max(0, target.top) / HINT_GRID) * HINT_GRID
			layer:children(div():style(sty():size(wide, tall):offset(x, y)):children(div():style(look):children(text(hint.label:sub(#self.typed + 1):upper()):style(words))))
		end
	end
	return root:children(layer)
end

--- A page that was sent to its end has come there, so the ring goes to what is at it.
---@param isMoving boolean
---@return boolean # Whether that changed anything
function KeyNav:settle(isMoving)
	local awaited = self.awaited
	if awaited == nil or isMoving then return false end
	self.awaited = nil
	local found, from = self:scan(), self:current()
	if found == nil or not self.isShown then return false end
	if awaited == "up" or awaited == "down" then
		local target = from ~= nil and nextOf(found.targets, from, awaited) or nil
		if from == nil or target == nil or target.pane ~= from.pane then return false end
		self:put(target)
		self:reveal(target)
		return true
	end
	if awaited == "seen" then
		if from == nil or from.isSeen then return false end
		local first = firstOf(found)
		if first ~= nil then self:put(first) end
		return true
	end
	local pane = from ~= nil and from.pane or mainPane(found)
	local best ---@type beat.KeyNav.Target?
	for _, target in ipairs(found.targets) do
		if target.pane == pane and target.isSeen and (best == nil or awaited == "end" and target.bottom >= best.bottom) then best = target end
	end
	if best ~= nil then self:put(best) end
	return best ~= nil
end

return KeyNav
