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

-- What may follow a member's name: the schools they learned, such as Tribal Leatherworking, as the school's own icon, then
-- the guild's tabard, which marks a guild crafter: the banner and emblem of the game's own guild button, at 5/8 its size.
-- Each says what it is under the mouse; a click goes through to the row.
local TABARD_W, TABARD_H, SCHOOL_W, SCHOOLS = 20, 25, 20, 2 -- a character has two professions at most

local function tipOn(frame, text)
	frame:EnableMouse(true)
	if frame.SetPropagateMouseClicks then
		frame:SetPropagateMouseClicks(true)
	end
	frame:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(text(self))
		GameTooltip:Show()
	end)
	frame:SetScript("OnLeave", function()
		GameTooltip:Hide()
	end)
end

local function schoolName(id)
	local name = C_Spell.GetSpellName(id)
	return name and not issecretvalue(name) and name ~= "" and name or ns.L.SCHOOLS[id]
end

local function makeTabard(row)
	row.schools = {}
	for i = 1, SCHOOLS do
		local school = CreateFrame("Frame", nil, row)
		school:SetSize(SCHOOL_W, SCHOOL_W)
		school.icon = school:CreateTexture(nil, "ARTWORK")
		school.icon:SetSize(SCHOOL_W - 4, SCHOOL_W - 4)
		school.icon:SetPoint("CENTER")
		school.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		tipOn(school, function(self)
			return schoolName(self.id)
		end)
		school:Hide()
		row.schools[i] = school
	end
	local tabard = CreateFrame("Frame", nil, row)
	tabard:SetSize(TABARD_W, TABARD_H)
	tabard.banner = tabard:CreateTexture(nil, "ARTWORK")
	tabard.banner:SetAllPoints()
	tabard.banner:SetAtlas("UI-HUD-MicroMenu-GuildCommunities-GuildColor-Up")
	tabard.emblem = tabard:CreateTexture(nil, "OVERLAY")
	tabard.emblem:SetSize(8, 9)
	tabard.emblem:SetPoint("CENTER", tabard, "CENTER", 0, 1)
	tabard:Hide()
	tipOn(tabard, function()
		return ns.L.GUILD_CRAFTER_FMT:format(ns.Crafters.Names(row.line.guid))
	end)
	row.tabard = tabard
end

-- The room the marks after a name take: schools, a list of spell IDs, and the tabard for a guild crafter.
local function marksWidth(schools, on)
	return math.min(#(schools or {}), SCHOOLS) * SCHOOL_W + (on and TABARD_W or 0)
end

-- That much room in a text that goes on after the marks.
local function gap(width)
	return width > 0 and "|TInterface\\Common\\spacer:1:" .. width .. "|t" or ""
end

-- Right after the text row.name has now, or at max for a longer one: the schools (spell IDs), then the tabard if on. A
-- guild without a tabard gets the game's plain one.
local function showTabard(row, on, max, schools)
	local x = math.min(row.name:GetStringWidth() or 0, max or math.huge)
	for i, school in ipairs(row.schools) do
		local id = schools and schools[i]
		school:SetShown(id ~= nil)
		if id then
			school.id = id
			school.icon:SetTexture(C_Spell.GetSpellTexture(id))
			school:ClearAllPoints()
			school:SetPoint("LEFT", row.name, "LEFT", x, 0)
			x = x + SCHOOL_W
		end
	end
	row.tabard:SetShown(on)
	if on then
		row.tabard:ClearAllPoints()
		row.tabard:SetPoint("LEFT", row.name, "LEFT", x, 0)
		SetSmallGuildTabardTextures("player", row.tabard.emblem, row.tabard.banner)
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

-- An X in the box while it has text, and Escape does the same; without text Escape leaves the box. For after the
-- caller's own OnTextChanged is set.
local function makeClear(box, onClear)
	local clear = CreateFrame("Button", nil, box)
	clear:SetSize(16, 16)
	clear:SetPoint("RIGHT", box, "RIGHT", -4, 0)
	clear.icon = clear:CreateTexture(nil, "ARTWORK")
	clear.icon:SetAllPoints()
	clear.icon:SetTexture("Interface\\FriendsFrame\\ClearBroadcastIcon")
	clear.icon:SetAlpha(0.6)
	clear:SetScript("OnEnter", function()
		clear.icon:SetAlpha(1)
	end)
	clear:SetScript("OnLeave", function()
		clear.icon:SetAlpha(0.6)
	end)
	clear:SetScript("OnClick", onClear)
	clear:Hide()
	box:SetTextInsets(UI.Skinned() and 8 or 0, 22, 0, 0) -- text stops before the X
	box:HookScript("OnTextChanged", function(self)
		clear:SetShown((self:GetText() or "") ~= "")
	end)
	box:SetScript("OnEscapePressed", function(self)
		if (self:GetText() or "") ~= "" then
			onClear()
		end
		self:ClearFocus()
	end)
	box.clear = clear
end

-- A setting that is a list of texts: its label and help above a box for each, saved as you type. The caller places it and
-- gives it a width; its height is set.
local FIELDS, FIELD_H, FIELDS_TOP = 5, 30, 52
local function makeTextFields(parent, row)
	local area = CreateFrame("Frame", nil, parent)
	local label = makeText(area, "GameFontNormal", 1, 1, 1)
	label:SetPoint("TOPLEFT")
	label:SetText(row[1])
	local help = makeText(area, "GameFontHighlightSmall", 0.7, 0.7, 0.7)
	help:SetPoint("TOPLEFT", area, "TOPLEFT", 0, -18)
	help:SetPoint("RIGHT")
	help:SetWordWrap(true)
	help:SetText(row.help)
	area.boxes = {}
	local inset = UI.Skinned() and 0 or 6 -- Blizzard's art starts 5 to the left
	for i = 1, math.max(FIELDS, #row[2]()) do -- a longer list, from when it was one a line, keeps all of its texts
		local box, hint = makeBox(area, row.hint)
		box:SetHeight(24)
		box:SetPoint("TOPLEFT", area, "TOPLEFT", inset, -FIELDS_TOP - (i - 1) * FIELD_H)
		box:SetPoint("RIGHT")
		box:SetScript("OnTextChanged", function(self, userInput)
			local text = self:GetText() or ""
			hint:SetShown(text == "")
			if userInput then
				row[3](i, text)
			end
		end)
		area.boxes[i] = box
	end
	area:SetHeight(FIELDS_TOP + #area.boxes * FIELD_H)
	local function fill()
		local texts = row[2]()
		for i, box in ipairs(area.boxes) do
			box:SetText(texts[i] or "")
			box:SetCursorPosition(0) -- a long text shows its start
		end
	end
	area:SetScript("OnShow", fill)
	fill()
	return area
end

-- A notice at the top of the screen for this player alone: nothing goes to chat. They show one at a time, and wait for the
-- end of a fight.
local TOAST_SECONDS = 8
local toast
local toasts = {}
local function nextToast()
	if #toasts == 0 or toast:IsShown() or InCombatLockdown() then
		return
	end
	toast.text:SetText(table.remove(toasts, 1))
	toast:Show()
	C_Timer.After(TOAST_SECONDS, function()
		toast:Hide()
		nextToast()
	end)
end

function UI.Toast(text)
	if not toast then
		local frame = CreateFrame("Frame", nil, UIParent, not UI.Skinned() and "InsetFrameTemplate" or nil)
		frame:Hide()
		frame:SetSize(420, 52)
		frame:SetPoint("TOP", UIParent, "TOP", 0, -80) -- just above the welcome prompt
		frame:SetFrameStrata("FULLSCREEN_DIALOG") -- over a settings window
		UI.Skin("Shell", frame)
		local body = CreateFrame("Frame", nil, frame) -- the skin fades what is put on the panel itself
		body:SetAllPoints()
		frame.text = makeText(body, "GameFontNormal", 1, 0.82, 0)
		frame.text:SetPoint("TOPLEFT", body, "TOPLEFT", 14, -8)
		frame.text:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -14, 8)
		frame.text:SetJustifyH("CENTER")
		frame.text:SetWordWrap(true)
		frame:RegisterEvent("PLAYER_REGEN_ENABLED")
		frame:SetScript("OnEvent", nextToast)
		toast = frame -- kept only once it is whole, as a skin can fail half way
	end
	toasts[#toasts + 1] = text
	nextToast()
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
	TABARD_W = TABARD_W,
	gap = gap,
	marksWidth = marksWidth,
	WHITE = { 1, 1, 1 },
	GREY = { 0.5, 0.5, 0.5 },
	DOT = { online = { 0.2, 0.9, 0.2 }, alt = { 0.95, 0.8, 0.2 }, offline = { 0.5, 0.5, 0.5 } },
	baseRow = baseRow,
	drawSelected = drawSelected,
	makeBox = makeBox,
	makeButton = makeButton,
	makeClear = makeClear,
	makeIcon = makeIcon,
	makePanel = makePanel,
	makeTabard = makeTabard,
	makeText = makeText,
	makeTextFields = makeTextFields,
	showTabard = showTabard,
}
