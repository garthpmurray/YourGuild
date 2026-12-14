local _, ns = ...
-- A link to copy: an addon can't open a web page or fill the clipboard, so this shows the address selected.
ns.Prof = ns.Prof or {}
local CopyBox = {}
ns.Prof.CopyBox = CopyBox
local L, UI = ns.L, ns.UI
local W = UI.Widgets

local address = ""

local function select(box)
	box:SetText(address)
	box:SetCursorPosition(0)
	box:HighlightText()
end

-- The whole window dimmed, with the panel in its middle.
local function build()
	local frame = CreateFrame("Frame", nil, YourGuildFrame)
	frame:SetAllPoints()
	frame:SetFrameStrata("FULLSCREEN_DIALOG")
	frame:EnableMouse(true) -- nothing behind it can be clicked
	frame:SetScript("OnHide", frame.Hide) -- closing the window closes it for good
	local shade = frame:CreateTexture(nil, "BACKGROUND")
	shade:SetAllPoints()
	shade:SetColorTexture(0, 0, 0, 0.6)

	local panel = CreateFrame("Frame", nil, frame, not UI.Skinned() and "InsetFrameTemplate" or nil)
	panel:SetSize(420, 140)
	panel:SetPoint("CENTER")
	UI.Skin("Shell", panel)
	local body = CreateFrame("Frame", nil, panel) -- the skin fades what is put on the panel itself
	body:SetAllPoints()
	local function line(font, shadeOfGrey, y)
		local text = W.makeText(body, font, shadeOfGrey, shadeOfGrey, shadeOfGrey)
		text:SetPoint("TOPLEFT", body, "TOPLEFT", 30, y)
		text:SetPoint("TOPRIGHT", body, "TOPRIGHT", -30, y)
		text:SetJustifyH("CENTER")
		return text
	end
	frame.title = line("GameFontNormalLarge", 1, -16)
	line("GameFontHighlightSmall", 0.7, -40):SetText(L.COPY_WHY)
	frame.hint = line("GameFontHighlightSmall", 0.5, -108)

	frame.box = W.makeBox(body, "")
	frame.box:SetSize(370, 28)
	frame.box:SetPoint("TOP", body, "TOP", 0, -66)
	frame.box:SetJustifyH("CENTER")
	frame.box:SetScript("OnTextChanged", function(self, userInput)
		if userInput then -- the address can only be copied
			select(self)
		end
	end)
	frame.box:SetScript("OnMouseUp", select) -- a click would drop the selection, and there would be nothing to copy
	frame.box:SetScript("OnEnterPressed", select)
	frame.box:SetScript("OnEscapePressed", function()
		frame:Hide()
	end)
	frame.close = CreateFrame("Button", nil, body, "UIPanelCloseButton")
	frame.close:SetPoint("TOPRIGHT", body, "TOPRIGHT", -2, -2)
	frame.close:SetScript("OnClick", function()
		frame:Hide()
	end)
	UI.Skin("CloseButton", frame.close)
	return frame
end

function CopyBox.Open(url, title)
	if not CopyBox.frame or CopyBox.frame:GetParent() ~= YourGuildFrame then -- a change of skin makes a new window
		CopyBox.frame = build()
	end
	local frame = CopyBox.frame
	address = url
	frame.title:SetText(title)
	frame.hint:SetText(L.COPY_HINT_FMT:format(IsMacClient() and "Cmd+C" or "Ctrl+C"))
	frame:Show()
	frame.box:SetFocus()
	select(frame.box)
end
