-- What YourGuild_Sources says about a recipe, against made-up places and recipes.
local MAPS = {
	[1419] = "Blasted Lands",
	[1453] = "Stormwind City",
	[1454] = "Orgrimmar",
	[1455] = "Ironforge",
	[1457] = "Darnassus",
	[1] = "Elwynn Forest",
	[2] = "Westfall",
	[3] = "Duskwood",
	[4] = "Wetlands",
	[5] = "Blackrock Depths",
}
local PLACES = {
	{ "A", 1453, "Alliance" },
	{ "B", 1455, "Alliance" },
	{ "C", 1455, "" },
	{ "D", 1457, "Alliance" },
	{ "E", 1, "" },
	{ "F", 2, "" },
	{ "G", 3, "" },
	{ "H", 4, "" },
	{ "I", 1454, "Horde" },
	{ "Nina Lightbrew", 1419, "Alliance" },
	{ "Nina Lightbrew", 1419, "" },
	{ "Grizzle", 5, "" },
	{ "Grizzle", 0, "" },
	{ "J", 99, "" },
	{ "Gharash", 1454, "Horde" },
	{ "Elixir of Pain", 0, "" },
	{ "Another", 0, "Alliance" },
	{ "Back to the Grind", 0, "Horde" },
	{ "", 0, "" }, -- 19: the name isn't known
}

local function boot(t, recipe, opts)
	opts = opts or {}
	local side = opts.side or "Alliance"
	return t.load({ "YourGuild_Sources/Locales/enUS.lua", "YourGuild_Sources/Sources.lua" }, {
		C_Map = {
			GetMapInfo = function(id)
				return MAPS[id] and { name = MAPS[id] }
			end,
		},
		C_TradeSkillUI = {
			GetTradeSkillDisplayName = function()
				return not opts.noProfession and "Alchemy" or nil
			end,
		},
		UnitFactionGroup = function()
			if side ~= "unknown" then
				return side, side
			end
		end,
		FACTION_ALLIANCE = opts.alliance,
	}, { Places = PLACES, Recipes = { [7] = recipe } }).Api
end

local CASES = {
	with_profession = { { line = 171 }, "Learned with Alchemy" },
	one_zone = { { trainers = { 2, 3 } }, "Trained in Ironforge" },
	two_zones = { { trainers = { 1, 2 } }, "Trained in Stormwind City and Ironforge" },
	three_zones = { { trainers = { 1, 2, 4 } }, "Trained in Stormwind City, Ironforge and Darnassus" },
	many_zones = {
		{ trainers = { 1, 2, 3, 4, 5, 6, 7, 8 } },
		"Trained in Stormwind City, Ironforge, Darnassus and 4 more",
	},
	vendor = { { vendors = { 10 } }, "Sold by Nina Lightbrew in Blasted Lands" },
	drop = { { drop = 12 }, "Drops from Grizzle in Blackrock Depths" },
	drop_once = { { drop = 12, once = true }, "Seen dropping from Grizzle in Blackrock Depths" },
	drop_no_place = { { drop = 13 }, "Drops from Grizzle" },
	quest = { { quests = { 16, 17 } }, "Quest: Elixir of Pain" },
	usable_quest_first = { { quests = { 18, 17 } }, "Quest: Another" },
	only_other_side_quest = { { quests = { 18 } }, "Quest: Back to the Grind (Horde)" },
	drop_before_other_side_quest = { { quests = { 18 }, drop = 12 }, "Drops from Grizzle in Blackrock Depths" },
	other_side_left_out = { { trainers = { 2, 9 } }, "Trained in Ironforge" },
	only_other_side = { { trainers = { 9 } }, "Trained in Orgrimmar (Horde)" },
	only_other_side_vendor = { { vendors = { 15 } }, "Sold by Gharash in Orgrimmar (Horde)" },
	usable_vendor_first = { { vendors = { 15, 10 } }, "Sold by Nina Lightbrew in Blasted Lands" },
	usable_beats_other_side = { { trainers = { 9 }, drop = 12 }, "Drops from Grizzle in Blackrock Depths" },
	no_side_shows_for_all = { { vendors = { 11 } }, "Sold by Nina Lightbrew in Blasted Lands" },
	easiest_first = { { trainers = { 2 }, vendors = { 10 }, quests = { 16 }, drop = 12 }, "Trained in Ironforge" },
	vendor_before_quest = { { vendors = { 10 }, quests = { 16 } }, "Sold by Nina Lightbrew in Blasted Lands" },
	quest_before_drop = { { quests = { 16 }, drop = 12 }, "Quest: Elixir of Pain" },
	vendor_without_a_name = { { vendors = { 19 } }, "Sold by a vendor" },
	drop_without_a_name = { { drop = 19 }, "Drops from enemies" },
	quest_without_a_name = { { quests = { 19 } }, "Quest reward" },
	world_drop = { { world = true }, "World drop" },
	quest_before_world_drop = { { quests = { 16 }, world = true }, "Quest: Elixir of Pain" },
	world_drop_before_other_side = { { trainers = { 9 }, world = true }, "World drop" },
	zone_without_a_name = { { trainers = { 14 } }, "Taught by a trainer" },
	profession_without_a_name = { { line = 171 }, "Learned with the profession", { noProfession = true } },
	no_player_side_yet = { { trainers = { 9 } }, "Trained in Orgrimmar", { side = "unknown" } },
	side_in_the_players_language = {
		{ trainers = { 1 } },
		"Trained in Stormwind City (Allianz)",
		{ side = "Horde", alliance = "Allianz" },
	},
	only_item_known = { { item = 5 }, nil },
}

local tests = {
	unknown_recipe = function(t)
		t.eq(boot(t, {}).Text(8), nil)
	end,
	link = function(t)
		t.eq(boot(t, { item = 19776 }).Link(7), "https://www.wowhead.com/forever/item=19776")
		t.eq(boot(t, { line = 171 }).Link(7), "https://www.wowhead.com/forever/spell=7")
		t.eq(boot(t, {}).Link(7183), "https://www.wowhead.com/forever/spell=7183")
	end,
	real_data = function(t)
		local data = t.load({ "YourGuild_Professions/Catalog.lua", "YourGuild_Sources/Data.lua" })
		local api = t.load({ "YourGuild_Sources/Locales/enUS.lua", "YourGuild_Sources/Sources.lua" }, {
			C_Map = {
				GetMapInfo = function()
					return { name = "Zone" }
				end,
			},
			C_TradeSkillUI = {
				GetTradeSkillDisplayName = function()
					return "Profession"
				end,
			},
			UnitFactionGroup = function()
				return "Alliance", "Alliance"
			end,
		}, { Places = data.Places, Recipes = data.Recipes }).Api
		local known = 0
		for recipe in pairs(data.Prof.CatalogLine) do
			local text = api.Text(recipe)
			if text then
				known = known + 1
				t.ok(not text:find("nil") and not text:find("%%"), recipe .. ": " .. text)
			end
		end
		t.ok(known >= 1900, known .. " recipes have a source")
	end,
}
for name, case in pairs(CASES) do
	tests[name] = function(t)
		t.eq(boot(t, case[1], case[3]).Text(7), case[2])
	end
end
return tests
