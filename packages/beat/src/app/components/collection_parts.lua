-- What the pages of an album, a playlist and an artist are made of, for a skin that has those somewhere else: the picture,
-- each line of words, the buttons and the tracks.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local metrics = require("beat.app.components.helpers.metrics")
local styles = require("beat.app.components.helpers.styles")
local names = require("beat.music.names")
local trackRow = require("beat.app.components.track_row")
local trackLines = require("beat.app.components.track_lines")
local collection = require("beat.app.components.collection")
local albumCard = require("beat.app.components.album_card")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

local parts = {}

---@alias beat.components.CollectionNow fun(): beat.components.CollectionProps?

local WORDS = { "size", "weight", "color", "align" }

--- A line of words, as large and in the color that the skin says.
---@param label string
---@param now beat.components.CollectionNow
---@param own { size: string, weight: string, color: string }
---@param said fun(props: beat.components.CollectionProps): string?
---@param click (fun(props: beat.components.CollectionProps): beat.Message?)?
---@return beat.PagePart
function parts.words(label, now, own, said, click)
	---@param theme beat.Theme
	---@param widget beat.Widget
	local function sizeOf(theme, widget) return theme:type(type(widget.size) == "string" and widget.size --[[@as string]] or own.size) end
	return {
		label = label,
		icon = "edit",
		options = WORDS,
		height = function(app, _, _, _, widget)
			local props = now()
			local value = props ~= nil and said(props) or nil
			return value ~= nil and value ~= "" and math.floor(sizeOf(app.services.appearance.theme, widget) * 1.3) or 0
		end,
		view = function(app, _, _, width, widget)
			local theme, props = app.services.appearance.theme, assert(now())
			local kept = styles.of(theme, "pageWords" .. label, width) --[[@as table<beat.Widget, { box: wonderland.StyleBuilder, ink: wonderland.StyleBuilder }?>]]
			local look = kept[widget]
			if look == nil then
				local size = sizeOf(theme, widget)
				local ink = theme:s(widget.font or size >= theme:type("xl") and "heading" or nil):text(size):weight((widget.weight or own.weight) --[[@as "regular"]]):fg(theme:color(widget.color or own.color)):ellipsis()
				-- What is at its end or in the middle is as wide as it is.
				if widget.align == nil or widget.align == "start" then ink:w(width) end
				look = { box = sty():row():w(width):h(math.floor(size * 1.3)):align("center"):justify(widget.align or "start"), ink = ink }
				kept[widget] = look
			end
			local words = text(said(props) or ""):style(look.ink)
			local action = click ~= nil and click(props) or nil
			if action ~= nil then words:onClick(action) end
			return div():style(look.box):children(words)
		end
	}
end

---@param now beat.components.CollectionNow
---@return beat.PagePart
function parts.cover(now)
	return {
		label = "Cover",
		icon = "disc",
		options = { "square" },
		height = function(_, _, _, width) return now() ~= nil and width or 0 end,
		view = function(app, _, _, width)
			local theme, props = app.services.appearance.theme, assert(now())
			local made = div():style(sty():size(width, width):radius(theme:radius("lg", "covers"))):children(props.cover(width))
			if props.coverAction ~= nil then made:onClick(props.coverAction) end
			if props.coverMenu ~= nil then made:onContextMenu(props.coverMenu) end
			return made
		end
	}
end

---@param now beat.components.CollectionNow
---@return beat.PagePart
function parts.actions(now)
	return {
		label = "Play, shuffle, more",
		icon = "play",
		options = { "align" },
		height = function(app) return now() ~= nil and app.services.appearance.theme:px(52) or 0 end,
		view = function(app, _, window, width, widget)
			local theme = app.services.appearance.theme
			local look = styles.of(theme, "pageActions" .. tostring(widget.align), width) --[[@as { row: wonderland.StyleBuilder?, play: wonderland.StyleBuilder? }]]
			if look.row == nil then
				look.row = sty():row():w(width):h(theme:px(52)):gap(theme:px(10)):align("center"):justify(widget.align or "start")
				look.play = theme:fill(sty():size(theme:px(52), theme:px(52)):radius(theme:radius("circle", "play")), "play"):align("center"):justify("center")
			end
			return collection.actions(app, app:ui(window), assert(now()), assert(look.row), assert(look.play))
		end
	}
end

---@type table<beat.Track, beat.components.TrackRowProps?>
local rows = setmetatable({}, { __mode = "k" })

---@param now beat.components.CollectionNow
---@param label string
---@param most number? # How many there are if nothing is said of it
---@param empty string
---@param more { showAlbum: boolean?, showCover: boolean? }?
---@return beat.PagePart
function parts.tracks(now, label, most, empty, more)
	---@param props beat.components.CollectionProps
	---@param widget beat.Widget
	local function countOf(props, widget) return math.min(#props.tracks, widget.rows or most or #props.tracks) end
	---@param app beat.App
	---@param window wonderland.RenderWindow
	---@param widget beat.Widget
	---@return boolean isPlain
	---@return number rowHeight
	---@return number headHeight
	local function shapeOf(app, window, widget)
		local theme, isMobile = app.services.appearance.theme, metrics.mobile(app, window.width)
		if widget.lines then return true, trackLines.height(theme), 0 end
		return false, metrics.trackRowHeight(theme, isMobile), theme.compactLists and not isMobile and widget.heading ~= false and theme:px(34) or 0
	end

	local shown ---@type beat.components.CollectionProps
	local current ---@type beat.Track?
	---@param at number
	local function trackAt(at) return shown.tracks[at] end
	---@param track beat.Track
	---@param at number
	local function messageOf(track, at) return shown.trackAction(track, at) end
	---@param track beat.Track
	local function isCurrent(track) return current?.id == track.id end

	return {
		label = label,
		icon = "queue",
		options = most ~= nil and { "lines", "rows" } or { "lines", "heading" },
		height = function(app, _, window, _, widget)
			local props = now()
			if props == nil then return 0 end
			local _, rowHeight, head = shapeOf(app, window, widget)
			local count = countOf(props, widget)
			return count > 0 and head + count * rowHeight or app.services.appearance.theme:px(60)
		end,
		view = function(app, _, window, width, widget, top)
			local theme, ctx, props = app.services.appearance.theme, app:ui(window), assert(now())
			local isPlain, rowHeight, head = shapeOf(app, window, widget)
			local count = countOf(props, widget)
			if count == 0 then return trackLines.empty(app, width, empty) end
			shown, current = props, app.services.playback:current()
			if isPlain then return trackLines.view(app, window, width, top, count, trackAt, messageOf, isCurrent) end

			local isMobile = ctx.mobile
			local hasRatings = props.ratings and app.registry:hasPlugin("ratings")
			local ratingWidth = hasRatings and trackRow.ratingWidth(app, width, isMobile) or nil
			local scroll = app.services.scroll:offset(app.navigator:key())
			local first, last, above = app.services.scroll.slices(count, 1, rowHeight, math.max(0, scroll - top - head), metrics.viewportHeight(app, window.width, window.height))
			local made = div():style(sty():w(width):h(head + count * rowHeight))
			if head > 0 then made:children(collection.head(app, ctx, width, head, ratingWidth)) end
			local column = div():style(sty():column():w(width):h((last - first + 1) * rowHeight):offset(0, head + above))
			local isPlaying, isLoading = app.services.playback.player:isPlaying(), app.services.playback:isLoading()
			for at = first, last do
				local track = assert(props.tracks[at])
				local kept = rows[track]
				if kept == nil then
					kept = { track = track, index = at, current = false, playing = false, onClick = props.trackAction(track, at) }
					rows[track] = kept
				end
				kept.index = props.trackIndex ~= nil and props.trackIndex(track, at) or at
				kept.current, kept.playing = current?.id == track.id, isPlaying
				kept.loading = kept.current and isLoading
				kept.onClick, kept.width, kept.mobile, kept.ui = props.trackAction(track, at), width, isMobile, ctx
				kept.showAlbum, kept.showCover = more?.showAlbum == true, more?.showCover == true
				kept.rating = hasRatings and app.services.collections.taxonomy:rating(names.trackKey(track)) or nil
				column:children(trackRow.view(app, kept))
			end
			return made:children(column)
		end
	}
end

--- Albums as covers beside each other, in as many rows as it takes.
---@param label string
---@param albumsOf fun(app: beat.App): beat.Album[]?
---@param most number? # How many rows there are if nothing is said of it
---@return beat.PagePart
function parts.albums(label, albumsOf, most)
	---@param app beat.App
	---@param width number
	---@param widget beat.Widget
	---@return beat.Album[] albums
	---@return number columns
	---@return number count # How many rows of them
	---@return number cardWidth
	---@return number rowHeight
	local function shapeOf(app, width, widget)
		local theme, albums = app.services.appearance.theme, albumsOf(app) or {}
		local gap, columns = theme:space(16), metrics.gridColumns(app, width)
		local cardWidth = math.max(theme:px(100), math.floor((width - gap * (columns - 1)) / columns))
		local wanted, all = widget.rows or most, math.ceil(#albums / columns)
		return albums, columns, wanted ~= nil and math.min(wanted, all) or all, cardWidth, albumCard.height(app, cardWidth) + gap
	end
	local heading = { title = label }
	return {
		label = label,
		icon = "disc",
		options = { "rows", "heading" },
		height = function(app, _, _, width, widget)
			local _, _, count, _, rowHeight = shapeOf(app, width, widget)
			local theme = app.services.appearance.theme
			return count > 0 and (widget.heading ~= false and theme:px(24) + theme:space(16) or 0) + count * rowHeight - theme:space(16) or 0
		end,
		view = function(app, _, window, width, widget, top)
			local theme, ctx = app.services.appearance.theme, app:ui(window)
			local albums, columns, count, cardWidth, rowHeight = shapeOf(app, width, widget)
			local gap = theme:space(16)
			local head = widget.heading ~= false and theme:px(24) + gap or 0
			local scroll = app.services.scroll:offset(app.navigator:key())
			local first, last, above = app.services.scroll.slices(count, 1, rowHeight, math.max(0, scroll - top - head), metrics.viewportHeight(app, window.width, window.height))
			local made = div():style(sty():column():w(width):h(head + count * rowHeight - gap))
			if head > 0 then made:children(div():style(sty():w(width):h(head)):children(ui.section(ctx, heading))) end
			if above > 0 then made:children(div():style(sty():h(above))) end
			for row = first, last do
				local line = div():style(sty():row():w(width):h(rowHeight):gap(gap))
				for at = (row - 1) * columns + 1, math.min(row * columns, #albums) do line:children(albumCard.view(app, assert(albums[at]), cardWidth, ctx)) end
				made:children(line)
			end
			return made
		end
	}
end

--- What an album and a playlist have.
---@param now beat.components.CollectionNow
---@param empty string # What is said where there are no tracks
---@return table<string, beat.PagePart?>
function parts.of(now, empty)
	return {
		cover = parts.cover(now),
		label = parts.words("What it is", now, { size = "xs", weight = "bold", color = "muted" }, |props| -> props.label),
		title = parts.words("Title", now, { size = "hero", weight = "bold", color = "text" }, |props| -> props.title),
		artist = parts.words("Artist", now, { size = "lg", weight = "semibold", color = "text" }, |props| -> props.subtitle, |props| -> props.subtitleAction),
		meta = parts.words("Year, length", now, { size = "sm", weight = "regular", color = "muted" }, |props| -> props.meta),
		actions = parts.actions(now),
		tracks = parts.tracks(now, "Tracks", nil, empty)
	}
end

--- Where those are without a skin.
---@param lines string[]
---@return beat.Widget
function parts.head(lines)
	local words = {} ---@type beat.Widget[]
	for at, name in ipairs(lines) do words[at] = { widget = "part", part = name } end
	return { widget = "row", gap = 24, items = { { widget = "part", part = "cover", width = 224 }, { widget = "stack", gap = 8, items = words } } }
end

return parts
