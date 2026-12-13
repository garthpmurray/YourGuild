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
}
