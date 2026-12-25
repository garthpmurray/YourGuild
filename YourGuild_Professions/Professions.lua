local addonName, ns = ... -- luacheck: ignore 211
-- Professions module: registers the sync domain "prof", keeps the search index fresh, owns the directory page.
local L, Core = ns.L, ns.Core
local Scan, Index, Page = ns.Prof.Scan, ns.Prof.Index, ns.Prof.Page

local NAME, DOMAIN = "professions", "prof"
local REBUILD_DELAY, SCAN_DELAY = 0.5, 0.5

local rebuildPending, rosterPending, namesPending, scanTimer
local built -- the store the index was last built from

local function rebuild()
	rebuildPending = false
	-- A failed rebuild must not leave a half-built index: Index.Rebuild swaps its tables in only on success.
	local store = ns.DB.Store(DOMAIN)
	local ok, err = pcall(Index.Rebuild, store, ns.Roster, ns.Alts)
	if not ok then
		local handler = geterrorhandler and geterrorhandler()
		if handler then
			handler(err)
		end
		return
	end
	built = store
	Page.Refresh()
end

-- One rebuild per burst of sync records, roster changes or rescans.
local function scheduleRebuild()
	if not rebuildPending and Core:IsEnabled(NAME) then
		rebuildPending = true
		C_Timer.After(REBUILD_DELAY, rebuild)
	end
end

-- Merges the open profession window's recipes into what we stored before; rebuilds only if our record changed.
local function collect()
	local store, me = ns.DB.Store(DOMAIN), UnitGUID("player")
	local own = store and me and store[me]
	local data = Scan.Record(own and own.data)
	if data and not (own and ns.Sync.Hash(data) == own.h) then
		scheduleRebuild()
	end
	return data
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

-- A roster change leaves the store alone: refresh the roster-only browse rows and the visible page. Another guild has
-- another store, though, and at login the guild's name can arrive after the first rebuild. Deferred like rebuild, so other
-- roster listeners (the alts index) have run first.
ns.Roster.OnChange(function()
	if not rosterPending and Core:IsEnabled(NAME) then
		rosterPending = true
		C_Timer.After(REBUILD_DELAY, function()
			rosterPending = false
			if ns.DB.Store(DOMAIN) ~= built then
				return rebuild()
			end
			Index.RefreshRoster(ns.Roster)
			Page.Refresh()
		end)
	end
end)
ns.Roster.OnDeparted(scheduleRebuild) -- SyncWiring drops the departed owner's record
-- Names arrive over many frames: one refresh per burst.
Index.OnNamesLoaded(function()
	if not namesPending and Core:IsEnabled(NAME) then
		namesPending = true
		C_Timer.After(REBUILD_DELAY, function()
			namesPending = false
			Page.Refresh()
		end)
	end
end)

ns.Crafters.OnChange(function()
	if Core:IsEnabled(NAME) then
		Page.Refresh()
	end
end)

local function tooltips() -- the setting is Alt-click's too
	return Core:ModuleDB(NAME).tooltip ~= false
end

Core:RegisterModule(NAME, {
	defaults = { tooltip = true },
	schema = 1,
	page = Page,
	search = true,
	sync = { domain = DOMAIN, collect = collect, apply = scheduleRebuild },
	events = {
		NEW_RECIPE_LEARNED = onListUpdate,
		TRADE_SKILL_SHOW = rescan,
		TRADE_SKILL_LIST_UPDATE = onListUpdate,
		SKILL_LINES_CHANGED = onListUpdate, -- fires on every skill point: debounce like list updates
	},
	onEnable = scheduleRebuild,
	settings = {
		{
			L.TOOLTIP_SETTING,
			tooltips,
			function(on)
				Core:ModuleDB(NAME).tooltip = on and true or false
			end,
		},
	},
	help = {
		column = 1,
		rows = {
			{ "Interface\\Icons\\INV_Misc_Bag_10", L.HELP_WHO, L.HELP_WHO_HOW, when = tooltips },
			{ "Interface\\Icons\\INV_Misc_Herb_10", L.HELP_REAGENT, L.HELP_REAGENT_HOW },
			{ "Interface\\Icons\\Ability_Warrior_BattleShout", L.HELP_ASK, L.HELP_ASK_HOW },
			{
				"Interface\\Icons\\INV_Scroll_06",
				L.HELP_SOURCE,
				L.HELP_SOURCE_HOW,
				when = function()
					return YourGuildSources ~= nil -- an addon of its own, which may be off
				end,
			},
			{ "Interface\\Icons\\INV_Misc_Spyglass_03", L.HELP_SEARCH, L.HELP_SEARCH_HOW },
			{ "Interface\\Icons\\INV_Misc_Book_11", L.HELP_SCHOOL, L.HELP_SCHOOL_HOW },
			{ "Interface\\Icons\\INV_Letter_15", L.HELP_SHARE, L.HELP_SHARE_HOW },
			{ "Interface\\Icons\\INV_Hammer_20", L.HELP_CRAFTER, L.HELP_CRAFTER_HOW, officers = true },
		},
	},
})
