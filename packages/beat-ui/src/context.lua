-- The small picture of the screen a component is made for. It is the whole of what beat-ui knows
-- about the app: a theme, the window's box, the page's content width, whether this is a phone, and
-- where keyboard focus is. beat builds one per window and hands it to every component; a plugin
-- gets the same object from `app:ui(window)`, so a component added by a plugin and one drawn by beat
-- read exactly the same values.
--
-- Colour tokens: bg, sidebar, surface, elevated, hover, active, text, muted, faint, border,
-- overlay, scrim, skeleton, sheen, danger, success, warning, accent, accentInk.
-- Type names: xs, sm, base, md, lg, xl, xxl, hero.
-- Radius names: sm, md, lg, xl, hero, full.
-- Space and pixel sizes are scaled by the theme's UI scale before they are returned.

--- The theme as beat-ui uses it. `beat.Theme` is the implementation beat passes; a test may pass
--- anything with these methods. The tokens and names are the ones documented above.
---@class beat.ui.Theme
---@field name string
---@field accent string
---@field isDark boolean
---@field accentColour string
---@field accentInk string
---@field fontFamily string
---@field scale number
---@field color fun(self: beat.ui.Theme, token: string, alpha: number?): string
---@field px fun(self: beat.ui.Theme, value: number): number
---@field space fun(self: beat.ui.Theme, value: number): number
---@field type fun(self: beat.ui.Theme, name: string): number
---@field radius fun(self: beat.ui.Theme, name: string, part: string?): number
---@field fill (fun(self: beat.ui.Theme, style: wonderland.StyleBuilder, token: string, isGround: boolean?): wonderland.StyleBuilder)? # Fills a box, with a gradient where the theme has one
---@field glass number? # How see-through the window is, from nought to one
---@field ground (fun(self: beat.ui.Theme, token: string): string)? # What a part of the window's own ground is painted
---@field stroke (fun(self: beat.ui.Theme, part: string?): number)? # How thick a line is; two pixels where it says nothing
---@field s fun(self: beat.ui.Theme, font: string?): wonderland.StyleBuilder
---@field pixels table<number, number>? # Scaled pixel sizes by their unscaled value, when the theme keeps them
---@field types table<string, number>? # Scaled type sizes by their name, when the theme keeps them
---@field mix number? # The crossfade step the theme is drawn at, when it is mixing
---@field cache (fun(self: beat.ui.Theme): beat.ui.CacheSlot<unknown>)? # A table of what is built from this theme; absent on a theme a test makes by hand
---@field edge (fun(self: beat.ui.Theme, part: string, instead: ("raised"|"sunken")?): beat.ui.Edge?)? # The light and the dark side a part has

--- What a context is made from. beat fills this in from the live app; a test may make one by hand.
---@class beat.ui.ContextValues
---@field theme beat.ui.Theme
---@field assets wonderland.Assets? # Loaded pictures and fonts, or nil on a headless screen
---@field width number # The window's width
---@field height number # The window's height
---@field contentWidth number # The width a page has inside the shell and its gutters
---@field contentHeight number # The height a page has between the shell's bars, which is what its scroll limit is measured against
---@field mobile boolean # Whether the window is below the phone breakpoint
---@field focusedId string? # The focus id the layout has, when something is focused
---@field measure (fun(value: string, style: wonderland.StyleBuilder): number?)? # How wide a line is in the font it is set in, once there is one
---@field line (fun(value: string, style: wonderland.StyleBuilder, width: number): wonderland.Element)? # A line that does not fit its room, as the theme wants it

--- The values every component reads. Fields are updated only by beat when it builds a context; a
--- component treats them as read-only.
---@class beat.ui.Context
---@field theme beat.ui.Theme
---@field assets wonderland.Assets?
---@field width number
---@field height number
---@field contentWidth number
---@field contentHeight number
---@field mobile boolean
---@field focusedId string?
---@field measure (fun(value: string, style: wonderland.StyleBuilder): number?)?
---@field line (fun(value: string, style: wonderland.StyleBuilder, width: number): wonderland.Element)?
---@field accentInk string # Text that reads on the accent colour
---@field color fun(self: beat.ui.Context, token: string, alpha: number?): string
---@field ground fun(self: beat.ui.Context, token: string): string
---@field fill fun(self: beat.ui.Context, style: wonderland.StyleBuilder, token: string, isGround: boolean?): wonderland.StyleBuilder
---@field edge fun(self: beat.ui.Context, part: string): beat.ui.Edge?
---@field px fun(self: beat.ui.Context, value: number): number
---@field space fun(self: beat.ui.Context, value: number): number
---@field stroke fun(self: beat.ui.Context, part: string?): number
---@field type fun(self: beat.ui.Context, name: string): number
---@field radius fun(self: beat.ui.Context, name: string, part: string?): number
---@field s fun(self: beat.ui.Context, font: string?): wonderland.StyleBuilder
---@field cache fun(self: beat.ui.Context): beat.ui.CacheSlot<unknown>
---@field styleCache beat.ui.CacheSlot<unknown>? # What `cache` hands out when the theme has no cache of its own
---@field cacheTheme beat.ui.Theme? # The theme `styleCache` was made for
---@field cacheMix number? # And the step of its crossfade, so the table follows the theme
---@field focused fun(self: beat.ui.Context, name: string): boolean
---@field panelWidth fun(self: beat.ui.Context, max: number): number
local Context = {}
Context.__index = Context

---@class beat.ui.ContextModule
---@field new fun(values: beat.ui.ContextValues): beat.ui.Context

---@param values beat.ui.ContextValues
---@return beat.ui.Context
function Context.new(values)
	assert(values ~= nil and values.theme ~= nil, "a UI context needs a theme")
	return setmetatable({
		theme = values.theme,
		assets = values.assets,
		width = values.width,
		height = values.height,
		contentWidth = values.contentWidth,
		contentHeight = values.contentHeight,
		mobile = values.mobile == true,
		focusedId = values.focusedId,
		measure = values.measure,
		line = values.line,
		accentInk = values.theme.accentInk
	}, Context)
end

--- What a part of the window's own ground is painted: see-through in a theme that is glass, a color otherwise.
---@param token string
---@return string
function Context:ground(token)
	local ground = self.theme.ground
	return ground ~= nil and ground(self.theme, token) or self.theme:color(token)
end

--- Fills a box with a color of the theme, which may be a gradient.
---@param style wonderland.StyleBuilder
---@param token string
---@param isGround boolean? # A part of the window's own ground, which may be see-through
---@return wonderland.StyleBuilder style
function Context:fill(style, token, isGround)
	local fill = self.theme.fill
	if fill ~= nil then return fill(self.theme, style, token, isGround) end
	return style:bg(isGround and self:ground(token) or self:color(token))
end

--- The light and the dark side a part of the app has, where the theme gives it any.
---@param part string
---@return beat.ui.Edge?
function Context:edge(part)
	local made = self.theme.edge
	return made ~= nil and made(self.theme, part) or nil
end

---@param token string # A colour token, or a colour literal the theme passes through
---@param alpha number? # 0..1; omitted, the token's own alpha
---@return string
function Context:color(token, alpha)
	return self.theme:color(token, alpha)
end

---@param value number # Unscaled pixels
---@return number
function Context:px(value)
	local theme = self.theme
	local pixels = theme.pixels
	if pixels ~= nil then
		local scaled = pixels[value]
		if scaled ~= nil then return scaled end
	end
	return theme:px(value)
end

---@param value number # Unscaled spacing
---@return number
function Context:space(value)
	return self.theme:space(value)
end

--- How thick a line drawn around or between things is: as heavy as the strokes of the text beside it.
---@param part string? # What the line is a part of: "buttons", "controls", "fields", "cards", "menus" or "dialogs"
---@return number
function Context:stroke(part)
	local theme = self.theme
	return theme.stroke ~= nil and theme:stroke(part) or self:px(2)
end

---@param name string # A type name from the list above
---@return number
function Context:type(name)
	local theme = self.theme
	local types = theme.types
	if types ~= nil then
		local scaled = types[name]
		if scaled ~= nil then return scaled end
	end
	return theme:type(name)
end

---@param name string # A radius name from the list above
---@param part string? # What the corner is a part of: one of those a line has, "play", "covers" or "rows"
---@return number
function Context:radius(name, part)
	return self.theme:radius(name, part)
end

--- A text style builder in the theme's family: `ctx:s():text(ctx:type("sm")):fg(ctx:color("text"))`.
---@return wonderland.StyleBuilder
---@param font string? # `heading` for what is over something else, where the theme has a font for that
function Context:s(font)
	return self.theme:s(font)
end

--- The table a component keeps what it builds from the theme in -- style builders above all -- so a
--- frame reuses them instead of interning the same ones again. It is the theme's own cache, so a new
--- theme, or a step of its crossfade, starts empty. A theme a test makes by hand need not have one;
--- the context keeps its own for it then, and drops it when that theme is replaced.
--- Keys are the component's own: a value that depends on more than the theme (a size, a state) is
--- keyed by that too. What is stored must never be changed afterwards: it is shared by every frame.
--- Components use this; a plugin only needs the documented context methods.
---@return beat.ui.CacheSlot<unknown>
function Context:cache()
	local theme = self.theme
	local mix = theme.mix
	local cache = self.styleCache

	-- The table of the theme as it draws now: the same one until the theme's crossfade steps, which
	-- is what a frame of a screen asks for on every element. The theme's own method is asked only
	-- when it moves, so the call that makes the table is not inlined into every caller's trace.
	if cache ~= nil and self.cacheTheme == theme and self.cacheMix == mix then return cache end

	local build = theme.cache
	if build ~= nil then
		cache = build(theme)
	else
		cache = {}
	end
	self.styleCache, self.cacheTheme, self.cacheMix = cache, theme, mix
	return cache
end

--- Whether the layout has keyboard focus on the field with this id.
---@param name string
---@return boolean
function Context:focused(name)
	return self.focusedId == name
end

--- A floating panel's width: never wider than the window less its gutter.
---@param max number # The panel's preferred width in unscaled pixels
---@return number
function Context:panelWidth(max)
	local gutter = self.theme:space(self.mobile and 16 or 24)
	return math.min(self.theme:px(max), self.width - gutter * 2)
end

return Context
