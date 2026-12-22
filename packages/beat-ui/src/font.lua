-- The family the app's text is set in: Quicksand, which the beat wordmark is drawn in. It travels
-- with the app, so the screen is the same one on every machine rather than whatever the system has.
--
-- It is carried in two weights. Its strokes are thin, so plain text is the semibold and everything
-- asked for heavier than that is the bold; a character it does not draw -- Japanese, Cyrillic, an
-- emoji -- comes from the machine's own fonts.
local wonderland = require("wonderland")

local FAMILY = "Quicksand"

wonderland.embedFont(FAMILY, require("beat-ui.text_font_semibold"), 500)
wonderland.embedFont(FAMILY, require("beat-ui.text_font_bold"), 700)

return FAMILY
