-- Build-time assets. The faces live under src/assets, which lde copies into the target before this
-- runs. A compiled app carries no asset directory beside it, so the bytes are written as a
-- Lua string in the package target: `require("beat-ui.icon_font")`, say, works from source and from an
-- `lde compile`d executable alike.
local build = require("lde-build")

local escapes = { [34] = '\\"', [92] = "\\\\", [9] = "\\t", [10] = "\\n", [13] = "\\r" }

--- Escapes the bytes of a binary so they survive as a Lua string literal.
---@param data string
local function toLuaLiteral(data)
	return (data:gsub("[%z\1-\31\\\"]", function(char)
		return escapes[char:byte()] or string.format("\\%03d", char:byte())
	end))
end

--- Writes one face as a module that returns its bytes.
---@param name string
---@param module string
local function embed(name, module)
	local face = build:read("assets/fonts/" .. name)
	build:write(module .. ".lua", "return \"" .. toLuaLiteral(face) .. "\"\n")
end

-- The face the icon component draws its glyphs from, and the two weights the app's text is set in.
embed("Icons.ttf", "icon_font")
embed("Quicksand-Medium.ttf", "text_font_medium")
embed("Quicksand-SemiBold.ttf", "text_font_semibold")
