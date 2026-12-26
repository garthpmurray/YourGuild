local CORE = { "YourGuild/Locales/enUS.lua", "YourGuild/UI/Help.lua" }

-- The core's help with these modules; officer = whether the player is one.
local function load(t, modules, officer)
	local ns = {
		UI = { ICON = "icon" },
		Crafters = {
			IsOfficer = function(guid)
				return officer == true and guid == "me"
			end,
		},
		Core = {
			Modules = function()
				return modules
			end,
			IsEnabled = function(_, name)
				return name ~= "off"
			end,
		},
	}
	return t.load(CORE, {
		UnitGUID = function()
			return "me"
		end,
	}, ns)
end

local function module(name, column, ...)
	return { name = name, spec = { page = { title = name }, help = { column = column, rows = { ... } } } }
end

local function searching(name)
	return { name = name, spec = { search = true } }
end

local OPEN = { "icon", "Sort", "{Click} it" }
local OFFICER = { "icon", "Choose", "{Right-click} them", officers = true }

local function titles(groups)
	local out = {}
	for i, group in ipairs(groups) do
		out[i] = group.title .. ":" .. group.column
	end
	return table.concat(out, " ")
end

-- What a feature addon registers as its help, from its real files.
local function feature(t, folder, file, parts, stubs)
	local spec
	local ns = t.load({ "YourGuild/Locales/enUS.lua" }, nil, parts)
	ns.UI = { ICON = "icon" }
	ns.Core = {
		RegisterModule = function(_, _, s)
			spec = s
		end,
		ModuleDB = function()
			return stubs.db
		end,
	}
	t.load({ folder .. "/Locales/enUS.lua", folder .. "/" .. file }, stubs, ns)
	return spec.help
end

local function nothing() end

local function mapHelp(t)
	return feature(t, "YourGuild_Map", "Map.lua", { Map = { Share = {}, Dots = { Wanted = nothing } } })
end

local function features(t, stubs)
	return feature(t, "YourGuild_Roster", "Members.lua", { Members = { Log = {}, Welcome = {}, Page = {} } }),
		feature(t, "YourGuild_Professions", "Professions.lua", {
			Prof = { Scan = {}, Index = { OnNamesLoaded = nothing }, Page = {} },
			Roster = { OnChange = nothing, OnDeparted = nothing },
			Crafters = { OnChange = nothing },
		}, stubs)
end

-- README tasks that Help leaves out, as the answer is on screen where you need it.
local ON_SCREEN = {
	["Find an officer"] = "the crown by their name",
	["See if a crafter's cooldown is over"] = "ready, or the time left, under Made by",
	["See profession levels"] = "in a player's details",
	["See who has the addon"] = "our icon in a player's details",
}

return {
	test_help_features = function(t)
		local roster, professions = features(t)
		t.eq(roster.column, 2)
		t.eq(professions.column, 1)
		local officers = {}
		for _, help in ipairs({ roster, professions }) do
			for _, row in ipairs(help.rows) do
				t.ok(row[1]:find("^Interface\\Icons\\"), "no icon for " .. tostring(row[2]))
				for i = 2, 3 do
					t.ok(not row[i]:find("^[%u_]+$"), "no text for " .. row[i]) -- a missing one is its own key
				end
				officers[#officers + 1] = row.officers and row[2]
			end
		end
		t.eq(table.concat(officers, ", "), "See who invited, promoted or removed someone, Make someone a guild crafter")
	end,
	test_help_roster_alone = function(t)
		local roster = features(t)
		for _, row in ipairs(roster.rows) do
			for i = 2, 3 do
				t.ok(
					not row[i]:find("Professions") and not row[i]:find("Guild crafters"),
					"needs Professions: " .. row[i]
				)
			end
		end
	end,
	test_help_readme = function(t)
		local known = {}
		local function add(rows)
			for _, row in ipairs(rows) do
				known[row[2]] = true
			end
		end
		add(load(t, { searching("find") }).UI.HelpGroups()[1].rows)
		local roster, professions = features(t)
		add(roster.rows)
		add(professions.rows)
		add(mapHelp(t).rows)
		local file = assert(io.open("README.md"))
		local use = file:read("*a"):match("\n## Use\n(.-)\n#")
		file:close()
		local seen = 0
		for task in use:gmatch("\n| ([^|]-) |") do
			if task ~= "To do this" then
				seen = seen + 1
				task = task:gsub(" %(officers%)$", "")
				t.ok(known[task] or ON_SCREEN[task], "not in Help: " .. task)
			end
		end
		t.ok(seen > 15, "found only " .. seen .. " tasks in the README")
	end,
	test_help_groups = function(t)
		local ns =
			load(t, { module("Roster", 2, OPEN, OFFICER), module("Professions", 1, OPEN), searching("find") }, true)
		local groups = ns.UI.HelpGroups()
		t.eq(titles(groups), "General:1 Roster:2 Professions:1 Officers:2")
		t.eq(#groups[1].rows, 4)
		t.eq(#groups[2].rows, 1, "an officer's row leaves its feature's group")
		t.eq(groups[2].rows[1], OPEN)
		t.eq(groups[4].rows[1], OFFICER)
	end,
	test_help_members = function(t)
		local ns = load(t, { module("Roster", 2, OPEN, OFFICER) }, false)
		local groups = ns.UI.HelpGroups()
		t.eq(titles(groups), "General:1 Roster:2")
		t.eq(#groups[2].rows, 1)
	end,
	test_help_map = function(t)
		local help = mapHelp(t)
		for i = 2, 3 do
			t.ok(not help.rows[1][i]:find("^[%u_]+$"), "no text for " .. help.rows[1][i])
		end
		local map = { name = "map", spec = { title = "Map", help = help } } -- it has no page to take a title from
		t.eq(titles(load(t, { map }).UI.HelpGroups()), "General:1 Map:2")
	end,
	test_help_no_officer_rows = function(t)
		t.eq(titles(load(t, { module("Roster", 2, OPEN) }, true).UI.HelpGroups()), "General:1 Roster:2")
	end,
	test_help_module_off = function(t)
		local ns = load(t, { module("off", 1, OPEN, OFFICER), { name = "alts", spec = { core = true } } }, true)
		t.eq(titles(ns.UI.HelpGroups()), "General:1")
	end,
	test_help_find_needs_search = function(t)
		for _, modules in ipairs({ {}, { searching("off") } }) do
			local rows = load(t, modules).UI.HelpGroups()[1].rows
			t.eq(#rows, 3)
			for _, row in ipairs(rows) do
				t.ok(row[2] ~= "Find who can make something", "nothing can search")
			end
		end
	end,
	test_help_professions_rows = function(t)
		local function rows(stubs)
			local _, professions = features(t, stubs)
			local feat = { name = "professions", spec = { page = { title = "P" }, help = professions } }
			local out = {}
			for _, row in ipairs(load(t, { feat }).UI.HelpGroups()[2].rows) do
				out[row[2]] = true
			end
			return out
		end
		local who, source = "See who can make an item", "See where a recipe comes from"
		local all = rows({ db = {}, YourGuildSources = {} })
		t.ok(all[who] and all[source], "both show when they work")
		local bare = rows({ db = { tooltip = false } })
		t.ok(not bare[who], "the setting turns Alt-click off too")
		t.ok(not bare[source], "no sources without their addon")
		t.ok(bare["See how a reagent is made"], "the rest stays")
	end,
	test_help_format = function(t)
		local format = load(t, {}).UI.Help.Format
		t.eq(format("{Right-click} them"), "|cffffd100Right-click|cffb3b3b3 them")
		t.eq(format("Pick {one}, {two}"), "Pick |cffffd100one|cffb3b3b3, |cffffd100two|cffb3b3b3")
		t.eq(format("Look under its name"), "Look under its name")
		t.eq(select("#", format("{x}")), 1)
	end,
}
