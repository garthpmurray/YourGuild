local addonName, ns = ... -- luacheck: ignore 211
-- For officers: the guild's members by profession, to make guild crafters of and give a school. It takes the place of
-- the Professions page's right side while "Guild crafters" is picked on the left. What it lists comes from Lines.
ns.Prof = ns.Prof or {}
local CrafterPage = {}
ns.Prof.CrafterPage = CrafterPage
local L, UI = ns.L, ns.UI
local Lines = ns.Prof.Lines
local W = UI.Widgets
local makeText, baseRow = W.makeText, W.baseRow

local ROWH, HEADER_H, BOX_H, HEADER_Y = 26, 20, 24, 32
local NAME_X, LEVEL_X, KNOWN_X, SCHOOL_X, CHECK_X = 32, 236, 286, 340, 506 -- inside a row
local SCHOOL_W = 160

local function makeRow(row, onGroup)
	baseRow(row, function(line)
		if line.kind == "group" and line.canClose then
			onGroup(line)
		end
	end)
	row.icon:Hide()
	row.band = row:CreateTexture(nil, "BACKGROUND") -- behind a profession's heading
	row.band:SetAllPoints()
	row.band:SetColorTexture(1, 1, 1, 0.05)
	row.toggle = row:CreateTexture(nil, "ARTWORK")
	row.toggle:SetSize(14, 14)
	row.toggle:SetPoint("LEFT", row, "LEFT", W.ICON_X + 3, 0)
	row.info:SetPoint("RIGHT", row, "RIGHT", -8, 0)
	row.info:SetPoint("LEFT", row, "LEFT", 220, 0)
	row.info:SetTextColor(0.7, 0.7, 0.7)
	row.name:SetPoint("LEFT", row, "LEFT", NAME_X, 0)

	W.makeTabard(row) -- the school they learned and the tabard, after the name

	row.level = makeText(row, "GameFontHighlight", 0.8, 0.8, 0.8)
	row.level:SetPoint("LEFT", row, "LEFT", LEVEL_X, 0)
	row.known = makeText(row, "GameFontHighlight", 0.8, 0.8, 0.8)
	row.known:SetPoint("LEFT", row, "LEFT", KNOWN_X, 0)
	row.noAddon = makeText(row, "GameFontDisable", 0.5, 0.5, 0.5)
	row.noAddon:SetPoint("LEFT", row, "LEFT", LEVEL_X, 0)
	row.noAddon:SetText(L.NO_ADDON)

	row.school = CreateFrame("DropdownButton", nil, row, "WowStyle1DropdownTemplate")
	row.school:SetWidth(SCHOOL_W)
	row.school:SetPoint("LEFT", row, "LEFT", SCHOOL_X, 0)
	UI.Skin("Dropdown", row.school)
	row.school:SetupMenu(function(_, root)
		local line = row.line
		if not line then -- built once at setup, before the row is drawn
			return
		end
		local function choice(text, id)
			root:CreateRadio(text, function()
				return (ns.Crafters.School(line.guid, line.skillLine) or 0) == id
			end, function()
				ns.Crafters.SetSchool(line.guid, line.skillLine, id)
			end)
		end
		choice(L.NO_SCHOOL, 0)
		for _, id in ipairs(ns.Crafters.Schools(line.skillLine) or {}) do
			choice(L.SCHOOLS[id], id)
		end
	end)

	row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
	row.check:SetSize(24, 24)
	row.check:SetPoint("LEFT", row, "LEFT", CHECK_X, 0)
	UI.Skin("Checkbox", row.check)
	row.check:SetScript("OnClick", function(self)
		ns.Crafters.Set(row.line.guid, row.line.skillLine, self:GetChecked() and true or false)
	end)
	row.checkLabel = makeText(row, "GameFontHighlightSmall", 1, 1, 1)
	row.checkLabel:SetPoint("LEFT", row.check, "RIGHT", 2, 0)
	row.checkLabel:SetText(L.SET_CRAFTER)
end

local function drawRow(row, line)
	row.line = line
	local group, member = line.kind == "group", line.kind == "member"
	row.band:SetShown(group)
	row.toggle:SetShown(group and line.canClose)
	row.info:SetShown(group)
	row.hover:SetShown(group and line.canClose)
	row.name:SetText(line.text)
	if group then
		row.name:SetTextColor(1, 0.82, 0)
		row.info:SetText(line.info)
		row.toggle:SetTexture("Interface\\Buttons\\UI-" .. (line.open and "Minus" or "Plus") .. "Button-Up")
	else
		row.name:SetTextColor(1, 1, 1)
	end

	W.showTabard(row, member and line.chosen, nil, { member and ns.Crafters.Learned(line.guid, line.skillLine) or nil })

	row.level:SetShown(member and line.addon)
	row.known:SetShown(member and line.addon)
	row.noAddon:SetShown(member and not line.addon)
	if member and line.addon then
		row.level:SetText(line.level or "-")
		row.known:SetText(line.known or "-")
	end
	row.school:SetShown(member and line.chosen and ns.Crafters.Schools(line.skillLine) ~= nil)
	if row.school:IsShown() then
		row.school:GenerateMenu() -- the text says this member's school, not the last one drawn in the row
	end
	row.check:SetShown(member)
	row.checkLabel:SetShown(member)
	if member then
		row.check:SetChecked(line.chosen)
	end
end

-- parent: where the Professions page's right side goes, which this covers.
function CrafterPage.build(parent, rows)
	local closed, query = {}, ""
	local page = CreateFrame("Frame", nil, parent)
	page:Hide()
	local list
	local header = CreateFrame("Frame", nil, page)
	header:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -HEADER_Y)
	header:SetPoint("RIGHT", page, "RIGHT", -UI.ScrollBarRoom(), 0)
	header:SetHeight(HEADER_H)
	for _, column in ipairs({ { L.NAME, NAME_X }, { L.LEVEL, LEVEL_X }, { L.RECIPES, KNOWN_X }, { L.SCHOOL, SCHOOL_X } }) do
		local label = makeText(header, "GameFontNormalSmall", 1, 0.82, 0)
		label:SetPoint("LEFT", header, "LEFT", column[2], 0)
		label:SetText(column[1])
	end
	local function render(resetScroll)
		list:SetLines(Lines.GuildCrafters(closed, query), resetScroll)
	end
	list = UI.List(page, {
		rowHeight = ROWH,
		rows = rows,
		create = function(row)
			makeRow(row, function(line)
				closed[line.key] = line.open or nil
				render()
			end)
		end,
		draw = drawRow,
	})
	list.frame:SetPoint("TOPLEFT", header, "BOTTOMLEFT")
	list.frame:SetPoint("RIGHT", header, "RIGHT")
	local box, hint = W.makeBox(page, L.SEARCH_MEMBERS)
	local inset = UI.Skinned() and 0 or 6 -- Blizzard's art starts 5 to the left
	box:SetHeight(BOX_H)
	box:SetPoint("TOPLEFT", page, "TOPLEFT", inset, 0)
	box:SetPoint("RIGHT")
	box:SetScript("OnTextChanged", function(self) -- typed or cleared
		query = self:GetText() or ""
		hint:SetShown(query == "")
		render(true)
	end)
	W.makeClear(box, function()
		box:SetText("")
	end)
	ns.Crafters.OnChange(function()
		if page:IsVisible() then
			render()
		end
	end)
	return { frame = page, list = list, box = box, Render = render }
end
