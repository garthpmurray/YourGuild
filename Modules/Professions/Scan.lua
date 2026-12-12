local addonName, ns = ... -- luacheck: ignore 211

-- Reads our own professions and learned recipes into the record that syncs to the guild.
ns.Prof = ns.Prof or {}
local Scan = {}
ns.Prof.Scan = Scan

-- Recipes across all professions. Records travel the guild channel: at this count a record of random 31-bit ids
-- is about 59 chunks, under Codec.MAX_PARTS (tests/unit/test_scan.lua checks the round trip).
local MAX_TOTAL = 1500

local function usable(v)
	return type(v) == "number" and not issecretvalue(v)
end

-- False for a recipe known to belong to another profession.
local function belongs(id, line)
	local known = ns.Prof.CatalogLine and ns.Prof.CatalogLine[id]
	return known == nil or known == line
end

-- { [skillLineID] = { r = rank, m = maxRank } }, secondary professions included.
function Scan.Professions()
	local p = {}
	local list = { GetProfessions() }
	for i = 1, select("#", GetProfessions()) do
		if list[i] then
			local _, _, rank, max, _, _, line = GetProfessionInfo(list[i])
			if usable(rank) and usable(max) and usable(line) then
				p[line] = { r = rank, m = max }
			end
		end
	end
	return p
end

-- The open profession's skill line, or nil for linked, guild and NPC-crafting views (recipes that aren't ours;
-- none of these three are in the generated API docs) and unreadable values.
function Scan.OwnLine()
	local T = C_TradeSkillUI
	for _, name in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild", "IsNPCCrafting" }) do
		if T[name] and T[name]() then
			return nil
		end
	end
	local base = T.GetBaseProfessionInfo()
	local line = type(base) == "table" and base.professionID
	if type(line) ~= "number" or issecretvalue(line) then
		return nil
	end
	return line
end

-- prev with the open profession's learned recipes replaced; prev itself when nothing usable was read.
function Scan.Recipes(prev)
	local T = C_TradeSkillUI
	local line = Scan.OwnLine()
	-- While the window switches professions the list can still be the previous one's.
	if not line or (T.IsDataSourceChanging and T.IsDataSourceChanging()) then
		return prev
	end
	-- The call Blizzard itself makes (Blizzard_ProfessionsTemplates/Blizzard_Professions.lua:847).
	local ids = T.GetFilteredRecipeIDs()
	local old = type(prev) == "table" and prev[line] or {}
	local recipes, total, n = {}, 0, 0
	for l, r in pairs(type(prev) == "table" and prev or {}) do
		if l ~= line then
			for _ in pairs(r) do
				total = total + 1
			end
		end
	end
	for id, item in pairs(old) do
		recipes[id], total = item, total + 1
	end
	for _, id in ipairs(ids or {}) do
		if usable(id) and belongs(id, line) then
			local info = T.GetRecipeInfo(id)
			if info and info.learned == true then -- == true also skips secret values
				if recipes[id] == nil then
					if total >= MAX_TOTAL then
						break
					end
					total = total + 1
				end
				local schematic = T.GetRecipeSchematic(id, false)
				local item = schematic and schematic.outputItemID
				recipes[id] = usable(item) and item or 0
				n = n + 1
			end
		end
	end
	if n == 0 then -- list still loading, or nothing learned: keep what we stored
		return prev
	end
	-- shortcut: a filtered or searched window may show only some recipes, so scans merge and never remove;
	-- an unlearned recipe lingers until the profession is dropped. Upgrade if a reliable unfiltered full list appears.
	local k = {}
	for l, r in pairs(prev or {}) do
		k[l] = r
	end
	k[line] = recipes
	return k
end

function Scan.Record(prev)
	local p = Scan.Professions()
	-- shortcut: an empty read is treated as "skills not loaded yet", so a player who really drops every profession
	-- keeps the old record until they learn one; upgrade if that matters.
	if next(p) == nil then
		return prev
	end
	local k = {}
	for line, recipes in pairs(Scan.Recipes(prev and prev.k or {})) do
		if p[line] then -- a dropped profession loses its recipes with its p entry
			k[line] = {}
			for id, item in pairs(recipes) do
				if belongs(id, line) then -- also drops what earlier versions stored under the wrong profession
					k[line][id] = item
				end
			end
		end
	end
	return { p = p, k = k }
end
