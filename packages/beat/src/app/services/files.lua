-- The app's side of the file worker (`beat.files`): each tick reads what the worker has finished
-- and runs the callbacks the services gave it, which is where a deletion's toast or a copied
-- plugin's rebuild happens. The worker itself belongs to the process rather than to this service,
-- so a rebuild of the app does not drop a write that was still queued.
local files = require("beat.files")

-- While the worker has jobs, the answers are looked for this often. A job is a file operation the
-- person is not watching frame by frame, so this is not the display's rate.
local POLL_INTERVAL = 0.03

---@class beat.FilesService: beat.Service
local Files = {}
Files.__index = Files

---@return beat.FilesService
function Files.new()
	return setmetatable({}, Files)
end

---@param now number
---@return boolean? changed
---@return number? busy
function Files:step(now)
	if files.idle() then
		files.rest(now)
		return nil
	end
	local delivered = files.poll()
	if files.idle() then return delivered end
	return delivered, POLL_INTERVAL
end

return Files
