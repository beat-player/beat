-- libcurl, loaded when the first request goes out rather than with the app: it is a library of a megabyte
-- and a half, and a launch that looks for no update and has no Last.fm account never sends one.
local curl = {}

---@type unknown
local module = nil
local tried = false

--- curl-sys, or nothing where this build has none.
---@return unknown
function curl.load()
	if not tried then
		tried = true
		-- A page has the browser's network, which answers like curl-sys does.
		local ok, loaded = pcall(require, jit.arch == "wasm32" and "beat.app.services.system.browser" or "curl-sys")
		if ok then module = loaded end
	end
	return module
end

return curl
