local addonName, ns = ...
local L = ns.L

-- Hosts: "eui" (EllesmereUI plugin, public API only) or "window" (UI/Window.lua).
-- Optional spec fields used here: page.header(headerFrame, width, host) -> height (EllesmereUI header, e.g. a search box),
-- page.build(parent, host) -> view: view.SetFilter(f), view.Refresh(), optional view.height (EllesmereUI page height, default 480).
-- spec.settings = { { label, get(), set(on) }, ... } (extra toggles listed on the Settings page).
local UI = {}
ns.UI = UI

local host, registered
local views, pending, holders, heights = {}, {}, {}, {}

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

function UI.Host()
	return host
end

-- Builds a module's page once and applies a filter that arrived before it existed.
function UI.BuildView(name, parent, hostInfo)
	if views[name] then
		return views[name]
	end
	local view
	for _, m in ipairs(ns.Core:Modules()) do
		if m.name == name and m.spec.page then
			view = m.spec.page.build(parent, hostInfo)
		end
	end
	views[name] = view
	UI.SetFilter(name, pending[name])
	pending[name] = nil
	return view
end

function UI.SetFilter(name, filter)
	local view = views[name]
	if filter ~= nil then
		if view then
			view.SetFilter(filter)
		else
			pending[name] = filter
		end
	end
end

-- Toggles shown on the Settings page, shared by both hosts: { label, get, set }.
function UI.SettingRows()
	local rows = {}
	for _, m in ipairs(ns.Core:Modules()) do
		if not m.spec.core then
			local name = m.name
			rows[#rows + 1] = {
				m.spec.page and m.spec.page.title or name,
				function()
					return ns.Core:IsEnabled(name)
				end,
				function(on)
					ns.Core:SetEnabled(name, on)
				end,
			}
			for _, row in ipairs(m.spec.settings or {}) do
				rows[#rows + 1] = row
			end
		end
	end
	return rows
end

local function euiModule(m)
	local page, name = m.spec.page, m.name
	local header = page.header
		and function(frame, width)
			if EllesmereUI.IsSearchPrebuild() then
				return 0
			end
			return page.header(frame, width, { kind = "eui", width = width }) or 0
		end
	local mod = {
		key = name,
		title = page.title,
		pages = { page.title },
		buildPage = function(_, parent, yOffset)
			if EllesmereUI.IsSearchPrebuild() then
				return math.abs(yOffset) -- no side effects during the search pass
			end
			-- EllesmereUI may call buildPage again for the same page: keep one holder and re-anchor it into the new parent.
			local holder = holders[name]
			if holder then
				holder:SetParent(parent)
				holder:ClearAllPoints()
			else
				holder = CreateFrame("Frame", nil, parent)
				holders[name] = holder
			end
			holder:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, yOffset)
			holder:SetPoint("RIGHT", parent, "RIGHT")
			if not views[name] then
				local view = UI.BuildView(name, holder, { kind = "eui", width = parent:GetWidth() })
				heights[name] = view and type(view.height) == "number" and view.height or 480
				holder:SetHeight(heights[name])
			end
			-- EllesmereUI shows a header only when the page sets it while building; getHeaderBuilder just restores it.
			if header and EllesmereUI.SetContentHeader then
				EllesmereUI:SetContentHeader(header)
			end
			return math.abs(yOffset) + heights[name]
		end,
	}
	if header then
		mod.getHeaderBuilder = function()
			return header
		end
	end
	return mod
end

local function euiSettings()
	return {
		key = "settings",
		title = L.SETTINGS,
		pages = { L.SETTINGS },
		buildPage = function(_, parent, yOffset)
			local W, y = EllesmereUI.Widgets, yOffset
			local _, h = W:SectionHeader(parent, L.MODULES, y)
			y = y - h
			for _, row in ipairs(UI.SettingRows()) do
				_, h = W:Toggle(parent, row[1], y, row[2], row[3])
				y = y - h
			end
			return math.abs(y)
		end,
	}
end

function UI.Init()
	if EllesmereUI and EllesmereUI.RegisterPlugin then
		host = "eui"
		if not registered then
			local modules = {}
			for _, m in ipairs(UI.PagedModules()) do
				modules[#modules + 1] = euiModule(m)
			end
			modules[#modules + 1] = euiSettings()
			registered = EllesmereUI.RegisterPlugin(addonName, { label = L.ADDON_TITLE, modules = modules })
		end
	else
		host = "window"
		ns.UI.Window.Init()
	end
end

-- Opens the addon on a module's page; filter (optional) goes to that page's view.
function UI.Open(name, filter)
	if InCombatLockdown() then
		print(L.IN_COMBAT)
		return
	end
	UI.SetFilter(name, filter)
	if host == "eui" then
		EllesmereUI.OpenPlugin(addonName, name)
	else
		UI.Window.Show(name)
	end
end

function UI.Toggle()
	if InCombatLockdown() then
		print(L.IN_COMBAT)
		return
	end
	if host == "eui" then
		EllesmereUI.OpenPlugin(addonName)
	else
		UI.Window.Toggle()
	end
end
