local addonName, ns = ... -- luacheck: ignore 211
-- "Who can make…" on the overview page of Blizzard's profession window: a search box with its results above it, and a
-- button for the full window. Blizzard's three lower boxes are made shorter for it; nothing else of theirs is touched.
ns.Prof = ns.Prof or {}
local Strip = {}
ns.Prof.Strip = Strip
local L, UI, Core = ns.L, ns.UI, ns.Core
local Index, Lines, W, Tips = ns.Prof.Index, ns.Prof.Lines, UI.Widgets, ns.Prof.Page.widgets

local NAME = "professions"
local STRIP_H, WIDTH = 62, 648
local ROW_H, MAX_ROWS = 30, 8
local WHO_X, WHISPER_W = 330, 72
local TYPING_DELAY = 0.25

local strip ---@type any once per session, on Blizzard's one profession window

-- The crafter to name in a row: the first who can be whispered, else the first; and whether they can be.
local function pick(line)
	local crafters = Lines.CraftersOf(line)
	for _, c in ipairs(crafters) do
		if Lines.WhisperTarget(c) then
			return c, true, #crafters
		end
	end
	return crafters[1], false, #crafters
end

local function createRow(row, open)
	W.baseRow(row, function(line)
		if line.kind == "recipe" then
			open(line.entry.recipeID)
		end
	end)
	Tips.tipOnHover(row, function(self)
		return self.line.kind == "recipe" and self.line.entry or nil
	end)
	W.drawSelected(row, false)
	row.name:SetPoint("LEFT", row, "LEFT", 32, 0)
	row.name:SetPoint("RIGHT", row, "LEFT", WHO_X - 24, 0)
	row.dot = row:CreateTexture(nil, "ARTWORK")
	row.dot:SetSize(8, 8)
	row.dot:SetPoint("LEFT", row, "LEFT", WHO_X - 14, 0)
	row.button = W.makeButton(row, L.WHISPER, WHISPER_W, 22, "Button")
	row.button:SetPoint("RIGHT", row, "RIGHT", -4, 0)
	row.button:SetScript("OnClick", function()
		local c = pick(row.line)
		if c then
			Lines.Whisper({ guid = c.guid, status = c.status, via = c.via, entry = row.line.entry })
		end
	end)
	row.info:SetFontObject("GameFontHighlight")
	row.info:SetJustifyH("LEFT")
	row.info:SetPoint("LEFT", row, "LEFT", WHO_X, 0)
	row.info:SetPoint("RIGHT", row.button, "LEFT", -6, 0)
end

local function drawRow(row, line)
	row.line = line
	local recipe = line.kind == "recipe"
	local crafter, canWhisper, count
	if recipe then
		crafter, canWhisper, count = pick(line)
		row.icon:SetTexture(Lines.Icon(line))
	end
	Tips.refreshTip(row, recipe and line.entry or nil)
	local color = crafter and W.WHITE or W.GREY
	row.icon:SetShown(recipe)
	row.hover:SetShown(recipe)
	row.name:SetText(line.text)
	row.name:SetTextColor(unpack(color))
	row.dot:SetShown(crafter ~= nil)
	row.button:SetShown(canWhisper == true)
	local who = recipe and L.NO_CRAFTER or ""
	if crafter then
		row.dot:SetColorTexture(unpack(W.DOT[crafter.status]))
		who = Lines.Name(crafter.guid)
		who = count > 1 and L.CRAFTER_MORE_FMT:format(who, count - 1) or who
	end
	row.info:SetText(who)
	row.info:SetTextColor(unpack(color))
end

local function build(page)
	---@type any
	local bar = CreateFrame("Frame", nil, page)
	bar:SetSize(WIDTH, STRIP_H)
	bar:SetPoint("BOTTOM", page, "BOTTOM", 0, 2)

	local box, hint = W.makeBox(bar, L.SEARCH_HINT)
	box:SetPoint("LEFT", bar, "LEFT", 6, 0)
	box:SetSize(WIDTH - 160, 28)
	hint:SetText(L.WHO_CAN_MAKE)
	local button = W.makeButton(bar, L.GUILD_RECIPES, 130, 28, "Button")
	button:SetPoint("RIGHT", bar, "RIGHT", -4, 0)
	button:SetScript("OnClick", function()
		UI.Open(NAME)
	end)

	-- Above the boxes and their rank bars, which Blizzard puts on the HIGH strata.
	local results = CreateFrame("Frame", nil, bar)
	results:SetFrameStrata("DIALOG")
	results:SetFlattensRenderLayers(true)
	results:EnableMouse(true)
	results:SetPoint("BOTTOMLEFT", bar, "TOPLEFT", 0, -10)
	results:SetWidth(WIDTH)
	local back = results:CreateTexture(nil, "BACKGROUND") -- solid: the skin's panels can be see-through
	back:SetAllPoints()
	back:SetColorTexture(0.05, 0.05, 0.05, 1)
	local panel = W.makePanel(results)
	panel:SetAllPoints()
	results:Hide()

	local typing = 0
	local function clear()
		typing = typing + 1 -- drops a search still waiting on the typing delay
		box:SetText("")
		box:ClearFocus()
		results:Hide()
	end
	local list = UI.List(panel, {
		rowHeight = ROW_H,
		rows = MAX_ROWS,
		create = function(row)
			createRow(row, function(recipeID)
				local query = box:GetText()
				clear()
				UI.Open(NAME, { query = query, recipeID = recipeID })
			end)
		end,
		draw = drawRow,
	})
	list.frame:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
	list.frame:SetWidth(WIDTH - 4 - UI.ScrollBarRoom())

	local function search(resetScroll)
		local query = box:GetText() or ""
		results:SetShown(Lines.IsSearch(query))
		if results:IsShown() then
			local lines = Lines.Recipes(query)
			local rows = math.min(#lines, MAX_ROWS)
			results:SetHeight(rows * ROW_H + 8)
			list:SetLines(lines, resetScroll)
			list:SetRows(rows)
		end
	end
	box:SetScript("OnTextChanged", function(self, userInput)
		hint:SetShown((self:GetText() or "") == "")
		if not userInput then
			return
		end
		typing = typing + 1
		local mine = typing
		C_Timer.After(TYPING_DELAY, function()
			if mine == typing then
				search(true)
			end
		end)
	end)
	box:SetScript("OnEscapePressed", clear)
	box:HookScript("OnEditFocusGained", Index.LoadNames)
	bar:SetScript("OnHide", clear)
	bar.box, bar.button, bar.results, bar.list, bar.search = box, button, results, list, search
	return bar
end

-- frame is Blizzard's ProfessionsFrame. The boxes hold its protected spell buttons, so in combat the game refuses to
-- resize them: that waits for the end of the fight, and the strip with it.
function Strip.Attach(frame)
	local page = frame.BookPage
	local content = type(page) == "table" and page.ProfessionsContentFrame
	local boxes = {}
	for i = 1, 3 do
		local card = type(content) == "table" and content["SecondaryProfession" .. i]
		boxes[#boxes + 1] = type(card) == "table" and card or nil
	end
	if #boxes < 3 then
		return nil
	elseif strip and strip.page == page then
		return strip
	end
	strip = build(page)
	strip.page = page
	local height, fitted = boxes[1]:GetHeight(), false
	local function fit()
		local on = Core:IsEnabled(NAME) == true
		if on ~= fitted then
			if InCombatLockdown() then
				strip:RegisterEvent("PLAYER_REGEN_ENABLED")
				return
			end
			for _, card in ipairs(boxes) do
				card:SetHeight(on and height - STRIP_H or height)
			end
			fitted = on
		end
		strip:SetShown(on)
	end
	strip:SetScript("OnEvent", function(self)
		self:UnregisterEvent("PLAYER_REGEN_ENABLED")
		fit()
	end)
	strip:Hide()
	page:HookScript("OnShow", fit)
	fit()
	return strip
end

-- The data behind the results changed: names loaded, someone came online, a record arrived.
function Strip.Refresh()
	if strip and strip.results:IsVisible() then
		strip.search()
	end
end
hooksecurefunc(ns.Prof.Page, "Refresh", Strip.Refresh)

if EventUtil and EventUtil.ContinueOnAddOnLoaded then
	EventUtil.ContinueOnAddOnLoaded("Blizzard_Professions", function()
		Strip.Attach(ProfessionsFrame)
	end)
end
