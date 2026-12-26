local addonName, ns = ...
local L = ns.L

-- Views and settings. Pages live in UI/Window.lua; EllesmereUI holds only the settings.
-- page.build(parent) -> view: view.SetFilter(f), view.Refresh(), optional view.Focus().
-- spec.settings = rows for the Settings page, as UI.SettingGroups has them; spec.help = those for Help, as UI.HelpGroups.
local UI = { ICON = "Interface\\AddOns\\YourGuild\\Icon.tga" } -- same as the TOC IconTexture
ns.UI = UI

local registered, skin, skinRegistered
local views, pending = {}, {}

-- Enabled modules that have a page, in registration order.
function UI.PagedModules()
	local out = {}
	for _, m in ipairs(ns.Core:Modules()) do
		if m.spec.page and ns.Core:IsEnabled(m.name) then
			out[#out + 1] = m
		end
	end
	return out
end

-- True when there are features but none with a page is on: only the settings to open.
function UI.AllOff()
	for _, m in ipairs(ns.Core:Modules()) do
		if not m.spec.core then
			return #UI.PagedModules() == 0
		end
	end
	return false
end

-- True when no feature is on, those without a page included.
local function nothingOn()
	for _, m in ipairs(ns.Core:Modules()) do
		if not m.spec.core and ns.Core:IsEnabled(m.name) then
			return false
		end
	end
	return true
end

-- Builds a module's page once, then applies any filter that arrived before it could take it.
function UI.BuildView(name, parent)
	if not views[name] then
		for _, m in ipairs(ns.Core:Modules()) do
			if m.name == name and m.spec.page then
				views[name] = m.spec.page.build(parent)
			end
		end
	end
	local filter = pending[name]
	pending[name] = nil
	UI.SetFilter(name, filter)
	return views[name]
end

function UI.HasView(name)
	return views[name] ~= nil
end

-- Forgets built views; the window calls it when it drops the frames they live in.
function UI.DropViews()
	views = {}
end

-- A filter for a page that is not built or is switched off waits for it.
function UI.SetFilter(name, filter)
	if name == nil or filter == nil then
		return
	end
	if views[name] and ns.Core:IsEnabled(name) then
		views[name].SetFilter(filter)
	else
		pending[name] = filter
	end
end

-- Paints a frame through EllesmereUI's skin: UI.Skin("Button", frame). False when there is no skin or it lacks that call.
function UI.Skin(kind, ...)
	if skin and skin[kind] then
		skin[kind](...)
		return true
	end
	return false
end

function UI.Skinned()
	return skin ~= nil
end

-- The player's live accent colour (r, g, b), or gold when no skin can tell.
function UI.Accent()
	if skin and skin.GetAccentColor then
		local ok, r, g, b = pcall(skin.GetAccentColor)
		if ok and r and g and b then
			return r, g, b
		end
	end
	return 1, 0.82, 0
end

-- A faint light over a frame while the mouse is on it, strong enough to tell from a selected row. The game shows and
-- hides a HIGHLIGHT texture itself; the frame must take the mouse. Call it after UI.Skin, which clears textures.
function UI.Hover(target)
	local hover = target:CreateTexture(nil, "HIGHLIGHT")
	hover:SetAllPoints()
	hover:SetColorTexture(1, 1, 1, 0.12)
	hover:SetBlendMode("ADD") -- it is drawn over the text, which must stay readable
	return hover
end

-- The skin arrives after login (never, when the player turned skinning off); the window reads it when it is built.
function UI.SkinRegister()
	if not skinRegistered and EllesmereUI and EllesmereUI.RegisterSkin then
		skinRegistered = true
		EllesmereUI.RegisterSkin(addonName, function(S)
			skin = S
			if S and S.OnLooksChanged then -- what we colour ourselves follows the theme; skinned frames do so on their own
				S.OnLooksChanged(function()
					for _, view in pairs(views) do
						if view.Refresh then
							view.Refresh()
						end
					end
				end)
			end
		end)
	end
end

-- The settings, a group per feature, shown alike in our window and in EllesmereUI: { title, rows = { row, ... } }, where
-- a row is { label, get, set }. The first one turns the feature on or off, the rest are its own. A row with help = "..."
-- is a list of texts with a box each, instead of a switch: get() gives them all, set(i, text) saves one. The last group
-- is the minimap icon's.
function UI.SettingGroups()
	local groups = {}
	for _, m in ipairs(ns.Core:Modules()) do
		if not m.spec.core then
			local name = m.name
			local title = m.spec.title or m.spec.page and m.spec.page.title or name
			local rows = {
				{
					m.spec.use or L.USE_FMT:format(title),
					function()
						return ns.Core:IsEnabled(name)
					end,
					function(on)
						ns.Core:SetEnabled(name, on)
						UI.Window.Refresh()
						if nothingOn() then
							UI.Toast(L.ALL_OFF)
						end
					end,
				},
			}
			for _, row in ipairs(m.spec.settings or {}) do
				rows[#rows + 1] = row
			end
			groups[#groups + 1] = { title = title, rows = rows }
		end
	end
	if #groups == 0 then
		groups[1] = { title = L.NO_FEATURES_SHORT, rows = {} }
	end
	groups[#groups + 1] = { title = L.MINIMAP, rows = { UI.MINIMAP_ROW } }
	return groups
end

-- Everything on one page. EllesmereUI keeps its own sidebar sections, and their on/off buttons, to itself, so the
-- switches are on the page.
local function euiPage()
	return {
		key = "addons",
		title = L.GUILD_ADDONS,
		pages = { L.GUILD_ADDONS },
		buildPage = function(_, parent, yOffset)
			local W, y = EllesmereUI.Widgets, yOffset
			local searching = EllesmereUI.IsSearchPrebuild and EllesmereUI.IsSearchPrebuild()
			for _, group in ipairs(UI.SettingGroups()) do
				local _, h = W:SectionHeader(parent, group.title, y)
				y = y - h
				for _, row in ipairs(group.rows) do
					if not row.help then
						_, h = W:Toggle(parent, row[1], y, row[2], row[3])
						y = y - h
					elseif not searching then -- that pass only wants labels, and this is a real frame
						local pad = EllesmereUI.CONTENT_PAD or 45
						local box = UI.Widgets.makeTextFields(parent, row)
						box:SetPoint("TOPLEFT", parent, "TOPLEFT", pad + 20, y - 12)
						box:SetPoint("RIGHT", parent, "RIGHT", -pad - 20, 0)
						y = y - box:GetHeight() - 24
					end
				end
			end
			return math.abs(y)
		end,
	}
end

function UI.Init()
	UI.SkinRegister()
	xpcall(UI.AttachMinimapIcon, CallErrorHandler) -- Core turns the features on after this, with or without an icon
	if not registered and EllesmereUI and EllesmereUI.RegisterPlugin then
		registered = EllesmereUI.RegisterPlugin(addonName, { label = L.ADDON_TITLE, modules = { euiPage() } })
	end
end

local function inCombat()
	if InCombatLockdown() then
		print(L.IN_COMBAT)
		return true
	end
end

-- Opens the window on a module's page, or on the last one used; filter (optional) goes to that page's view. With every
-- feature off it opens the settings, where they go back on.
function UI.Open(name, filter)
	if inCombat() then
		return
	end
	UI.SetFilter(name, filter)
	if UI.AllOff() then
		UI.OpenSettings()
	else
		UI.Window.Show(name)
	end
end

function UI.Toggle()
	if not inCombat() then
		UI.Window.Toggle()
	end
end

-- EllesmereUI's settings page when it has one, else the window's own settings view.
function UI.OpenSettings()
	if inCombat() then
		return
	end
	if not (registered and EllesmereUI and EllesmereUI.OpenPlugin(addonName, "addons")) then
		UI.Window.ToggleSettings()
	end
end
