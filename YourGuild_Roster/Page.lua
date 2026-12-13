local _, ns = ...
-- The Roster page: what to look at on the left; members, who joined and left, or your welcome messages on the right.
local Page = { title = ns.L.ROSTER }
ns.Members.Page = Page
local L, UI = ns.L, ns.UI
local W = UI.Widgets
local Lines, Log, Welcome = ns.Members.Lines, ns.Members.Log, ns.Members.Welcome

local NAME = "roster"
local TYPING_DELAY = 0.25
-- The content area is 836 wide and 568 high with a skin, 544 without.
local SIDE_W, RIGHT_X, RIGHT_W = 190, 200, 636
local ROWH, SIDE_ROWH, BAR_H, HEADER_H = 26, 38, 40, 20
local NAME_X, LEVEL_X, RANK_X, SEEN_X, BUTTON_W = 20, 220, 262, 386, 84
local ALT_INDENT = 16

local view ---@type table?
local drawSide ---@type fun()

function Page.Refresh()
	if view then
		view.Refresh()
	end
end

local function cell(row, x, right)
	local fs = W.makeText(row, "GameFontHighlight", 1, 1, 1)
	fs:SetPoint("LEFT", row, "LEFT", x, 0)
	fs:SetPoint("RIGHT", row, "LEFT", right, 0)
	return fs
end

local function act(line)
	if line.kind == "event" then
		Welcome.Offer({ line.entry.name })
	elseif Lines.Action(line) == "main" then
		ns.Alts.SetMain(line.guid)
		Page.Refresh()
	elseif Lines.Action(line) == "whisper" and ChatFrameUtil and ChatFrameUtil.SendTell then
		ChatFrameUtil.SendTell(line.member.name)
	end
end

local function makeRow(row)
	W.baseRow(row)
	W.drawSelected(row, false)
	row.icon:Hide()
	row.dot = row:CreateTexture(nil, "ARTWORK")
	row.dot:SetSize(8, 8)
	row.level = cell(row, LEVEL_X, RANK_X - 8)
	row.rank = cell(row, RANK_X, SEEN_X - 8)
	row.seen = cell(row, SEEN_X, RIGHT_W - BUTTON_W - 24)
	row.button = W.makeButton(row, "", BUTTON_W, ROWH - 4, "Button")
	row.button:SetPoint("RIGHT")
	row.button:SetScript("OnClick", function()
		act(row.line)
	end)
end

local BUTTON_TEXT = { main = L.MAKE_MAIN, whisper = L.WHISPER }

local function drawRow(row, line)
	row.line = line
	local member, event = line.kind == "member" and line.member, line.kind == "event" and line.entry
	local x = (member or event) and NAME_X or W.ICON_X
	if line.alt then
		x = x + ALT_INDENT
	end
	row.name:SetPoint("LEFT", row, "LEFT", x, 0)
	row.name:SetPoint("RIGHT", row, "LEFT", (member or event) and LEVEL_X - 8 or RIGHT_W - 24, 0)
	row.dot:SetPoint("LEFT", row, "LEFT", x - 14, 0)
	row.dot:SetShown(member or event)
	row.hover:SetShown(member or event)
	local level, rank, seen, button = "", "", "", nil
	if member then
		local shade = member.online and 1 or 0.6
		local r, g, b = Lines.ClassColor(member.class)
		row.name:SetText(member.name)
		if not member.online then -- towards grey, not darker: the darkest class colours would vanish
			r, g, b = r * 0.5 + 0.25, g * 0.5 + 0.25, b * 0.5 + 0.25
		end
		row.name:SetTextColor(r, g, b)
		row.dot:SetColorTexture(unpack(member.online and W.DOT.online or W.DOT.offline))
		level, rank = member.level or "", member.rank or ""
		if member.online then
			seen = member.zone or L.ONLINE
		elseif member.lastOnline then
			seen = L.AGO_FMT:format(ns.Age(member.lastOnline))
		end
		if line.hasAlts and not line.alt then
			rank = rank ~= "" and rank .. ", " .. L.MAIN:lower() or L.MAIN
		end
		button = BUTTON_TEXT[Lines.Action(line)]
		for _, text in ipairs({ row.level, row.rank, row.seen }) do
			text:SetTextColor(shade, shade, shade)
		end
	elseif event then
		row.name:SetText(event.name)
		row.name:SetTextColor(Lines.ClassColor(event.class))
		row.dot:SetColorTexture(unpack(event.kind == "joined" and W.DOT.online or W.DOT.offline))
		rank, seen = event.kind == "joined" and L.JOINED or L.LEFT, line.ago
		button = line.welcome and L.WELCOME or nil
		for _, text in ipairs({ row.rank, row.seen }) do
			text:SetTextColor(1, 1, 1)
		end
	else
		row.name:SetText(line.text)
		row.name:SetTextColor(unpack(W.GREY))
	end
	row.level:SetText(level)
	row.rank:SetText(rank)
	row.seen:SetText(seen)
	row.button:SetShown(button ~= nil)
	row.button:SetText(button or "")
end

-- One box per message, saved as you type.
local function makeEditor(parent)
	local editor = CreateFrame("Frame", nil, parent)
	editor:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X, -8)
	editor:SetPoint("BOTTOMRIGHT")
	local help = W.makeText(editor, "GameFontHighlight", 0.8, 0.8, 0.8)
	help:SetPoint("TOPLEFT", editor, "TOPLEFT", 4, 0)
	help:SetPoint("RIGHT", editor, "RIGHT", -8, 0)
	help:SetWordWrap(true)
	help:SetText(L.WELCOME_HELP)
	editor.boxes = {}
	for i = 1, Welcome.SLOTS do
		local box, hint = W.makeBox(editor, L.MESSAGE_HINT_FMT:format(i))
		box:SetSize(RIGHT_W - 12, 26)
		box:SetPoint("TOPLEFT", editor, "TOPLEFT", 6, -44 - (i - 1) * 34)
		box:SetMaxLetters(200) -- leaves room for names in a chat message
		box:SetScript("OnTextChanged", function(self, userInput)
			local text = self:GetText() or ""
			hint:SetShown(text == "")
			if userInput then
				ns.Core:ModuleDB(NAME).messages[i] = text
				drawSide()
			end
		end)
		editor.boxes[i] = box
	end
	function editor.Load()
		for i, box in ipairs(editor.boxes) do
			box:SetText(ns.Core:ModuleDB(NAME).messages[i] or "")
		end
	end
	return editor
end

local COLUMNS = {
	members = { { L.NAME, NAME_X }, { L.LEVEL, LEVEL_X }, { L.RANK, RANK_X }, { L.SEEN, SEEN_X } },
	history = { { L.NAME, NAME_X }, { L.EVENT, RANK_X }, { L.WHEN, SEEN_X } },
}

function Page.build(parent)
	local state = { query = "", show = "members" }
	local typing = 0
	local render ---@type fun(resetScroll: boolean?)

	local side = W.makePanel(parent)
	side:SetPoint("TOPLEFT")
	side:SetPoint("BOTTOMLEFT")
	side:SetWidth(SIDE_W)
	local sideList = UI.List(side, {
		rowHeight = SIDE_ROWH,
		rows = 3,
		create = function(row)
			W.baseRow(row, function(line)
				state.show = line.key
				render(true)
			end)
			row.icon:Hide()
			for text, y in pairs({ [row.name] = 7, [row.info] = -8 }) do
				text:SetPoint("LEFT", row, "LEFT", W.ICON_X + 4, y)
				text:SetPoint("RIGHT", row, "RIGHT", -4, y)
				text:SetJustifyH("LEFT")
			end
		end,
		draw = function(row, line)
			row.line = line
			W.drawSelected(row, line.key == state.show)
			row.name:SetText(line.text)
			row.info:SetText(line.detail)
			row.info:SetTextColor(unpack(line.key == state.show and W.WHITE or W.GREY))
		end,
	})
	sideList.frame:SetPoint("TOPLEFT", side, "TOPLEFT", 4, -8)
	sideList.frame:SetWidth(SIDE_W - 8)

	local box, hint = W.makeBox(parent, L.SEARCH_MEMBERS)
	local inset = UI.Skinned() and 0 or 6 -- Blizzard's art starts 5 to the left
	box:SetSize(RIGHT_W - inset, 24)
	box:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X + inset, -8)

	local lists, headers = {}, {}
	for key, columns in pairs(COLUMNS) do
		local top = key == "members" and BAR_H or 8
		local header = CreateFrame("Frame", nil, parent)
		header:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X, -top)
		header:SetSize(RIGHT_W - UI.ScrollBarRoom(), HEADER_H)
		for _, column in ipairs(columns) do
			local label = W.makeText(header, "GameFontNormalSmall", 1, 0.82, 0)
			label:SetPoint("LEFT", header, "LEFT", column[2], 0)
			label:SetText(column[1])
		end
		local list = UI.List(parent, {
			rowHeight = ROWH,
			rows = math.floor((544 - top - HEADER_H) / ROWH),
			create = makeRow,
			draw = drawRow,
		})
		list.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X, -(top + HEADER_H))
		list.frame:SetWidth(RIGHT_W - UI.ScrollBarRoom())
		lists[key], headers[key] = list, header
	end

	local editor = makeEditor(parent)
	view = { side = sideList, members = lists.members, history = lists.history, editor = editor }

	local players, characters = 0, 0
	function drawSide()
		sideList:SetLines({
			{
				key = "members",
				text = L.MEMBERS,
				detail = L.PLAYERS_FMT:format(players) .. ", " .. L.MEMBERS_FMT:format(characters),
			},
			{ key = "history", text = L.HISTORY, detail = L.HISTORY_FMT:format(Log.KEEP_DAYS) },
			{ key = "messages", text = L.MESSAGES, detail = L.MESSAGES_FMT:format(#Welcome.Messages()) },
		})
	end

	function render(resetScroll)
		local lines
		lines, players, characters = Lines.Members(state.query)
		drawSide()
		for key, list in pairs(lists) do
			list.frame:SetShown(key == state.show)
			headers[key]:SetShown(key == state.show)
		end
		box:SetShown(state.show == "members")
		if state.show == "members" then
			lists.members:SetLines(lines, resetScroll)
		elseif state.show == "history" then
			lists.history:SetLines(Lines.History(), resetScroll)
		elseif not editor:IsShown() then
			editor.Load() -- only on the way in, so a refresh never disturbs what is being typed
		end
		editor:SetShown(state.show == "messages")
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

	function view.SetFilter(filter)
		if type(filter) ~= "table" then
			return
		end
		state.show = filter.show or state.show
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

	editor:Hide()
	render()
	return view
end
