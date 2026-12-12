local addonName, ns = ... -- luacheck: ignore 211
-- Professions module: registers the sync domain "prof", keeps the search index fresh, owns the directory page.
local L, Core = ns.L, ns.Core
local Scan, Index, Page = ns.Prof.Scan, ns.Prof.Index, ns.Prof.Page

local NAME, DOMAIN = "professions", "prof"
local REBUILD_DELAY, SCAN_DELAY = 0.5, 2

local rebuildPending, scanTimer

local function rebuild()
	rebuildPending = false
	-- A failed rebuild must not leave a half-built index: Index.Rebuild swaps its tables in only on success.
	local ok, err = pcall(Index.Rebuild, ns.DB.Store(DOMAIN), ns.Roster, ns.Alts)
	if not ok then
		local handler = geterrorhandler and geterrorhandler()
		if handler then
			handler(err)
		end
		return
	end
	Page.Refresh()
end

-- One rebuild per burst of sync records, roster changes or rescans.
local function scheduleRebuild()
	if not rebuildPending and Core:IsEnabled(NAME) then
		rebuildPending = true
		C_Timer.After(REBUILD_DELAY, rebuild)
	end
end

local function ownRecord()
	local store, me = ns.DB.Store(DOMAIN), UnitGUID("player")
	local rec = store and me and store[me]
	return rec and rec.data
end

-- Merges the open profession window's recipes into what we stored before.
local function collect()
	scheduleRebuild()
	return Scan.Record(ownRecord())
end

local function rescan()
	ns.SyncWiring.Refresh(NAME)
end

local function onListUpdate()
	if scanTimer then
		scanTimer:Cancel()
	end
	scanTimer = C_Timer.NewTimer(SCAN_DELAY, function()
		scanTimer = nil
		rescan()
	end)
end

ns.Roster.OnChange(scheduleRebuild)
ns.Roster.OnDeparted(scheduleRebuild)
Index.OnNamesLoaded(Page.Refresh)

Core:RegisterModule(NAME, {
	defaults = { tooltip = true },
	schema = 1,
	page = Page,
	sync = { domain = DOMAIN, collect = collect, apply = scheduleRebuild, validate = Index.Valid },
	events = {
		TRADE_SKILL_SHOW = rescan,
		TRADE_SKILL_LIST_UPDATE = onListUpdate,
		SKILL_LINES_CHANGED = rescan,
	},
	onEnable = scheduleRebuild,
	settings = {
		{
			L.TOOLTIP_SETTING,
			function()
				return Core:ModuleDB(NAME).tooltip ~= false
			end,
			function(on)
				Core:ModuleDB(NAME).tooltip = on and true or false
			end,
		},
	},
})
