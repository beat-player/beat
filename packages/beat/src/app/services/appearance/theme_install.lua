-- Bringing a theme in from somewhere else -- a link, a file on this device -- and taking one out. The
-- appearance service has the themes; this has what it takes to fetch one.
local fs = require("fs")
local threading = require("threading")
local path = require("path")
local trash = require("beat.trash")
local files = require("beat.app.services.appearance.files")
local Picker = require("beat.app.services.system.picker")
local metrics = require("beat.app.components.helpers.metrics")

-- How often an open file dialog is checked for an answer.
local PICK_INTERVAL = 0.25
-- And a thread that is on a zip.
local WORK_INTERVAL = 0.05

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
---@field safeLook fun(self: beat.ThemeInstallService)
---@field editSkin fun(self: beat.ThemeInstallService, message: beat.EditSkinMessage)
---@field shareSkin fun(self: beat.ThemeInstallService, message: beat.ShareSkinMessage)
---@field themeRemove fun(self: beat.ThemeInstallService, message: beat.ThemeRemoveMessage)

--- A kind of skin that isn't beat's, and what makes one of beat's from it. A plugin adds it.
---@class beat.SkinFormat
---@field open fun(file: string, folder: string, name: string): threading.Handle # Comes to the name of the skin's file, or nothing and why

---@class beat.ThemeInstallService: beat.Service
---@field on beat.ThemeInstallHandlers?
---@field app beat.App
---@field appearance beat.AppearanceService
---@field http beat.HttpService
---@field toasts beat.ToastsService
---@field window fun(): winit.Window?
---@field pick beat.FolderPick?
---@field formats table<string, beat.SkinFormat> # Skins of other apps that are turned into beat's, by how their files end
---@field waiting string[] # Files of skins to add once the one that is being opened is
---@field sharing beat.ThemeFile? # The skin a folder is being chosen for
---@field worker { handle: threading.Handle, isPacking: boolean, temporary: string? }? # A skin that is being zipped or opened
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
		window = deps.window,
		formats = {},
		waiting = {}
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
	local known = require("beat.app.services.appearance.skin_archive").find(files.folder(), bytes)
	if known ~= nil then
		self.appearance:readFiles()
		local file = self.appearance:fileFor("file:" .. known:gsub("%.json$", ""))
		if file ~= nil then return self:putOn(file.id, file.name, true) end
	end
	local made, problem = files.add(name, bytes)
	if made == nil then
		self.toasts:show(problem or "Couldn't add that skin", "error")
		return
	end
	self.appearance:readFiles()
	self:putOn(made.id, made.name)
end

--- Switches to a skin that was added.
---@param id string
---@param name string
---@param isKnown boolean? # It was there already
function ThemeInstall:putOn(id, name, isKnown)
	-- The editor has the layouts of the skin it was opened on, and would write them into this one.
	local editor = self.app:overlay("skin_editor")
	if editor ~= nil then self.app:close(editor) end
	self.app:act({ type = "theme", name = id })
	self.toasts:show(isKnown and "You already have " .. name .. ", so it was turned on" or "Added " .. name, "info")
end

--- How the name of a file, or of an address, ends.
---@param from string
---@return string
local function kindOf(from) return (from:match("^([^?#]*)"):match("%.(%w+)$") or ""):lower() end

--- What beat can open as a skin, as the ends of the names of files.
---@return string[]
function ThemeInstall:extensions()
	local list = { "zip", "json" }
	for kind in pairs(self.formats) do list[#list + 1] = kind end
	return list
end

--- Whether a file is a skin that can be added, by its name.
---@param file string
---@return boolean
function ThemeInstall:isSkinFile(file)
	local kind = kindOf(file)
	return kind == "zip" or kind == "json" or self.formats[kind] ~= nil
end

--- Opens a skin that is one file, with all it draws with, on a thread.
---@param from string # What it is called, which its own file will be
---@param file string # Where it is
---@param temporary string? # The same, when it is only there for this
function ThemeInstall:unpack(from, file, temporary)
	if self.worker ~= nil then return end
	local format = self.formats[kindOf(from)]
	local name = (files.nameFor((from:match("^[^?#]*"):gsub("%.%w+$", ""))) or "skin.json"):gsub("%.json$", "")
	local folder = files.folder()
	if format ~= nil then
		self.worker = { isPacking = false, temporary = temporary, handle = format.open(file, folder, name) }
		return
	end
	local isFolder = fs.isdir(file)
	self.worker = {
		isPacking = false, temporary = temporary,
		handle = threading.spawn(function() 
			local archive = require("beat.app.services.appearance.skin_archive")
			if isFolder then return archive.take(file, folder, name) end
			return archive.unpack(file, folder, name)
		end)
	}
end

--- Makes one file of a skin.
---@param skin beat.ThemeFile
---@param into string
function ThemeInstall:pack(skin, into)
	if self.worker ~= nil then return end
	-- What was changed a moment ago is in it too.
	self.appearance:flush()
	local folder, file, name = files.folder(), skin.file, skin.name
	self.worker = {
		isPacking = true,
		handle = threading.spawn(function() return require("beat.app.services.appearance.skin_archive").pack(folder, file, into, name) end)
	}
end

--- Takes what the thread came to.
---@return boolean changed
function ThemeInstall:finish()
	local worker = assert(self.worker)
	if not worker.handle:done() then return false end
	self.worker = nil
	local ok, made, problem, isKnown = pcall(worker.handle.join, worker.handle)
	if worker.temporary ~= nil then fs.delete(worker.temporary) end
	if not ok or type(made) ~= "string" then
		self.toasts:show(ok and type(problem) == "string" and problem or worker.isPacking and "Couldn't save the skin" or "Couldn't add that skin", "error")
	elseif worker.isPacking then
		self.toasts:show("Saved " .. path.basename(made), "info")
	else
		self.appearance:readFiles()
		local file = self.appearance:fileFor("file:" .. made:gsub("%.json$", ""))
		if file ~= nil then self:putOn(file.id, file.name, isKnown == true) end
	end
	local following = table.remove(self.waiting, 1)
	if following ~= nil then self:importFile(following) end
	return true
end

---@param url string
function ThemeInstall:install(url)
	local address = rawAddress(url:match("^%s*(.-)%s*$") or "")
	if not address:match("^https?://[^/]+/.") then
		self.toasts:show("Paste a link to a skin, a .zip or a .json", "error")
		return
	end
	self.http:request({
		url = address,
		onDone = function(response)
			if response.status ~= 200 or response.body == nil then
				self.toasts:show("Couldn't download that skin", "error")
				return
			end
			if response.body:sub(1, 2) == "PK" then
				local temporary = os.tmpname() .. "-beat-skin.zip"
				fs.write(temporary, response.body)
				self:unpack(address, temporary, temporary)
				return
			end
			self:add(address, response.body)
		end
	})
end

---@param file string # Or a folder with a `skin.json`
function ThemeInstall:importFile(file)
	if fs.isdir(file) then
		if self.worker ~= nil then self.waiting[#self.waiting + 1] = file else self:unpack(file, file) end
		return
	end
	local bytes = fs.read(file)
	if bytes == nil then
		self.toasts:show("Couldn't read " .. path.basename(file), "error")
		return
	end
	if bytes:sub(1, 2) == "PK" then
		if self.worker ~= nil then self.waiting[#self.waiting + 1] = file else self:unpack(file, file) end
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
	-- What it brought with it goes too, unless a copy of it still draws with that.
	local stem = file.file:gsub("%.json$", "")
	local folder = path.join(files.folder(), stem)
	if fs.isdir(folder) then
		local isUsed = false
		for _, other in ipairs(self.appearance.files) do
			local bytes = other.plugin == nil and other.id ~= id and files.bytes(other.file) or nil
			isUsed = isUsed or bytes ~= nil and bytes:find('"' .. stem .. "/", 1, true) ~= nil
		end
		if not isUsed then trash.delete(folder) end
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
	local isChanged, isBusy = false, false
	if self.worker ~= nil then
		isChanged = self:finish()
		isBusy = self.worker ~= nil
	end
	local pick = self.pick
	if pick == nil then return isChanged, isBusy and WORK_INTERVAL end
	local chosen, status = Picker.poll(pick)
	if chosen == nil and status == nil then return isChanged, isBusy and WORK_INTERVAL or PICK_INTERVAL end
	self.pick = nil
	local sharing = self.sharing
	self.sharing = nil
	if chosen ~= nil then
		if sharing ~= nil then self:pack(sharing, chosen) elseif self.isPicture then self:importPicture(chosen) else self:importFile(chosen) end
	elseif status == "no-picker" then
		self.toasts:show("No file picker is available on this device", "error")
	elseif status == "failed" then
		self.toasts:show("Could not read that file", "error")
	end
	return true, self.worker ~= nil and WORK_INTERVAL or false
end

function ThemeInstall:close()
	local pick = self.pick
	self.pick = nil
	if pick ~= nil then Picker.cancel(pick) end
	local worker = self.worker
	self.worker = nil
	if worker ~= nil then pcall(worker.handle.join, worker.handle) end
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
			filters = { { name = "Skins", extensions = self:extensions() } }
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
	--- Makes one file of a skin, to send to someone, where the person says.
	---@param self beat.ThemeInstallService
	---@param message beat.ShareSkinMessage
	shareSkin = function(self, message)
		local file = message.id ~= nil and self.appearance:fileFor(message.id) or message.id == nil and self.appearance.file or nil
		if self.pick ~= nil or self.worker ~= nil or file == nil or file.plugin ~= nil then return end
		self.sharing = file
		self.pick = Picker.start(self.window(), { title = "Choose where to save " .. file.name })
	end,
	--- Beat as it looks without a skin, for one that can't be used. The skin stays where it is.
	---@param self beat.ThemeInstallService
	safeLook = function(self)
		local app = self.app
		local editor = app:overlay("skin_editor")
		if editor ~= nil then app:close(editor) end
		app:act({ type = "theme", name = "night" })
		self.toasts:show("Back to beat's own look. Your skins are still in Settings, Appearance.", "info")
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
