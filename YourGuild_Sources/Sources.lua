-- Says where a recipe comes from. It needs no other addon, and other addons use it through the global YourGuildSources.
local _, ns = ...
local L = ns.L

local MAX_ZONES = 3
local WOWHEAD = "https://www.wowhead.com/forever/%s=%d"

local function zoneName(place)
	local info = place[2] > 0 and C_Map.GetMapInfo(place[2])
	return info and info.name
end

-- "Grizzle in Blackrock Depths", or the name alone when the place isn't known. Without a name: what to call it.
local function nameIn(place, unnamed)
	if place[1] == "" then
		return unnamed
	end
	local zone = zoneName(place)
	return zone and L.IN_FMT:format(place[1], zone) or place[1]
end

-- The places the player can use or, with others, the other side's. Until the game knows the player's side, all are theirs.
local function forSide(numbers, others)
	local side = UnitFactionGroup("player")
	local out = {}
	for _, number in ipairs(numbers or {}) do
		local place = ns.Places[number]
		local usable = place[3] == "" or not side or place[3] == side
		if usable ~= others then
			out[#out + 1] = place
		end
	end
	return out
end

local function trainerText(places)
	local zones, seen = {}, {}
	for _, place in ipairs(places) do
		local zone = zoneName(place)
		if zone and not seen[zone] then
			seen[zone] = true
			zones[#zones + 1] = zone
		end
	end
	if #zones == 0 then
		return L.TRAINED
	end
	local more = #zones - MAX_ZONES
	if more > 0 then
		return L.TRAINED_IN_FMT:format(L.MORE_FMT:format(table.concat(zones, ", ", 1, MAX_ZONES), more))
	end
	local last = table.remove(zones)
	return L.TRAINED_IN_FMT:format(#zones > 0 and L.AND_FMT:format(table.concat(zones, ", "), last) or last)
end

-- Who teaches, sells or rewards it on one side, easiest first.
local function given(recipe, others)
	local text, place
	local trainers, vendors = forSide(recipe.trainers, others), forSide(recipe.vendors, others)
	local quests = forSide(recipe.quests, others)
	if trainers[1] then
		text, place = trainerText(trainers), trainers[1]
	elseif vendors[1] then
		text, place = L.SOLD_FMT:format(nameIn(vendors[1], L.A_VENDOR)), vendors[1]
	elseif quests[1] then
		place = quests[1]
		text = place[1] ~= "" and L.QUEST_FMT:format(place[1]) or L.QUEST
	end
	if place and others then
		local side = place[3] == "Horde" and FACTION_HORDE or place[3] == "Alliance" and FACTION_ALLIANCE or place[3]
		text = L.SIDE_FMT:format(text, side)
	end
	return text
end

-- The line to show, easiest source first; nil when none is known. What only the other side can use comes last.
local function Text(recipeID)
	local recipe = ns.Recipes[recipeID]
	if not recipe then
		return nil
	end
	if recipe.line then
		local profession = C_TradeSkillUI.GetTradeSkillDisplayName(recipe.line)
		return profession and profession ~= "" and L.WITH_FMT:format(profession) or L.WITH_PROFESSION
	end
	local text = given(recipe, false)
	if not text and recipe.drop then
		text = (recipe.once and L.SEEN_FMT or L.DROPS_FMT):format(nameIn(ns.Places[recipe.drop], L.ENEMIES))
	end
	if not text and recipe.world then
		text = L.WORLD
	end
	return text or given(recipe, true)
end

-- The Wowhead page of the item that teaches the recipe, or of the recipe when there is none.
local function Link(recipeID)
	local recipe = ns.Recipes[recipeID]
	if recipe and recipe.item then
		return WOWHEAD:format("item", recipe.item)
	end
	return WOWHEAD:format("spell", recipeID)
end

YourGuildSources = { Text = Text, Link = Link }
ns.Api = YourGuildSources -- for the tests
