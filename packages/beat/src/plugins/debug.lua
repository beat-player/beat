-- Performance overlay: the frames the app is actually drawing, what one costs to build and hand
-- to the gpu, and the memory it holds, over the top of every page. It is off on a fresh install
-- and switched on from Settings: the service measures the frames the app draws anyway, so with
-- the plugin off nothing is measured and nothing is drawn.
local beat = require("beat")
local debug = require("beat.app.services.debug")

return beat.plugin({ name = "debug", version = "1.0.0", author = "beat", description = "FPS, frame time and memory over the top of the screen", setup = function(handle)
	handle.service("debug", debug)
	-- The shell draws this overlay itself, under the toasts, without opening it.
	handle.overlay("debug", { new = || -> {}, view = |app, _overlay, window| -> debug.overlay(app, window) })
end })
