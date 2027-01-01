-- An album as the shelf shows it: its cover with a play control, and the title block beneath.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local cover = require("beat.app.components.cover")
local mark = require("beat.app.components.mark")
local styles = require("beat.app.components.helpers.styles")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty
local memo = wonderland.memo

-- What the play control sends on the album that is already the current one.
---@type beat.TogglePlayMessage
local TOGGLE_PLAY = { type = "togglePlay" }

---@class beat.components.AlbumActions
---@field open beat.Message # Navigate to the album's page
---@field play beat.Message # Play the album
---@field menu beat.Message # Open the album's menu where the pointer is

-- What an album's card or row sends, made once per album rather than once per card per frame.
---@type table<beat.Album, beat.components.AlbumActions>
local actions = setmetatable({}, { __mode = "k" })

local albumCard = {}

--- The props a card is built from, kept per album: every shelf builds its cards again on each
--- frame of a scroll, and only the room the card has and the context it draws in change.
---@class beat.components.AlbumKept
---@field album beat.Album
---@field cover beat.components.CoverProps
---@field icon beat.ui.IconProps

---@type table<beat.Album, beat.components.AlbumKept>
local propsOf = setmetatable({}, { __mode = "k" })

-- The version each card slot is drawn at, kept per album: a card is built on every frame of a
-- scroll, and the record is replaced only when one of the things its builder reads has moved.
---@type table<beat.Album, table<number, table>>
local versions = setmetatable({}, { __mode = "k" })

-- The inputs of the card the memo builder is making, written before it is called. A closure made
-- per card per frame would be an upvalue the trace compiler closes each time.
---@class beat.components.AlbumCardBuild
---@field app beat.App
---@field album beat.Album
---@field width number
---@field ctx beat.ui.Context
---@field theme beat.Theme
---@field actions beat.components.AlbumActions
---@field onPlay beat.Message
---@field styles beat.components.AlbumCardStyles
---@field coverProps beat.components.CoverProps
---@field iconProps beat.ui.IconProps
local cardBuild = {} --[[@as beat.components.AlbumCardBuild]]

---@return wonderland.Element
local function buildCard()
	local s = cardBuild
	local app, album, ctx = s.app, s.album, s.ctx
	local actions, styles, onPlay = s.actions, s.styles, s.onPlay
	local art = div():style(styles.art):children(cover.view(app, s.coverProps))
	if s.theme.coverPlay then
		local own = mark.view(app, s.iconProps.name == "pause" and "pause" or "play", styles.buttonSize)
		art:children(div():style(own ~= nil and styles.playOwn or styles.play):onClick(onPlay):children(own or ui.icon(ctx, s.iconProps)))
	end
	return div()
		:style(styles.card):hover(styles.cardHover):onClick(actions.open)
		:onContextMenu(actions.menu)
		:children(
			art,
			div()
				:style(styles.block)
				:children(text(album.title):style(styles.title), text(album.artist):style(styles.artist))
		)
end

--- The messages a card or a row of one album sends, shared by every view that shows the album.
--- A message is read by whoever handles it, never changed, so the same table can be sent again.
---@param album beat.Album
---@return beat.components.AlbumActions
function albumCard.actions(album)
	local found = actions[album]
	if found == nil then
		local id = album.id
		-- The menu opens where the pointer is, and a right-click is what asked for it: the
		-- pointer was set to the click before the handler runs, so the message names no place and
		-- the view keeps no closure to make one. A closure per album is what left the trace
		-- compiler closing an upvalue on the frame that built the shelf.
		found = {
			open = { type = "navigate", page = { kind = "album", id = id } },
			play = { type = "playAlbum", id = id },
			menu = { type = "open", overlay = "menu", menu = "album", id = id }
		}
		actions[album] = found
	end
	return found
end

---@class beat.components.AlbumCardStyles
---@field card wonderland.StyleBuilder
---@field cardHover wonderland.StyleBuilder
---@field art wonderland.StyleBuilder
---@field play wonderland.StyleBuilder
---@field block wonderland.StyleBuilder
---@field title wonderland.StyleBuilder
---@field artist wonderland.StyleBuilder
---@field playOwn wonderland.StyleBuilder # Without the disc, for one the skin draws
---@field buttonSize number
---@field iconSize number
---@field radius number

---@class beat.components.AlbumCardProps
---@field album beat.Album
---@field width number # The card's width; the cover is square
---@field ui beat.ui.Context
---
---@class beat.components.AlbumCardHeightProps
---@field width number # The card's width

--- The card's cover plus the title block beneath it. The block's height comes from the type it
--- sets, rather than a fixed guess: a type scale change must not cut an artist line in half.
---@param app beat.App
---@param width number
---@return number
function albumCard.height(app, width)
	local theme = app.services.appearance.theme
	return width + theme:px(11) + theme:type("base") + theme:px(2) + theme:type("sm")
end

---@param app beat.App
---@param album beat.Album
---@param width number # The card's width; the cover is square
---@param ctx beat.ui.Context
---@param slot number? # Which card of the album this is when a page shows it twice; 0 by default
---@return wonderland.Element
function albumCard.view(app, album, width, ctx, slot)
	local theme = app.services.appearance.theme
	local actions = albumCard.actions(album)
	local current = app.services.playback:current()
	local thisAlbum = current?.albumId == album.id
	local playing = thisAlbum and app.services.playback.player:isPlaying()
	-- A click opens the album; the play control plays it, or pauses it while it is the current one.
	local onPlay = thisAlbum and TOGGLE_PLAY or actions.play

	local s = styles.of(theme, "albumCard", width) --[[@as beat.components.AlbumCardStyles]]
	if s.card == nil then
		local height = albumCard.height(app, width)
		local said = theme.marks.play
		local button = math.min(width, theme:px(said?.size or 36))
		local inset = said?.at == "center" and math.floor((width - button) / 2) or math.max(0, width - button - theme:px(8))
		s.card = sty():w(width):h(height):column()
		s.cardHover = sty():w(width):h(height):column():bright(1.08)
		s.art = sty():size(width, width)
		s.play = theme:fill(sty()
			:size(button, button):radius(theme:radius("circle", "play")):offset(inset, inset), "play")
			:align("center"):justify("center")
		s.block = sty():column():pad(theme:px(11), 0, 0, 0):gap(theme:px(2))
		s.title = theme:s():w(width):text(theme:type("base")):weight("semibold"):fg(theme:color("text")):ellipsis()
		s.artist = theme:s():w(width):text(theme:type("sm")):weight("regular"):fg(theme:color("muted")):ellipsis()
		s.playOwn = sty():size(button, button):offset(inset, inset)
		s.buttonSize = button
		s.iconSize = math.floor(button / 2)
		s.radius = theme:radius("md", "covers")
	end

	-- The cover's props are kept with the card and only the size is written again: a cover is
	-- asked for on every card of every frame, and a props table it is only read from is not one
	-- the frame has to make.
	local kept = propsOf[album]
	if kept == nil then
		kept = {
			album = album,
			cover = { album = album, size = width, radius = s.radius, sheen = true },
			icon = { name = playing ? "pause" : "play", size = s.iconSize, colour = theme.playInk }
		}
		propsOf[album] = kept
	end
	local coverProps = kept.cover
	coverProps.album, coverProps.size, coverProps.radius = album, width, s.radius

	-- The play glyph's props are kept with the card too: the name of the glyph and the two lengths
	-- are all that change, and a props table made for every card of every frame is a table the
	-- frame collects.
	local iconProps = kept.icon
	iconProps.name, iconProps.size, iconProps.colour = playing ? "pause" : "play", s.iconSize, theme.playInk

	-- The cover is still asked for every frame, outside the memo, so the cover service knows the
	-- card is on screen and its sweep keeps the texture the cached subtree draws. The asset is part
	-- of the version, so a placeholder is replaced as soon as the decode lands.
	local coverAsset = app.services.covers:request(album, width)

	-- The key is the album and its slot on the page: the same album can sit in more than one shelf
	-- of Home. The version record is replaced only when one of the card's inputs moves, so the
	-- memo compares one table identity rather than building a table per card per frame.
	local book = versions[album]
	if book == nil then
		book = {}
		versions[album] = book
	end
	local token = slot or 0
	local version = book[token]
	local mix = theme.mix
	if
		version == nil
		or version.app ~= app
		or version.theme ~= theme
		or version.mix ~= mix
		or version.assets ~= app.assets
		or version.width ~= width
		or version.id ~= album.id
		or version.title ~= album.title
		or version.artist ~= album.artist
		or version.coverAsset ~= coverAsset
		or version.thisAlbum ~= thisAlbum
		or version.playing ~= playing
	then
		version = {
			app = app,
			theme = theme,
			mix = mix,
			assets = app.assets,
			width = width,
			id = album.id,
			title = album.title,
			artist = album.artist,
			coverAsset = coverAsset,
			thisAlbum = thisAlbum,
			playing = playing
		}
		book[token] = version
	end

	cardBuild.app, cardBuild.album, cardBuild.width, cardBuild.ctx = app, album, width, ctx
	cardBuild.theme, cardBuild.actions, cardBuild.onPlay = theme, actions, onPlay
	cardBuild.styles, cardBuild.coverProps, cardBuild.iconProps = s, coverProps, iconProps
	return memo(album.id * 8 + token, version, buildCard)
end

return albumCard
