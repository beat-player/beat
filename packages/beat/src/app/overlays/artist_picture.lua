-- What an artist looks like: one of their covers, or an image of one's own. The first of the covers is what an artist has
-- until something is chosen, so choosing that is going back to it.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local path = require("path")
local winit = require("winit")
local artwork = require("beat.music.artwork")
local platform = require("beat.platform")
local cover = require("beat.app.components.cover")
local dialog = require("beat.app.components.dialog")
local imagePreview = require("beat.app.components.image_preview")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@class beat.ArtistPictureState: beat.OverlayState
---@field artist beat.Artist
---@field covers beat.Album[] # Those to choose from, the first of them being what there is without a choice
---@field choices beat.AnyMessage[] # What a press on each says
---@field chosen number? # Which of them
---@field own beat.Album? # What was chosen before
---@field path string? # The image that was chosen now
---@field error string?
---@field preview beat.components.ImagePreview?

---@class beat.ArtistPictureOverlay: beat.OverlaySurface
local artistPicture = { leaves = true }

-- More than anybody looks through, and each is a picture to read.
local MOST = 40
local ACROSS, BIG = 5, 168

local PICK, KEEP, CANCEL = { type = "coverPick" }, { type = "keep" }, { type = "dismiss" }
local SAVE = { type = "artistPictureSave", custom = true } --[[@as beat.AnyMessage]]

---@param state beat.ArtistPictureState
---@param file string
local function choose(state, file)
	if artwork.isCoverImage(file) then
		state.path, state.chosen, state.error = file, nil, nil
	else
		state.error = "Choose a JPEG or PNG image"
	end
end

---@param app beat.App
---@param params { id: number?, path: string? }
---@return beat.ArtistPictureState?
function artistPicture.new(app, params)
	local library = app.services.library.current
	local artist = library ~= nil and params.id ~= nil and library:artist(params.id) or nil
	if artist == nil then return nil end
	local covers, choices = {}, {} ---@type beat.Album[], beat.AnyMessage[]
	for at, album in ipairs(artist.albums) do
		if (at == 1 or album.coverCache ~= nil) and #covers < MOST then
			covers[#covers + 1] = album
			choices[#covers] = { type = "artistPictureChoice", custom = true, at = #covers } --[[@as beat.AnyMessage]]
		end
	end
	local own = app.services.artistPictures:own(artist)
	---@type beat.ArtistPictureState
	local state = { artist = artist, covers = covers, choices = choices, own = own, chosen = own == nil and 1 or nil }
	if type(params.path) == "string" then choose(state, params.path) end
	return state
end

---@param _app beat.App
---@param overlay beat.OverlayInstance<beat.ArtistPictureState>
function artistPicture.gone(_app, overlay) imagePreview.drop(overlay.state) end

--- Whether something else was chosen than there is.
---@param state beat.ArtistPictureState
---@return boolean
local function isOther(state) return state.path ~= nil or state.chosen ~= nil and (state.chosen > 1 or state.own ~= nil) end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.ArtistPictureState>
---@param message beat.AnyMessage
function artistPicture.update(app, overlay, message)
	local state = overlay.state
	if message.type == "coverPicked" then
		if type(message.path) == "string" and message.path ~= "" then choose(state, message.path) end
	elseif message.type == "artistPictureChoice" then
		state.chosen, state.path, state.error = message.at --[[@as number]], nil, nil
	elseif message.type == "artistPictureSave" then
		app:close(overlay)
		if isOther(state) then
			local album = state.chosen ~= nil and state.chosen > 1 and state.covers[state.chosen] or nil
			app:act({ type = "artistPicture", id = state.artist.id, path = state.path or album?.coverCache })
		end
	else
		return false
	end
	app:refresh()
	return true
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.ArtistPictureState>
---@param window wonderland.RenderWindow
---@return wonderland.Element
function artistPicture.view(app, overlay, window)
	local state, theme, ctx = overlay.state, app.services.appearance.theme, app:ui(window)
	local body = dialog.new(app, window, 440)
	local inner, gap = body.inner, theme:px(10)
	local big = math.min(theme:px(BIG), inner)

	local asset = imagePreview.of(app, state, state.path, big)
	local album = state.path == nil and (state.chosen ~= nil and state.covers[state.chosen] or state.own) or nil
	local picture ---@type wonderland.Element
	if asset ~= nil then
		picture = div():style(sty():size(big, big):radius(theme:artistRadius("lg")):image(asset.texture, asset.uv))
	elseif album ~= nil then
		picture = cover.view(app, { album = album, size = big, radius = theme:artistRadius("lg") })
	else
		picture = div():style(sty():size(big, big):radius(theme:artistRadius("lg")):row():align("center"):justify("center"):bg(theme:color("surface"))):children(
			ui.icon(ctx, { name = "person", size = theme:px(48), colour = theme:color("muted") })
		)
	end
	body:add(div():style(sty():row():w(inner):h(big):justify("center")):children(picture), big)
	local picker = winit.FileDialog
	if not (platform.android and (picker == nil or picker.pickFile == nil)) then
		local tall = theme:px(38)
		body:add(div():style(sty():row():w(inner):h(tall):justify("center")):children(dialog.button(app, ctx, "Choose image…", PICK, "secondary", "folder")), tall)
	end
	if state.error ~= nil then
		body:copy(state.error, "danger")
	elseif state.path ~= nil then
		body:copy(path.basename(state.path))
	end

	if #state.covers > 1 then
		body:copy("From their albums")
		local ring = theme:px(3)
		local tile = math.floor((inner - gap * (ACROSS - 1)) / ACROSS)
		local rows = math.ceil(#state.covers / ACROSS)
		local height = rows * tile + (rows - 1) * gap
		local grid = div():style(sty():column():w(inner):h(height):gap(gap))
		for row = 0, rows - 1 do
			local line = div():style(sty():row():w(inner):h(tile):gap(gap))
			for at = row * ACROSS + 1, math.min(#state.covers, (row + 1) * ACROSS) do
				local box = sty():size(tile, tile):row():align("center"):justify("center"):radius(theme:radius("md", "covers"))
				if at == state.chosen then box:bg(theme:color("accent")) end
				local one = div():style(box)
				line:children(one:onClick(state.choices[at]):children(cover.view(app, { album = assert(state.covers[at]), size = tile - ring * 2, radius = theme:radius("sm", "covers"), sheen = true })))
			end
			grid:children(line)
		end
		body:add(grid, height)
	end

	local canSave = isOther(state)
	return body:view({ title = state.artist.name, z = 132, actions = {
		dialog.button(app, ctx, "Cancel", CANCEL),
		dialog.button(app, ctx, "Save", canSave and SAVE or KEEP --[[@as beat.AnyMessage]], canSave and "primary" or "secondary")
	} })
end

return artistPicture
