local addonName, ns = ... -- luacheck: ignore 211
-- Professions directory page: professions on the left, recipes or members on the right, and the selected recipe's
-- crafters below. What the lists say comes from Lines; this file draws it and holds what is selected.
ns.Prof = ns.Prof or {}
local Page = {}
ns.Prof.Page = Page
local L, UI = ns.L, ns.UI
local Lines = ns.Prof.Lines

local TYPING_DELAY = 0.25
local DOT = { online = { 0.2, 0.9, 0.2 }, alt = { 0.95, 0.8, 0.2 }, offline = { 0.5, 0.5, 0.5 } }

-- The content area is 836 wide and 488 high with a skin, 464 without; a list's scroll bar needs SCROLLBAR beside it.
local ROWH, SCROLLBAR = 26, 26
local SIDE_W, RIGHT_X, RIGHT_W = 190, 200, 636
local BAR_H, HEADER_H, PANEL_Y = 40, 20, 328
local RECIPE_ROWS, MEMBER_ROWS, PANEL_ROWS = 10, 16, 4
local ICON_X, NAME_X, WHO_X = 6, 32, 430 -- inside a row

local view

local function makeText(parent, font, r, g, b)
	local fs = parent:CreateFontString(nil, "ARTWORK", font)
	UI.Skin("Font", fs)
	fs:SetTextColor(r, g, b)
	fs:SetJustifyH("LEFT")
	fs:SetWordWrap(false)
	return fs
end

-- UIPanelButtonTemplate redraws Blizzard's art on show, enable and press, so a skinned button does without it.
local function makeButton(parent, text, w, h, kind)
	local skinned = UI.Skinned()
	local button = CreateFrame("Button", nil, parent, not skinned and "UIPanelButtonTemplate" or nil)
	button:SetSize(w, h)
	if skinned then
		button:SetNormalFontObject("GameFontHighlightSmall") -- a plain button has no label until it has a font
	end
	button:SetText(text)
	UI.Skin(kind, button)
	return button
end

-- The skin fades any texture put on a panel itself: ours go on child frames.
local function makePanel(parent)
	local panel = CreateFrame("Frame", nil, parent, not UI.Skinned() and "InsetFrameTemplate" or nil)
	UI.Skin("Panel", panel)
	return panel
end

local function makeIcon(parent)
	local icon = parent:CreateTexture(nil, "ARTWORK")
	icon:SetSize(20, 20)
	icon:SetPoint("LEFT", parent, "LEFT", ICON_X, 0)
	UI.Skin("SquareIcon", icon)
	return icon
end

-- What every row has: the selection behind it, an icon and a name. onClick(line) runs on a left click.
local function baseRow(row, onClick)
	row.selected = row:CreateTexture(nil, "BACKGROUND")
	row.selected:SetAllPoints()
	row.icon = makeIcon(row)
	row.name = makeText(row, "GameFontHighlight", 1, 1, 1)
	row.info = makeText(row, "GameFontDisableSmall", 0.5, 0.5, 0.5)
	row.info:SetJustifyH("RIGHT")
	if onClick then
		row:EnableMouse(true)
		row:SetScript("OnMouseDown", function(self, button)
			if button == "LeftButton" then
				onClick(self.line)
			end
		end)
	end
end

local function drawSelected(row, on)
	row.selected:SetShown(on)
	if on then
		local r, g, b = UI.Accent()
		row.selected:SetColorTexture(r, g, b, 0.16)
	end
end

-- A row of the main list or the panel: a recipe, a person, a heading or a note.
local function lineRow(row, onClick)
	baseRow(row, onClick)
	row.dot = row:CreateTexture(nil, "ARTWORK")
	row.dot:SetSize(8, 8)
	row.who = makeText(row, "GameFontHighlight", 1, 1, 1)
	row.who:SetPoint("LEFT", row, "LEFT", WHO_X, 0)
	row.who:SetPoint("RIGHT", row, "RIGHT", 0, 0)
	row.button = makeButton(row, L.WHISPER, 72, ROWH - 4, "Button")
	row.button:SetPoint("RIGHT", row, "RIGHT", 0, 0)
	row.button:SetScript("OnClick", function()
		Lines.Whisper(row.line)
	end)
	row.info:SetPoint("LEFT", row, "LEFT", 220, 0)
	row.info:SetPoint("RIGHT", row.button, "LEFT", -6, 0)
end

local function drawLine(row, line, recipeID)
	row.line = line
	local kind = line.kind
	local recipe, person = kind == "recipe", kind == "crafter" or kind == "member"
	drawSelected(row, recipe and line.entry.recipeID == recipeID)
	row.icon:SetShown(recipe)
	row.info:SetShown(person)
	row.button:SetShown(person and Lines.WhisperTarget(line) ~= nil)
	local dotX, status = ICON_X, line.status
	local nameX, nameRight = ICON_X, WHO_X + 170
	local who
	if recipe then
		row.icon:SetTexture(line.icon)
		nameX, nameRight = NAME_X, WHO_X - 24
		local crafters = Lines.CraftersOf(line)
		local first = crafters[1]
		if first then
			who = Lines.Name(first.guid)
			who = #crafters > 1 and L.CRAFTER_MORE_FMT:format(who, #crafters - 1) or who
			dotX, status = WHO_X - 14, first.status
		end
	elseif person then
		nameX, nameRight = ICON_X + 14, 214
		row.info:SetText(Lines.Info(line))
	end
	row.who:SetShown(who ~= nil)
	row.who:SetText(who or "")
	row.dot:SetShown(status ~= nil)
	if status then
		row.dot:SetPoint("LEFT", row, "LEFT", dotX, 0)
		row.dot:SetColorTexture(unpack(DOT[status]))
	end
	row.name:SetPoint("LEFT", row, "LEFT", nameX, 0)
	row.name:SetPoint("RIGHT", row, "LEFT", nameRight, 0)
	row.name:SetText(person and Lines.Name(line.guid) or line.text)
	if kind == "prof" then
		row.name:SetTextColor(1, 0.82, 0)
	elseif recipe or person then
		row.name:SetTextColor(1, 1, 1)
	else
		row.name:SetTextColor(0.5, 0.5, 0.5)
	end
end

local function makeBox(parent)
	local skinned = UI.Skinned()
	local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
	box:SetSize(430, 24)
	box:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X + (skinned and 0 or 6), -8) -- Blizzard's art starts 5 to the left
	box:SetAutoFocus(false)
	box:SetMaxLetters(255) -- a full item link is longer than 60
	box:SetScript("OnEscapePressed", box.ClearFocus)
	box:SetScript("OnEnterPressed", box.ClearFocus)
	UI.Skin("EditBox", box)
	if skinned then
		box:SetTextInsets(8, 8, 0, 0)
	end
	local hint = makeText(box, "GameFontDisable", 0.5, 0.5, 0.5)
	hint:SetText(L.SEARCH_HINT)
	hint:SetPoint("LEFT", box, "LEFT", skinned and 8 or 2, 0)
	return box, hint
end

function Page.Refresh()
	if view then
		view.Refresh()
	end
end

-- A shift-click on an item while the search box has focus searches for that item.
function Page.OnInsertLink(text)
	if not view or issecretvalue(text) or type(text) ~= "string" or not text:find("|Hitem:", 1, true) then
		return
	end
	if view.Box():HasFocus() then
		view.SetFilter({ query = text })
	end
end

local hooked -- once per session: a rebuilt page is reached through view

function Page.build(parent)
	-- Also skillLine (nil: all professions), recipeID, and wanted: a skillLine asked for before anyone is known to have it.
	local state = { view = "recipes", query = "" }
	local professions, main, panel, render
	local typing = 0

	local box, hint = makeBox(parent)
	local switch = {}
	for i, key in ipairs({ "recipes", "crafters" }) do
		local button = makeButton(parent, key == "recipes" and L.RECIPES or L.CRAFTERS, 90, 24, "Tab")
		button:SetPoint("TOPRIGHT", parent, "TOPLEFT", RIGHT_X + RIGHT_W - (2 - i) * 94, -8)
		button:SetScript("OnClick", function()
			state.view = key
			render(true)
		end)
		switch[key] = button
	end

	local side = makePanel(parent)
	side:SetPoint("TOPLEFT")
	side:SetPoint("BOTTOMLEFT")
	side:SetWidth(SIDE_W)
	local sideW = SIDE_W - 4 - SCROLLBAR
	professions = UI.List(side, {
		rowHeight = ROWH,
		rows = UI.Skinned() and 18 or 17,
		create = function(row)
			baseRow(row, function(line)
				state.skillLine, state.wanted, state.recipeID = line.skillLine, nil, nil
				render(true)
			end)
			row.info:SetPoint("RIGHT", row, "RIGHT", -4, 0)
			row.name:SetPoint("RIGHT", row.info, "LEFT", -4, 0)
		end,
		draw = function(row, line)
			row.line = line
			drawSelected(row, line.skillLine == state.skillLine)
			row.icon:SetShown(line.icon ~= nil)
			row.icon:SetTexture(line.icon)
			row.name:SetPoint("LEFT", row, "LEFT", line.icon and NAME_X or ICON_X, 0)
			row.name:SetText(line.text)
			row.info:SetText(line.count or "")
		end,
	})
	professions.frame:SetPoint("TOPLEFT", side, "TOPLEFT", 4, -10)
	professions.frame:SetWidth(sideW)

	local header = CreateFrame("Frame", nil, parent)
	header:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X, -BAR_H)
	header:SetSize(RIGHT_W - SCROLLBAR, HEADER_H)
	for _, column in ipairs({ { L.RECIPES, ICON_X }, { L.CRAFTERS, WHO_X } }) do
		local label = makeText(header, "GameFontNormalSmall", 1, 0.82, 0)
		label:SetPoint("LEFT", header, "LEFT", column[2], 0)
		label:SetText(column[1])
	end

	local panelFrame = makePanel(parent)
	panelFrame:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X, -PANEL_Y)
	panelFrame:SetPoint("BOTTOMRIGHT")
	local heading = CreateFrame("Frame", nil, panelFrame)
	heading:SetPoint("TOPLEFT", panelFrame, "TOPLEFT", 4, -2)
	heading:SetSize(RIGHT_W - 4 - SCROLLBAR, ROWH)
	heading.icon = makeIcon(heading)
	heading.name = makeText(heading, "GameFontNormal", 1, 1, 1)
	heading.name:SetPoint("LEFT", heading, "LEFT", NAME_X, 0)
	heading.name:SetPoint("RIGHT")
	panel = UI.List(panelFrame, { rowHeight = ROWH, rows = PANEL_ROWS, create = lineRow, draw = drawLine })
	panel.heading = heading
	panel.frame:SetPoint("TOPLEFT", heading, "BOTTOMLEFT")
	panel.frame:SetWidth(RIGHT_W - 4 - SCROLLBAR)

	-- line is the selected recipe's, nil when there is none.
	local function showPanel(line, resetScroll)
		heading:SetShown(line ~= nil)
		if line then
			heading.icon:SetTexture(line.icon)
			heading.name:SetText(line.text)
		end
		panel:SetLines(line and Lines.Panel(line) or {}, resetScroll)
	end

	main = UI.List(parent, {
		rowHeight = ROWH,
		rows = RECIPE_ROWS,
		create = function(row)
			lineRow(row, function(line)
				if line.kind == "recipe" then
					state.recipeID = line.entry.recipeID
					main:Redraw()
					showPanel(line, true)
				end
			end)
		end,
		draw = function(row, line)
			drawLine(row, line, state.recipeID)
		end,
	})
	main.frame:SetWidth(RIGHT_W - SCROLLBAR)

	-- Keeps the selected recipe if it is listed, else takes the first; returns its line and index, nil when none are.
	local function selectRecipe(lines)
		local selected, at = lines[1], 1
		if selected.kind ~= "recipe" then
			state.recipeID = nil
			return nil
		end
		for i, line in ipairs(lines) do
			if line.entry.recipeID == state.recipeID then
				selected, at = line, i
			end
		end
		state.recipeID = selected.entry.recipeID
		return selected, at
	end

	-- resetScroll goes back to the top, or to the selected recipe; without it (a refresh) the lists stay where they are.
	function render(resetScroll)
		local list, known = Lines.Professions(), false
		for _, line in ipairs(list) do
			if state.wanted and line.skillLine == state.wanted then
				state.skillLine, state.wanted, state.recipeID = state.wanted, nil, nil
				resetScroll = true
			end
			known = known or line.skillLine == state.skillLine
		end
		if not known then
			state.skillLine = nil
		end
		professions:SetLines(list)

		local recipes, selectedAt = state.view == "recipes", nil
		for key, button in pairs(switch) do
			button:SetEnabled(key ~= state.view)
			UI.Skin("SetTabSelection", button, key == state.view)
		end
		header:SetShown(recipes)
		panelFrame:SetShown(recipes)
		main.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X, -(BAR_H + (recipes and HEADER_H or 0)))
		if recipes then
			local lines = Lines.Recipes(state.query, state.skillLine)
			local before = state.recipeID
			local selected
			selected, selectedAt = selectRecipe(lines) -- first: drawing the rows marks it
			main:SetLines(lines, resetScroll)
			showPanel(selected, resetScroll or state.recipeID ~= before)
		else
			main:SetLines(Lines.Members(state.skillLine), resetScroll)
		end
		main:SetRows(recipes and RECIPE_ROWS or MEMBER_ROWS)
		if resetScroll and selectedAt then
			main:ShowLine(selectedAt)
		end
	end

	box:SetScript("OnTextChanged", function(self, userInput)
		local text = self:GetText() or ""
		hint:SetShown(text == "")
		if not userInput then
			return
		end
		state.view, state.query, state.wanted, state.recipeID = "recipes", text, nil, nil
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

	view = { professions = professions, main = main, panel = panel }

	function view.SetFilter(filter)
		if type(filter) == "string" then
			filter = { query = filter }
		elseif type(filter) ~= "table" then
			return
		end
		if type(filter.skillLine) == "number" then
			state.skillLine, state.wanted, state.query = nil, filter.skillLine, "" -- render selects it once it is known
		elseif type(filter.query) == "string" then
			state.skillLine, state.wanted, state.query = nil, nil, filter.query
		else
			return
		end
		state.view, state.recipeID = "recipes", nil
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

	-- A frame later, so the key that opened the window is not typed into the box [speculation].
	function view.Focus()
		C_Timer.After(0, function()
			if box:IsVisible() and not InCombatLockdown() then
				box:SetFocus()
			end
		end)
	end

	function view.Box()
		return box
	end

	function view.State()
		return { view = state.view, query = state.query, skillLine = state.skillLine, recipeID = state.recipeID }
	end

	render()
	if not hooked and ChatFrameUtil and ChatFrameUtil.InsertLink then
		hooked = true
		hooksecurefunc(ChatFrameUtil, "InsertLink", Page.OnInsertLink)
	end
	return view
end

Page.title = L.PROFESSIONS
