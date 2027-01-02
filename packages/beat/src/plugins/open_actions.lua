-- The menu entry that opens an overlay on what the menu is about, put on both the album and the
-- track menu: the overlay is told which of the two it was opened on and that one's id. It is a
-- helper the built-in plugins share, not a plugin: the app's list of built-ins does not name it.

--- Registers the album and the track entry that open `overlay`.
---@param handle beat.PluginHandle
---@param overlay string
---@param icon string
---@param order number
---@param title string # Both entries' title, or only the album entry's when `trackTitle` is given
---@param trackTitle string?
---@param when (fun(ctx: beat.MenuContext): boolean?)? # Whether both entries are shown; always when absent
---@param quick boolean? # Whether both are icons at the top of their menus
return function(handle, overlay, icon, order, title, trackTitle, when, quick)
	handle.action(
		{
			menu = "album",
			title = title,
			icon = icon,
			order = order,
			when = when,
			quick = quick,
			message = |ctx| -> { type = "open", overlay = overlay, kind = "album", id = assert(ctx.album).id }
		}
	)
	handle.action(
		{
			menu = "track",
			title = trackTitle or title,
			icon = icon,
			order = order,
			when = when,
			quick = quick,
			message = |ctx| -> { type = "open", overlay = overlay, kind = "track", id = assert(ctx.track).id }
		}
	)
end
