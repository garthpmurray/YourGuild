local addonName, ns = ... -- luacheck: ignore 211
-- Hooks into Blizzard UI: a "Crafted by" block in item and recipe tooltips, Alt-click on either, and a tab on the profession window.
ns.Prof = ns.Prof or {}
local Hooks = {}
ns.Prof.Hooks = Hooks
local L, Core, UI = ns.L, ns.Core, ns.UI
local Index, Lines, Scan = ns.Prof.Index, ns.Prof.Lines, ns.Prof.Scan

local NAME, MAX_NAMES = "professions", 5
local GREEN, GREY = { 0.2, 0.9, 0.2 }, { 0.5, 0.5, 0.5 }
local TAB_ICON = "Interface\\Icons\\INV_Misc_Book_09"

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
function Hooks.OnTooltip(tooltip, data, find)
	if not active() or Core:ModuleDB(NAME).tooltip == false or locked() or tooltip:IsForbidden() then
		return
	end
	local id = type(data) == "table" and data.id
	if type(id) ~= "number" or issecretvalue(id) then
		return
	end
	local crafters, entry = (find or Index.CraftersFor)(id)
	if not crafters then
		return
	end
	local people, seen = {}, {}
	for _, c in ipairs(crafters) do
		local name = nameOf(c)
		if name and not seen[name] then
			seen[name] = true
			people[#people + 1] = { name = name, online = c.status ~= "offline" }
		end
	end
	tooltip:AddLine(" ")
	tooltip:AddDoubleLine(L.CRAFTED_BY, Lines.Source(entry), 1, 0.82, 0, 0.5, 0.5, 0.5)
	if #people == 0 then
		tooltip:AddLine(L.NO_CRAFTER, 0.5, 0.5, 0.5)
		return
	end
	for i = 1, math.min(#people, MAX_NAMES) do
		local shade = people[i].online and 1 or 0.5
		local status = people[i].online and L.ONLINE or L.OFFLINE
		tooltip:AddDoubleLine(people[i].name, status, shade, shade, shade, unpack(people[i].online and GREEN or GREY))
	end
	if #people > MAX_NAMES then
		tooltip:AddLine(L.MORE_FMT:format(#people - MAX_NAMES), 0.5, 0.5, 0.5)
	end
	tooltip:AddLine(L.ALT_CLICK, 0.5, 0.5, 0.5)
end

function Hooks.OnSpellTooltip(tooltip, data)
	Hooks.OnTooltip(tooltip, data, Index.CraftersOf)
end

-- Alt-click on an item or enchant anywhere opens the window on its recipe, with everyone who can make it, be that one or a hundred.
function Hooks.OnItemClick(link)
	if not IsAltKeyDown() or IsShiftKeyDown() or IsControlKeyDown() then
		return
	elseif not active() or Core:ModuleDB(NAME).tooltip == false then
		return
	end
	local kind, id
	if type(link) == "string" and not issecretvalue(link) then
		kind, id = link:match("|H(%a+):(%d+)")
	end
	local find = kind == "item" and Index.CraftersFor or (kind == "spell" or kind == "enchant") and Index.CraftersOf
	if not find then
		return
	end
	local crafters, entry = find(tonumber(id))
	if crafters and #crafters > 0 then
		UI.Open(NAME, { skillLine = entry.skillLine, recipeID = entry.recipeID })
	end
end

if HandleModifiedItemClick then ---@diagnostic disable-line: undefined-global
	hooksecurefunc("HandleModifiedItemClick", Hooks.OnItemClick)
end

-- Addons' lines appear in the order they signed up; a frame after login puts ours at the bottom, under all the others.
if TooltipDataProcessor and Enum and Enum.TooltipDataType then
	local signUp = CreateFrame("Frame")
	signUp:RegisterEvent("PLAYER_LOGIN")
	signUp:SetScript("OnEvent", function()
		C_Timer.After(0, function()
			-- Called with our two arguments only, whatever the game adds after them.
			TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
				Hooks.OnTooltip(tooltip, data)
			end)
			TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Spell, Hooks.OnSpellTooltip)
		end)
	end)
end

-- Our tab under Blizzard's last one on the right of the profession window; the corner below is where What's Training?
-- puts its own. It is our own frame from their template: no Blizzard field is written, and it opens our window instead
-- of a page of theirs.
local tabs = {}

function Hooks.AttachTab(frame)
	if not frame or tabs[frame] then
		return tabs[frame]
	end
	---@type any
	local tab = CreateFrame("Frame", nil, frame, "LargeSideTabButtonTemplate")
	tabs[frame] = tab
	tab.tooltipText = L.TAB_TOOLTIP -- shown by the template
	if type(tab.Icon) == "table" then
		local overviewTab = frame.ProfessionsOverviewTab
		local theirs = overviewTab and overviewTab.Icon
		tab.Icon:SetTexture(TAB_ICON)
		tab.Icon:SetTexCoord(0.03125, 0.96875, 0.03125, 0.96875)
		tab.Icon:SetSize(theirs and theirs:GetWidth() or 30, theirs and theirs:GetHeight() or 30)
	end
	if tab.SetChecked then
		tab:SetChecked(false) -- the template starts out drawn as selected
	end
	tab:HookScript("OnMouseUp", function(_, button, upInside)
		if button == "LeftButton" and upInside and active() then
			local overview = frame.BookPage and frame.BookPage:IsShown()
			local line = not overview and Scan.OwnLine()
			UI.Open(NAME, line and { skillLine = line } or nil)
		end
	end)
	local function update()
		local last = frame.ProfessionsOverviewTab
		for _, theirs in ipairs(frame.rightProfessionTabs or {}) do -- one per profession, the spare ones hidden
			last = theirs:IsShown() and theirs or last
		end
		tab:ClearAllPoints()
		if last then
			tab:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 0, -16)
		else
			tab:SetPoint("BOTTOMLEFT", frame, "BOTTOMRIGHT", 0, 6)
		end
		tab:SetShown(active())
	end
	frame:HookScript("OnShow", update)
	if frame.RefreshRightTabs then
		hooksecurefunc(frame, "RefreshRightTabs", update)
	end
	update()
	return tab
end

if EventUtil and EventUtil.ContinueOnAddOnLoaded then
	EventUtil.ContinueOnAddOnLoaded("Blizzard_Professions", function()
		Hooks.AttachTab(ProfessionsFrame)
	end)
end
