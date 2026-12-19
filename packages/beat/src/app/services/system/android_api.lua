-- androidapi is the phone's NDK bindings in Lua: an optional dependency, so a desktop build has
-- no module to require. It is asked for with pcall wherever a module needs it, and only where the
-- phone's own gate says Android; a build without it takes the path that does not touch the phone.
local AndroidApi = {}

--- androidapi when the build carries it, or nil and why not.
---@return beat.AndroidApi? api
---@return string? why
function AndroidApi.load()
	local ok, api = pcall(require, "androidapi")
	if not ok then return nil, tostring(api) end
	if type(api) ~= "table" then return nil, "androidapi is not a table" end
	if type(api.jni) ~= "table" or type(api.activity) ~= "function" then
		return nil, "androidapi has no jni and activity"
	end
	return api
end

return AndroidApi
