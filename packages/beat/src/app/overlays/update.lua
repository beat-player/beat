-- The update a check found: what it is, what is installed, and the two ways out of the dialog.
-- The service owns the download and the restart; this only says what they are doing. A phone
-- closes the dialog once its browser has the APK, because the system's installer takes it from
-- there; a desktop stays open to show the download and then asks for the restart that swaps the
-- executable.
local wonderland = require("wonderland")
local dialog = require("beat.app.components.dialog")
local platform = require("beat.platform")

local div, sty = wonderland.div, wonderland.sty

---@class beat.UpdateOverlayState: beat.OverlayState

---@class beat.UpdateOverlay: beat.OverlaySurface
local update = { leaves = true }

---@param app beat.App
---@param _params beat.OverlayParams
---@return beat.UpdateOverlayState
function update.new(app, _params)
	return {}
end

---@param app beat.App
---@param overlay beat.OverlayInstance<beat.UpdateOverlayState>
---@param message beat.AnyMessage
function update.update(app, overlay, message)
	-- On a phone the download belongs to the browser and the dialog has done its work. Closing it
	-- here and letting the message through means the service still opens the link without a second
	-- message kind or a dialog left over the settings page.
	if message.type == "applyUpdate" and platform.android then
		app:close("update")
	end
	return false
end

-- What the transfer is doing, as the line above the bar says it. The percent only changes when a
-- whole percent arrives, so the line is rebuilt then rather than on every frame the dialog is open.
local DOWNLOADING = "Downloading…"
---@type { percent: number?, text: string }
local downloadTextCache = { percent = nil, text = DOWNLOADING }

---@param progress number?
---@return string
local function downloadText(progress)
	if progress == nil then return DOWNLOADING end
	local percent = math.floor(progress * 100)
	if percent ~= downloadTextCache.percent then
		downloadTextCache.percent = percent
		downloadTextCache.text = DOWNLOADING .. " " .. percent .. "%"
	end
	return downloadTextCache.text
end

-- The offer's line, and the installed version in the otherwise idle dialog: the same string for
-- the same offer or version, rather than a concatenation per frame.
---@type table<beat.UpdateOffer, string>
local offerLines = setmetatable({}, { __mode = "k" })

---@param offer beat.UpdateOffer?
---@return string
local function offerLine(offer)
	if offer == nil then return "An update is ready to install." end
	local line = offerLines[offer]
	if line == nil then
		line = offer.label .. " is ready to install."
		offerLines[offer] = line
	end
	return line
end

---@type table<string, string>
local installedLines = {}

---@param version string
---@return string
local function installedLine(version)
	local line = installedLines[version]
	if line == nil then
		line = "You have " .. version
		installedLines[version] = line
	end
	return line
end

--- What the dialog's bar shows for the service as it is: the fraction the transfer last
--- reported, the bytes behind it when the server gave a length, and whether there is a length at
--- all. No length is what libcurl reports until the response headers arrive, and it is the bar's
--- one reason to slide rather than fill.
---@class beat.UpdateBarState: beat.OverlayState
---@field fraction number?
---@field received number?
---@field total number?
---@field indeterminate boolean

---@class beat.UpdateBarSource
---@field status string?
---@field progress number?
---@field progressReceived number?
---@field progressTotal number?

---@param service beat.UpdateBarSource
---@return beat.UpdateBarState
function update.barState(service)
	local total = service.progressTotal
	return {
		fraction = service.progress,
		received = service.progressReceived,
		total = total,
		indeterminate = service.status == "downloading" and total == nil
	}
end

local MEGABYTE = 1024 * 1024

--- What the last line about the transfer was made from, so an unchanged pair of numbers asks for
--- no formatting.
---@class beat.UpdateBytesCache
---@field received number?
---@field total number?
---@field text string?

---@type beat.UpdateBytesCache
local bytesTextCache = { received = nil, total = nil, text = nil }

--- The transfer in bytes, as the muted line under the bar writes it, or nothing when the server
--- did not say how large the file is.
---@param received number?
---@param total number?
---@return string?
function update.bytesText(received, total)
	if type(received) ~= "number" or type(total) ~= "number" or total <= 0 then return nil end
	if received ~= bytesTextCache.received or total ~= bytesTextCache.total then
		bytesTextCache.received = received
		bytesTextCache.total = total
		bytesTextCache.text = string.format("%.1f of %.1f MB", received / MEGABYTE, total / MEGABYTE)
	end
	return bytesTextCache.text
end

--- How many whole pixels the fill covers: a bar this wide at this fraction. The fill is snapped
--- to a pixel so a redraw of the same fraction draws the same rectangle, and a canvas is not asked
--- to antialias a width that will be cut off anyway.
---@param fraction number?
---@param width number
---@return number
function update.fillWidth(fraction, width)
	if type(fraction) ~= "number" or fraction ~= fraction then return 0 end
	local clamped = math.max(0, math.min(1, fraction))
	return math.floor(width * clamped)
end

---@class beat.UpdateBarDraw
---@field width number
---@field height number
---@field fraction number?
---@field indeterminate boolean
---@field track string
---@field fill string
---@field style wonderland.StyleBuilder
---@field draw fun(canvas: wonderland.Canvas)

--- The draw of one bar, made when the record is made rather than by every frame: a function
--- declared in the view is a closure the trace compiler closes each time, which leaves the frame
--- interpreted. The record's numbers are read here when the frame is painted.
---@param state beat.UpdateBarDraw
---@return fun(canvas: wonderland.Canvas)
local function drawFor(state)
	return function(canvas)
		local height = canvas.height
		local radius = height / 2
		canvas:rect(0, 0, canvas.width, height, state.track, radius)
		if state.indeterminate then
			-- A band a little under a third of the track, sliding across and off it once every
			-- one and two-third seconds. Time is read here so a frame the app asks for moves it
			-- without the view being built again.
			local band = canvas.width * 0.3
			local span = canvas.width + band
			local start = (wonderland.time.now() * 0.6) % 1 * span - band
			local left = math.max(0, start)
			local right = math.min(canvas.width, start + band)
			if right > left then canvas:rect(left, 0, right - left, height, state.fill, radius) end
		else
			local filled = update.fillWidth(state.fraction, canvas.width)
			if filled > 0 then canvas:rect(0, 0, filled, height, state.fill, radius) end
		end
	end
end

--- The bar: a track in the theme's border colour, an accent fill over it, and the same rounded
--- ends for both. Its style and draw are kept for the one width the dialog has, on the theme that
--- made them: a progress change updates the record's fraction rather than making a draw per frame.
---@param theme beat.Theme
---@param width number
---@param height number
---@param fraction number?
---@param indeterminate boolean
---@return wonderland.Element
local function barView(theme, width, height, fraction, indeterminate)
	local cache = theme:cache()
	local record = cache.updateBar
	if record == nil or record.width ~= width or record.height ~= height then
		record = {
			width = width,
			height = height,
			fraction = fraction,
			indeterminate = indeterminate,
			track = theme:color("border"),
			fill = theme:color("accent"),
			style = sty():w(width):h(height):radius(theme:radius("full")),
			draw = nil --[[@as fun(canvas: wonderland.Canvas)]]
		}
		record.draw = drawFor(record)
		cache.updateBar = record
	end
	record.fraction = fraction
	record.indeterminate = indeterminate
	return div():style(record.style):clip():canvas(record.draw)
end

---@param app beat.App
---@param _overlay beat.OverlayInstance<beat.UpdateOverlayState>
---@param window wonderland.RenderWindow
function update.view(app, _overlay, window)
	local service = app.services.update
	local theme = app.services.appearance.theme
	local ctx = app:ui(window)
	local body = dialog.new(app, window, 400)
	local status = service.status
	body:copy(offerLine(service.offer))
	local actions
	if status == "downloading" then
		-- The service's own numbers are read here rather than poured into a fresh record: the bar
		-- and the two lines keep their own values and change only when a percent or a byte arrives.
		local fraction, total = service.progress, service.progressTotal
		body:copy(downloadText(fraction))
		body:add(barView(theme, body.inner, theme:px(6), fraction, total == nil), theme:px(6))
		local bytes = update.bytesText(service.progressReceived, total)
		if bytes ~= nil then body:copy(bytes) end
	elseif status == "ready" then
		body:copy("Restart beat to finish")
		actions = { dialog.button(app, ctx, "Restart", { type = "relaunchUpdate" }, "primary") }
	else
		body:copy(installedLine(service.installedVersion))
		actions = {
			dialog.button(app, ctx, "Later", { type = "dismiss" }),
			dialog.button(app, ctx, "Update", { type = "applyUpdate" }, "primary")
		}
	end

	return body:view({
		title = "Update available",
		dismiss = false,
		actions = actions
	})
end

return update
