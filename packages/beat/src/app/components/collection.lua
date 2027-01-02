-- One collection is a cover, a title block, and a track table. Albums and playlist pages
-- differ in the words and the one extra control they offer, not in how the page is built.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local ripple = require("beat-ui.ripple")
local iconGlyph = require("beat-ui.icon").glyph
local trackRow = require("beat.app.components.track_row")
local spinner = require("beat.app.components.spinner")
local metrics = require("beat.app.components.helpers.metrics")
local columnHead = require("beat.app.components.column_head")
local measure = require("beat.app.components.helpers.measure")
local names = require("beat.music.names")
local styles = require("beat.app.components.helpers.styles")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local memo = wonderland.memo

local collection = {}

--- The boxes of one collection's header and table, kept for the layout they were built from: the
--- page is built again every time it is scrolled, and all of these depend on the window's geometry
--- and the collection's shape rather than on a value that moves.
---@class beat.components.CollectionStyles
---@field content number
---@field mobile boolean
---@field phoneHero boolean
---@field stacked boolean
---@field hasSubtitle boolean
---@field contentHeight number
---@field heroHeight number
---@field coverSize number
---@field infoHeight number
---@field cover wonderland.StyleBuilder
---@field play wonderland.StyleBuilder
---@field info wonderland.StyleBuilder
---@field labelRow wonderland.StyleBuilder
---@field actionsRow wonderland.StyleBuilder
---@field hero wonderland.StyleBuilder
---@field artRow wonderland.StyleBuilder
---@field list wonderland.StyleBuilder
---@field headerRow wonderland.StyleBuilder
---@field column wonderland.StyleBuilder
---@field labelText wonderland.StyleBuilder
---@field headerHash wonderland.StyleBuilder
---@field headerTitle wonderland.StyleBuilder
---@field headerRating wonderland.StyleBuilder
---@field headerTime wonderland.StyleBuilder
---@field moreBox wonderland.StyleBuilder
---@field titleWidth number?
---@field metaWidth number?
---@field subtitleWidth number?

--- The lines under the header, kept with the words they were measured for.
---@class beat.components.CollectionLines
---@field titleText string
---@field metaText string
---@field subtitleText string?
---@field phoneHero boolean
---@field mobile boolean
---@field title wonderland.StyleBuilder
---@field meta wonderland.StyleBuilder
---@field subtitle wonderland.StyleBuilder?

--- The props a track's row is built from, kept per track: the rows are built again whenever the
--- page is scrolled, and only the fields written in the loop below change between frames.
---@type table<beat.Track, beat.components.TrackRowProps>
local rowProps = setmetatable({}, { __mode = "k" })

---@param app beat.App
---@param content number
---@param value string
---@param style wonderland.StyleBuilder
---@param size number
local function fittedWidth(app, content, value, style, size)
	local known = measure.width(app, value, style)
	if known == nil then
		known = measure.estimate(value, size, 0.52)
	end
	return math.min(content, math.max(1, math.ceil(assert(known)) + app.services.appearance.theme:px(2)))
end

---@class beat.components.CollectionProps
---@field window wonderland.RenderWindow
---@field label string? # The word above the title: ALBUM, PLAYLIST; none leaves the line out
---@field icons wonderland.Element? # Marks drawn beside the label
---@field cover fun(size: number): wonderland.Element # The square above the title block
---@field coverAction beat.Message? # What a click on the cover does
---@field coverMenu beat.Message? # The menu a right-click on the cover opens
---@field title string
---@field subtitle string? # The line under the title; none leaves it out
---@field subtitleAction beat.Message? # The message a click on the subtitle sends
---@field meta string
---@field playAction beat.Message
---@field playIcon string
---@field loading boolean? # Whether the collection's hero play is waiting for a track to be heard
---@field shuffleAction beat.Message
---@field shuffleMenu beat.Message? # The shuffle-mode menu a right-click or long press on the button opens
---@field addAction beat.Message? # The extra control, when the collection can grow by hand
---@field moreAction beat.Message? # The menu control, when the collection has actions of its own
---@field rating number? # The collection's own stars, 0 to 5, drawn beside the buttons
---@field onRate (fun(stars: number): beat.Message)? # The message for setting them; without it there are no header stars
---@field tracks beat.Track[]
---@field trackAction fun(track: beat.Track, at: number): beat.Message
---@field trackIndex (fun(track: beat.Track, at: number): number)? # The number a row shows; default its place
---@field empty wonderland.Element? # What the table shows when there are no tracks
---@field ratings boolean? # Rows show each track's stars, and set them
---@field phoneHero boolean? # On a phone, a large centred cover above a centred title block

---@class beat.components.CollectionActionsVersion
---@field rippleGeneration number
---@field app beat.App
---@field theme beat.Theme
---@field mix number
---@field assets wonderland.Assets?
---@field actionsRowStyle wonderland.StyleBuilder
---@field playStyle wonderland.StyleBuilder
---@field playIcon string
---@field loading boolean?
---@field playAction beat.Message
---@field shuffleAction beat.Message
---@field shuffleMenu beat.Message?
---@field addAction beat.Message?
---@field moreAction beat.Message?
---@field onRate (fun(stars: number): beat.Message)?
---@field rating number?
---@field ratings boolean

---@class beat.components.CollectionActionsBuild
---@field app beat.App
---@field ctx beat.ui.Context
---@field theme beat.Theme
---@field actionsRowStyle wonderland.StyleBuilder
---@field playStyle wonderland.StyleBuilder
---@field playIcon string
---@field loading boolean?
---@field playAction beat.Message
---@field shuffleAction beat.Message
---@field shuffleMenu beat.Message?
---@field addAction beat.Message?
---@field moreAction beat.Message?
---@field onRate (fun(stars: number): beat.Message)?
---@field rating number?
---@field ratings boolean
local actionsBuild = {} --[[@as beat.components.CollectionActionsBuild]]
---@type beat.components.CollectionActionsVersion?
local actionsVersion

---@class beat.components.CollectionDots
---@field style wonderland.StyleBuilder
---@field draw fun(canvas: wonderland.Canvas)

---@param size number
---@param colour string
---@return fun(canvas: wonderland.Canvas)
local function dotsDraw(size, colour)
	local radius = math.max(1.2, math.floor(size * 0.064))
	return function(canvas)
		local y = math.floor(canvas.height / 2 - radius)
		for at = 0, 2 do
			local x = math.floor(canvas.width / 2 + (at - 1) * size * 0.21 - radius)
			canvas:rect(x, y, radius * 2, radius * 2, colour, radius)
		end
	end
end

---@param theme beat.Theme
---@param size number
---@param colour string
---@return wonderland.Element
local function dotsFor(theme, size, colour)
	local cache = theme:cache()
	local bySize = cache.collectionDots --[[@as table<number, table<string, beat.components.CollectionDots>>?]]
	if bySize == nil then
		bySize = {}
		cache.collectionDots = bySize
	end
	local byColour = bySize[size]
	if byColour == nil then
		byColour = {}
		bySize[size] = byColour
	end
	local mark = byColour[colour]
	if mark == nil then
		---@type beat.components.CollectionDots
		local made = { style = sty():size(size, size), draw = dotsDraw(size, colour) }
		mark = made
		byColour[colour] = made
	end
	return div():style(mark.style):canvas(mark.draw)
end

--- The three dots for what else there is.
---@param ctx beat.ui.Context
---@param action beat.Message
---@return wonderland.Element
function collection.more(ctx, action)
	local theme = ctx.theme --[[@as beat.Theme]]
	local size = theme:px(30)
	return ui.iconButton(ctx, { size = size, onClick = action, content = dotsFor(theme, size, theme:color("muted")), key = "collection.more" })
end

---@return wonderland.Element
local function buildCollectionActions()
	local s = actionsBuild
	local theme = s.theme
	local playMark = s.loading
			and spinner.view(s.app, theme:px(24), theme.playInk)
		or iconGlyph(s.ctx, s.playIcon, theme:px(24), theme.playInk)
	local shuffle = ui.iconButton(s.ctx, {
		name = "shuffle",
		size = theme:px(30),
		onClick = s.shuffleAction,
		key = "collection.shuffle"
	})
	if s.shuffleMenu ~= nil then shuffle:onContextMenu(s.shuffleMenu) end
	local actions = {
		div():style(s.playStyle):onClick(s.playAction):children(playMark),
		shuffle
	}
	if s.addAction ~= nil then
		actions[#actions + 1] = ui.iconButton(s.ctx, {
			name = "add",
			size = theme:px(30),
			onClick = s.addAction,
			key = "collection.add"
		})
	end
	if s.moreAction ~= nil then
		actions[#actions + 1] = collection.more(s.ctx, s.moreAction)
	end
	if s.onRate ~= nil and s.ratings then
		actions[#actions + 1] = ui.rating(s.ctx, {
			value = s.rating or 0,
			onRate = s.onRate,
			size = theme:px(20)
		})
	end
	return div():style(s.actionsRowStyle):children(actions)
end

--- The buttons of a collection in a row.
---@param app beat.App
---@param ctx beat.ui.Context
---@param props beat.components.CollectionProps
---@param rowStyle wonderland.StyleBuilder
---@param playStyle wonderland.StyleBuilder
---@return wonderland.Element
function collection.actions(app, ctx, props, rowStyle, playStyle)
	local theme, ratings = app.services.appearance.theme, app.registry:hasPlugin("ratings")
	local mix = theme.mix
	local rippleGeneration = ripple.generation
	local version = actionsVersion
	if
		version == nil
		or version.rippleGeneration ~= rippleGeneration
		or version.app ~= app
		or version.theme ~= theme
		or version.mix ~= mix
		or version.assets ~= app.assets
		or version.actionsRowStyle ~= rowStyle
		or version.playStyle ~= playStyle
		or version.playIcon ~= props.playIcon
		or version.loading ~= props.loading
		or version.playAction ~= props.playAction
		or version.shuffleAction ~= props.shuffleAction
		or version.shuffleMenu ~= props.shuffleMenu
		or version.addAction ~= props.addAction
		or version.moreAction ~= props.moreAction
		or version.onRate ~= props.onRate
		or version.rating ~= props.rating
		or version.ratings ~= ratings
	then
		version = {
			rippleGeneration = rippleGeneration,
			app = app,
			theme = theme,
			mix = mix,
			assets = app.assets,
			actionsRowStyle = rowStyle,
			playStyle = playStyle,
			playIcon = props.playIcon,
			loading = props.loading,
			playAction = props.playAction,
			shuffleAction = props.shuffleAction,
			shuffleMenu = props.shuffleMenu,
			addAction = props.addAction,
			moreAction = props.moreAction,
			onRate = props.onRate,
			rating = props.rating,
			ratings = ratings
		}
		actionsVersion = version
	end
	actionsBuild.app, actionsBuild.ctx, actionsBuild.theme = app, ctx, theme
	actionsBuild.actionsRowStyle, actionsBuild.playStyle = rowStyle, playStyle
	actionsBuild.playIcon, actionsBuild.loading = props.playIcon, props.loading
	actionsBuild.playAction, actionsBuild.shuffleAction = props.playAction, props.shuffleAction
	actionsBuild.shuffleMenu, actionsBuild.addAction = props.shuffleMenu, props.addAction
	actionsBuild.moreAction = props.moreAction
	actionsBuild.onRate, actionsBuild.rating, actionsBuild.ratings = props.onRate, props.rating, ratings
	return memo("collection.actions", version, buildCollectionActions)
end

--- The heads of the columns of its tracks, in a list of one line each.
---@param app beat.App
---@param ctx beat.ui.Context
---@param width number
---@param height number
---@param ratingWidth number?
---@return wonderland.Element
function collection.head(app, ctx, width, height, ratingWidth)
	local theme = app.services.appearance.theme
	local artistWidth = trackRow.artistWidth(theme, width)
	local timeWidth, numberWidth, gap = theme:px(54), theme:px(24), theme:px(12)
	local taken = theme:px(20) + numberWidth + timeWidth + gap * 2
	if artistWidth ~= nil then taken += artistWidth + gap end
	if ratingWidth ~= nil then taken += ratingWidth + gap end
	local columns = { { label = "#", width = numberWidth }, { label = "Title", width = width - taken } } ---@type beat.components.Column[]
	if artistWidth ~= nil then columns[#columns + 1] = { label = "Artist", width = artistWidth } end
	if ratingWidth ~= nil then columns[#columns + 1] = { label = "Rating", width = ratingWidth } end
	columns[#columns + 1] = { label = "Time", width = timeWidth }
	local room = height - columnHead.height(theme)
	return div():style(sty():column():w(width):h(height):pad(room, 0, 0, 0)):children(columnHead.view(app, ctx, columns, width))
end

---@param app beat.App
---@param props beat.components.CollectionProps
---@return wonderland.Element
function collection.view(app, props)
	local window = props.window
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local mobile = metrics.mobile(app, window.width)
	-- The stars belong to the ratings plugin. Without it the collection keeps its data but draws
	-- no control for it, so the album and playlist pages do not have to know about the plugin.
	local ratings = app.registry:hasPlugin("ratings")
	-- A phone's album header is the cover, large, with the title block beneath it -- there is no
	-- rail beside it to sit against, and the cover is the page's one picture.
	local phoneHero = mobile and props.phoneHero == true and not metrics.landscape(app, window.width)
	local stacked = mobile and (phoneHero or window.height >= theme:px(560))
	local content = metrics.contentWidth(app, window.width)
	local coverSize
	if phoneHero then
		coverSize = math.min(theme:px(320), content)
	elseif stacked then
		coverSize = math.min(theme:px(150), content)
	elseif mobile then
		coverSize = math.min(theme:px(metrics.landscape(app, window.width) and 168 or 120), math.floor(content * 0.25))
	else
		coverSize = math.min(theme:px(224), math.floor(content * 0.32))
	end
	local titleSize = (theme:type(mobile ? "xxl" : "hero"))
	-- A collection without a label or a subtitle has no line for it, and the gap beside it goes too.
	local hasLabel = props.label ~= nil
	local labelHeight = hasLabel and theme:px(16) or 0
	local titleHeight = math.floor(titleSize * 1.25)
	local hasSubtitle = props.subtitle ~= nil
	local subtitleSize = theme:type("lg")
	local subtitleHeight = hasSubtitle and math.floor(subtitleSize * 1.3) or 0
	local metaHeight = math.floor(theme:type("sm") * 1.3)
	local actionsGap = theme:px(16)
	local actionsHeight = theme:px(52) + actionsGap
	local gaps = 2 + (hasLabel and 1 or 0) + (hasSubtitle and 1 or 0)
	local infoHeight = labelHeight + titleHeight + subtitleHeight + metaHeight + actionsHeight + theme:px(8) * gaps
	-- The space between the cover and the title block: the hero's gap, and counted in its height
	-- when the two stack, so both read this one value.
	local coverGap = theme:space(10)
	local heroHeight
	if phoneHero then
		-- The cover clears the top bar's shadow and the page's own padding before it begins.
		heroHeight = theme:space(24) + coverSize + coverGap + infoHeight
	elseif stacked then
		heroHeight = coverSize + coverGap + actionsGap + infoHeight
	else
		heroHeight = metrics.landscape(app, window.width) and math.max(coverSize, infoHeight) + theme:space(12) or coverSize + theme:space(mobile ? 70 : 90)
	end
	local hasTracks = #props.tracks > 0
	local rowHeight = metrics.trackRowHeight(theme, mobile)
	local rowsHeight = hasTracks and #props.tracks * rowHeight or (props.empty ~= nil and theme:px(120) or 0)
	-- The table's own parts, in the order the page stacks them: the gap above the table, its
	-- header, its rows and the gap below. The slice's start offset and the page's height both use
	-- these, so the phone's taller rows are counted once in each place and nowhere else.
	local listPadTop = theme:space(20)
	local listPadBottom = theme:space(24)
	local tableHeaderHeight = hasTracks and theme:px(34) or 0
	local trackListHeight = listPadTop + tableHeaderHeight + rowsHeight + listPadBottom
	local contentHeight = heroHeight + trackListHeight
	local current = app.services.playback:current()
	local playing = app.services.playback.player:isPlaying()
	local loading = app.services.playback:isLoading()

	-- The boxes and the header's cells depend on the window, the theme and the collection's shape,
	-- not on anything that moves: they are kept for that shape and handed over again on the next
	-- frame, rather than a fresh builder being interned for every scroll step. The heights are part
	-- of the shape -- two albums of different lengths share this record, and a column kept at the
	-- first album's height is one the next album's rows cannot be scrolled down past.
	local style = styles.of(theme, "collection", content) --[[@as beat.components.CollectionStyles]]
	if
		style.mobile ~= mobile
		or style.phoneHero ~= phoneHero
		or style.stacked ~= stacked
		or style.hasSubtitle ~= hasSubtitle
		or style.contentHeight ~= contentHeight
		or style.heroHeight ~= heroHeight
		or style.coverSize ~= coverSize
		or style.infoHeight ~= infoHeight
	then
		style.mobile, style.phoneHero, style.stacked, style.hasSubtitle = mobile, phoneHero, stacked, hasSubtitle
		style.contentHeight, style.heroHeight = contentHeight, heroHeight
		style.coverSize, style.infoHeight = coverSize, infoHeight
		style.cover = sty():size(coverSize, coverSize):radius(theme:radius("lg", "covers"))
		style.play = theme:fill(sty()
			:size(theme:px(52), theme:px(52)):radius(theme:radius("circle", "play")), "play"):align("center")
			:justify("center")
		style.info = phoneHero
				and (sty():column():h(infoHeight):justify("center"):align("center"):gap(theme:px(8)):w(content))
			or (sty():column():h(stacked and infoHeight or heroHeight):justify("center"):gap(theme:px(8)):wrel(1.0))
		style.labelRow = phoneHero
				and (sty():row():h(theme:px(16)):gap(theme:px(7)):align("center"):justify("center"))
			or (sty():row():h(theme:px(16)):gap(theme:px(7)):align("center"))
		style.actionsRow = phoneHero
				and (sty():row():h(actionsHeight):pad(actionsGap, 0, 0, 0):gap(theme:px(10)):align("center"):justify("center"))
			or (sty():row():h(actionsHeight):pad(actionsGap, 0, 0, 0):gap(theme:px(10)):align("center"))
		if phoneHero then
			style.hero = sty():column():wrel(1.0):h(heroHeight):pad(theme:space(24), 0, 0, 0):gap(coverGap)
		elseif stacked then
			style.hero = sty():column():wrel(1.0):h(heroHeight):gap(coverGap)
		else
			style.hero = sty():row():wrel(1.0):h(heroHeight):pad(0, 0, 0, 0):gap(theme:space(18)):align("center")
		end
		style.artRow = sty():row():wrel(1.0):h(coverSize):justify("center")
		style.list = sty():column():wrel(1.0):h(trackListHeight):pad(listPadTop, 0, listPadBottom, 0)
		style.column = sty():column():wrel(1.0):h(contentHeight)
		style.labelText = theme:s():text(theme:type("xs")):weight("bold"):fg(theme:color("muted"))
	end

	local cover = div():style(style.cover)
	if props.coverAction ~= nil then cover:onClick(props.coverAction) end
	if props.coverMenu ~= nil then cover:onContextMenu(props.coverMenu) end
	cover:children(props.cover(coverSize))

	---@type wonderland.Element?
	local label = nil
	if props.label ~= nil then
		label = div():style(style.labelRow):children(text(props.label):style(style.labelText))
		if props.icons ~= nil then label:children(props.icons) end
	end

	-- The title, subtitle and meta lines, kept with the words they were measured for: on a phone
	-- each of them is as wide as its own ink rather than the page's width.
	local lines = styles.of(theme, "collectionLines", content) --[[@as beat.components.CollectionLines]]
	local subtitleText = props.subtitle
	-- The title size follows the phone breakpoint, not the content width alone: a desktop and a
	-- phone can share this record at the same content width, and the lines measured for one
	-- breakpoint are the wrong width for the other.
	if
		lines.titleText ~= props.title
		or lines.metaText ~= props.meta
		or lines.subtitleText ~= subtitleText
		or lines.phoneHero ~= phoneHero
		or lines.mobile ~= mobile
	then
		lines.titleText, lines.metaText, lines.subtitleText, lines.phoneHero = props.title, props.meta, subtitleText, phoneHero
		lines.mobile = mobile
		local titleStyle = theme:s():text(titleSize):weight("black"):fg(theme:color("text")):ellipsis()
		local metaStyle = theme:s():text(theme:type("sm")):fg(theme:color("muted")):ellipsis()
		if phoneHero then
			titleStyle:w(fittedWidth(app, content, props.title, titleStyle, titleSize))
			metaStyle:w(fittedWidth(app, content, props.meta, metaStyle, theme:type("sm")))
		else
			metaStyle:wrel(1.0)
		end
		lines.title, lines.meta = titleStyle, metaStyle
		if subtitleText ~= nil then
			local subtitleStyle = theme:s():text(subtitleSize):weight("semibold"):fg(theme:color("text")):ellipsis()
			if phoneHero then
				subtitleStyle:w(fittedWidth(app, content, subtitleText, subtitleStyle, subtitleSize))
			else
				subtitleStyle:wrel(1.0)
			end
			lines.subtitle = subtitleStyle
		else
			lines.subtitle = nil
		end
	end

	---@type wonderland.Element?
	local subtitle = nil
	if subtitleText ~= nil then
		subtitle = text(subtitleText):style(assert(lines.subtitle))
		if props.subtitleAction ~= nil then subtitle:onClick(props.subtitleAction) end
	end

	local actionsRow = collection.actions(app, ctx, props, style.actionsRow, style.play)

	--- The info column's lines in order, the label and subtitle only where there is one.
	local info = div():style(style.info)
	if label ~= nil then info:children(label) end
	info:children(text(props.title):style(lines.title))
	if subtitle ~= nil then info:children(subtitle) end
	info:children(text(props.meta):style(lines.meta), actionsRow)

	local hero = div():style(style.hero)
	if phoneHero or stacked then
		hero:children(div():style(style.artRow):children(cover), info)
	else
		hero:children(cover, info)
	end

	local rows = {}
	local ratingWidth = props.ratings and ratings and trackRow.ratingWidth(app, content, mobile) or nil
	if hasTracks and theme.compactLists and not mobile then
		rows[1] = collection.head(app, ctx, content, tableHeaderHeight, ratingWidth)
	end

	local viewport = metrics.viewportHeight(app, window.width, window.height)
	-- The helper counts the shell's top padding above the content and a margin under it, so the
	-- last row still reaches the fold and comes to rest clear of the bottom bar.
	local limit = metrics.pageScrollLimit(app, window, contentHeight)
	app.services.scroll:setLimit(app.navigator:key(), limit)
	-- An offset kept from a taller layout is clamped here too, so a page that grew shorter does
	-- not open scrolled past its own list.
	local scroll = math.min(app.services.scroll:offset(app.navigator:key()), limit)
	local trackStart = heroHeight + listPadTop + tableHeaderHeight
	local first, last, top = app.services.scroll.slices(
		#props.tracks,
		1,
		rowHeight,
		math.max(0, scroll - trackStart),
		viewport
	)

	if top > 0 then rows[#rows + 1] = div():style(sty():h(top)) end
	for at = first, last do
		local track = props.tracks[at]
		if track ~= nil then
			local kept = rowProps[track]
			if kept == nil then
				---@type beat.components.TrackRowProps
				kept = {
					track = track,
					showAlbum = false,
					index = props.trackIndex ~= nil ? props.trackIndex(track, at) : at,
					current = current?.id == track.id,
					playing = playing,
					onClick = props.trackAction(track, at)
				}
				rowProps[track] = kept
			end
			kept.index = props.trackIndex ~= nil ? props.trackIndex(track, at) : at
			kept.current = current?.id == track.id
			kept.playing = playing
			kept.loading = kept.current and loading
			kept.onClick = props.trackAction(track, at)
			kept.width = content
			kept.rating = props.ratings and ratings and app.services.collections.taxonomy:rating(names.trackKey(track)) or nil
			kept.mobile = mobile
			kept.ui = ctx
			rows[#rows + 1] = trackRow.view(app, kept --[[@as beat.components.TrackRowProps]])
		end
	end
	if #props.tracks == 0 and props.empty ~= nil then rows[#rows + 1] = props.empty end

	return div():style(style.column):children(hero, div():style(style.list):children(rows))
end

return collection
