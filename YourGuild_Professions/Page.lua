local addonName, ns = ... -- luacheck: ignore 211
-- Professions directory page: professions on the left, recipes or members on the right, and the selected recipe's
-- crafters below. What the lists say comes from Lines; this file draws it and holds what is selected.
ns.Prof = ns.Prof or {}
local Page = {}
ns.Prof.Page = Page
local L, UI = ns.L, ns.UI
local Index, Lines = ns.Prof.Index, ns.Prof.Lines

local TYPING_DELAY = 0.25
local W = UI.Widgets
local WHITE, GREY, DOT = W.WHITE, W.GREY, W.DOT
local makeText, makeButton, makePanel, makeIcon = W.makeText, W.makeButton, W.makePanel, W.makeIcon
local baseRow, drawSelected = W.baseRow, W.drawSelected

-- The content area is 836 wide and 568 high with a skin, 544 without.
local ROWH, PROF_ROWH = 36, 32
local SIDE_W, RIGHT_X, RIGHT_W = 190, 200, 636
local BAR_H, HEADER_H, PANEL_Y = 40, 20, 354
local PROF_ROWS, RECIPE_ROWS, PANEL_ROWS = 16, 8, { 3, 4 } -- All, 3 headings, 12 professions; the panel without and with a skin
local CRAFTER_ROWS, PIN_H = { 18, 19 }, 22 -- the Guild crafters page without and with a skin; its entry at the side's foot
local ICON_X, NAME_X, WHO_X, BUTTON_W, BUTTON_H = W.ICON_X, 32, 332, 72, 22 -- inside a row
local PERSON_H, REAGENT_H, TITLE_H, LISTS_Y = 34, 28, 46, 66 -- the panel: crafters left, reagents right
local CRAFTERS_W, REAGENTS_X = 330, 384

local view

-- The game's own tooltip for a recipe's item, or for the spell when it makes none.
local function showTip(owner, entry)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	if entry.kind == "item" then
		GameTooltip:SetItemByID(entry.id)
	else
		GameTooltip:SetSpellByID(entry.recipeID)
	end
	if entry.hint then
		GameTooltip:AddLine(entry.hint, 0.5, 0.5, 0.5)
	end
	GameTooltip:Show()
end

-- entryOf(frame) is what the frame shows now, nil for nothing.
local function tipOnHover(frame, entryOf)
	frame.hasTip = true
	frame:EnableMouse(true)
	-- Shift, Ctrl or Alt: the game's own item click (link in chat, dressing room), which other addons add to as well.
	frame:HookScript("OnMouseDown", function(self, button)
		local entry = button == "LeftButton" and IsModifiedClick() and entryOf(self)
		if entry then
			---@diagnostic disable-next-line: undefined-global
			HandleModifiedItemClick(Lines.Link(entry))
		end
	end)
	frame:SetScript("OnEnter", function(self)
		local entry = entryOf(self)
		if entry then
			showTip(self, entry)
		end
	end)
	frame:SetScript("OnLeave", function()
		GameTooltip:Hide()
	end)
end

-- A row drawn anew under the mouse (scrolling) shows its new line's tooltip.
local function refreshTip(frame, entry)
	if GameTooltip:IsOwned(frame) then
		if entry then
			showTip(frame, entry)
		else
			GameTooltip:Hide()
		end
	end
end

-- A row of the main list: a recipe, a heading or a note.
local function lineRow(row, onClick)
	baseRow(row, onClick)
	tipOnHover(row, function(self)
		return self.line.kind == "recipe" and self.line.entry or nil
	end)
	row.band = row:CreateTexture(nil, "BACKGROUND") -- behind a group's heading
	row.band:SetAllPoints()
	row.band:SetColorTexture(1, 1, 1, 0.05)
	row.toggle = row:CreateTexture(nil, "ARTWORK")
	row.toggle:SetSize(14, 14)
	row.toggle:SetPoint("LEFT", row, "LEFT", ICON_X + 3, 0)
	row.dot = row:CreateTexture(nil, "ARTWORK")
	row.dot:SetSize(8, 8)
	row.dot:SetPoint("LEFT", row, "LEFT", WHO_X - 14, 7)
	row.who = makeText(row, "GameFontHighlight", 1, 1, 1)
	row.status = makeText(row, "GameFontDisableSmall", 0.5, 0.5, 0.5)
	row.status:SetPoint("LEFT", row, "LEFT", WHO_X, -8)
	row.status:SetPoint("RIGHT", row, "RIGHT", -BUTTON_W - 12, -8)
	row.button = makeButton(row, L.WHISPER, BUTTON_W, BUTTON_H, "Button")
	row.button:SetPoint("RIGHT", row, "RIGHT", -6, 0)
	row.button:SetScript("OnClick", function()
		local line = row.line
		local best = Lines.Best(line)
		if best.action == "whisper" then
			local c = best.crafter
			Lines.Whisper({ guid = c.guid, status = c.status, via = c.via, entry = line.entry })
		elseif best.action == "ask" then
			Lines.AskGuild(line)
		end
	end)
	row.info:SetPoint("RIGHT", row, "RIGHT", -8, 0)
	row.info:SetTextColor(0.7, 0.7, 0.7)
end

local function drawLine(row, line, recipeID)
	row.line = line
	local kind = line.kind
	local recipe, group = kind == "recipe", kind == "group"
	refreshTip(row, recipe and line.entry or nil)
	row.band:SetShown(group)
	row.toggle:SetShown(group and line.canClose)
	local selected = recipe and line.entry.recipeID == recipeID
	drawSelected(row, selected)
	row.hover:SetShown(recipe or (group and line.canClose))
	row.icon:SetShown(recipe)
	row.info:SetShown(group)
	local nameX, nameRight = ICON_X, WHO_X + 170
	local best = recipe and Lines.Best(line) or {}
	local known = not recipe or best.status ~= nil
	if recipe then
		row.icon:SetTexture(Lines.Icon(line))
		nameX, nameRight = NAME_X, WHO_X - 24
		row.icon:SetAlpha(known and 1 or 0.5)
		row.who:SetTextColor(unpack((known or selected) and WHITE or GREY))
		local shade = selected and 0.75 or 0.5
		row.status:SetTextColor(shade, shade, shade)
		row.button:SetText(best.action == "whisper" and L.WHISPER or L.ASK_GUILD)
	elseif group then
		-- A material's name can be longer than a profession's.
		nameX, nameRight = line.canClose and NAME_X or ICON_X, line.material and WHO_X - 6 or 214
		row.info:SetPoint("LEFT", row, "LEFT", nameRight + 6, 0)
		row.info:SetText(line.detail)
		row.toggle:SetTexture("Interface\\Buttons\\UI-" .. (line.open and "Minus" or "Plus") .. "Button-Up")
	end
	row.button:SetShown(best.action ~= nil)
	local whoY = best.info and 7 or 0 -- in the middle with nothing under it
	row.who:SetPoint("LEFT", row, "LEFT", WHO_X, whoY)
	row.who:SetPoint("RIGHT", row, "RIGHT", -BUTTON_W - 12, whoY)
	row.who:SetShown(recipe)
	row.who:SetText(best.who or "")
	row.status:SetText(best.info or "")
	row.dot:SetShown(best.status ~= nil)
	if best.status then
		row.dot:SetPoint("LEFT", row, "LEFT", WHO_X - 14, whoY)
		row.dot:SetColorTexture(unpack(DOT[best.status]))
	end
	row.name:SetPoint("LEFT", row, "LEFT", nameX, 0)
	row.name:SetPoint("RIGHT", row, "LEFT", nameRight, 0)
	row.name:SetText(line.text)
	if group then
		row.name:SetTextColor(1, 0.82, 0)
	else
		row.name:SetTextColor(unpack(recipe and (known or selected) and WHITE or GREY))
	end
end

local function showPersonTip(row)
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	for i, text in ipairs(Lines.CrafterTip(row.line)) do
		if i == 1 then
			---@diagnostic disable-next-line: missing-parameter
			GameTooltip:SetText(text)
		else
			GameTooltip:AddLine(text, 1, 1, 1)
		end
	end
	GameTooltip:Show()
end

-- A row of the panel's left side: someone who can make the recipe, or a note. Two lines, like the professions.
local function personRow(row)
	baseRow(row)
	row:HookScript("OnMouseDown", function(self, button)
		if (button == "LeftButton" or button == "RightButton") and self.line.kind == "crafter" then
			UI.MemberMenu(Lines.Reach(self.line), self)
		end
	end)
	row:HookScript("OnEnter", function(self)
		if self.line.kind == "crafter" then
			showPersonTip(self)
		end
	end)
	row:HookScript("OnLeave", function()
		GameTooltip:Hide()
	end)
	W.makeTabard(row)
	row.dot = row:CreateTexture(nil, "ARTWORK")
	row.dot:SetSize(8, 8)
	row.dot:SetPoint("LEFT", row, "LEFT", ICON_X, 7)
	row.button = makeButton(row, L.WHISPER, BUTTON_W, BUTTON_H, "Button")
	row.button:SetPoint("RIGHT")
	row.button:SetScript("OnClick", function()
		Lines.Whisper(row.line)
	end)
	row.you = makeText(row, "GameFontDisable", 0.5, 0.5, 0.5)
	row.you:SetPoint("RIGHT", row, "RIGHT", -8, 0)
	row.you:SetText(L.YOU)
	row.info:SetJustifyH("LEFT")
	row.cooldown = makeText(row, "GameFontHighlightSmall", 1, 1, 1)
	row.cooldown:SetPoint("RIGHT", row, "RIGHT", -82, 7)
	row.may = makeText(row, "GameFontDisableSmall", 0.6, 0.6, 0.6)
	row.may:SetPoint("LEFT", row, "LEFT", ICON_X, 0)
	row.may:SetPoint("RIGHT")
	row.may:SetWordWrap(true)
	row.icon:Hide()
	drawSelected(row, false)
end

local function drawPerson(row, line)
	row.line = line
	local crafter, may = line.kind == "crafter", line.kind == "may"
	if GameTooltip:IsOwned(row) then -- drawn anew under the mouse
		if crafter then
			showPersonTip(row)
		else
			GameTooltip:Hide()
		end
	end
	local me, whisper = crafter and Lines.IsMe(line), crafter and Lines.WhisperTarget(line) ~= nil
	row.hover:SetShown(crafter)
	row.dot:SetShown(crafter)
	if crafter then
		row.dot:SetColorTexture(unpack(DOT[line.status]))
	end
	row.button:SetShown(whisper)
	row.you:SetShown(me and not whisper)
	local x, right = crafter and ICON_X + 14 or ICON_X, (whisper or me) and -78 or 0
	for text, y in pairs({ [row.name] = 7, [row.info] = -8 }) do
		text:SetPoint("LEFT", row, "LEFT", x, y)
		text:SetPoint("RIGHT", row, "RIGHT", right, y)
		text:SetShown(not may)
	end
	row.name:SetText(crafter and Lines.CrafterName(line) or line.text)
	local tabard = crafter and ns.Crafters.Is(line.guid, line.entry.skillLine)
	local schools = { crafter and ns.Crafters.Learned(line.guid, line.entry.skillLine) or nil }
	local cooldown, r, g, b = Lines.Cooldown(line)
	row.cooldown:SetText(cooldown or "")
	if cooldown then
		row.cooldown:SetTextColor(r, g, b)
		row.name:SetPoint("RIGHT", row.cooldown, "LEFT", -W.marksWidth(schools, tabard) - 6, 0)
	end
	W.showTabard(row, tabard, cooldown and row.name:GetWidth(), schools)
	row.info:SetText(crafter and Lines.Info(line) or line.detail or "")
	row.may:SetShown(may)
	row.may:SetText(may and line.text or "")
end

local function reagentTip(r)
	return { kind = "item", id = r.id, hint = r.recipe and L.REAGENT_CLICK or nil }
end

-- A row of the panel's right side.
local function reagentRow(row, onClick)
	baseRow(row, onClick)
	row.icon:SetSize(22, 22)
	row.info:SetFontObject("GameFontHighlight")
	row.info:SetPoint("RIGHT", row, "RIGHT", -6, 0)
	row.name:SetPoint("LEFT", row, "LEFT", NAME_X + 2, 0)
	row.name:SetPoint("RIGHT", row.info, "LEFT", -8, 0)
	drawSelected(row, false)
	tipOnHover(row, function(self)
		return reagentTip(self.line)
	end)
end

local function drawReagent(row, r)
	row.line = r
	local name, count, enough = Lines.Reagent(r)
	row.icon:SetTexture(r.icon)
	row.name:SetText(name)
	row.info:SetText(count)
	row.info:SetTextColor(unpack(enough and DOT.online or GREY))
	row.hover:SetShown(r.recipe ~= nil)
	refreshTip(row, reagentTip(r))
end

-- The panel's title: the item large, in its quality colour, on a wash of it like the game's loot pop-ups.
local function makeHeading(parent)
	local heading = CreateFrame("Frame", nil, parent)
	heading:SetPoint("TOPLEFT", parent, "TOPLEFT", 1, -1)
	heading:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -1, -1)
	heading:SetHeight(TITLE_H)
	heading.wash = heading:CreateTexture(nil, "BACKGROUND")
	heading.wash:SetAllPoints()
	heading.wash:SetColorTexture(1, 1, 1, 1)
	heading.icon = makeIcon(heading)
	heading.icon:SetSize(36, 36)
	heading.name = makeText(heading, "GameFontNormalLarge", 1, 1, 1)
	heading.name:SetPoint("TOPLEFT", heading.icon, "TOPRIGHT", 10, -2)
	heading.ask = W.makeButton(heading, L.ASK_GUILD, 90, 22, "Button")
	heading.ask:SetPoint("TOPRIGHT", heading, "TOPRIGHT", -8, -3) -- level with the name, so the line below has the full width
	heading.ask:SetScript("OnClick", function()
		Lines.AskGuild(heading.line)
	end)
	heading.wowhead = W.makeButton(heading, L.WOWHEAD, 96, 22, "Button")
	heading.wowhead:SetPoint("RIGHT", heading.ask, "LEFT", -6, 0)
	heading.wowhead:SetScript("OnClick", function()
		ns.Prof.CopyBox.Open(YourGuildSources.Link(heading.entry.recipeID), heading.line.text)
	end)
	heading.back = W.makeButton(heading, L.BACK, 60, 22, "Button")
	heading.source = makeText(heading, "GameFontHighlightSmall", 0.7, 0.7, 0.7)
	heading.source:SetPoint("BOTTOMLEFT", heading.icon, "BOTTOMRIGHT", 10, 2)
	heading.source:SetPoint("RIGHT", heading, "RIGHT", -8, 0)
	tipOnHover(heading, function(self)
		return self.entry
	end)
	return heading
end

local function drawHeading(heading, line, canGoBack)
	heading.line, heading.entry = line, line.entry
	local source = Lines.Source(line.entry)
	local lookUp = YourGuildSources ~= nil -- an addon of its own, which may be off
	if lookUp then
		source = L.SOURCE_LINE_FMT:format(source, YourGuildSources.Text(line.entry.recipeID) or L.SOURCE_UNKNOWN)
	end
	heading.wowhead:SetShown(lookUp)
	heading.back:SetShown(canGoBack)
	local leftmost = lookUp and heading.wowhead or heading.ask
	heading.back:SetPoint("RIGHT", leftmost, "LEFT", -6, 0)
	leftmost = canGoBack and heading.back or leftmost
	heading.name:SetPoint("RIGHT", leftmost, "LEFT", -8, 0)
	heading.icon:SetTexture(Lines.Icon(line))
	heading.name:SetText(line.text)
	heading.source:SetText(source)
	local r, g, b = Lines.QualityColor(line.entry)
	if not r then
		r, g, b = 1, 1, 1
	end
	local function lighter(v) -- the game's blue and purple are too dark for a title on a wash of themselves
		return v + (1 - v) * 0.4
	end
	heading.name:SetTextColor(lighter(r), lighter(g), lighter(b))
	heading.wash:SetGradient("HORIZONTAL", CreateColor(r, g, b, 0.1), CreateColor(r, g, b, 0))
end

-- For Strip, which puts the same search on Blizzard's window.
Page.widgets = { refreshTip = refreshTip, tipOnHover = tipOnHover }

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
	-- closed: the headings whose recipes are hidden. opened: a search's material headings that were clicked. trail: where each click on a reagent was made, for Back.
	-- crafters: the Guild crafters page is showing, for officers, in place of the recipes.
	-- all: every recipe was asked for. home: nothing was, so there is a prompt in place of a list.
	local state = { query = "", closed = {}, opened = {}, trail = {} }
	local professions, main, panel, reagents, render, show
	local typing = 0

	local box, hint = W.makeBox(parent, L.SEARCH_HINT)
	local inset = UI.Skinned() and 0 or 6 -- Blizzard's art starts 5 to the left
	box:SetSize(RIGHT_W - inset, 24)
	box:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X + inset, -8)

	local side = makePanel(parent)
	side:SetPoint("TOPLEFT")
	side:SetPoint("BOTTOMLEFT")
	side:SetWidth(SIDE_W)
	professions = UI.List(side, {
		rowHeight = PROF_ROWH,
		rows = PROF_ROWS,
		create = function(row)
			baseRow(row, function(line)
				if line.kind ~= "section" then
					state.trail = {}
					-- A search covers every profession, so picking one ends it.
					show("", line.skillLine, nil, line.kind == "all")
				end
			end)
			row:HookScript("OnEnter", function(self)
				if self.line.tip then
					GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
					---@diagnostic disable-next-line: missing-parameter
					GameTooltip:SetText(self.line.text)
					GameTooltip:AddLine(self.line.tip, 1, 1, 1, true)
					GameTooltip:Show()
				end
			end)
			row:HookScript("OnLeave", function()
				GameTooltip:Hide()
			end)
			row.share = makeText(row, "GameFontHighlightSmall", 1, 1, 1)
			row.share:SetPoint("RIGHT", row, "RIGHT", -8, 0)
			row.info:SetPoint("LEFT", row, "LEFT", NAME_X, -8)
			row.info:SetPoint("RIGHT", row.share, "LEFT", -4, -8)
			row.info:SetJustifyH("LEFT")
			row.section = makeText(row, "GameFontNormalSmall", 1, 0.82, 0)
			row.section:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", ICON_X, 5) -- low in its row: the gap above parts the sections
		end,
		draw = function(row, line)
			row.line = line
			local section = line.kind == "section"
			local selected = not section and not state.crafters and not state.home and line.skillLine == state.skillLine
			drawSelected(row, selected)
			for _, part in ipairs({ row.icon, row.name, row.info, row.hover }) do
				part:SetShown(not section)
			end
			row.section:SetShown(section)
			row.share:SetText(line.share or "")
			if section then
				row.section:SetText(line.text)
				row.share:SetTextColor(unpack(GREY))
				row.share:SetPoint("RIGHT", row, "RIGHT", -8, -7)
				return
			end
			-- Bright rows are the professions you have; a bright share is one above zero.
			local shade = (selected or line.mine or line.kind == "all") and 1 or 0.6
			row.icon:SetTexture(line.icon)
			row.icon:SetAlpha(shade)
			row.name:SetPoint("LEFT", row, "LEFT", NAME_X, 7)
			row.name:SetPoint("RIGHT", row.share, "LEFT", -4, 7)
			row.name:SetText(line.text)
			row.name:SetTextColor(shade, shade, shade)
			row.info:SetText(line.detail)
			row.info:SetTextColor(unpack(selected and WHITE or GREY))
			row.share:SetPoint("RIGHT", row, "RIGHT", -8, 0)
			row.share:SetTextColor(unpack((selected or line.known > 0) and WHITE or GREY))
		end,
	})
	professions.frame:SetPoint("TOPLEFT", side, "TOPLEFT", 4, -8)
	professions.frame:SetWidth(SIDE_W - 8) -- every row fits, so no room is kept for a scroll bar

	-- For officers, at the foot of the side: the Guild crafters page.
	local pin = CreateFrame("Frame", nil, side)
	pin:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", 4, 2)
	pin:SetPoint("RIGHT", side, "RIGHT", -4, 0)
	pin:SetHeight(PIN_H)
	pin.line = {}
	baseRow(pin, function()
		state.crafters = true
		render(true)
	end)
	pin.icon:Hide()
	W.makeTabard(pin)
	pin.tabard:EnableMouse(false) -- no member here for its tooltip to name
	pin.tabard:SetPoint("LEFT", pin, "LEFT", ICON_X + 2, 0)
	pin.tabard:SetScale(0.9)
	pin.name:SetPoint("LEFT", pin, "LEFT", NAME_X, 0)
	pin.name:SetText(L.GUILD_CRAFTERS)

	local header = CreateFrame("Frame", nil, parent)
	header:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X, -BAR_H)
	header:SetSize(RIGHT_W - UI.ScrollBarRoom(), HEADER_H)
	for _, column in ipairs({ { L.RECIPES, ICON_X }, { L.CRAFTERS, WHO_X } }) do
		local label = makeText(header, "GameFontNormalSmall", 1, 0.82, 0)
		label:SetPoint("LEFT", header, "LEFT", column[2], 0)
		label:SetText(column[1])
	end

	local crafters = ns.Prof.CrafterPage.build(parent, CRAFTER_ROWS[UI.Skinned() and 2 or 1])
	crafters.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X, -8)
	crafters.frame:SetPoint("BOTTOMRIGHT")

	local home = CreateFrame("Frame", nil, parent)
	home:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X, -BAR_H)
	home:SetPoint("BOTTOMRIGHT")
	for i, line in ipairs({ { L.HOME, "GameFontHighlight", 0.8 }, { L.HOME_MORE, "GameFontHighlightSmall", 0.6 } }) do
		local text = makeText(home, line[2], line[3], line[3], line[3])
		text:SetPoint("CENTER", home, "CENTER", 0, 40 - i * 20)
		text:SetText(line[1])
	end

	local panelFrame = makePanel(parent)
	panelFrame:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X, -PANEL_Y)
	panelFrame:SetPoint("BOTTOMRIGHT")
	local heading = makeHeading(panelFrame)
	local body = CreateFrame("Frame", nil, panelFrame)
	body:SetAllPoints()
	local function label(text, x)
		local fs = makeText(body, "GameFontNormalSmall", 1, 0.82, 0)
		fs:SetPoint("TOPLEFT", body, "TOPLEFT", x + ICON_X, -(TITLE_H + 6))
		fs:SetText(text)
		return fs
	end
	local madeBy, needed = label(L.MADE_BY, 4), label(L.REAGENTS, REAGENTS_X)
	local rows = PANEL_ROWS[UI.Skinned() and 2 or 1]
	panel = UI.List(body, { rowHeight = PERSON_H, rows = rows, create = personRow, draw = drawPerson })
	panel.heading = heading
	panel.frame:SetPoint("TOPLEFT", body, "TOPLEFT", 4, -LISTS_Y)
	panel.frame:SetWidth(CRAFTERS_W)
	reagents = UI.List(body, {
		rowHeight = REAGENT_H,
		rows = rows + 1,
		create = function(row)
			reagentRow(row, function(r)
				if r.recipe then
					table.insert(state.trail, { state.query, state.skillLine, state.recipeID, state.all })
					show("", r.recipe.skillLine, r.recipe.recipeID)
				end
			end)
		end,
		draw = drawReagent,
	})
	heading.back:SetScript("OnClick", function()
		local from = table.remove(state.trail)
		if from then -- typing empties the trail a moment before the button goes
			show(from[1], from[2], from[3], from[4])
		end
	end)
	reagents.frame:SetPoint("TOPLEFT", body, "TOPLEFT", REAGENTS_X, -LISTS_Y)
	reagents.frame:SetWidth(RIGHT_W - REAGENTS_X - UI.ScrollBarRoom())

	-- line is the selected recipe's, nil when there is none.
	local function showPanel(line, resetScroll)
		heading:SetShown(line ~= nil)
		if line then
			drawHeading(heading, line, #state.trail > 0)
		end
		local needs = line and Lines.Reagents(line.entry) or {}
		madeBy:SetShown(line ~= nil)
		needed:SetShown(#needs > 0)
		panel:SetLines(line and Lines.Panel(line) or {}, resetScroll)
		reagents:SetLines(needs, resetScroll)
	end

	local function pick(line)
		state.recipeID = line.entry.recipeID
		main:Redraw()
		showPanel(line, true)
	end

	main = UI.List(parent, {
		rowHeight = ROWH,
		rows = RECIPE_ROWS,
		create = function(row)
			lineRow(row, function(line)
				if line.kind == "recipe" then
					pick(line)
				elseif line.material then
					state.opened[line.material] = not line.open
					render()
				elseif line.kind == "group" and line.canClose then
					state.closed[line.key] = not state.closed[line.key] or nil
					render()
				end
			end)
		end,
		draw = function(row, line)
			drawLine(row, line, state.recipeID)
		end,
	})
	main.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", RIGHT_X, -(BAR_H + HEADER_H))
	main.frame:SetWidth(RIGHT_W - UI.ScrollBarRoom())

	-- Keeps the selected recipe if it is among recipes, even under a closed heading, else takes the first one shown.
	-- Returns its line and its index in lines (nil when hidden); nil when there are no recipes.
	local function selectRecipe(recipes, lines)
		local selected, first, at
		for _, line in ipairs(recipes) do
			if line.kind == "recipe" and line.entry.recipeID == state.recipeID then
				selected = line
			end
		end
		for i, line in ipairs(lines) do
			if line.kind == "recipe" then
				first = first or line
				if line == (selected or first) then
					at = i
				end
			end
		end
		selected = selected or first
		state.recipeID = selected and selected.entry.recipeID or nil
		return selected, at
	end

	-- resetScroll goes back to the top, or to the selected recipe; without it (a refresh) the lists stay where they are.
	function render(resetScroll)
		local list, known = Lines.Professions(), false
		for _, line in ipairs(list) do
			if state.wanted and line.skillLine == state.wanted then
				state.skillLine, state.wanted, state.recipeID = state.wanted, nil, state.wantedRecipe
				resetScroll = true
			end
			known = known or line.skillLine == state.skillLine
		end
		if not known then
			state.skillLine = nil
		end
		state.home = not (Lines.IsSearch(state.query) or state.skillLine or state.wanted or state.all or state.recipeID)
		professions:SetLines(list)

		local officer = ns.Crafters.IsOfficer(UnitGUID("player"))
		state.crafters = officer and state.crafters or nil
		pin:SetShown(officer)
		if officer then
			drawSelected(pin, state.crafters == true)
			pin.name:SetTextColor(unpack(state.crafters and WHITE or { 0.9, 0.9, 0.9 }))
			SetSmallGuildTabardTextures("player", pin.tabard.emblem, pin.tabard.banner)
			pin.tabard:Show()
		end
		box:SetShown(not state.crafters)
		home:SetShown(state.home and not state.crafters)
		for _, part in ipairs({ header, main.frame, panelFrame }) do
			part:SetShown(not state.crafters and not state.home)
		end
		crafters.frame:SetShown(state.crafters == true)
		if state.crafters then
			crafters.Render(resetScroll)
			return
		end

		if state.home then
			main:SetLines({}, true)
			return
		end
		local found = Lines.Recipes(state.query, state.skillLine)
		local lines = Lines.Grouped(found, state.skillLine, not Lines.IsSearch(state.query) and state.closed or nil)
		if Lines.IsSearch(state.query) then
			found, lines = Lines.WithUses(state.query, found, lines, state.opened)
		end
		local before = state.recipeID
		local selected, selectedAt = selectRecipe(found, lines) -- first: drawing the rows marks it
		main:SetLines(lines, resetScroll)
		showPanel(selected, resetScroll or state.recipeID ~= before)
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
		state.query, state.skillLine, state.wanted, state.recipeID, state.trail = text, nil, nil, nil, {}
		state.all, state.opened = nil, {}
		typing = typing + 1
		local mine = typing
		C_Timer.After(TYPING_DELAY, function()
			if mine == typing then
				render(true)
			end
		end)
	end)

	W.makeClear(box, function()
		state.trail = {}
		show("")
	end)
	box:SetAltArrowKeyMode(false)
	box:SetScript("OnArrowPressed", function(_, key)
		local step = key == "DOWN" and 1 or key == "UP" and -1
		if not step then
			return
		end
		if not state.recipeID then -- a search is still waiting on the typing delay
			render(true)
		end
		local lines, at = main:Lines(), nil
		for i, line in ipairs(lines) do
			if line.kind == "recipe" and line.entry.recipeID == state.recipeID then
				at = i
			end
		end
		repeat -- over the headings
			at = (at or 0) + step
		until not lines[at] or lines[at].kind == "recipe"
		if lines[at] then
			pick(lines[at])
			main:ShowLine(at)
		end
	end)

	parent:HookScript("OnShow", function()
		render()
	end)
	parent:RegisterEvent("BAG_UPDATE_DELAYED") -- the panel counts the reagents you have
	parent:HookScript("OnEvent", function(_, event)
		if event == "BAG_UPDATE_DELAYED" and parent:IsVisible() then
			reagents:Redraw()
		end
	end)

	view =
		{ professions = professions, main = main, panel = panel, reagents = reagents, pin = pin, crafters = crafters }

	function show(query, skillLine, recipeID, all)
		state.crafters, state.all, state.opened = nil, all, {}
		state.query, state.skillLine, state.wanted = query, nil, skillLine -- render selects it once it is known
		state.recipeID, state.wantedRecipe = recipeID, recipeID -- selected if the list has it
		typing = typing + 1 -- drops a search still waiting on the typing delay
		box:SetText(query)
		hint:SetShown(query == "")
		render(true)
	end

	function view.SetFilter(filter)
		if type(filter) == "string" then
			filter = { query = filter }
		elseif type(filter) ~= "table" then
			return
		end
		local skillLine = type(filter.skillLine) == "number" and filter.skillLine or nil
		if skillLine or type(filter.query) == "string" then
			state.trail = {}
			show(skillLine and "" or filter.query, skillLine, filter.recipeID)
		end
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
		return {
			query = state.query,
			skillLine = state.skillLine,
			recipeID = state.recipeID,
			crafters = state.crafters,
			home = state.home,
		}
	end

	Index.LoadNames()
	render()
	if not hooked and ChatFrameUtil and ChatFrameUtil.InsertLink then
		hooked = true
		hooksecurefunc(ChatFrameUtil, "InsertLink", Page.OnInsertLink)
	end
	return view
end

Page.title = L.PROFESSIONS
