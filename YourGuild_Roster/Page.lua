local _, ns = ...
-- The Roster page: which members to show on the left, the members (or who joined and left, or the guild's log) in the
-- middle, and the player you clicked on the right.
local Page = { title = ns.L.ROSTER }
ns.Members.Page = Page
local L, UI = ns.L, ns.UI
local W = UI.Widgets
local Log, Lines, Panel, Welcome = ns.Members.Log, ns.Members.Lines, ns.Members.Panel, ns.Members.Welcome

local TYPING_DELAY = 0.25
-- The content area is 836 wide and 568 high with a skin, 544 without.
local WIDTH, SIDE_W, GAP = 836, 160, 8
local LIST_X = SIDE_W + GAP
local WIDE, NARROW = WIDTH - LIST_X, WIDTH - LIST_X - Panel.WIDTH - GAP
local ROWH, BAR_H, HEADER_H = 26, 40, 22
local NAME_X, BRANCH_X, INDENT, BUTTON_W = 30, 14, 18, 84
local CROWN = 16
local GOLD = { 1, 0.82, 0 }

-- Where each column starts. With the player panel open there is less room, and the panel shows the rank.
local COLUMNS = {
	members = {
		{ key = "name", text = L.NAME, wide = NAME_X, narrow = NAME_X },
		{ key = "level", text = L.LEVEL, wide = 270, narrow = 218 },
		{ key = "rank", text = L.RANK, wide = 330 },
		{ key = "seen", text = L.SEEN, wide = 460, narrow = 268 },
	},
	-- By is for officers alone. Without it the columns spread out: member.
	log = {
		{ key = "name", text = L.NAME, wide = NAME_X, narrow = NAME_X },
		{ key = "level", text = L.LEVEL, wide = 145, member = 270, narrow = 152 },
		{ key = "event", text = L.EVENT, short = L.EVENT_SHORT, wide = 179, member = 330, narrow = 186 },
		{ key = "by", text = L.BY, wide = 393, officers = true },
		{ key = "seen", text = L.WHEN, wide = 507, member = 460, narrow = 259 },
	},
}
local HINTS = { members = L.SEARCH_MEMBERS, log = L.SEARCH_LOG }

-- Which list the filter on the left belongs to.
local function listOf(show)
	return show == "log" and "log" or "members"
end

-- Where a column starts, or nil when it isn't shown.
local function columnX(c, state)
	if state.guid then
		return c.narrow
	elseif c.officers and not state.officer then
		return nil
	end
	return not state.officer and c.member or c.wide
end

local view ---@type table?

function Page.Refresh()
	if view then
		view.Refresh()
	end
end

-- When a change happened, in full: the column has room for the date alone.
local function showTip(row)
	local tip = row.line and row.line.tip
	if tip then
		GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
		---@diagnostic disable-next-line: missing-parameter
		GameTooltip:SetText(tip[1])
		if tip[2] then
			GameTooltip:AddLine(tip[2], 0.7, 0.7, 0.7, true)
		end
		GameTooltip:Show()
	elseif GameTooltip:IsOwned(row) then
		GameTooltip:Hide()
	end
end

-- Which row of a history list was clicked: a player can have several there, and only that one is marked.
local function rowKey(line)
	return line.kind == "event" and line.entry.at .. line.text or nil
end

local function makeRow(row, onLeft)
	W.baseRow(row, onLeft)
	row:SetScript("OnEnter", showTip)
	row:SetScript("OnLeave", function()
		GameTooltip:Hide()
	end)
	row.icon:Hide()
	row:HookScript("OnMouseDown", function(self, button)
		local guid = self.line.guid or (self.line.entry and self.line.entry.guid)
		if button == "RightButton" and guid then
			UI.MemberMenu(guid, self)
		end
	end)
	W.makeTabard(row)
	row.crown = row:CreateTexture(nil, "ARTWORK")
	row.crown:SetSize(CROWN, CROWN)
	row.class = row:CreateTexture(nil, "ARTWORK")
	-- The branch an alt hangs on: down from the main's icon, then across to the alt's own.
	row.down, row.across = row:CreateTexture(nil, "ARTWORK"), row:CreateTexture(nil, "ARTWORK")
	for _, line in ipairs({ row.down, row.across }) do
		line:SetColorTexture(0.55, 0.5, 0.42, 0.8)
	end
	row.down:SetWidth(1)
	row.down:SetPoint("TOP", row, "TOPLEFT", BRANCH_X, 0)
	row.across:SetSize(INDENT - 6, 1)
	row.across:SetPoint("LEFT", row, "LEFT", BRANCH_X, 0)
	row.cells = {}
	for _, key in ipairs({ "level", "rank", "event", "by", "seen" }) do
		row.cells[key] = W.makeText(row, "GameFontHighlight", 1, 1, 1)
	end
	row.button = W.makeButton(row, L.WELCOME, BUTTON_W, ROWH - 4, "Button")
	row.button:SetPoint("RIGHT")
	row.button:SetScript("OnClick", function()
		Welcome.Offer({ row.line.entry.name })
	end)
end

-- What follows a name, in grey: whose alt this is, when the main isn't listed above it.
local function suffix(line)
	return line.of and "  |cff999999" .. L.ALT_OF_FMT:format(line.of) .. "|r" or ""
end

-- room = what the name leaves free for what comes after it. Returns the width the name has.
local function place(row, columns, state, width, indent, room)
	for _, fs in pairs(row.cells) do
		fs:Hide()
	end
	local right, nameW = width, 0
	for i = #columns, 1, -1 do
		local c = columns[i]
		local x = columnX(c, state)
		if x then
			local fs = c.key == "name" and row.name or row.cells[c.key]
			fs:ClearAllPoints()
			local from, to = x, right - 8
			if c.key == "name" then
				row.crown:SetPoint("RIGHT", row, "LEFT", to, 0)
				from, to = x + indent, to - room
				nameW = to - from
			end
			fs:SetPoint("LEFT", row, "LEFT", from, 0)
			fs:SetPoint("RIGHT", row, "LEFT", to, 0)
			fs:Show()
			right = x
		end
	end
	return nameW
end

-- The game's own crowns for a group's leader and assistant: gold for the guild master, silver for officers. Faded while
-- none of the player's characters is on.
local function drawCrown(row, line, state)
	local staff = line.member ~= nil and type(state.show) == "string" and ns.Crafters.IsOfficer(line.guid)
	row.crown:SetShown(staff)
	if staff then
		local master = line.member.rankIndex == 0
		row.crown:SetTexture("Interface\\GroupFrame\\UI-Group-" .. (master and "LeaderIcon" or "AssistantIcon"))
		row.crown:SetDesaturated(not master)
		row.crown:SetAlpha(line.around and 1 or 0.35)
	end
	return staff
end

local function drawRow(row, line, state)
	row.line = line
	if GameTooltip:IsOwned(row) then
		showTip(row) -- drawn anew under the mouse
	end
	local m, event = line.member, line.entry
	local someone = m or event
	local indent = line.alt and INDENT or 0
	local width = (state.guid and NARROW or WIDE) - UI.ScrollBarRoom()
	row.hover:SetShown(someone ~= nil)
	row.button:SetShown(line.welcome and true or false)
	row.down:SetShown(line.alt)
	row.across:SetShown(line.alt)
	local selected = state.guid ~= nil
		and state.guid == (line.guid or (event and event.guid))
		and (line.kind ~= "event" or rowKey(line) == state.row)
	W.drawSelected(row, selected)
	local crafter = m ~= nil and ns.Crafters.Names(line.guid) ~= ""
	local staff = drawCrown(row, line, state)
	-- Offline characters stand back, so that an alt who is on stands out from a main who isn't.
	local away = m ~= nil and not m.online and not selected
	row.name:SetAlpha(away and 0.6 or 1)
	for _, fs in pairs(row.cells) do
		fs:SetAlpha(away and 0.6 or 1)
	end
	if not someone then
		W.showTabard(row, false)
		place(row, {}, state, width, 0, 0)
		row.class:Hide()
		row.name:ClearAllPoints()
		row.name:SetPoint("LEFT", row, "LEFT", W.ICON_X, 0)
		row.name:SetPoint("RIGHT", row, "RIGHT")
		row.name:SetText(line.text)
		row.name:SetTextColor(unpack(W.GREY))
		return
	end
	local schools = m and ns.Crafters.LearnedList(line.guid) or {}
	local marksW = W.marksWidth(schools, crafter)
	local nameW = place(
		row,
		COLUMNS[listOf(state.show)],
		state,
		width - (line.welcome and BUTTON_W or 0),
		indent,
		marksW + (staff and CROWN + 4 or 0)
	)
	row.name:SetText(m and m.name or "") -- alone first: the tabard goes after the name, before what follows it
	W.showTabard(row, crafter, nameW, schools)
	local size = line.alt and 16 or 20
	row.class:SetSize(size, size)
	row.class:SetPoint("CENTER", row, "LEFT", BRANCH_X + indent, 0)
	local cells = row.cells
	if m then
		Panel.DrawClass(row.class, m)
		row.class:SetAlpha(away and 0.4 or 1)
		row.down:SetHeight(line.last and ROWH / 2 or ROWH)
		if line.of then
			row.name:SetText(m.name .. W.gap(marksW) .. suffix(line))
		end
		row.name:SetTextColor(Panel.NameColor(m, selected))
		cells.level:SetText(m.level or "")
		cells.rank:SetText(m.rank or "")
		cells.seen:SetText(Lines.Seen(m))
		local shade = (m.online or selected) and 1 or 0.6
		for _, fs in pairs(cells) do
			fs:SetTextColor(shade, shade, shade)
		end
	else
		local who = { class = event.class, online = line.here } -- whoever is gone looks as if offline
		Panel.DrawClass(row.class, who)
		row.name:SetText(event.name .. (state.guid and "" or suffix(line)))
		row.name:SetTextColor(Panel.NameColor(who, selected))
		cells.level:SetText(line.level)
		cells.event:SetText(line.text)
		cells.by:SetText(line.by or L.NO_DATA)
		cells.seen:SetText(line.date)
		for _, fs in pairs(cells) do
			fs:SetTextColor(1, 1, 1)
		end
		if not line.by then
			cells.by:SetTextColor(unpack(W.GREY))
		end
		if line.unsure then
			cells.seen:SetTextColor(unpack(W.GREY))
		end
		if line.level == "-" then
			cells.level:SetTextColor(unpack(W.GREY))
		end
	end
end

-- A heading; the members' ones sort the list, and the one it is sorted by has an arrow.
local function makeHeading(header, column, onClick)
	local button = CreateFrame("Button", nil, header)
	button:SetHeight(HEADER_H)
	button.label = W.makeText(button, "GameFontNormalSmall", 1, 0.82, 0)
	button.label:SetPoint("LEFT")
	button.arrow = button:CreateTexture(nil, "OVERLAY")
	button.arrow:SetAtlas("auctionhouse-ui-sortarrow", true)
	button.arrow:SetPoint("LEFT", button.label, "RIGHT", 4, 0)
	button.arrow:Hide()
	if onClick then
		UI.Hover(button)
		button:SetScript("OnClick", function()
			onClick(column.key)
		end)
	end
	return button
end

function Page.build(parent)
	local state = { query = "", show = "all", sort = nil, desc = false, guid = nil }
	local typing = 0
	local render ---@type fun(resetScroll: boolean?)

	local function choose(show)
		state.show = show
		if show == "log" then
			QueryGuildEventLog() -- promotions and invites since the last roster change; it draws again when they are here
		end
	end

	local side = W.makePanel(parent)
	side:SetPoint("TOPLEFT")
	side:SetPoint("BOTTOMLEFT")
	side:SetWidth(SIDE_W)
	local function createSide(row)
		W.baseRow(row, function(line)
			if line.key then
				choose(line.key)
				render(true)
			end
		end)
		row.icon:Hide()
		row.name:SetPoint("RIGHT", row, "RIGHT", -38, 0)
		row.info:SetPoint("RIGHT", row, "RIGHT", -6, 0)
		-- A heading as Professions draws one: small, and low in its row, so the gap above parts the groups.
		row.section = W.makeText(row, "GameFontNormalSmall", 1, 0.82, 0)
		row.section:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", W.ICON_X + 4, 5)
	end
	local function drawSide(row, line)
		row.line = line
		row.hover:SetShown(line.key ~= nil)
		W.drawSelected(row, line.key ~= nil and line.key == state.show)
		row.name:SetPoint("LEFT", row, "LEFT", W.ICON_X + 4 + (line.under and 12 or 0), 0)
		row.name:SetText(line.text)
		row.name:SetTextColor(1, 1, 1)
		row.name:SetShown(line.key ~= nil)
		row.section:SetShown(line.key == nil)
		row.section:SetText(line.text)
		row.info:SetText(line.count or "")
		row.info:SetTextColor(unpack(line.new and GOLD or line.key == state.show and W.WHITE or W.GREY))
	end
	local sideList = UI.List(side, {
		rowHeight = ROWH,
		rows = math.floor(528 / ROWH) - 1, -- the last place is the pinned row's
		create = createSide,
		draw = drawSide,
	})
	sideList.frame:SetPoint("TOPLEFT", side, "TOPLEFT", 4, -8)
	sideList.frame:SetWidth(SIDE_W - 8)
	local pin = CreateFrame("Frame", nil, side) -- the guild's log, at the bottom of the column whatever is above it
	pin:SetHeight(ROWH)
	pin:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", 4, 8)
	pin:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", -4, 8)
	createSide(pin)

	local box, hint = W.makeBox(parent, L.SEARCH_MEMBERS)
	local inset = UI.Skinned() and 0 or 6 -- Blizzard's art starts 5 to the left
	box:SetPoint("TOPLEFT", parent, "TOPLEFT", LIST_X + inset, -8)

	local function pick(line)
		local guid, key = line.guid or (line.entry and line.entry.guid) or "", rowKey(line)
		local again = guid == state.guid and (not key or key == state.row) -- a second click on the same row closes it
		state.guid = ns.Roster.Get(guid) and not again and guid or nil
		state.row = state.guid and key or nil
		render()
	end
	local panel = Panel.Build(parent, {
		select = function(guid)
			state.guid = guid
			render()
		end,
		close = function()
			state.guid = nil
			render()
		end,
		changed = function()
			render()
		end,
	})
	panel.frame:SetPoint("TOPRIGHT")
	panel.frame:SetPoint("BOTTOMRIGHT")

	local function sortBy(key) -- a second click turns the order around, a third goes back to how the list opened
		local first = Lines.DESCENDS[key] or false
		if state.sort ~= key then
			state.sort, state.desc = key, first
		elseif state.desc == first then
			state.desc = not first
		else
			state.sort, state.desc = nil, false
		end
		render(true)
	end

	local lists, headers = {}, {}
	for key, columns in pairs(COLUMNS) do
		local header = CreateFrame("Frame", nil, parent)
		header:SetPoint("TOPLEFT", parent, "TOPLEFT", LIST_X, -BAR_H)
		header:SetHeight(HEADER_H)
		header.buttons = {}
		for i, column in ipairs(columns) do
			header.buttons[i] = makeHeading(header, column, key == "members" and sortBy or nil)
		end
		local list = UI.List(parent, {
			rowHeight = ROWH,
			rows = math.floor((544 - BAR_H - HEADER_H) / ROWH),
			create = function(row)
				makeRow(row, pick)
			end,
			draw = function(row, line)
				drawRow(row, line, state)
			end,
		})
		list.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", LIST_X, -(BAR_H + HEADER_H))
		lists[key], headers[key] = list, header
	end
	view = { side = sideList, pin = pin, panel = panel, headers = headers }
	view.members, view.log = lists.members, lists.log

	-- The middle column gives way to the panel when it is open.
	local function layout()
		local width = state.guid and NARROW or WIDE
		box:SetSize(width - inset, 24)
		for key, columns in pairs(COLUMNS) do
			local inner = width - UI.ScrollBarRoom()
			lists[key].frame:SetWidth(inner)
			headers[key]:SetWidth(inner)
			local right = inner
			for i = #columns, 1, -1 do
				local c, button = columns[i], headers[key].buttons[i]
				local x = columnX(c, state)
				button:SetShown(x and true or false)
				button.label:SetText(state.guid and c.short or c.text)
				if x then
					button:SetPoint("LEFT", headers[key], "LEFT", x, 0)
					button:SetWidth(right - x - 8)
					right = x
				end
				local sorted = key == "members" and state.sort == c.key
				button.arrow:SetShown(sorted)
				-- Up for a list that goes up, as Blizzard draws it.
				button.arrow:SetTexCoord(0, 1, state.desc and 0 or 1, state.desc and 1 or 0)
			end
		end
	end

	function render(resetScroll)
		if state.guid and not panel.Draw(state.guid) then
			state.guid = nil -- they left the guild
		end
		panel.frame:SetShown(state.guid ~= nil)
		state.officer = ns.Crafters.IsOfficer(UnitGUID("player"))
		layout()
		local key = listOf(state.show)
		if key == "log" then
			Log.Looked()
		end
		local sideLines = Lines.Side()
		local pinned = table.remove(sideLines)
		drawSide(pin, pinned)
		sideList:SetLines(sideLines)
		for k, list in pairs(lists) do
			list.frame:SetShown(k == key)
			headers[k]:SetShown(k == key)
		end
		hint:SetText(HINTS[key])
		lists[key]:SetLines(key == "members" and Lines.Members(state) or Lines.GuildLog(state.query), resetScroll)
	end

	box:SetScript("OnTextChanged", function(self, userInput)
		local text = self:GetText() or ""
		hint:SetShown(text == "")
		if not userInput then
			return
		end
		state.query = text
		typing = typing + 1
		local mine = typing
		C_Timer.After(TYPING_DELAY, function()
			if mine == typing then
				render(true)
			end
		end)
	end)
	parent:HookScript("OnShow", function()
		choose(state.show)
		render()
	end)

	-- filter = { show = "all" | "online" | rank index | "log", query, guid = the player to
	-- open }.
	function view.SetFilter(filter)
		if type(filter) ~= "table" then
			return
		end
		choose(filter.show or state.show)
		state.guid = filter.guid or state.guid
		state.query = filter.query or ""
		typing = typing + 1 -- drops a search still waiting on the typing delay
		box:SetText(state.query)
		hint:SetShown(state.query == "")
		render(true)
	end

	function view.Refresh()
		if parent:IsVisible() then
			render()
		end
	end

	render()
	return view
end
