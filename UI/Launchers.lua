local addonName, ns = ...
local L = ns.L
local UI = ns.UI

local ICON = "Interface\\Icons\\INV_Misc_QuestionMark" -- same as the TOC IconTexture

-- Slash commands: no argument toggles, "help" prints usage, anything else searches the directory.
SLASH_HEARTHSTEAD1 = "/hearthstead"
SLASH_HEARTHSTEAD2 = "/hstead"
SlashCmdList["HEARTHSTEAD"] = function(msg)
	local text = strtrim(msg or "")
	if text == "" then
		UI.Toggle()
	elseif text:lower() == "help" then
		print(L.HELP_FMT:format(SLASH_HEARTHSTEAD1, SLASH_HEARTHSTEAD1))
	else
		UI.Open("professions", { query = text })
	end
end

BINDING_HEADER_HEARTHSTEAD = L.ADDON_TITLE
BINDING_NAME_HEARTHSTEAD_TOGGLE = L.BINDING_TOGGLE

function Hearthstead_OnAddonCompartmentClick()
	UI.Toggle()
end

LibStub("LibDataBroker-1.1"):NewDataObject(addonName, {
	type = "launcher",
	icon = ICON,
	label = L.ADDON_TITLE,
	OnClick = function()
		UI.Toggle()
	end,
	OnTooltipShow = function(tooltip)
		tooltip:AddLine(L.ADDON_TITLE)
		tooltip:AddLine(L.LAUNCHER_HINT)
	end,
})

-- Guild window side tab. Blizzard's tabs (Blizzard_Communities/CommunitiesFrame.xml) are CheckButtons on
-- RightSideTabTemplate, a plain template; CommunitiesFrameTabTemplate adds SetDisplayMode, so we avoid it.
local BLIZZARD_TABS = { "RosterTab", "GuildBenefitsTab", "GuildInfoTab", "GuildPreferredPlaySettingsTab" }
local attached = {}

function UI.AttachGuildTab()
	local frame = CommunitiesFrame
	if not frame or attached[frame] then
		return
	end
	attached[frame] = true
	local tab = CreateFrame("CheckButton", nil, frame, "RightSideTabTemplate")
	tab:SetFrameLevel(510)
	if type(tab.Icon) == "table" then -- RightSideTabTemplate provides it
		tab.Icon:SetTexture(ICON)
	end
	tab:SetScript("OnClick", function(self)
		self:SetChecked(false)
		UI.Open("professions")
	end)
	tab:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		---@diagnostic disable-next-line: missing-parameter
		GameTooltip:SetText(L.TAB_TOOLTIP) -- real API takes optional colour args; stub types them required
		GameTooltip:Show()
	end)
	tab:SetScript("OnLeave", function()
		GameTooltip:Hide()
	end)

	-- Blizzard shows GuildInfoTab only when the selected club is the guild, so mirror the visible tabs.
	local function update()
		local last
		for _, key in ipairs(BLIZZARD_TABS) do
			if frame[key] and frame[key]:IsShown() then
				last = frame[key]
			end
		end
		local isGuild = frame.GuildInfoTab and frame.GuildInfoTab:IsShown()
		tab:SetShown(isGuild and last ~= nil)
		if isGuild and last then
			tab:ClearAllPoints()
			tab:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 0, -20)
		end
	end
	hooksecurefunc(frame, "UpdateCommunitiesTabs", update)
	frame:HookScript("OnShow", update)
	update()
end

if EventUtil and EventUtil.ContinueOnAddOnLoaded then
	EventUtil.ContinueOnAddOnLoaded("Blizzard_Communities", UI.AttachGuildTab)
end
