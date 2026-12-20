local _, ns = ...
local L = ns.L
local UI = ns.UI

-- The one window: a page per enabled module, tabs below it when there are two or more, a ? for help and a gear for
-- settings.
local Window = {}
UI.Window = Window
local FRAME_NAME = "YourGuildFrame" -- the one named global frame (Escape closes it through UISpecialFrames)

---@type any ButtonFrameTemplate mixins (SetTitle, portrait) are not typed in the API stubs
local frame
---@type Frame
local content
local message ---@type FontString
local setTitle ---@type fun(text: string)
local tabs, current, origin = {}, nil, nil
local pages = {} -- key -> container frame
local syncSettings, drawHelp
local EXTRAS = { settings = L.SETTINGS, help = L.HELP } -- what the window shows besides the features' pages
local hiddenByCombat = false -- the window was shown when combat began, so it comes back after
local ANCHORS = {}
for _, a in ipairs({ "TOPLEFT", "TOP", "TOPRIGHT", "LEFT", "CENTER", "RIGHT", "BOTTOMLEFT", "BOTTOM", "BOTTOMRIGHT" }) do
	ANCHORS[a] = true
end

local function finite(n)
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

-- An unknown anchor name would make the real SetPoint raise, so anything else is ignored.
local function validPosition(p)
	return type(p) == "table" and ANCHORS[p.point] and ANCHORS[p.relPoint] and finite(p.x) and finite(p.y)
end

local function savedPosition()
	local settings = YourGuildDB and YourGuildDB.settings
	local p = settings and settings.window
	return validPosition(p) and p or nil
end

local function onDragStop(self)
	self:StopMovingOrSizing()
	self:SetUserPlaced(false) -- our own saved place is the only one
	local point, _, relPoint, x, y = self:GetPoint()
	local p = { point = point, relPoint = relPoint, x = x, y = y } -- relPoint is relative to UIParent
	if validPosition(p) and YourGuildDB and YourGuildDB.settings then
		YourGuildDB.settings.window = p
	end
end

local function onEvent(self, event)
	if self ~= frame then
		return -- a window dropped by Reset
	end
	if event == "PLAYER_GUILD_UPDATE" then
		Window.UpdateTitle()
	elseif event == "PLAYER_REGEN_DISABLED" then
		hiddenByCombat = self:IsShown() and true or false
		self:Hide()
	elseif hiddenByCombat then
		hiddenByCombat = false
		self:Show()
	end
end

local SETTINGS_STEP = 60 -- how far the wheel moves the settings
local function buildSettings(container)
	local scroll, parent = UI.ScrollFrame(container, SETTINGS_STEP)
	scroll:SetPoint("TOPLEFT")
	scroll:SetPoint("BOTTOMRIGHT", -UI.ScrollBarRoom(), 0)
	scroll:HookScript("OnSizeChanged", function(_, width)
		parent:SetWidth(width)
	end)
	local checks, y = {}, -8
	local function heading(text)
		local label = parent:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
		UI.Skin("Font", label)
		label:SetPoint("TOPLEFT", parent, "TOPLEFT", 8, y)
		label:SetText(text)
		y = y - 26
	end
	local function textFields(row)
		local area = UI.Widgets.makeTextFields(parent, row)
		area:SetPoint("TOPLEFT", parent, "TOPLEFT", 12, y - 8)
		area:SetPoint("RIGHT", parent, "RIGHT", -12, 0)
		y = y - area:GetHeight() - 8
	end
	local function toggle(row)
		local check = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
		check:SetPoint("TOPLEFT", parent, "TOPLEFT", 8, y)
		check:SetScript("OnClick", function(self)
			row[3](self:GetChecked() and true or false)
		end)
		UI.Skin("Checkbox", check)
		local label = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
		UI.Skin("Font", label)
		label:SetPoint("LEFT", check, "RIGHT", 4, 0)
		label:SetText(row[1])
		checks[#checks + 1] = { check, row[2] }
		y = y - 28
	end
	for _, group in ipairs(UI.SettingGroups()) do
		heading(group.title)
		for _, row in ipairs(group.rows) do
			if row.help then
				textFields(row)
			else
				toggle(row)
			end
		end
		y = y - 12
	end
	parent:SetHeight(-y)
	return function()
		for _, c in ipairs(checks) do
			c[1]:SetChecked(c[2]())
		end
	end
end

local function moduleFor(key)
	for _, m in ipairs(ns.Core:Modules()) do
		if m.name == key and m.spec.page then
			return m
		end
	end
end

-- "<Night Watch> Professions": the player's guild, as the game writes it, and the page being shown.
function Window.UpdateTitle()
	if not frame then
		return
	end
	local guild = ns.DB.GuildKey()
	local m = moduleFor(current)
	local page = EXTRAS[current] or m and m.spec.page.title
	setTitle((guild and "<" .. guild .. ">" or L.ADDON_TITLE) .. (page and " " .. page or ""))
end

-- Hidden until its page is built, so one whose build fails never shows; the next open starts again with a new one.
local function newContainer()
	local container = CreateFrame("Frame", nil, content)
	container:SetAllPoints(content)
	container:Hide()
	return container
end

-- Tabs only appear when there is somewhere else to go: a second page, or the only one while the settings or Help are
-- showing.
local function tabModules()
	local list = UI.PagedModules()
	local elsewhere = #list > 1 or (current and list[1] and list[1].name ~= current)
	return elsewhere and list or {}
end

local function layoutTabs()
	for _, button in pairs(tabs) do
		button:Hide()
	end
	local previous
	for _, m in ipairs(tabModules()) do
		local key = m.name
		local button = tabs[key]
		if not button then
			-- UIPanelButtonTemplate redraws Blizzard's art on every show and enable, over the skin.
			local skinned = UI.Skinned()
			button = CreateFrame("Button", nil, frame, not skinned and "UIPanelButtonTemplate" or nil)
			button:SetSize(110, 24)
			if skinned then
				button:SetNormalFontObject("GameFontNormal") -- a plain button has no label until it has a font
			end
			button:SetText(m.spec.page.title)
			button:SetScript("OnClick", function()
				Window.Show(key)
			end)
			UI.Skin("Tab", button)
			UI.Hover(button)
			tabs[key] = button
		end
		button:ClearAllPoints()
		button:SetPoint("TOPLEFT", previous or frame, previous and "TOPRIGHT" or "BOTTOMLEFT", previous and 4 or 12, 2)
		button:Show()
		previous = button
	end
end

local function showPage(key)
	current = key
	Window.UpdateTitle()
	layoutTabs()
	for k, button in pairs(tabs) do
		button:SetEnabled(k ~= key)
		UI.Skin("SetTabSelection", button, k == key)
	end
	for _, container in pairs(pages) do
		container:Hide()
	end
	message:Hide()
	if key == "settings" then
		if not pages.settings then
			local container = newContainer()
			syncSettings = buildSettings(container)
			pages.settings = container
		end
		syncSettings()
		pages.settings:Show()
		return
	elseif key == "help" then
		if not pages.help then
			local container = newContainer()
			drawHelp = UI.Help.Build(container)
			pages.help = container
		end
		drawHelp()
		pages.help:Show()
		return
	end
	local m = moduleFor(key)
	if not (m and ns.Core:IsEnabled(key)) then
		message:SetText(m and L.MODULE_OFF_FMT:format(m.spec.page.title) or L.NO_FEATURES)
		message:Show()
		return
	end
	if not UI.HasView(key) then
		pages[key] = newContainer()
	end
	local view = UI.BuildView(key, pages[key])
	pages[key]:Show()
	return view
end

-- A button as the twin of Blizzard's red X: the X's own art with its red turned to bronze, and nothing where the X was.
-- Positions are in the art's 64 by 64 grid. Returns the topmost layer used.
local function matchClose(button)
	local size, atlas = 24, "RedButton-Exit"
	button:SetSize(size, size)
	button:SetNormalAtlas(atlas)
	local level = 0
	-- Draws the art's part x1, y1 to x2, y2 at x, y, in bronze.
	local function bronze(x1, y1, x2, y2, x, y, width, height)
		for _, blend in ipairs({ "BLEND", "ADD" }) do -- drawn twice, as a tint only darkens
			level = level + 1
			local part = button:CreateTexture(nil, "OVERLAY", nil, level)
			part:SetTexCoord(x1 / 64, x2 / 64, y1 / 64, y2 / 64) -- within the atlas piece, not its whole sheet
			part:SetAtlas(atlas)
			part:SetPoint("TOPLEFT", button, "TOPLEFT", x * size / 64, -y * size / 64)
			part:SetSize(width * size / 64, height * size / 64)
			part:SetDesaturated(true)
			part:SetVertexColor(1, 0.74, 0.46)
			part:SetBlendMode(blend)
		end
	end
	bronze(8, 7, 58, 54, 8, 7, 50, 47) -- all inside the frame
	bronze(13, 15, 17, 47, 15, 14, 35, 34) -- a clean strip from beside the X, stretched over it
	button:SetHighlightAtlas("RedButton-Highlight", "ADD") -- as on the X
	return level
end

local function makeGear(gear, redX)
	if not redX then
		gear:SetSize(18, 18)
		gear:SetNormalAtlas("GM-icon-settings")
		gear:SetHighlightAtlas("GM-icon-settings")
		return
	end
	local level = matchClose(gear)
	for i, blend in ipairs({ "BLEND", "ADD" }) do
		local icon = gear:CreateTexture(nil, "OVERLAY", nil, level + i)
		icon:SetAtlas("GM-icon-settings")
		icon:SetSize(26, 26) -- the art has a wide empty margin
		icon:SetPoint("CENTER", 0, 0.5)
		icon:SetVertexColor(1, 0.8, 0.12, i == 1 and 1 or 0.45)
		icon:SetBlendMode(blend)
	end
end

local function makeHelp(help, redX)
	if redX then
		matchClose(help)
	else
		help:SetSize(18, 18)
		UI.Hover(help)
	end
	local mark = help:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	mark:SetText("?")
	mark:SetTextColor(1, 0.8, 0.12) -- the gear's gold
	mark:SetPoint("CENTER", 0.5, 0)
end

-- A button in the window's corner, left of the one before it. draw(button, redX) gives it its look.
local function cornerButton(draw, redX, before, tip, onClick)
	local button = CreateFrame("Button", nil, frame)
	draw(button, redX)
	button:SetPoint("RIGHT", before, "LEFT", redX and -7 or -4, 0)
	button:SetFrameLevel(510) -- the border art sits at 500
	button:SetScript("OnClick", onClick)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		---@diagnostic disable-next-line: missing-parameter
		GameTooltip:SetText(tip)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function()
		GameTooltip:Hide()
	end)
	return button
end

local function build()
	local skinned = UI.Skinned()
	local ok = false
	---@type any
	local created
	if not skinned then
		ok, created = pcall(CreateFrame, "Frame", FRAME_NAME, UIParent, "ButtonFrameTemplate")
	end
	local close, titleBar, title
	if ok then
		frame = created
		close = frame.CloseButton
	else
		-- Skinned, or the template is unavailable: plain frame with its own title and close button.
		frame = CreateFrame("Frame", FRAME_NAME, UIParent)
		titleBar = CreateFrame("Frame", nil, frame)
		title = titleBar:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
		UI.Skin("Font", title)
		title:SetPoint("CENTER")
		setTitle = function(text)
			title:SetText(text)
		end
		close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
		close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -2, -2)
	end
	-- EllesmereUI's WoW Forever style wants Blizzard's own border, so its skin is told to leave the border out.
	local bronze, border = false, nil
	if skinned and EllesmereUI.ForeverLookMajority then
		pcall(function()
			if EllesmereUI.ForeverLookMajority() then
				border = CreateFrame("Frame", nil, frame, "NineSlicePanelTemplate")
				-- The art is drawn inside its own frame: Blizzard starts the background 6 in from the left and stops it 2
				-- short on the right and at the bottom. The skin's fills our whole window, so the border goes out instead.
				border:ClearAllPoints()
				border:SetPoint("TOPLEFT", frame, "TOPLEFT", -6, 0)
				border:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 2, -2)
				NineSliceUtil.ApplyLayoutByName(border, "ButtonFrameTemplateNoPortrait")
				bronze = true
			end
		end)
		if not bronze and border then
			border:Hide()
		end
	end
	if titleBar then
		-- Blizzard's border sits at level 500 and would cover the title; its own title bar is at 510, 20 high, 1 down.
		titleBar:SetFrameLevel(510)
		if bronze then
			title:SetTextColor(1, 0.82, 0) -- gold, as that style's own windows have it
		end
		titleBar:SetHeight(bronze and 20 or 25) -- 25 is the skin's top strip
		titleBar:SetPoint("TOPLEFT", frame, "TOPLEFT", 30, bronze and -1 or 0)
		titleBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -24, bronze and -1 or 0)
	end
	frame:Hide()
	frame:SetSize(860, 620)
	local saved = savedPosition()
	if saved then
		frame:SetPoint(saved.point, UIParent, saved.relPoint, saved.x, saved.y)
	else
		frame:SetPoint("CENTER")
	end
	-- One piece among other windows: the border art sits hundreds of levels above our contents, so a window in between
	-- would show through. Flattened, we draw as a single layer [speculation: unproven until seen in game].
	frame:SetFlattensRenderLayers(true)
	frame:SetToplevel(true) -- a click brings it to the front
	frame:SetScript("OnShow", frame.Raise)
	frame:SetClampedToScreen(true)
	frame:SetMovable(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", onDragStop)
	frame:SetScript("OnHide", onDragStop) -- a hidden window never gets OnDragStop (combat, Escape), so a drag would stick
	frame:RegisterEvent("PLAYER_REGEN_DISABLED")
	frame:RegisterEvent("PLAYER_REGEN_ENABLED")
	frame:RegisterEvent("PLAYER_GUILD_UPDATE") -- the guild's name can arrive, or change, while we are open
	frame:SetScript("OnEvent", onEvent)
	if ok then
		local own = frame
		setTitle = function(text)
			own:SetTitle(text)
		end
	end
	if ok and frame.SetPortraitToAsset then
		---@diagnostic disable-next-line: param-type-mismatch
		frame:SetPortraitToAsset(UI.ICON)
	end
	local redX = bronze or not skinned -- else the skin's plain X
	local gear = cornerButton(makeGear, redX, close, L.SETTINGS, UI.OpenSettings)
	cornerButton(makeHelp, redX, gear, L.HELP, Window.ToggleHelp)
	if bronze then
		close:SetFrameLevel(510)
		close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 3, 0) -- set into the border's corner, as on Blizzard's windows
	end
	content = CreateFrame("Frame", nil, frame)
	content:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, ok and -64 or -40) -- below the portrait, or the title strip
	content:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -12, 12)
	message = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	message:SetPoint("CENTER")
	message:Hide()
	layoutTabs()
	UI.Skin("Shell", frame, { noBorder = bronze })
	if not bronze then -- that border goes with Blizzard's red button, not the skin's plain X
		UI.Skin("CloseButton", close)
	end
	table.insert(UISpecialFrames, FRAME_NAME) -- last: a build that fails must not leave an entry
end

-- Drops the window, or what a failed build left of it, so the next Show builds a fresh one.
function Window.Reset()
	if frame then
		frame:Hide()
	end
	UI.DropViews()
	hiddenByCombat = false
	---@diagnostic disable-next-line: cast-local-type
	frame, content, message, current, origin, tabs, pages = nil, nil, nil, nil, nil, {}, {}
end

-- True when there is a window, built now if need be. xpcall reports a failed build from where it was raised, stack and all.
local function ready()
	if not frame and not xpcall(build, CallErrorHandler) then
		Window.Reset()
	end
	return frame ~= nil
end

function Window.Tabs()
	ready()
	local keys = {}
	for i, m in ipairs(tabModules()) do
		keys[i] = m.name
	end
	return keys
end

-- Re-reads which modules are on: the tabs and the page being shown.
function Window.Refresh()
	if frame and current then
		showPage(current)
	end
end

-- The first enabled page; with none on, the first page there is, so the window says it is switched off. With no feature
-- addon at all, "none": a page nobody has, so the window says how to get one.
local function firstPage()
	local first = UI.PagedModules()[1]
	for _, m in ipairs(ns.Core:Modules()) do
		first = first or (m.spec.page and m)
	end
	return first and first.name or "none"
end

function Window.Show(key)
	if not ready() then
		return
	end
	frame:Show()
	frame:Raise() -- OnShow does not run when it was open already, behind the game's window whose button was clicked
	local last = (EXTRAS[current] or ns.Core:IsEnabled(current)) and current
	local view = showPage(key or last or firstPage())
	if view and view.Focus then
		view.Focus()
	end
end

function Window.Toggle()
	if frame and frame:IsShown() then
		frame:Hide()
	else
		UI.Open()
	end
end

-- Flips between the settings or Help and the page it was opened from, or another if that one is now off. With every
-- feature off there is only the settings to go back to.
local function toggleExtra(key)
	if frame and frame:IsShown() and current == key then
		Window.Show(UI.AllOff() and "settings" or ns.Core:IsEnabled(origin) and origin or firstPage())
	else
		origin = not EXTRAS[current] and current or origin
		Window.Show(key)
	end
end

function Window.ToggleSettings()
	toggleExtra("settings")
end

function Window.ToggleHelp()
	toggleExtra("help")
end
