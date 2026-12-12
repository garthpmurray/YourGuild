local addonName, ns = ... -- luacheck: ignore 211
-- Hooks into Blizzard UI: a "Guild crafters" tooltip line, and a button on the profession window.
ns.Prof = ns.Prof or {}
local Hooks = {}
ns.Prof.Hooks = Hooks
local L, Core, UI = ns.L, ns.Core, ns.UI
local Index, Scan = ns.Prof.Index, ns.Prof.Scan

local NAME, MAX_NAMES = "professions", 3
local ICON = "Interface\\Icons\\INV_Misc_QuestionMark" -- same as the TOC IconTexture

local function usable(v)
	return v ~= nil and not issecretvalue(v)
end

local function active()
	return Core:IsEnabled(NAME)
end

-- Current display name: an offline crafter with an online alt shows as that alt.
local function nameOf(c)
	local m = ns.Roster.Get(c.status == "alt" and c.via or c.guid)
	local name = m and m.name
	return usable(name) and type(name) == "string" and name ~= "" and name or nil
end

local function locked()
	return InCombatLockdown()
		or (C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown())
end

-- Hooks can't be unregistered, so every call re-checks the module and setting.
function Hooks.OnTooltip(tooltip, data)
	if not active() or Core:ModuleDB(NAME).tooltip == false or locked() or tooltip:IsForbidden() then
		return
	end
	local id = type(data) == "table" and data.id
	if type(id) ~= "number" or issecretvalue(id) then
		return
	end
	local crafters = Index.CraftersFor(id)
	if not crafters then
		return
	end
	local names, seen = {}, {}
	for _, c in ipairs(crafters) do
		local name = nameOf(c)
		if name and not seen[name] then
			seen[name] = true
			names[#names + 1] = name
		end
	end
	if #names == 0 then
		return
	end
	local shown = {}
	for i = 1, math.min(#names, MAX_NAMES) do
		shown[i] = names[i]
	end
	local text = table.concat(shown, ", ")
	if #names > MAX_NAMES then
		text = L.TOOLTIP_MORE_FMT:format(text, #names - MAX_NAMES)
	end
	tooltip:AddLine(L.TOOLTIP_FMT:format(text))
end

if TooltipDataProcessor and Enum and Enum.TooltipDataType then
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, Hooks.OnTooltip)
end

-- Profession window button: our own plain Button, parented to Blizzard's frame, no Blizzard fields touched.
local buttons = {}

function Hooks.AttachButton(frame)
	if not frame then
		return nil
	end
	if buttons[frame] then
		return buttons[frame]
	end
	local btn = CreateFrame("Button", nil, frame)
	buttons[frame] = btn
	btn:SetSize(22, 22)
	btn:SetFrameLevel(510)
	btn:SetNormalTexture(ICON)
	btn:SetHighlightTexture(ICON, "ADD")
	-- Blizzard anchors its maximize button left of the close button; sit left of whichever is outermost.
	local anchor = frame.MaximizeMinimize or frame.CloseButton
	if anchor then
		btn:SetPoint("RIGHT", anchor, "LEFT", -2, 0)
	else
		btn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -30, -4)
	end
	btn:SetScript("OnClick", function()
		local line = active() and Scan.OwnLine()
		if line then
			UI.Open(NAME, { skillLine = line })
		end
	end)
	btn:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		---@diagnostic disable-next-line: missing-parameter
		GameTooltip:SetText(L.TAB_TOOLTIP)
		GameTooltip:Show()
	end)
	btn:SetScript("OnLeave", function()
		GameTooltip:Hide()
	end)
	local function update()
		btn:SetShown(active() and Scan.OwnLine() ~= nil)
	end
	frame:HookScript("OnShow", update)
	btn:RegisterEvent("TRADE_SKILL_SHOW")
	btn:RegisterEvent("TRADE_SKILL_DATA_SOURCE_CHANGED") -- view switches (linked, NPC) without hiding the frame
	btn:SetScript("OnEvent", update)
	update()
	return btn
end

if EventUtil and EventUtil.ContinueOnAddOnLoaded then
	EventUtil.ContinueOnAddOnLoaded("Blizzard_Professions", function()
		Hooks.AttachButton(ProfessionsFrame)
	end)
end
