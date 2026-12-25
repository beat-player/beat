-- Where a launch is until the library is read, when the page it was left on is one of the library's:
-- nothing, for the moment that takes, rather than another page that turns into it.
local wonderland = require("wonderland")

---@type beat.PageSurface
local opening = {}

function opening.view()
	return wonderland.div()
end

return opening
