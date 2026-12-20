-- Changing an album's or a track's front cover: the chosen image is previewed, and confirming writes
-- it into every track the item covers. The file dialog belongs to the metadata service, so its
-- answer arrives here as a message like every other choice.
local wonderland = require("wonderland")
local ui = require("beat-ui")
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
local coverPicker = {}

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
function coverPicker.close(_app, overlay)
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
	local panelWidth = ctx:panelWidth(440)
	local padding = theme:px(20)
	local gap = theme:px(14)
	local content = panelWidth - padding * 2
	local previewSide = math.min(theme:px(220), content)
	local asset = previewFor(app, state, previewSide)

	local preview
	if asset ~= nil then
		preview = div():style(
			sty()
				:size(previewSide, previewSide):radius(theme:radius("md")):image(asset.texture, asset.uv)
				:border(theme:px(1), theme:color("border"))
		)
	else
		local label = state.path == nil and "No image selected" or path.basename(state.path)
		preview = div()
			:style(
				sty()
					:size(previewSide, previewSide):column():gap(theme:px(8)):align("center"):justify("center")
					:radius(theme:radius("md")):bg(theme:color("surface")):border(theme:px(1), theme:color("border"))
			):children({
				ui.icon(ctx, { name = "disc", size = theme:px(42), colour = theme:color("muted") }),
				text(label):style(
					theme:s():wrel(1.0):text(theme:type("xs")):fg(theme:color("muted")):ellipsis():align("center")
				)
			})
	end

	local fileName = state.path ~= nil and path.basename(state.path) or "Choose a JPEG or PNG image."
	local dialog = winit.FileDialog
	local noPicker = platform.android and (dialog == nil or dialog.pickFile == nil)
	local lines = {
		text(state.heading):style(theme:s():wrel(1.0):text(theme:type("lg")):weight("bold"):fg(theme:color("text")):ellipsis()),
		text(state.detail):style(theme:s():wrel(1.0):text(theme:type("sm")):fg(theme:color("muted")):ellipsis()),
		div():style(sty():row():wrel(1.0):justify("center")):children({ preview }),
		text(fileName):style(theme:s():wrel(1.0):text(theme:type("sm")):fg(theme:color("text")):ellipsis())
	}
	local height = padding * 2 + theme:px(26) + theme:px(18) + previewSide + theme:px(20) + theme:px(32) + gap * 5
	if state.error ~= nil then
		lines[#lines + 1] = text(state.error):style(
			theme:s():wrel(1.0):text(theme:type("sm")):fg(theme:color("danger")):ellipsis()
		)
		height += theme:px(18) + gap
	end
	if noPicker then
		lines[#lines + 1] = text("No document picker is available on this device."):style(
			theme:s():wrel(1.0):text(theme:type("sm")):fg(theme:color("muted")):ellipsis()
		)
		height += theme:px(18) + gap
	end
	local buttons = {}
	if not noPicker then
		buttons[#buttons + 1] = ui.button(ctx, {
			label = "Choose image…",
			onClick = PICK,
			icon = "folder",
			height = theme:px(30)
		})
	end
	buttons[#buttons + 1] = ui.button(ctx, {
		label = "Cancel",
		onClick = DISMISS,
		variant = "quiet",
		height = theme:px(30),
		width = theme:px(80)
	})
	buttons[#buttons + 1] = ui.button(ctx, {
		label = "Save",
		onClick = state.path ~= nil and SAVE or KEEP,
		variant = state.path ~= nil and "primary" or "secondary",
		height = theme:px(30),
		width = theme:px(74)
	})
	lines[#lines + 1] = div():style(sty():row():wrel(1.0):h(theme:px(32)):gap(theme:px(8)):align("center"):justify("end")):children(buttons)

	local panel = div()
		:style(
			sty()
				:w(panelWidth):h(height):column():pad(padding):gap(gap):radius(theme:radius("lg"))
				:bg(theme:color("elevated")):border(theme:px(1), theme:color("border"))
				:shadow(0, theme:px(16), theme:px(42), "#00000099")
		):onClick(KEEP):children(lines)

	return div()
		:style(sty():fill():offset(0, 0):z(132):column():align("center"):justify("center"):bg(theme:color("overlay")))
		:onClick(DISMISS):children({ panel })
end

return coverPicker
