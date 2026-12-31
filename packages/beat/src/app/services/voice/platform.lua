-- In a browser, the models run in another build of the same library.
local platform = { isWeb = jit.arch == "wasm32" }

function platform.speech() return platform.isWeb and require("beat.app.services.voice.web.speech") or require("beat.app.services.voice.speech") end

---@return { new: fun(dir: string): beat.voice.Speaker?, string? }
function platform.speaker() return platform.isWeb and require("beat.app.services.voice.web.speaker") or require("beat.app.services.voice.speaker") end

return platform
