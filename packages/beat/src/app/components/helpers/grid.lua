-- A grid's rows: one line of a shelf, with its cells handed over as values rather than as a list.
-- A view that builds its shelves in a loop would otherwise walk the list inside `children`, and a
-- loop inside the loop that builds the page is one the compiler gives up on. The branches cover
-- the columns a shelf is drawn at; a wider row falls back to the list walk.
local wonderland = require("wonderland")

local div = wonderland.div

local grid = {}

--- One row of a grid, the cells as the children of a box in `rowStyle`.
---@param rowStyle wonderland.StyleBuilder
---@param cells wonderland.Element[]
---@return wonderland.Element
function grid.row(rowStyle, cells)
	local count = #cells
	local row = div():style(rowStyle)
	if count == 0 then return row end
	if count == 1 then return row:children(cells[1]) end
	if count == 2 then return row:children(cells[1], cells[2]) end
	if count == 3 then return row:children(cells[1], cells[2], cells[3]) end
	if count == 4 then return row:children(cells[1], cells[2], cells[3], cells[4]) end
	if count == 5 then
		return row:children(cells[1], cells[2], cells[3], cells[4], cells[5])
	end
	if count == 6 then
		return row:children(cells[1], cells[2], cells[3], cells[4], cells[5], cells[6])
	end
	if count == 7 then
		return row:children(cells[1], cells[2], cells[3], cells[4], cells[5], cells[6], cells[7])
	end
	if count == 8 then
		return row:children(cells[1], cells[2], cells[3], cells[4], cells[5], cells[6], cells[7], cells[8])
	end
	return row:children(cells)
end

return grid
