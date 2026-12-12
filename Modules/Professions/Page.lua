local addonName, ns = ... -- luacheck: ignore 211
-- Professions directory page: search for what a guildmate can craft, whisper them, or browse by profession.
-- Rows are virtualized: a fixed pool of row frames is redrawn from a flat list of lines as the list scrolls.
ns.Prof = ns.Prof or {}
local Page = {}
ns.Prof.Page = Page
local L = ns.L
local Index = ns.Prof.Index

local ROWH, NROWS = 22, 18
local MAX_RESULTS, MIN_QUERY, MAY_NAMES = Index.MAX_RESULTS, 2, 3
local TYPING_DELAY = 0.25
local UNKNOWN_ICON = 134400
local DOT = { online = { 0.2, 0.9, 0.2 }, alt = { 0.95, 0.8, 0.2 }, offline = { 0.5, 0.5, 0.5 } }

local state = { tab = "search", query = "", skillLine = nil }
local view, box, hint, scroll, spacer, tabButtons
local rows, lines = {}, {}
local typing = 0

local function usable(v)
	return v ~= nil and not issecretvalue(v)
end

local function rosterName(guid)
	local m = ns.Roster.Get(guid)
	return m and usable(m.name) and m.name or nil
end

local function memberName(guid)
	return rosterName(guid) or L.UNKNOWN_MEMBER
end

local function profName(line)
	local name = C_TradeSkillUI.GetTradeSkillDisplayName(line)
	return usable(name) and name ~= "" and name or L.PROFESSION_FMT:format(line)
end

local function age(seconds)
	if type(seconds) ~= "number" then
		return "?"
	elseif seconds < 3600 then
		return L.AGE_UNDER_HOUR
	elseif seconds < 172800 then
		return L.AGE_HOURS_FMT:format(math.floor(seconds / 3600))
	end
	return L.AGE_DAYS_FMT:format(math.floor(seconds / 86400))
end

local function statusOf(guid)
	local m = ns.Roster.Get(guid)
	if m and m.online then
		return "online"
	end
	local via = ns.Alts.OnlineAs(guid)
	if via then
		return "alt", via
	end
	return "offline"
end

-- The character to whisper right now: the crafter, or the online character of the same player; never ourselves.
local function whisperTarget(line)
	local guid = line.status == "alt" and line.via or line.guid
	return guid ~= UnitGUID("player") and rosterName(guid) or nil
end

-- Item link for item results, spell link for item-less recipes; nil when the client has none (yet).
local function linkFor(result)
	local link
	if not result then
		return nil
	elseif result.kind == "item" then
		link = select(2, C_Item.GetItemInfo(result.id))
	else
		link = C_Spell.GetSpellLink(result.recipeID)
	end
	return type(link) == "string" and not issecretvalue(link) and link or nil
end

local function whisper(line)
	local name = whisperTarget(line)
	if not (name and ChatFrameUtil and ChatFrameUtil.SendTell) then
		return
	end
	ChatFrameUtil.SendTell(name)
	local link = linkFor(line.result)
	if link and ChatFrameUtil.InsertLink then
		ChatFrameUtil.InsertLink(link)
	end
end

local function resultIcon(result)
	local icon
	if result.kind == "item" then
		icon = C_Item.GetItemIconByID(result.id)
	else
		icon = C_Spell.GetSpellTexture(result.recipeID)
	end
	return usable(icon) and icon or UNKNOWN_ICON
end

local function mayCraftText(guids)
	local names = {}
	for i = 1, math.min(#guids, MAY_NAMES) do
		names[i] = memberName(guids[i])
	end
	local text = table.concat(names, ", ")
	if #guids > MAY_NAMES then
		text = L.MAY_CRAFT_MORE_FMT:format(text, #guids - MAY_NAMES)
	end
	return L.MAY_CRAFT_FMT:format(text)
end

local function searchLines(out)
	local q = state.query
	if not (q:find("|Hitem:", 1, true) or #q >= MIN_QUERY) then
		out[1] = { kind = "note", text = L.TYPE_MORE }
		return
	end
	local results, total = Index.Search(q)
	if #results == 0 then
		out[1] = { kind = "note", text = L.NO_RESULTS }
		return
	end
	for _, r in ipairs(results) do
		out[#out + 1] = { kind = "result", text = r.name, icon = resultIcon(r), result = r }
		for _, c in ipairs(r.crafters) do
			out[#out + 1] = {
				kind = "crafter",
				guid = c.guid,
				status = c.status,
				via = c.via,
				lastOnline = c.lastOnline,
				ts = c.ts,
				result = r,
			}
		end
		if #r.mayCraft > 0 then
			out[#out + 1] = { kind = "may", text = mayCraftText(r.mayCraft) }
		end
	end
	if total > MAX_RESULTS then
		out[#out + 1] = { kind = "note", text = L.REFINE_FMT:format(MAX_RESULTS) }
	end
end

local function browseLines(out)
	local byProf, ids = Index.ByProfession(), {}
	for line in pairs(byProf) do
		if not state.skillLine or line == state.skillLine then
			ids[#ids + 1] = { line, profName(line) }
		end
	end
	table.sort(ids, function(a, b)
		return a[2] < b[2]
	end)
	for _, p in ipairs(ids) do
		out[#out + 1] = { kind = "prof", text = p[2], skillLine = p[1] }
		local list = {}
		for i, m in ipairs(byProf[p[1]]) do
			list[i] = { name = memberName(m.guid), m = m }
		end
		table.sort(list, function(a, b)
			local x, y = a.m.rank or -1, b.m.rank or -1
			if x ~= y then
				return x > y
			end
			return a.name < b.name
		end)
		for _, e in ipairs(list) do
			local status, via = statusOf(e.m.guid)
			out[#out + 1] = {
				kind = "member",
				guid = e.m.guid,
				status = status,
				via = via,
				rank = e.m.rank,
				recipes = e.m.recipes,
			}
		end
	end
	if #out == 0 then
		out[1] = { kind = "note", text = L.NO_RESULTS }
	end
end

local function infoText(line)
	if line.kind == "member" then
		local parts = {}
		if line.rank then
			parts[#parts + 1] = L.RANK_FMT:format(line.rank)
		end
		if line.recipes then
			parts[#parts + 1] = L.RECIPES_FMT:format(line.recipes)
		end
		if line.status == "alt" then
			parts[#parts + 1] = L.ONLINE_AS_FMT:format(memberName(line.via))
		end
		return table.concat(parts, " - ")
	end
	local parts = {}
	if line.status == "alt" then
		parts[1] = L.ONLINE_AS_FMT:format(memberName(line.via))
	elseif line.status == "offline" then
		parts[1] = L.LAST_ONLINE_FMT:format(age(line.lastOnline))
	end
	if type(line.ts) == "number" then
		parts[#parts + 1] = L.UPDATED_FMT:format(age(GetServerTime() - line.ts))
	end
	return table.concat(parts, " - ")
end

local function setRow(row, line)
	row.line, row.button.line = line, line
	if not line then
		row:Hide()
		return
	end
	row:Show()
	local kind = line.kind
	local person = kind == "crafter" or kind == "member"
	local indent = (person or kind == "may") and 20 or 0
	row.icon:ClearAllPoints()
	row.dot:ClearAllPoints()
	row.name:ClearAllPoints()
	row.icon:SetShown(kind == "result")
	row.dot:SetShown(person)
	row.icon:SetPoint("LEFT", row, "LEFT", 0, 0)
	row.dot:SetPoint("LEFT", row, "LEFT", indent, 0)
	row.name:SetPoint("LEFT", row, "LEFT", person and indent + 14 or (kind == "result" and 24 or indent), 0)
	row.name:SetPoint("RIGHT", row.info, "LEFT", -4, 0)
	if kind == "result" then
		row.icon:SetTexture(line.icon)
	elseif person then
		row.dot:SetColorTexture(unpack(DOT[line.status]))
	end
	if person then
		row.name:SetText(memberName(line.guid))
		row.name:SetTextColor(1, 1, 1)
		row.info:SetText(infoText(line))
	else
		row.name:SetText(line.text)
		row.info:SetText("")
		if kind == "may" or kind == "note" then
			row.name:SetTextColor(0.5, 0.5, 0.5)
		elseif kind == "prof" then
			row.name:SetTextColor(1, 0.82, 0)
		else
			row.name:SetTextColor(1, 1, 1)
		end
	end
	row.button:SetShown(person and line.status ~= "offline" and whisperTarget(line) ~= nil)
end

local function draw(offset)
	local first = math.floor((offset or scroll:GetVerticalScroll() or 0) / ROWH)
	for i = 1, NROWS do
		setRow(rows[i], lines[first + i])
	end
end

local function render(resetScroll)
	if not view then
		return
	end
	if resetScroll then
		scroll:SetVerticalScroll(0)
	end
	local out = {}
	if state.tab == "search" then
		searchLines(out)
	else
		browseLines(out)
	end
	lines = out
	spacer:SetHeight(math.max(#out * ROWH, 1))
	draw()
	for key, button in pairs(tabButtons) do
		button:SetEnabled(key ~= state.tab)
	end
end

local function makeRow(parent, i)
	local row = CreateFrame("Frame", nil, parent)
	row:SetHeight(ROWH)
	row:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, -(i - 1) * ROWH)
	row:SetPoint("RIGHT", scroll, "RIGHT", 0, 0)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(ROWH - 4, ROWH - 4)
	row.dot = row:CreateTexture(nil, "ARTWORK")
	row.dot:SetSize(8, 8)
	row.name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.button = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
	row.button:SetSize(72, ROWH - 2)
	row.button:SetText(L.WHISPER)
	row.button:SetPoint("RIGHT", row, "RIGHT", 0, 0)
	row.button:SetScript("OnClick", function(self)
		if self.line then
			whisper(self.line)
		end
	end)
	row.info = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	row.info:SetWidth(320)
	row.info:SetJustifyH("RIGHT")
	row.info:SetPoint("RIGHT", row.button, "LEFT", -6, 0)
	return row
end

local function setQuery(text)
	state.query = text
	if box and box:GetText() ~= text then
		box:SetText(text)
	end
	if hint then
		hint:SetShown(text == "")
	end
end

local function makeBox(parent)
	local edit = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
	edit:SetAutoFocus(false)
	edit:SetSize(240, 20)
	edit:SetMaxLetters(60)
	edit:SetScript("OnEscapePressed", edit.ClearFocus)
	edit:SetScript("OnEnterPressed", edit.ClearFocus)
	edit:SetScript("OnTextChanged", function(self, userInput)
		local text = self:GetText() or ""
		if hint then
			hint:SetShown(text == "")
		end
		if not userInput then
			return
		end
		state.query, state.tab = text, "search"
		typing = typing + 1
		local mine = typing
		C_Timer.After(TYPING_DELAY, function()
			if mine == typing then
				render(true)
			end
		end)
	end)
	hint = edit:CreateFontString(nil, "ARTWORK", "GameFontDisable")
	hint:SetText(L.SEARCH_HINT)
	hint:SetPoint("LEFT", edit, "LEFT", 2, 0)
	box = edit
	return edit
end

-- EllesmereUI host: the search box lives in the page header.
function Page.header(frame, _, _)
	local edit = box or makeBox(frame)
	edit:SetParent(frame)
	edit:ClearAllPoints()
	edit:SetPoint("LEFT", frame, "LEFT", 16, 0)
	edit:SetText(state.query)
	hint:SetShown(state.query == "")
	return 36
end

local function setFilter(filter)
	if type(filter) == "string" then
		filter = { query = filter }
	elseif type(filter) ~= "table" then
		return
	end
	if type(filter.skillLine) == "number" then
		state.tab, state.skillLine = "browse", filter.skillLine
	elseif type(filter.query) == "string" then
		state.tab, state.skillLine = "search", nil
		setQuery(filter.query)
	end
	render(true)
end

function Page.Refresh()
	if view then
		view.Refresh()
	end
end

function Page.build(parent, host)
	local tabKeys = { "search", "browse" }
	tabButtons = {}
	local previous
	for _, key in ipairs(tabKeys) do
		local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
		button:SetSize(90, 22)
		button:SetText(key == "search" and L.SEARCH or L.BROWSE)
		button:SetPoint("TOPLEFT", previous or parent, previous and "TOPRIGHT" or "TOPLEFT", previous and 4 or 0, 0)
		button:SetScript("OnClick", function()
			state.tab, state.skillLine = key, nil
			render(true)
		end)
		tabButtons[key], previous = button, button
	end
	if not (host and host.kind == "eui") then
		local edit = box or makeBox(parent)
		edit:SetParent(parent)
		edit:ClearAllPoints()
		edit:SetPoint("LEFT", previous, "RIGHT", 24, 0)
		edit:SetText(state.query)
		hint:SetShown(state.query == "")
	end
	scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -28)
	scroll:SetPoint("RIGHT", parent, "RIGHT", -26, 0)
	scroll:SetHeight(NROWS * ROWH)
	spacer = CreateFrame("Frame", nil, scroll)
	spacer:SetSize(10, 1)
	scroll:SetScrollChild(spacer)
	scroll:HookScript("OnVerticalScroll", function(_, offset)
		draw(offset)
	end)
	for i = 1, NROWS do
		rows[i] = makeRow(parent, i)
	end
	parent:HookScript("OnShow", function()
		render()
	end)
	view = {
		height = 28 + NROWS * ROWH + 8,
		SetFilter = setFilter,
		rows = rows,
		Lines = function()
			return lines
		end,
	}
	function view.Refresh()
		if parent:IsVisible() then
			render()
		end
	end
	render()
	return view
end

Page.title = L.PROFESSIONS
