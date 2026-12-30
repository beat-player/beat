-- Changing an album's or a track's front cover: the chosen image is previewed, and confirming writes
-- it into every track the item covers. The file dialog belongs to the metadata service, so its
-- answer arrives here as a message like every other choice.
local wonderland = require("wonderland")
local ui = require("beat-ui")
local dialog = require("beat.app.components.dialog")
local path = require("path")
local artwork = require("beat.music.artwork")
local platform = require("beat.platform")
local winit = require("winit")

local div, text, sty = wonderland.div, wonderland.text, wonderland.sty

---@class beat.CoverPickerState: beat.OverlayState
---@field kind "album"|"track"
---@field id number
---@field trackIds number[]
---@field heading string
---@field detail string
---@field path string?
---@field error string?
---@field previewAsset wonderland.Asset?
---@field previewAssets wonderland.Assets?
---@field previewPath string?
---@field previewSize number?

---@class beat.CoverPickerOverlay: beat.OverlaySurface
local coverPicker = { leaves = true }

---@type beat.CoverPickMessage
local PICK = { type = "coverPick" }
---@type beat.CoverSaveMessage
local SAVE = { type = "coverSave" }
---@type beat.KeepMessage
local KEEP = { type = "keep" }
---@type beat.DismissMessage
local DISMISS = { type = "dismiss" }

---@param app beat.App
---@param params beat.OverlayParams
---@return beat.CoverPickerState?
function coverPicker.new(app, params)
	local library = app.services.library.current
	if library == nil or type(params.id) ~= "number" then return nil end

	---@type "album"|"track"
	local kind
	---@type number[]
	local trackIds = {}
	local heading, detail
	if params.kind == "album" then
		local album = library:album(params.id)
		if album == nil or #album.tracks == 0 then return nil end
		kind = "album"
		for at, track in ipairs(album.tracks) do trackIds[at] = track.id end
		heading = "Change cover"
		detail = "Writes the cover into " .. #trackIds .. (#trackIds == 1 and " track" or " tracks") .. "."
	elseif params.kind == "track" then
		local track = library:track(params.id)
		if track == nil then return nil end
		kind = "track"
		trackIds[1] = track.id
		heading = "Change track cover"
		detail = "Writes the cover into this track."
	else
		return nil
	end

	local selected = type(params.path) == "string" and params.path or nil
	---@type beat.CoverPickerState
	local state = {
		kind = kind,
		id = params.id,
		trackIds = trackIds,
		heading = heading,
		detail = detail,
		path = selected,
		error = nil,
		previewAsset = nil,
		previewAssets = nil,
		previewPath = nil,
		previewSize = nil
	}
	if selected ~= nil and not artwork.isCoverImage(selected) then
		state.error = "Choose a JPEG or PNG image"
	end
	return state
end

---@param _app beat.App
---@param overlay beat.OverlayInstance<beat.CoverPickerState>
function coverPicker.gone(_app, overlay)
	local state = overlay.state
	if state.previewAsset ~= nil and state.previewAssets ~= nil then
		state.previewAssets:release(state.previewAsset)
	end
	state.previewAsset = nil
	state.previewAssets = nil
	state.previewPath = nil
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.CoverPickerState>
---@param message beat.AnyMessage
function coverPicker.update(app, overlay, message)
	local state = overlay.state
	if message.type == "coverPicked" then
		if type(message.path) == "string" and message.path ~= "" then
			if artwork.isCoverImage(message.path) then
				state.path = message.path
				state.error = nil
			else
				state.error = "Choose a JPEG or PNG image"
			end
			app:refresh()
		end
		return true
	elseif message.type == "coverSave" then
		local selected = state.path
		if selected == nil then
			state.error = "Choose an image first"
			app:refresh()
			return true
		end
		if not artwork.isCoverImage(selected) then
			state.error = "Choose a JPEG or PNG image"
			app:refresh()
			return true
		end
		app:close(overlay)
		app:act({ type = "writeMetadata", trackIds = state.trackIds, changes = { cover = selected } })
		return true
	end
	return false
end

--- Uploads a preview of the selected path for these assets and size, dropping the previous one.
---@param app beat.App
---@param state beat.CoverPickerState
---@param size number
---@return wonderland.Asset?
local function previewFor(app, state, size)
	local selected = state.path
	local assets = app.assets
	if selected == nil or assets == nil then return nil end
	if state.previewAssets == assets and state.previewPath == selected and state.previewSize == size then
		return state.previewAsset
	end
	if state.previewAsset ~= nil and state.previewAssets ~= nil then
		state.previewAssets:release(state.previewAsset)
	end
	state.previewAsset = nil
	state.previewAssets = nil
	state.previewPath = nil
	state.previewSize = nil

	local decoded = artwork.load(selected)
	if decoded == nil then return nil end
	local fitted = artwork.fit(decoded, size)
	decoded:close()
	local ok, uploaded = pcall(assets.upload, assets, fitted)
	if not ok then
		fitted:close()
		return nil
	end
	state.previewAsset = uploaded --[[@as wonderland.Asset]]
	state.previewAssets = assets
	state.previewPath = selected
	state.previewSize = size
	return state.previewAsset
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.CoverPickerState>
---@param window wonderland.RenderWindow
---@return wonderland.Element
function coverPicker.view(app, overlay, window)
	local state = overlay.state
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local body = dialog.new(app, window, 440)
	local content = body.inner
	local previewSide = math.min(theme:px(220), content)
	local asset = previewFor(app, state, previewSide)

	local preview
	if asset ~= nil then
		preview = div():style(
			sty()
				:size(previewSide, previewSide):radius(theme:radius("md", "covers")):image(asset.texture, asset.uv)
				:border(theme:stroke("covers"), theme:color("border"))
		)
	else
		local label = state.path == nil and "No image selected" or path.basename(state.path)
		preview = div()
			:style(
				sty()
					:size(previewSide, previewSide):column():gap(theme:px(8)):align("center"):justify("center")
					:radius(theme:radius("md", "covers")):bg(theme:color("surface")):border(theme:stroke("covers"), theme:color("border"))
			):children({
				ui.icon(ctx, { name = "disc", size = theme:px(42), colour = theme:color("muted") }),
				text(label):style(
					theme:s():text(theme:type("sm")):fg(theme:color("muted")):ellipsis()
				)
			})
	end

	local fileName = state.path ~= nil and path.basename(state.path) or "Choose a JPEG or PNG image."
	local picker = winit.FileDialog
	local noPicker = platform.android and (picker == nil or picker.pickFile == nil)
	body:copy(state.detail)
	body:add(div():style(sty():row():w(content):h(previewSide):justify("center")):children({ preview }), previewSide)
	body:copy(fileName)
	if state.error ~= nil then body:copy(state.error, "danger") end
	if noPicker then body:copy("No document picker is available on this device.") end

	local actions = {}
	if not noPicker then
		actions[1] = dialog.button(app, ctx, "Choose image…", PICK, "secondary", "folder")
	end
	actions[#actions + 1] = dialog.button(app, ctx, "Cancel", DISMISS)
	local chosen = state.path ~= nil
	actions[#actions + 1] = dialog.button(app, ctx, "Save", chosen and SAVE or KEEP, chosen and "primary" or "secondary")

	return body:view({
		title = state.heading,
		z = 132,
		actions = actions
	})
end

return coverPicker
