local addonName, ns = ...
local L = ns.L
local UI = ns.UI

-- Standalone host: one movable window, a tab per paged module plus Settings, pages built on first show.
local Window = {}
UI.Window = Window
local FRAME_NAME = "HearthsteadFrame" -- the one named global frame (Escape closes it through UISpecialFrames)

---@type any ButtonFrameTemplate mixins (SetTitle, portrait) are not typed in the API stubs
local frame
---@type Frame
local content
local tabs, current, skin = {}, nil, nil
local pages = {} -- key -> container frame

local function buildSettings(parent)
	local y = -8
	for _, row in ipairs(UI.SettingRows()) do
		local check = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
		check:SetPoint("TOPLEFT", parent, "TOPLEFT", 8, y)
		check:SetChecked(row[2]())
		check:SetScript("OnClick", function(self)
			row[3](self:GetChecked() and true or false)
		end)
		local label = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
		label:SetPoint("LEFT", check, "RIGHT", 4, 0)
		label:SetText(row[1])
		y = y - 28
	end
end

local function showTab(key)
	current = key
	for k, container in pairs(pages) do
		container:SetShown(k == key)
	end
	local container = pages[key]
	if not container then
		container = CreateFrame("Frame", nil, content)
		container:SetAllPoints(content)
		pages[key] = container
		if key == "settings" then
			buildSettings(container)
		else
			UI.BuildView(key, container, { kind = "window", width = content:GetWidth() })
		end
	end
	container:Show()
	for _, tab in ipairs(tabs) do
		tab.button:SetEnabled(tab.key ~= key)
	end
end

local function build()
	local ok, created = pcall(CreateFrame, "Frame", FRAME_NAME, UIParent, "ButtonFrameTemplate")
	if ok then
		frame = created
	else
		-- Template unavailable: plain frame with its own title and close button.
		frame = CreateFrame("Frame", FRAME_NAME, UIParent)
		local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
		title:SetPoint("TOP", frame, "TOP", 0, -12)
		title:SetText(L.ADDON_TITLE)
		CreateFrame("Button", nil, frame, "UIPanelCloseButton"):SetPoint("TOPRIGHT", frame, "TOPRIGHT", -2, -2)
	end
	frame:Hide()
	frame:SetSize(720, 520)
	frame:SetPoint("CENTER")
	frame:SetMovable(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	if ok then
		---@diagnostic disable-next-line: param-type-mismatch
		frame:SetTitle(L.ADDON_TITLE)
	end
	if ok and frame.SetPortraitToAsset then
		---@diagnostic disable-next-line: param-type-mismatch
		frame:SetPortraitToAsset("Interface\\Icons\\INV_Misc_QuestionMark")
	end
	content = CreateFrame("Frame", nil, frame)
	content:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -64)
	content:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -12, 12)
	local list = {}
	for _, m in ipairs(UI.PagedModules()) do
		list[#list + 1] = { key = m.name, text = m.spec.page.title }
	end
	list[#list + 1] = { key = "settings", text = L.SETTINGS }
	local previous
	for _, entry in ipairs(list) do
		local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
		button:SetSize(110, 24)
		button:SetText(entry.text)
		button:SetPoint(
			"TOPLEFT",
			previous or frame,
			previous and "TOPRIGHT" or "TOPLEFT",
			previous and 4 or 12,
			previous and 0 or -34
		)
		local key = entry.key
		button:SetScript("OnClick", function()
			showTab(key)
		end)
		tabs[#tabs + 1] = { key = key, button = button }
		previous = button
	end
	table.insert(UISpecialFrames, FRAME_NAME)
	if skin then
		skin.Shell(frame)
	end
end

-- Window-host frames only; EllesmereUI's own pages are already skinned.
function Window.Init()
	if EllesmereUI and EllesmereUI.RegisterSkin then
		EllesmereUI.RegisterSkin(addonName, function(S)
			skin = S
			if frame then
				S.Shell(frame)
			end
		end)
	end
end

-- Drops the built window so the next Show builds a fresh one (tests only).
function Window.Reset()
	if frame then
		frame:Hide()
	end
	---@diagnostic disable-next-line: cast-local-type
	frame, current, tabs, pages = nil, nil, {}, {}
end

function Window.Tabs()
	if not frame then
		build()
	end
	local keys = {}
	for i, tab in ipairs(tabs) do
		keys[i] = tab.key
	end
	return keys
end

function Window.Show(key)
	if not frame then
		build()
	end
	frame:Show()
	showTab(key or current or tabs[1].key)
end

function Window.Toggle()
	if frame and frame:IsShown() then
		frame:Hide()
	else
		Window.Show()
	end
end
