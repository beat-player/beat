-- A theme as a small picture of the app wearing it: the sidebar, a shelf of covers and the bar, in its
-- own colors, corners and lines. The themes page and the settings both choose from these.
local wonderland = require("wonderland")
local themeModule = require("beat.app.services.appearance.theme")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local themePicture = {}

local BUILT_IN = { "Built-in" }
-- How high one is, for its width.
local SHAPE = 0.62

--- What a picture of a theme is drawn from.
---@class beat.components.ThemeLook
---@field palette table<string, string>
---@field accent string
---@field corners number
---@field border number

---@param palette table<string, string>
---@param name string
---@return string
local function tone(palette, name)
	return palette[name] or palette[themeModule.follows(name) or ""] or "#808080"
end

--- Draws the app in small: the sidebar, a shelf of covers and the bar, in the theme's own colors
--- and corners.
---@param look beat.components.ThemeLook
---@return fun(canvas: wonderland.Canvas)
local function painter(look)
	return function(c)
		local p = look.palette
		local unit = c.width / 100
		local w, h = c.width, c.height
		local edge = 5 * unit
		local side = 24 * unit
		c:rect(0, 0, w, h, tone(p, "bg"), edge)
		c:rect(0, 0, side, h, tone(p, "sidebar"), edge)
		c:rect(edge, 0, side - edge, h, tone(p, "sidebar"))
		-- The sidebar: one entry is the page that is open.
		for at = 0, 3 do
			local y = (7 + at * 7) * unit
			if at == 0 then c:rect(3 * unit, y - 2 * unit, side - 6 * unit, 6 * unit, tone(p, "active"), 2 * unit * look.corners) end
			c:rect(6 * unit, y, 2 * unit, 2 * unit, at == 0 and look.accent or tone(p, "faint"), unit)
			c:rect(10 * unit, y, (at % 2 == 0 and 8 or 6) * unit, 2 * unit, at == 0 and tone(p, "text") or tone(p, "muted"), unit)
		end
		c:rect(side + 6 * unit, 7 * unit, 22 * unit, 3 * unit, tone(p, "text"), 1.5 * unit)
		-- A text box and a button, where the page has its own.
		c:rect(side + 34 * unit, 6 * unit, 17 * unit, 5 * unit, tone(p, "field"), math.min(1.5 * look.corners * unit, 2.5 * unit))
		c:rect(side + 36 * unit, 8 * unit, 8 * unit, 1.2 * unit, tone(p, "faint"), 0.6 * unit)
		c:rect(side + 54 * unit, 6 * unit, 12 * unit, 5 * unit, tone(p, "button"), math.min(1.5 * look.corners * unit, 2.5 * unit))
		c:rect(side + 57 * unit, 8 * unit, 6 * unit, 1.2 * unit, tone(p, "text"), 0.6 * unit)
		local art = 19 * unit
		for at = 0, 2 do
			local x = side + (6 + at * 23) * unit
			c:rect(x, 15 * unit, art, art, at == 0 and tone(p, "active") or tone(p, "elevated"), math.min(2.5 * look.corners * unit, art / 2))
			c:rect(x, 36 * unit, 13 * unit, 1.8 * unit, tone(p, "muted"), unit)
		end
		-- The bar along the bottom, off the edges so that it needs no corners cut.
		local bar = h - 14 * unit
		if look.border > 0 then
			local line = math.max(1, look.border * 0.25 * unit)
			c:rect(3 * unit - line, bar - line, w - 6 * unit + line * 2, 11 * unit + line * 2, tone(p, "border"), 3 * look.corners * unit)
		end
		c:rect(3 * unit, bar, w - 6 * unit, 11 * unit, tone(p, "bar"), 3 * look.corners * unit)
		c:rect(7 * unit, bar + 4.5 * unit, 14 * unit, 2 * unit, tone(p, "text"), unit)
		c:rect(w / 2 - 3.5 * unit, bar + 2 * unit, 7 * unit, 7 * unit, look.accent, 3.5 * unit)
		c:rect(w - 24 * unit, bar + 4.75 * unit, 17 * unit, 1.5 * unit, tone(p, "active"), 0.75 * unit)
		c:rect(w - 24 * unit, bar + 4.75 * unit, 10 * unit, 1.5 * unit, look.accent, 0.75 * unit)
	end
end

-- One per palette, which a theme that is read again has a new one of.
---@type table<table, { look: beat.components.ThemeLook, paint: fun(canvas: wonderland.Canvas) }>
local painters = setmetatable({}, { __mode = "k" })

---@param look beat.components.ThemeLook
---@return fun(canvas: wonderland.Canvas)
local function painterFor(look)
	local kept = painters[look.palette]
	if kept == nil then
		kept = { look = look, paint = painter(look) }
		painters[look.palette] = kept
	end
	kept.look.accent, kept.look.corners, kept.look.border = look.accent, look.corners, look.border
	return kept.paint
end

--- An automatic theme: one half of a page by day and the other by night.
---@param c wonderland.Canvas
local function paintAuto(c)
	local w, h = c.width, c.height
	local edge = w * 0.05
	local day, night = themeModule.paletteNamed("day"), themeModule.paletteNamed("night")
	c:rect(0, 0, w, h, tone(day, "bg"), edge)
	c:rect(w / 2, 0, w / 2, h, tone(night, "bg"), edge)
	c:rect(w / 2, 0, edge, h, tone(night, "bg"))
	local size = h * 0.36
	c:rect(w * 0.25 - size / 2, (h - size) / 2, size, size, "#ffc857", size / 2)
	local moon = w * 0.75
	c:rect(moon - size / 2, (h - size) / 2, size, size, "#dfe5f2", size / 2)
	c:rect(moon - size * 0.18, (h - size) / 2 - size * 0.12, size, size, tone(night, "bg"), size / 2)
end

--- One theme there is to choose.
---@class beat.components.ThemeChoice
---@field id string
---@field name string
---@field look beat.components.ThemeLook? # Nothing for the automatic one
---@field note string? # What is wrong with it
---@field own boolean? # A person made it, so it can be taken out
---@field tags string[]? # What is said beside its name

--- The picture of one look by itself, for a picker that changes it as it is dragged.
---@param look beat.components.ThemeLook
---@return fun(canvas: wonderland.Canvas)
function themePicture.painter(look)
	return painter(look)
end

-- The last ones, and what they were made from: a page shows them in every frame it is on.
local kept = { list = nil --[[@as beat.components.ThemeChoice[]?]], files = nil --[[@as unknown]], revision = 0, accent = "", chosen = "", corners = 0, border = 0, cover = nil --[[@as string?]] }

--- Every theme there is, the ones beat comes with first. The same table as long as they are the same.
---@param app beat.App
---@return beat.components.ThemeChoice[]
function themePicture.choices(app)
	local appearance = app.services.appearance
	local values = app.services.settings.values
	-- The built-in ones are drawn in the look they share, whichever theme is on.
	local accent = appearance:accentColour(values.accent)
	local corners = values.roundness == "square" and 0 or values.roundness == "round" and 2 or 1
	local cover = appearance.albumColour
	if kept.list ~= nil and kept.files == appearance.files and kept.revision == appearance.revision and kept.accent == accent and kept.chosen == values.accent and kept.corners == corners and kept.border == values.border and kept.cover == cover then return kept.list end
	---@type beat.components.ThemeChoice[]
	local list = {}
	for _, name in ipairs(themeModule.builtIn()) do
		list[#list + 1] = {
			id = name,
			name = name:sub(1, 1):upper() .. name:sub(2),
			look = { palette = themeModule.paletteNamed(name), accent = accent, corners = corners, border = values.border },
			tags = BUILT_IN
		}
	end
	for _, file in ipairs(appearance.files) do
		local own = file.accent or values.accent
		list[#list + 1] = {
			id = file.id,
			name = file.name,
			look = {
				palette = file.palette,
				accent = appearance:pickedColour(own),
				corners = file.corners or corners,
				border = file.border or values.border
			},
			note = file.problem or not appearance.usable(file) and "Not made for phones" or nil,
			own = file.plugin == nil,
			tags = file.tags or file.plugin ~= nil and { assert(file.plugin) } or nil
		}
	end
	kept.list, kept.files, kept.revision, kept.accent, kept.chosen, kept.corners, kept.border, kept.cover = list, appearance.files, appearance.revision, accent, values.accent, corners, values.border, cover
	return list
end

--- The picture, in a frame that is a ring in the accent while the theme is the one that is on.
---@param theme beat.Theme
---@param look beat.components.ThemeLook?
---@param width number
---@param on boolean
---@return wonderland.Element
---@return number height
function themePicture.view(theme, look, width, on)
	local ring = math.max(2, theme:px(3))
	-- The one that is on is drawn a little smaller, inside its ring.
	local inset = on and ring * 2 or 0
	local height = math.floor(width * SHAPE)
	local frame = sty():size(width, height):pad(on and ring or 0):radius(width * 0.05)
	if on then frame:border(ring, theme:color("accent")) end
	return div():style(frame):children(
		div():style(sty():size(width - inset * 2, height - inset * 2)):canvas(look ~= nil and painterFor(look) or paintAuto)
	), height
end

-- What each strip was made from, by its key.
local strips = {} ---@type table<string, { choices: beat.components.ThemeChoice[], cache: unknown, chosen: string, width: number, about: number }>

--- Every theme in small, to press one of.
---@param key string # Which of those on a page this is
---@param theme beat.Theme
---@param choices beat.components.ThemeChoice[]
---@param chosen string
---@param width number # The room there is
---@param about number # About how wide each is, unscaled
---@param message fun(id: string): beat.Message # What pressing one sends, which is the same for a key
---@return wonderland.Element
---@return number height
function themePicture.strip(key, theme, choices, chosen, width, about, message)
	local gap = theme:px(12)
	local columns = math.max(2, math.floor((width + gap) / (theme:px(about) + gap)))
	local cell = math.floor((width - gap * (columns - 1)) / columns)
	local labelHeight = math.ceil(theme:type("sm") * 1.5)
	local tall = math.floor(cell * SHAPE) + theme:px(4) + labelHeight
	local count = math.ceil(#choices / columns)
	local height = count * tall + math.max(0, count - 1) * gap

	local cache, made = theme:cache(), strips[key]
	if made == nil or made.choices ~= choices or made.cache ~= cache or made.chosen ~= chosen or made.width ~= width or made.about ~= about then
		made = { choices = choices, cache = cache, chosen = chosen, width = width, about = about }
		strips[key] = made
	end
	return wonderland.memo("themeStrip\0" .. key, made, function()
		local rows = {}
		for first = 1, #choices, columns do
			local cells = {}
			for at = first, math.min(first + columns - 1, #choices) do
				local choice = assert(choices[at])
				local on = choice.id == chosen
				cells[#cells + 1] = div()
					:style(sty():column():w(cell):h(tall):gap(theme:px(4))):hover(sty():column():w(cell):h(tall):gap(theme:px(4)):bright(1.08))
					:onClick(message(choice.id))
					:children(
						(themePicture.view(theme, choice.look, cell, on)),
						text(choice.name):style(
							theme:s():w(cell):h(labelHeight):text(theme:type("sm")):fg(theme:color(on and "text" or "muted")):ellipsis()
						)
					)
			end
			rows[#rows + 1] = div():style(sty():row():w(width):h(tall):gap(gap)):children(cells)
		end
		return div():style(sty():column():w(width):h(height):gap(gap)):children(rows)
	end), height
end

return themePicture
