local _, ns = ...
-- The third column: one player, opened by clicking a name. Also the game's own menu for a member.
local Panel = { WIDTH = 236 }
ns.Members.Panel = Panel
local L, UI = ns.L, ns.UI
local W = UI.Widgets
local Lines = ns.Members.Lines

local PAD, LABEL_W, CHAR_H, CRAFTS_H, MAX_CHARS = 12, 78, 22, 13, 8

-- The class's colour: towards grey when offline, not darker, as the darkest would vanish. White on a selected row, where
-- some class colours can't be read.
function Panel.NameColor(m, selected)
	if selected then
		return 1, 1, 1
	end
	local r, g, b = Lines.ClassColor(m.class)
	if not m.online then
		r, g, b = r * 0.5 + 0.25, g * 0.5 + 0.25, b * 0.5 + 0.25
	end
	return r, g, b
end

function Panel.DrawClass(icon, m)
	icon:SetShown(m.class ~= nil)
	if m.class then
		icon:SetAtlas("classicon-" .. m.class:lower())
		icon:SetDesaturated(not m.online)
		icon:SetAlpha(m.online and 1 or 0.6)
	end
end

-- on = { select(guid), close(), changed() }.
function Panel.Build(parent, on)
	local frame = W.makePanel(parent)
	frame:SetWidth(Panel.WIDTH)
	local body = CreateFrame("Frame", nil, frame) -- the skin fades what is put on the panel itself
	body:SetAllPoints()
	local panel = { frame = frame }

	local icon = body:CreateTexture(nil, "ARTWORK")
	icon:SetSize(34, 34)
	icon:SetPoint("TOPLEFT", body, "TOPLEFT", PAD, -PAD)
	local name = W.makeText(body, "GameFontNormalLarge", 1, 1, 1)
	name:SetPoint("TOPLEFT", icon, "TOPRIGHT", 8, -1)
	name:SetPoint("RIGHT", body, "RIGHT", -28, 0)
	name:SetWordWrap(true) -- a long surname goes on a second line
	local sub = W.makeText(body, "GameFontHighlightSmall", 0.7, 0.7, 0.7)
	sub:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 0, -3)
	sub:SetPoint("RIGHT", body, "RIGHT", -PAD, 0)
	local addon = CreateFrame("Frame", nil, body) -- the addon's icon, for a player who has it
	addon:SetSize(16, 16)
	addon:SetPoint("RIGHT", sub, "RIGHT")
	local addonIcon = addon:CreateTexture(nil, "ARTWORK")
	addonIcon:SetAllPoints()
	addonIcon:SetTexture(UI.ICON)
	addon:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		---@diagnostic disable-next-line: missing-parameter
		GameTooltip:SetText(L.HAS_ADDON)
		GameTooltip:Show()
	end)
	addon:SetScript("OnLeave", function()
		GameTooltip:Hide()
	end)
	panel.addon = addon
	local close = CreateFrame("Button", nil, body, "UIPanelCloseButton")
	close:SetSize(20, 20)
	close:SetPoint("TOPRIGHT", body, "TOPRIGHT", -4, -4)
	close:SetScript("OnClick", on.close)
	UI.Skin("CloseButton", close)

	local facts = {}
	local function fact(i)
		if not facts[i] then
			local label = W.makeText(body, "GameFontNormalSmall", 1, 0.82, 0)
			label:SetWidth(LABEL_W)
			local value = W.makeText(body, "GameFontHighlightSmall", 1, 1, 1)
			value:SetWidth(Panel.WIDTH - 2 * PAD - LABEL_W)
			value:SetWordWrap(true)
			facts[i] = { label = label, value = value }
		end
		return facts[i]
	end

	local heading = W.makeText(body, "GameFontNormal", 1, 0.82, 0)
	heading:SetText(L.CHARACTERS)
	local hint = W.makeText(body, "GameFontHighlightSmall", 0.6, 0.6, 0.6)
	hint:SetWidth(Panel.WIDTH - 2 * PAD)
	hint:SetWordWrap(true)
	local chars = {}
	for i = 1, MAX_CHARS do
		local row = CreateFrame("Frame", nil, body)
		row:SetSize(Panel.WIDTH - 2 * PAD, CHAR_H)
		W.baseRow(row, function(guid)
			on.select(guid)
		end)
		row.icon:Hide()
		row.class = row:CreateTexture(nil, "ARTWORK")
		row.class:SetSize(16, 16)
		row.class:SetPoint("TOPLEFT", row, "TOPLEFT", 4, -3)
		row.name:SetPoint("TOPLEFT", row, "TOPLEFT", 26, -4)
		row.name:SetPoint("RIGHT", row, "RIGHT", -62, 0)
		row.info:SetPoint("TOPRIGHT", row, "TOPRIGHT", -4, -5)
		row.crafts = W.makeText(row, "GameFontHighlightSmall", 0.6, 0.6, 0.6)
		row.crafts:SetPoint("TOPLEFT", row, "TOPLEFT", 26, -20)
		row.crafts:SetPoint("RIGHT", row, "RIGHT", PAD - 2, 0) -- into the margin: the two longest names need it
		row:HookScript("OnMouseDown", function(self, button)
			if button == "RightButton" then
				UI.MemberMenu(self.line, self)
			end
		end)
		chars[i] = row
	end
	panel.chars = chars

	local half = (Panel.WIDTH - 2 * PAD - 8) / 2
	local whisper = W.makeButton(body, L.WHISPER, half, 24, "Button")
	whisper:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", PAD, PAD)
	-- As the game's own reply key does it: SendTell has to guess where the name ends, and takes the first word typed after a
	-- name without a surname for one.
	whisper:SetScript("OnClick", function()
		local box = ChatFrameUtil.ChooseBoxForSend()
		box:SetTellTarget(ns.Roster.Get(panel.guid).name)
		box:SetChatType("WHISPER")
		ChatFrameUtil.OpenChat("", box.chatFrame)
	end)
	panel.whisper = whisper
	local invite = W.makeButton(body, L.INVITE, half, 24, "Button")
	invite:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -PAD, PAD)
	invite:SetScript("OnClick", function()
		C_PartyInfo.InviteUnit(ns.Roster.Get(panel.guid).name)
	end)
	local main = W.makeButton(body, L.MAKE_MAIN, 2 * half + 8, 24, "Button")
	main:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", PAD, PAD)
	main:SetScript("OnClick", function()
		ns.Alts.SetMain(panel.guid)
		on.changed()
	end)

	-- Shows this member; false when they are no longer in the guild.
	function panel.Draw(guid)
		local m = ns.Roster.Get(guid)
		panel.guid = m and guid or nil
		if not m then
			return false
		end
		Panel.DrawClass(icon, m)
		name:SetText(m.name)
		name:SetTextColor(Panel.NameColor(m))
		sub:SetText(L.LEVEL_CLASS_FMT:format(m.level or "?", m.className or ""))
		addon:SetShown(ns.Alts.HasAddon(guid))
		local head = math.max((name:GetStringHeight() or 0) + (sub:GetStringHeight() or 0) + 4, 34)
		local y, list = -(PAD + head + 14), Lines.Facts(guid)
		for i = 1, math.max(#list, #facts) do
			local f, line = fact(i), list[i]
			f.label:SetShown(line ~= nil)
			f.value:SetShown(line ~= nil)
			if line then
				f.label:SetPoint("TOPLEFT", body, "TOPLEFT", PAD, y)
				f.value:SetPoint("TOPLEFT", body, "TOPLEFT", PAD + LABEL_W, y)
				f.label:SetText(line[1])
				f.value:SetText(line[2])
				y = y - math.max(f.value:GetStringHeight() or 0, 12) - 6
			end
		end
		y = y - 10
		heading:SetPoint("TOPLEFT", body, "TOPLEFT", PAD, y)
		y = y - 20
		local group, best = Lines.Family(guid)
		local noted = false
		for i, row in ipairs(chars) do
			local g = #group > 1 and group[i] or nil
			row:SetShown(g ~= nil)
			if g then
				local c = ns.Roster.Get(g)
				noted = noted or ns.Alts.Noted(g)
				row.line = g
				row:SetPoint("TOPLEFT", body, "TOPLEFT", PAD, y)
				W.drawSelected(row, g == guid)
				Panel.DrawClass(row.class, c)
				row.name:SetText(c.name)
				row.name:SetTextColor(Panel.NameColor(c, g == guid))
				row.info:SetText((g == best and L.MAIN .. "  " or "") .. (c.level or ""))
				row.info:SetTextColor(1, 1, 1)
				local crafts = g ~= guid and Lines.Crafts(g) or "" -- this character's own are above
				row.crafts:SetText(crafts)
				local height = CHAR_H + (crafts ~= "" and CRAFTS_H or 0)
				row:SetHeight(height)
				y = y - height
			end
		end
		hint:SetPoint("TOPLEFT", body, "TOPLEFT", PAD, y - (#group > 1 and 6 or 0))
		if #group < 2 then
			hint:SetText(L.NO_ALTS:format(m.name))
		elseif #group > MAX_CHARS then
			hint:SetText(L.MORE_FMT:format(#group - MAX_CHARS))
		else
			hint:SetText(noted and L.FROM_NOTE or "")
		end
		local mine = ns.Alts.IsMine(guid)
		main:SetShown(mine and guid ~= best)
		whisper:SetShown(not mine and m.online)
		invite:SetShown(not mine and m.online)
		return true
	end
	return panel
end
