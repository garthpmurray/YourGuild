local addonName, ns = ...
local L = ns.L
local UI = ns.UI

-- The first feature whose page can search; when it is off, the window says so.
local function searchable()
	for _, m in ipairs(ns.Core:Modules()) do
		if m.spec.search then
			return m.name
		end
	end
end

-- Slash commands: no argument toggles, "help" prints usage, "users" counts who has the addon, anything else searches the directory.
SLASH_YOURGUILD1 = "/yourguild"
SLASH_YOURGUILD2 = "/yg"
SlashCmdList["YOURGUILD"] = function(msg)
	local text = strtrim(msg or "")
	if text == "" then
		UI.Toggle()
	elseif text:lower() == "help" then
		print(L.HELP_FMT:format(SLASH_YOURGUILD1, SLASH_YOURGUILD1, SLASH_YOURGUILD1))
	elseif text:lower() == "users" then
		print(L.USERS_FMT:format(ns.Alts.CountAddon()))
	else
		UI.Open(searchable(), { query = text })
	end
end

BINDING_HEADER_YOURGUILD = L.ADDON_TITLE
BINDING_NAME_YOURGUILD_TOGGLE = L.BINDING_TOGGLE

function YourGuild_OnAddonCompartmentClick()
	UI.Toggle()
end

local launcher = LibStub("LibDataBroker-1.1"):NewDataObject(addonName, {
	type = "launcher",
	icon = UI.ICON,
	label = L.ADDON_TITLE,
	OnClick = function()
		UI.Toggle()
	end,
	OnTooltipShow = function(tooltip)
		tooltip:AddLine(L.ADDON_TITLE)
		tooltip:AddLine(L.LAUNCHER_HINT)
	end,
})

local minimapIcon = LibStub("LibDBIcon-1.0")

-- Needs the saved variables, so UI.Init calls it at login.
function UI.AttachMinimapIcon()
	if not minimapIcon:IsRegistered(addonName) then
		minimapIcon:Register(addonName, launcher, ns.DB.Root().settings.minimap)
	end
end

-- A settings row, as UI.SettingGroups has them.
UI.MINIMAP_ROW = {
	L.MINIMAP_ICON,
	function()
		return not ns.DB.Root().settings.minimap.hide
	end,
	function(on)
		ns.DB.Root().settings.minimap.hide = not on
		if on then
			minimapIcon:Show(addonName)
		else
			minimapIcon:Hide(addonName)
		end
	end,
}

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
		tab.Icon:SetTexture(UI.ICON)
	end
	tab:SetScript("OnClick", function(self)
		self:SetChecked(false)
		local name -- without a member list, the page last used
		for _, m in ipairs(UI.PagedModules()) do
			name = m.spec.members and m.name or name
		end
		UI.Open(name)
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
