local _, ns = ...
-- The Help page: how to do what the addon can, a group per feature.
local L = ns.L
local UI = ns.UI

local Help = {}
UI.Help = Help

local function canSearch()
	for _, m in ipairs(ns.Core:Modules()) do
		if m.spec.search and ns.Core:IsEnabled(m.name) then
			return true
		end
	end
	return false
end

-- { icon, what you want to do, how }, with the words you press or type in {}. A row with when = a function shows only
-- while that returns true.
local I = "Interface\\Icons\\"
local GENERAL = {
	{ UI.ICON, L.HELP_OPEN, L.HELP_OPEN_HOW },
	{ I .. "INV_Misc_Map_01", L.HELP_MINIMAP, L.HELP_MINIMAP_HOW },
	{ I .. "INV_Misc_Spyglass_02", L.HELP_FIND, L.HELP_FIND_HOW, when = canSearch },
	{ I .. "INV_Ingot_03", L.HELP_USES, L.HELP_USES_HOW, when = canSearch },
	{ I .. "INV_Misc_Gear_01", L.HELP_SETTINGS, L.HELP_SETTINGS_HOW },
}

-- Words in {} in gold, and the rest of the line grey again: |r has left it gold.
function Help.Format(text)
	return (text:gsub("{(.-)}", "|cffffd100%1|cffb3b3b3"))
end

-- The groups this player should see, in order: { title, column = 1 or 2, rows }. A feature gives its own as spec.help =
-- { column, rows }; rows with officers = true go in a last group, which only officers get.
function UI.HelpGroups()
	local officers = { title = L.HELP_OFFICERS, column = 2, rows = {} }
	local function shown(rows)
		local out = {}
		for _, row in ipairs(rows) do
			if not row.when or row.when() then
				table.insert(row.officers and officers.rows or out, row)
			end
		end
		return out
	end
	local groups = { { title = L.HELP_GENERAL, column = 1, rows = shown(GENERAL) } }
	for _, m in ipairs(ns.Core:Modules()) do
		local help = m.spec.help
		if help and ns.Core:IsEnabled(m.name) then
			groups[#groups + 1] =
				{ title = m.spec.title or m.spec.page.title, column = help.column, rows = shown(help.rows) }
		end
	end
	if #officers.rows > 0 and ns.Crafters.IsOfficer(UnitGUID("player")) then
		groups[#groups + 1] = officers
	end
	return groups
end

local HEADING_H, ROW_H, ICON_SIZE = 32, 42, 30 -- ROW_H: at least, more when the text wraps
local TITLE_Y, GAP, ROW_GAP = 5, 5, 9 -- above the title, between it and the text under it, and below that
local TEXT_X, RIGHT = ICON_SIZE + 10, 8 -- where the text starts in a row, and the room right of a row
local LEFT = { 16, 29 } -- where each column starts in its half; the scroll bar puts the halves left of the middle
local STEP = 2 * ROW_H -- how far the wheel moves the page

local function makeRow(parent)
	local W = UI.Widgets
	local row = CreateFrame("Frame", nil, parent)
	row.icon = W.makeIcon(row)
	row.icon:SetSize(ICON_SIZE, ICON_SIZE)
	row.icon:ClearAllPoints()
	row.icon:SetPoint("TOPLEFT", 0, -4)
	row.title = W.makeText(row, "GameFontHighlight", 1, 1, 1)
	row.title:SetPoint("TOPLEFT", TEXT_X, -TITLE_Y)
	row.title:SetWordWrap(true)
	row.how = W.makeText(row, "GameFontHighlightSmall", 0.7, 0.7, 0.7)
	row.how:SetPoint("TOPLEFT", row.title, "BOTTOMLEFT", 0, -GAP)
	row.how:SetWordWrap(true)
	return row
end

-- Fills the container and returns what draws the page, to call each time it is shown: who is an officer and which
-- features are on can change in between.
function Help.Build(container)
	local panel = UI.Widgets.makePanel(container)
	panel:SetAllPoints()
	local scroll, parent = UI.ScrollFrame(panel, STEP)
	scroll:SetPoint("TOPLEFT", 4, -4)
	scroll:SetPoint("BOTTOMRIGHT", -4 - UI.ScrollBarRoom(), 4)
	local headings, rows = {}, {}
	local function place(item, column, y)
		item:ClearAllPoints()
		item:SetPoint("TOPLEFT", parent, column == 1 and "TOPLEFT" or "TOP", LEFT[column], -y)
		item:SetPoint("TOPRIGHT", parent, column == 1 and "TOP" or "TOPRIGHT", -RIGHT, -y)
		item:Show()
	end
	local function draw()
		for _, list in ipairs({ headings, rows }) do
			for _, item in ipairs(list) do
				item:Hide()
			end
		end
		local heights, used = { 2, 2 }, 0
		for i, group in ipairs(UI.HelpGroups()) do
			local column = group.column
			headings[i] = headings[i] or UI.Widgets.makeText(parent, "GameFontNormalSmall", 1, 0.82, 0)
			headings[i]:SetText(group.title)
			place(headings[i], column, heights[column] + 14)
			heights[column] = heights[column] + HEADING_H
			for _, line in ipairs(group.rows) do
				used = used + 1
				local row = rows[used] or makeRow(parent)
				rows[used] = row
				row.icon:SetTexture(line[1])
				-- A set width, as in the Roster's panel: with only an anchor on each side the game still cut it off.
				local width = math.max((parent:GetWidth() or 0) / 2 - LEFT[column] - RIGHT - TEXT_X, 1)
				row.title:SetWidth(width)
				row.how:SetWidth(width)
				row.title:SetText(line[2])
				row.how:SetText(Help.Format(line[3]))
				place(row, column, heights[column])
				local text = (row.title:GetStringHeight() or 0) + (row.how:GetStringHeight() or 0)
				local height = math.max(ROW_H, TITLE_Y + GAP + ROW_GAP + text)
				row:SetHeight(height)
				heights[column] = heights[column] + height
			end
		end
		parent:SetHeight(math.max(heights[1], heights[2]))
	end
	scroll:HookScript("OnSizeChanged", function(_, width)
		parent:SetWidth(width)
		draw() -- the text wraps at another place
	end)
	return draw
end
