local _, ns = ...
-- The pieces every feature's page is made of: text, buttons, panels, search boxes and list rows, skinned or not.
local UI = ns.UI

local ICON_X = 6 -- where a row's contents start

local function makeText(parent, font, r, g, b)
	local fs = parent:CreateFontString(nil, "ARTWORK", font)
	UI.Skin("Font", fs)
	fs:SetTextColor(r, g, b)
	fs:SetJustifyH("LEFT")
	fs:SetWordWrap(false)
	return fs
end

-- UIPanelButtonTemplate redraws Blizzard's art on show, enable and press, so a skinned button does without it.
local function makeButton(parent, text, w, h, kind)
	local skinned = UI.Skinned()
	local button = CreateFrame("Button", nil, parent, not skinned and "UIPanelButtonTemplate" or nil)
	button:SetSize(w, h)
	if skinned then
		button:SetNormalFontObject("GameFontHighlightSmall") -- a plain button has no label until it has a font
	end
	button:SetText(text)
	UI.Skin(kind, button)
	if skinned then
		button:SetPushedTextOffset(1, -1)
		if kind == "Tab" then -- the skin gives buttons a hover look, but not tabs
			UI.Hover(button)
		end
	end
	return button
end

-- The skin fades any texture put on a panel itself: ours go on child frames.
local function makePanel(parent)
	local panel = CreateFrame("Frame", nil, parent, not UI.Skinned() and "InsetFrameTemplate" or nil)
	UI.Skin("Panel", panel)
	return panel
end

local function makeIcon(parent)
	local icon = parent:CreateTexture(nil, "ARTWORK")
	icon:SetSize(20, 20)
	icon:SetPoint("LEFT", parent, "LEFT", ICON_X, 0)
	UI.Skin("SquareIcon", icon)
	return icon
end

-- What every row has: the selection behind it, a light under the mouse, an icon and a name. onClick(line) runs on a left
-- click.
local function baseRow(row, onClick)
	row.selected = row:CreateTexture(nil, "BACKGROUND")
	row.selected:SetAllPoints()
	row.bar = row:CreateTexture(nil, "BORDER")
	row.bar:SetPoint("TOPLEFT")
	row.bar:SetPoint("BOTTOMLEFT")
	row.bar:SetWidth(3)
	row:EnableMouse(true)
	row.hover = UI.Hover(row)
	row.icon = makeIcon(row)
	row.name = makeText(row, "GameFontHighlight", 1, 1, 1)
	row.info = makeText(row, "GameFontDisableSmall", 0.5, 0.5, 0.5)
	row.info:SetJustifyH("RIGHT")
	if onClick then
		row:SetScript("OnMouseDown", function(self, button)
			if button == "LeftButton" and not (IsModifiedClick() and self.hasTip) then
				onClick(self.line)
			end
		end)
	end
end

local function drawSelected(row, on)
	row.selected:SetShown(on)
	row.bar:SetShown(on)
	if on then
		local r, g, b = UI.Accent()
		row.selected:SetColorTexture(r, g, b, 0.35)
		row.bar:SetColorTexture(r, g, b, 1)
	end
end

-- A one-line edit box and its grey hint; the caller sizes and places it, and hides the hint once there is text.
local function makeBox(parent, hintText)
	local skinned = UI.Skinned()
	local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
	box:SetAutoFocus(false)
	box:SetMaxLetters(255) -- a full item link is longer than 60
	box:SetScript("OnEscapePressed", box.ClearFocus)
	box:SetScript("OnEnterPressed", box.ClearFocus)
	UI.Skin("EditBox", box)
	if skinned then
		box:SetTextInsets(8, 8, 0, 0)
	end
	UI.Hover(box)
	local focus = box:CreateTexture(nil, "OVERLAY") -- an accent line under the box while it has the keyboard
	focus:SetPoint("BOTTOMLEFT")
	focus:SetPoint("BOTTOMRIGHT")
	focus:SetHeight(1)
	focus:Hide()
	box:HookScript("OnEditFocusGained", function()
		focus:SetColorTexture(UI.Accent())
		focus:Show()
	end)
	box:HookScript("OnEditFocusLost", function()
		focus:Hide()
	end)
	local hint = makeText(box, "GameFontDisable", 0.5, 0.5, 0.5)
	hint:SetText(hintText)
	hint:SetPoint("LEFT", box, "LEFT", skinned and 8 or 2, 0)
	return box, hint
end

-- A setting that is a list: its label and help above a box of text, one entry a line, saved as you type. The caller
-- places it and gives it a width; its height is set.
local AREA_LINES, AREA_LINE_H, AREA_TOP = 7, 16, 52
local function makeTextArea(parent, row)
	local area = CreateFrame("Frame", nil, parent)
	area:SetHeight(AREA_TOP + AREA_LINES * AREA_LINE_H + 12)
	local label = makeText(area, "GameFontNormal", 1, 1, 1)
	label:SetPoint("TOPLEFT")
	label:SetText(row[1])
	local help = makeText(area, "GameFontHighlightSmall", 0.7, 0.7, 0.7)
	help:SetPoint("TOPLEFT", area, "TOPLEFT", 0, -18)
	help:SetPoint("RIGHT")
	help:SetWordWrap(true)
	help:SetText(row.help)
	local border = makePanel(area)
	border:SetPoint("TOPLEFT", area, "TOPLEFT", 0, -AREA_TOP)
	border:SetPoint("BOTTOMRIGHT")
	local scroll = CreateFrame("ScrollFrame", nil, border, "ScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", border, "TOPLEFT", 8, -6)
	scroll:SetPoint("BOTTOMRIGHT", border, "BOTTOMRIGHT", -20, 6)
	if type(scroll.ScrollBar) == "table" then
		UI.Skin("ScrollBar", scroll.ScrollBar)
		scroll.ScrollBar:SetHideIfUnscrollable(true)
	end
	local box = CreateFrame("EditBox", nil, scroll)
	box:SetMultiLine(true)
	box:SetAutoFocus(false)
	box:SetFontObject("GameFontHighlight")
	box:SetJustifyH("LEFT")
	box:SetWidth(200)
	scroll:SetScrollChild(box)
	scroll:HookScript("OnSizeChanged", function(_, width)
		box:SetWidth(width)
	end)
	border:EnableMouse(true)
	border:SetScript("OnMouseDown", function() -- the empty part below the text takes a click too
		box:SetFocus()
	end)
	box:SetScript("OnEscapePressed", box.ClearFocus)
	box:SetScript("OnTextChanged", function(self, userInput)
		if userInput then
			row[3](self:GetText() or "")
		end
	end)
	box:SetScript("OnCursorChanged", function(_, _, y, _, height) -- keeps the line being typed in view
		local top, seen = scroll:GetVerticalScroll() or 0, scroll:GetHeight() or 0
		if -y < top then
			scroll:SetVerticalScroll(-y)
		elseif -y + height > top + seen then
			scroll:SetVerticalScroll(-y + height - seen)
		end
	end)
	area:SetScript("OnShow", function()
		box:SetText(row[2]())
	end)
	box:SetText(row[2]())
	area.box = box
	return area
end

-- The menu a right click on a member gives in the game's own guild window.
function UI.MemberMenu(guid, owner)
	local m, clubId = ns.Roster.Get(guid), ns.Roster.ClubId()
	if not m or not UnitPopup_OpenMenu then
		return
	end
	local context = { name = m.name, guid = guid, isOffline = not m.online, isGuildMember = true, ownerFrame = owner }
	if clubId then
		for _, id in ipairs(C_Club.GetClubMembers(clubId) or {}) do
			local info = C_Club.GetMemberInfo(clubId, id)
			if info and not issecretvalue(info.guid) and info.guid == guid then
				context.clubMemberInfo, context.isSelf = info, info.isSelf
				context.clubInfo, context.clubPrivileges = C_Club.GetClubInfo(clubId), C_Club.GetClubPrivileges(clubId)
				context.clubAssignableRoles = C_Club.GetAssignableRoles(clubId, id)
				break
			end
		end
	end
	local full = context.clubInfo and "COMMUNITIES_GUILD_MEMBER"
	UnitPopup_OpenMenu(full or (m.online and "FRIEND" or "FRIEND_OFFLINE"), context)
end

UI.Widgets = {
	ICON_X = ICON_X,
	WHITE = { 1, 1, 1 },
	GREY = { 0.5, 0.5, 0.5 },
	DOT = { online = { 0.2, 0.9, 0.2 }, alt = { 0.95, 0.8, 0.2 }, offline = { 0.5, 0.5, 0.5 } },
	baseRow = baseRow,
	drawSelected = drawSelected,
	makeBox = makeBox,
	makeButton = makeButton,
	makeIcon = makeIcon,
	makePanel = makePanel,
	makeText = makeText,
	makeTextArea = makeTextArea,
}
