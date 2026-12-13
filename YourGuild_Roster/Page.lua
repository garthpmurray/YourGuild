local _, ns = ...
-- The Roster page: which members to show on the left, the members (or who joined and left) in the middle, and the player
-- you clicked on the right.
local Page = { title = ns.L.ROSTER }
ns.Members.Page = Page
local L, UI = ns.L, ns.UI
local W = UI.Widgets
local Lines, Panel, Welcome = ns.Members.Lines, ns.Members.Panel, ns.Members.Welcome

local TYPING_DELAY = 0.25
-- The content area is 836 wide and 568 high with a skin, 544 without.
local WIDTH, SIDE_W, GAP = 836, 160, 8
local LIST_X = SIDE_W + GAP
local WIDE, NARROW = WIDTH - LIST_X, WIDTH - LIST_X - Panel.WIDTH - GAP
local ROWH, BAR_H, HEADER_H = 26, 40, 22
local NAME_X, BRANCH_X, INDENT, BUTTON_W = 30, 14, 18, 84
local CROWN = 16

-- Where each column starts. With the player panel open there is less room, and the panel shows the rank.
local COLUMNS = {
	members = {
		{ key = "name", text = L.NAME, wide = NAME_X, narrow = NAME_X },
		{ key = "level", text = L.LEVEL, wide = 270, narrow = 218 },
		{ key = "rank", text = L.RANK, wide = 330 },
		{ key = "seen", text = L.SEEN, wide = 460, narrow = 268 },
	},
	history = {
		{ key = "name", text = L.NAME, wide = NAME_X, narrow = NAME_X },
		{ key = "event", text = L.EVENT, wide = 270, narrow = 190 },
		{ key = "seen", text = L.WHEN, wide = 400, narrow = 244 },
	},
}

local view ---@type table?

function Page.Refresh()
	if view then
		view.Refresh()
	end
end

local function makeRow(row, onLeft)
	W.baseRow(row, onLeft)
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
	for _, key in ipairs({ "level", "rank", "event", "seen" }) do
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
local function place(row, columns, narrow, width, indent, room)
	for _, fs in pairs(row.cells) do
		fs:Hide()
	end
	local right, nameW = width, 0
	for i = #columns, 1, -1 do
		local c = columns[i]
		local x = narrow and c.narrow or not narrow and c.wide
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
	local m, event = line.member, line.entry
	local someone = m or event
	local indent = line.alt and INDENT or 0
	local width = (state.guid and NARROW or WIDE) - UI.ScrollBarRoom()
	row.hover:SetShown(someone ~= nil)
	row.button:SetShown(line.welcome and true or false)
	row.down:SetShown(line.alt)
	row.across:SetShown(line.alt)
	local selected = state.guid ~= nil and state.guid == (line.guid or (event and event.guid))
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
		place(row, {}, false, width, 0, 0)
		row.class:Hide()
		row.name:ClearAllPoints()
		row.name:SetPoint("LEFT", row, "LEFT", W.ICON_X, 0)
		row.name:SetPoint("RIGHT", row, "RIGHT")
		row.name:SetText(line.text)
		row.name:SetTextColor(unpack(W.GREY))
		return
	end
	local tabardW = crafter and W.TABARD_W or 0
	local nameW = place(
		row,
		COLUMNS[m and "members" or "history"],
		state.guid ~= nil,
		width - (line.welcome and BUTTON_W or 0),
		indent,
		tabardW + (staff and CROWN + 4 or 0)
	)
	row.name:SetText(m and m.name or "") -- alone first: the tabard goes after the name, before what follows it
	W.showTabard(row, crafter, nameW)
	local size = line.alt and 16 or 20
	row.class:SetSize(size, size)
	row.class:SetPoint("CENTER", row, "LEFT", BRANCH_X + indent, 0)
	local cells = row.cells
	if m then
		Panel.DrawClass(row.class, m)
		row.class:SetAlpha(away and 0.4 or 1)
		row.down:SetHeight(line.last and ROWH / 2 or ROWH)
		if line.of then
			row.name:SetText(m.name .. (crafter and W.TABARD_GAP or "") .. suffix(line))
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
		Panel.DrawClass(row.class, { class = event.class, online = event.kind == "joined" })
		row.name:SetText(event.name)
		row.name:SetTextColor(Panel.NameColor({ class = event.class, online = event.kind == "joined" }, selected))
		cells.event:SetText(event.kind == "joined" and L.JOINED or L.LEFT)
		cells.seen:SetText(line.ago)
		for _, fs in pairs(cells) do
			fs:SetTextColor(1, 1, 1)
		end
	end
end

-- A heading; the members' ones sort the list, and the one it is sorted by has an arrow.
local function makeHeading(header, column, onClick)
	local button = CreateFrame("Button", nil, header)
	button:SetHeight(HEADER_H)
	button.label = W.makeText(button, "GameFontNormalSmall", 1, 0.82, 0)
	button.label:SetPoint("LEFT")
	button.label:SetText(column.text)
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

	local side = W.makePanel(parent)
	side:SetPoint("TOPLEFT")
	side:SetPoint("BOTTOMLEFT")
	side:SetWidth(SIDE_W)
	local sideList = UI.List(side, {
		rowHeight = ROWH,
		rows = math.floor(528 / ROWH),
		create = function(row)
			W.baseRow(row, function(line)
				if line.key then
					state.show = line.key
					render(true)
				end
			end)
			row.icon:Hide()
			row.name:SetPoint("LEFT", row, "LEFT", W.ICON_X + 4, 0)
			row.name:SetPoint("RIGHT", row, "RIGHT", -38, 0)
			row.info:SetPoint("RIGHT", row, "RIGHT", -6, 0)
		end,
		draw = function(row, line)
			row.line = line
			row.hover:SetShown(line.key ~= nil)
			W.drawSelected(row, line.key ~= nil and line.key == state.show)
			row.name:SetText(line.text)
			row.name:SetTextColor(1, line.key and 1 or 0.82, line.key and 1 or 0)
			row.info:SetText(line.count or "")
			row.info:SetTextColor(unpack(line.key == state.show and W.WHITE or W.GREY))
		end,
	})
	sideList.frame:SetPoint("TOPLEFT", side, "TOPLEFT", 4, -8)
	sideList.frame:SetWidth(SIDE_W - 8)

	local box, hint = W.makeBox(parent, L.SEARCH_MEMBERS)
	local inset = UI.Skinned() and 0 or 6 -- Blizzard's art starts 5 to the left
	box:SetPoint("TOPLEFT", parent, "TOPLEFT", LIST_X + inset, -8)

	local function pick(guid)
		state.guid = ns.Roster.Get(guid) and guid ~= state.guid and guid or nil -- a second click closes it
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
		local top = key == "members" and BAR_H or 8
		local header = CreateFrame("Frame", nil, parent)
		header:SetPoint("TOPLEFT", parent, "TOPLEFT", LIST_X, -top)
		header:SetHeight(HEADER_H)
		header.buttons = {}
		for i, column in ipairs(columns) do
			header.buttons[i] = makeHeading(header, column, key == "members" and sortBy or nil)
		end
		local list = UI.List(parent, {
			rowHeight = ROWH,
			rows = math.floor((544 - top - HEADER_H) / ROWH),
			create = function(row)
				makeRow(row, function(line)
					pick(line.guid or (line.entry and line.entry.guid) or "")
				end)
			end,
			draw = function(row, line)
				drawRow(row, line, state)
			end,
		})
		list.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", LIST_X, -(top + HEADER_H))
		lists[key], headers[key] = list, header
	end
	view = { side = sideList, members = lists.members, history = lists.history, panel = panel, headers = headers }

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
				local x = state.guid and c.narrow or not state.guid and c.wide
				button:SetShown(x and true or false)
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
		layout()
		sideList:SetLines(Lines.Side())
		local key = state.show == "history" and "history" or "members"
		for k, list in pairs(lists) do
			list.frame:SetShown(k == key)
			headers[k]:SetShown(k == key)
		end
		box:SetShown(key == "members")
		lists[key]:SetLines(key == "history" and Lines.History() or Lines.Members(state), resetScroll)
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
		render()
	end)

	-- filter = { show = "all" | "online" | "history" | rank index, query, guid = the player to open }.
	function view.SetFilter(filter)
		if type(filter) ~= "table" then
			return
		end
		state.show = filter.show or state.show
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
