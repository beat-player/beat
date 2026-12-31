-- Bringing a theme in from somewhere else -- a link, a file on this device -- and taking one out. The
-- appearance service has the themes; this has what it takes to fetch one.
local fs = require("fs")
local path = require("path")
local trash = require("beat.trash")
local files = require("beat.app.services.appearance.files")
local Picker = require("beat.app.services.system.picker")
local metrics = require("beat.app.components.helpers.metrics")

-- How often an open file dialog is checked for an answer.
local PICK_INTERVAL = 0.25

-- A theme is a page of text. Anything this long is something else.
local MOST_BYTES = 256 * 1024
local MOST_PICTURE_BYTES = 40 * 1024 * 1024

local PICTURES = { "png", "jpg", "jpeg", "bmp", "gif", "tga" }

---@class beat.ThemeInstallHandlers
---@field themeInstall fun(self: beat.ThemeInstallService, message: beat.ThemeInstallMessage)
---@field themePick fun(self: beat.ThemeInstallService)
---@field themeImport fun(self: beat.ThemeInstallService, message: beat.ThemeImportMessage)
---@field picturePick fun(self: beat.ThemeInstallService, message: beat.PicturePickMessage)
---@field pictureImport fun(self: beat.ThemeInstallService, message: beat.PictureImportMessage)
---@field editSkin fun(self: beat.ThemeInstallService, message: beat.EditSkinMessage)
---@field themeRemove fun(self: beat.ThemeInstallService, message: beat.ThemeRemoveMessage)

---@class beat.ThemeInstallService: beat.Service
---@field on beat.ThemeInstallHandlers?
---@field app beat.App
---@field appearance beat.AppearanceService
---@field http beat.HttpService
---@field toasts beat.ToastsService
---@field window fun(): winit.Window?
---@field pick beat.FolderPick?
---@field isPicture boolean? # Whether that is for a picture
---@field isForBar boolean? # Which is for the player bar, rather than behind the window
local ThemeInstall = {}
ThemeInstall.__index = ThemeInstall
ThemeInstall.needs = { "app", "appearance", "http", "toasts", "window" }

---@param deps { app: beat.App, appearance: beat.AppearanceService, http: beat.HttpService, toasts: beat.ToastsService, window: fun(): winit.Window? }
---@return beat.ThemeInstallService
function ThemeInstall.new(deps)
	return setmetatable({
		app = deps.app,
		appearance = deps.appearance,
		http = deps.http,
		toasts = deps.toasts,
		window = deps.window
	}, ThemeInstall)
end

--- The address of the file itself, where a link is to the page a site shows it on.
---@param url string
---@return string
local function rawAddress(url)
	local repo, rest = url:match("^https?://github%.com/([^/]+/[^/]+)/blob/(.+)$")
	if repo ~= nil then return "https://raw.githubusercontent.com/" .. repo .. "/" .. rest end
	return url
end

--- Adds a theme and switches to it, which is what someone adding one is about to do.
---@param from string # Where it came from
---@param bytes string
function ThemeInstall:add(from, bytes)
	local name = files.nameFor(from)
	if name == nil or #bytes > MOST_BYTES then
		self.toasts:show("That isn't a skin file", "error")
		return
	end
	local made, problem = files.add(name, bytes)
	if made == nil then
		self.toasts:show(problem or "Couldn't add that skin", "error")
		return
	end
	self.appearance:readFiles()
	self.app:act({ type = "theme", name = made.id })
	self.toasts:show("Added " .. made.name, "info")
end

---@param url string
function ThemeInstall:install(url)
	local address = rawAddress(url:match("^%s*(.-)%s*$") or "")
	if not address:match("^https?://[^/]+/.") then
		self.toasts:show("Paste a link to a .json skin file", "error")
		return
	end
	self.http:request({
		url = address,
		onDone = function(response)
			if response.status ~= 200 or response.body == nil then
				self.toasts:show("Couldn't download that skin", "error")
				return
			end
			self:add(address, response.body)
		end
	})
end

---@param file string
function ThemeInstall:importFile(file)
	local bytes = fs.read(file)
	if bytes == nil then
		self.toasts:show("Couldn't read " .. path.basename(file), "error")
		return
	end
	self:add(file, bytes)
end

--- Puts a picture behind the window. The themes folder gets a copy: the one that was chosen may be gone tomorrow.
---@param file string
function ThemeInstall:importPicture(file)
	local bytes = fs.read(file)
	local kind = bytes ~= nil and #bytes <= MOST_PICTURE_BYTES and require("image").isValid(bytes) and file:match("%.(%w+)$")
	if bytes == nil or not kind then
		self.toasts:show("That isn't a picture beat can show", "error")
		return
	end
	local folder = path.join(files.folder(), "pictures")
	fs.mkdirAll(folder)
	local stem = (path.basename(file):gsub("%.%w+$", ""):gsub("[^%w%-_ ]", ""):match("^%s*(.-)%s*$") or "")
	if stem == "" then stem = "picture" end
	local name, number = stem .. "." .. kind:lower(), 1
	while fs.exists(path.join(folder, name)) and fs.read(path.join(folder, name)) ~= bytes do
		number += 1
		name = stem .. "-" .. number .. "." .. kind:lower()
	end
	if not fs.write(path.join(folder, name), bytes) then
		self.toasts:show("Couldn't write to the skins folder", "error")
		return
	end
	if self.isForBar then
		self.app:act({ type = "barEdit", custom = true, action = "picture", name = "pictures/" .. name })
	else
		self.app:act({ type = "themePicture", name = "pictures/" .. name })
	end
end

--- Whether a file is one that can be behind the window, by its name.
---@param file string
---@return boolean
function ThemeInstall.isPictureFile(file)
	local kind = file:match("%.(%w+)$")
	for _, known in ipairs(PICTURES) do
		if kind ~= nil and kind:lower() == known then return true end
	end
	return false
end

--- Takes a theme out, to the trash: someone may have spent an evening on it.
---@param id string
function ThemeInstall:remove(id)
	local file = self.appearance:fileFor(id)
	if file == nil then return end
	local outcome = trash.delete(path.join(files.folder(), file.file))
	if outcome == nil then
		self.toasts:show("Couldn't remove " .. file.name, "error")
		return
	end
	if self.appearance.settings.values.theme == id then
		self.app:act({ type = "theme", name = self.appearance.theme.isDark and "night" or "day" })
	end
	self.appearance:readFiles()
	self.toasts:show("Removed " .. file.name, "info")
end

---@return boolean changed
---@return boolean|number busy
function ThemeInstall:step()
	local pick = self.pick
	if pick == nil then return false, false end
	local chosen, status = Picker.poll(pick)
	if chosen == nil and status == nil then return false, PICK_INTERVAL end
	self.pick = nil
	if chosen ~= nil then
		if self.isPicture then self:importPicture(chosen) else self:importFile(chosen) end
	elseif status == "no-picker" then
		self.toasts:show("No file picker is available on this device", "error")
	elseif status == "failed" then
		self.toasts:show("Could not read that file", "error")
	end
	return true, false
end

function ThemeInstall:close()
	local pick = self.pick
	self.pick = nil
	if pick ~= nil then Picker.cancel(pick) end
end

ThemeInstall.on = {
	---@param self beat.ThemeInstallService
	---@param message beat.ThemeInstallMessage
	themeInstall = function(self, message) self:install(message.url) end,
	---@param self beat.ThemeInstallService
	themePick = function(self)
		if self.pick ~= nil then return end
		self.isPicture = false
		self.pick = Picker.startFile(self.window(), {
			title = "Choose a skin",
			filters = { { name = "Skins", extensions = { "json" } } }
		})
	end,
	---@param self beat.ThemeInstallService
	---@param message beat.ThemeImportMessage
	themeImport = function(self, message) self:importFile(message.path) end,
	---@param self beat.ThemeInstallService
	---@param message beat.PicturePickMessage
	picturePick = function(self, message)
		if self.pick ~= nil then return end
		self.isPicture, self.isForBar = true, message.target == "bar"
		self.pick = Picker.startFile(self.window(), { title = "Choose a picture", filters = { { name = "Pictures", extensions = PICTURES } } })
	end,
	---@param self beat.ThemeInstallService
	---@param message beat.PictureImportMessage
	pictureImport = function(self, message)
		self.isForBar = false
		self:importPicture(message.path)
	end,
	--- Opens the editor on the skin that is on, or on another. One that is not anyone's own is copied first, and the
	--- copy is what is edited.
	---@param self beat.ThemeInstallService
	---@param message beat.EditSkinMessage
	editSkin = function(self, message)
		local app, window = self.app, self.app.window
		-- There is no room for it on a phone.
		if window ~= nil and metrics.mobile(app, window.width) or app:overlay("skin_editor") ~= nil then return end
		if message.id ~= nil and message.id ~= self.appearance.theme.name then app:act({ type = "theme", name = message.id }) end
		local file = message.id ~= nil and self.appearance:fileFor(message.id) or message.id == nil and self.appearance.file or nil
		if message.isNew or file == nil or file.plugin ~= nil then app:act({ type = "createTheme" }) end
		app:act({ type = "open", overlay = "skin_editor" })
	end,
	---@param self beat.ThemeInstallService
	---@param message beat.ThemeRemoveMessage
	themeRemove = function(self, message) self:remove(message.id) end
}

return ThemeInstall
