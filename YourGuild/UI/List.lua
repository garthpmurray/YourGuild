local addonName, ns = ... -- luacheck: ignore 211
-- luacheck: ignore 212/self
-- Virtual scrolling list: a fixed pool of rows redrawn from a flat table of lines as it scrolls.
-- It knows nothing of what a line is; opts.create(row) builds a row once and opts.draw(row, line) fills it.
local UI = ns.UI
local WHEEL_ROWS = 3

-- The room a list's scroll bar takes to the right of it: the skin's is a thin line, Blizzard's has arrows.
function UI.ScrollBarRoom()
	return UI.Skinned() and 14 or 18
end

-- Blizzard's current scroll frame: its bar is the new kind, which the skin can style, and sits right of the frame.
-- Returns it and its scroll child, which the caller sizes; the wheel moves by step.
function UI.ScrollFrame(parent, step)
	local scroll = CreateFrame("ScrollFrame", nil, parent, "ScrollFrameTemplate")
	scroll:SetPanExtent(step)
	local child = CreateFrame("Frame", nil, scroll)
	child:SetSize(10, 1)
	scroll:SetScrollChild(child)
	local bar = scroll.ScrollBar
	if type(bar) == "table" then
		UI.Skin("ScrollBar", bar)
		bar:ClearAllPoints()
		bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 5, 0)
		bar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 5, 0)
		bar:SetHideIfUnscrollable(true)
	end
	return scroll, child
end

-- opts = { rowHeight, rows, create(row), draw(row, line) }; the caller positions list.frame.
function UI.List(parent, opts)
	local rowHeight = opts.rowHeight
	local scroll, spacer = UI.ScrollFrame(parent, rowHeight * WHEEL_ROWS) -- the wheel moves whole rows
	local list = { frame = scroll, rows = {} }
	local lines, count = {}, 0

	local function draw(offset)
		-- Rounded: at fractional UI scales the scroll range can end a hair short of a whole row.
		local first = math.floor(offset / rowHeight + 0.5)
		for i, row in ipairs(list.rows) do
			local line = i <= count and lines[first + i] or nil
			row:SetShown(line ~= nil)
			if line ~= nil then
				opts.draw(row, line)
			end
		end
	end

	-- Moves to offset, clamped to the content so a shorter list or a taller view never leaves empty rows.
	local function settle(offset)
		offset = math.max(math.min(offset, math.max(#lines - count, 0) * rowHeight), 0)
		if offset ~= (scroll:GetVerticalScroll() or 0) then
			scroll:SetVerticalScroll(offset)
		end
		draw(offset)
	end

	function list:Lines()
		return lines
	end

	function list:Redraw()
		draw(scroll:GetVerticalScroll() or 0)
	end

	-- Without resetScroll the offset stays, as far as the new content allows.
	function list:SetLines(new, resetScroll)
		lines = new
		spacer:SetHeight(math.max(#lines * rowHeight, 1))
		settle(resetScroll and 0 or scroll:GetVerticalScroll() or 0)
	end

	function list:SetRows(n)
		for i = #self.rows + 1, n do
			local row = CreateFrame("Frame", nil, scroll) -- not the scroll child, so scrolling doesn't move it
			row:SetHeight(rowHeight)
			row:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, -(i - 1) * rowHeight)
			row:SetPoint("RIGHT", scroll, "RIGHT", 0, 0)
			opts.create(row)
			self.rows[i] = row
		end
		count = n
		scroll:SetHeight(n * rowHeight)
		settle(scroll:GetVerticalScroll() or 0)
	end

	-- Scrolls just far enough to bring line i into view.
	function list:ShowLine(i)
		-- The bar sends the frame back to the end of the range it knows, which may still be a shorter list's [speculation].
		scroll:UpdateScrollChildRect()
		local offset = scroll:GetVerticalScroll() or 0
		settle(math.max(math.min(offset, (i - 1) * rowHeight), (i - count) * rowHeight))
	end

	scroll:HookScript("OnVerticalScroll", function(_, offset)
		draw(offset)
	end)
	list:SetRows(opts.rows)
	return list
end
