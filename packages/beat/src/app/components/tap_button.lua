-- A control whose hit area can be larger than its mark: the phone's transport and tool buttons
-- keep their glyph but get a thumb-sized box around it, and the box is transparent.
local ui = require("beat-ui")

local tapButton = {}

-- What the icon button under the mark is built from, written again each call: the button reads it
-- and keeps nothing, and the phone's transport is built on every frame it is on.
---@type beat.ui.IconButtonProps?
local buttonProps

-- The glyph's props, written again for each button the same way.
---@type beat.ui.IconProps
local iconProps = { name = "", size = 0, colour = "" }

---@class beat.components.TapButtonProps
---@field name string # The icon face's name
---@field size number # The mark's size: the glyph is drawn at a share of it
---@field hit number # The box that answers a thumb, around the mark
---@field onClick beat.Message # The message a click sends
---@field active boolean? # Draws the glyph in the text colour rather than muted
---@field key string? # Keeps the press mark on this button across frames; default its place in the frame

---@param ctx beat.ui.Context
---@param props beat.components.TapButtonProps
---@return wonderland.Element
function tapButton.view(ctx, props)
	local colour = props.active ? (ctx:color("text")) : (ctx:color("muted"))
	local glyphSize = math.max(18, math.floor(props.size * 0.8 + 0.5))
	iconProps.name, iconProps.size, iconProps.colour = props.name, glyphSize, colour
	local content = ui.icon(ctx, iconProps)
	local built = buttonProps
	if built == nil then
		built = { size = props.hit, onClick = props.onClick, key = props.key, content = content }
		buttonProps = built
	else
		built.size, built.onClick = props.hit, props.onClick
		built.key = props.key
		built.content = content
	end
	return ui.iconButton(ctx, built)
end

return tapButton
