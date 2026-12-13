local addonName, ns = ...
local L = ns.L

-- Views and settings. Pages live in UI/Window.lua; EllesmereUI holds only the settings.
-- page.build(parent) -> view: view.SetFilter(f), view.Refresh(), optional view.Focus().
-- spec.settings = { { label, get(), set(on) }, ... } (extra toggles listed on the Settings page).
local UI = { ICON = "Interface\\Icons\\INV_Misc_Book_09" } -- same as the TOC IconTexture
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

-- The settings in groups, shown alike in our window and in EllesmereUI: { key, title, rows = { { label, get, set } } }.
-- First which features are on, then each feature's own.
function UI.SettingGroups()
	local features = { key = "features", title = L.FEATURES, rows = {} }
	local groups = { features }
	for _, m in ipairs(ns.Core:Modules()) do
		if not m.spec.core then
			local name = m.name
			local title = m.spec.page and m.spec.page.title or name
			features.rows[#features.rows + 1] = {
				title,
				function()
					return ns.Core:IsEnabled(name)
				end,
				function(on)
					ns.Core:SetEnabled(name, on)
					UI.Window.Refresh()
				end,
			}
			if m.spec.settings then
				groups[#groups + 1] = { key = name, title = title, rows = m.spec.settings }
			end
		end
	end
	return groups
end

-- One EllesmereUI page per group, together in our section of its panel.
local function euiPages()
	local out = {}
	for i, group in ipairs(UI.SettingGroups()) do
		out[i] = {
			key = group.key,
			title = group.title,
			pages = { group.title },
			buildPage = function(_, parent, yOffset)
				local W, y = EllesmereUI.Widgets, yOffset
				local _, h = W:SectionHeader(parent, #group.rows > 0 and group.title or L.NO_FEATURES_SHORT, y)
				y = y - h
				for _, row in ipairs(group.rows) do
					_, h = W:Toggle(parent, row[1], y, row[2], row[3])
					y = y - h
				end
				return math.abs(y)
			end,
		}
	end
	return out
end

function UI.Init()
	UI.SkinRegister()
	if not registered and EllesmereUI and EllesmereUI.RegisterPlugin then
		registered = EllesmereUI.RegisterPlugin(addonName, { label = L.ADDON_TITLE, modules = euiPages() })
	end
end

local function inCombat()
	if InCombatLockdown() then
		print(L.IN_COMBAT)
		return true
	end
end

-- Opens the window on a module's page, or on the last one used; filter (optional) goes to that page's view.
function UI.Open(name, filter)
	if inCombat() then
		return
	end
	UI.SetFilter(name, filter)
	UI.Window.Show(name)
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
	if not (registered and EllesmereUI and EllesmereUI.OpenPlugin(addonName, "features")) then
		UI.Window.ToggleSettings()
	end
end
