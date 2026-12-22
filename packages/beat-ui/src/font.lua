-- The family the app's text is set in: Quicksand, which the beat wordmark is drawn in. It travels
-- with the app, so the screen is the same one on every machine rather than whatever the system has.
--
-- It is carried in two weights: plain text is the medium, and everything asked for heavier is the
-- semibold. Its bold is a wordmark's, and a screen of it is a wall. A character it does not draw --
-- Japanese, Cyrillic, an emoji -- comes from the machine's own fonts.
local wonderland = require("wonderland")

local FAMILY = "Quicksand"

-- The files' ascent and descent are moved from 1000 and 250 to 950 and 300: a line is as tall as it
-- was, and a word centred in a box is in the middle of it rather than a pixel low.
--
-- The semibold last: a wonderland that keeps one face for a name keeps the last it was given.
wonderland.embedFont(FAMILY, require("beat-ui.text_font_medium"), 400)
wonderland.embedFont(FAMILY, require("beat-ui.text_font_semibold"), 700)

return FAMILY
