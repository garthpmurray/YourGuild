local addonName, ns = ... -- luacheck: ignore 211
-- Virtual scrolling list: a fixed pool of rows redrawn from a flat table of lines as it scrolls.
-- It knows nothing of what a line is; opts.create(row) builds a row once and opts.draw(row, line) fills it.
local UI = ns.UI

-- opts = { rowHeight, rows, create(row), draw(row, line) }; the caller positions list.frame.
function UI.List(parent, opts)
	local rowHeight = opts.rowHeight
	local scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
	local spacer = CreateFrame("Frame", nil, scroll)
	spacer:SetSize(10, 1)
	scroll:SetScrollChild(spacer)
	local bar = scroll.ScrollBar
	if type(bar) == "table" then
		UI.Skin("ScrollBar", bar)
	end

	local list = { frame = scroll, rows = {} }
	local lines, count = {}, 0

	local function draw(offset)
		local first = math.floor(offset / rowHeight)
		for i, row in ipairs(list.rows) do
			local line = i <= count and lines[first + i] or nil
			row:SetShown(line ~= nil)
			if line ~= nil then
				opts.draw(row, line)
			end
		end
	end

	function list.Lines()
		return lines
	end

	function list.Redraw()
		draw(scroll:GetVerticalScroll() or 0)
	end

	-- Without resetScroll the offset stays, clamped so a shorter list never leaves an empty view.
	function list.SetLines(_, new, resetScroll)
		lines = new
		spacer:SetHeight(math.max(#lines * rowHeight, 1))
		local offset = resetScroll and 0
			or math.min(scroll:GetVerticalScroll() or 0, math.max(#lines - count, 0) * rowHeight)
		if resetScroll or offset ~= (scroll:GetVerticalScroll() or 0) then
			scroll:SetVerticalScroll(offset)
		end
		draw(offset)
	end

	function list:SetRows(n)
		for i = #self.rows + 1, n do
			local row = CreateFrame("Frame", nil, parent)
			row:SetHeight(rowHeight)
			row:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, -(i - 1) * rowHeight)
			row:SetPoint("RIGHT", scroll, "RIGHT", 0, 0)
			opts.create(row)
			self.rows[i] = row
		end
		count = n
		scroll:SetHeight(n * rowHeight)
		self:Redraw()
	end

	scroll:HookScript("OnVerticalScroll", function(_, offset)
		draw(offset)
	end)
	list:SetRows(opts.rows)
	return list
end
