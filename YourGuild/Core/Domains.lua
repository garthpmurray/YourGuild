local _, ns = ...

-- What each feature syncs, and what a record of it may look like. The core carries all of these, whether or not the
-- feature's own addon is installed, so a guildmate who skips a feature still passes its records on to the rest.
local Domains = {}
ns.Domains = Domains

local function num(v)
	-- NaN fails >= 0; ids are whole numbers in the 31-bit range
	return type(v) == "number" and not issecretvalue(v) and v >= 0 and v < 2 ^ 31 and v % 1 == 0
end

-- True when t has no keys but these two. Anything else would be stored, passed on and saved without being looked at, and a
-- few bytes of tables that share tables can unfold to more than the game can save.
local function only(t, a, b)
	for key in pairs(t) do
		if key ~= a and key ~= b then
			return false
		end
	end
	return true
end

-- Professions: { p = { [skillLine] = { r = rank, m = max } }, k = { [skillLine] = { [recipeID] = itemID } } }
local MAX_PROFS, MAX_RECIPES = 20, 2000 -- per record: records come from any guildmate

-- Sync's gate for a received record: exactly Scan's shape, within these caps, every number a whole id.
local function validProf(data)
	if type(data.p) ~= "table" or type(data.k) ~= "table" or not only(data, "p", "k") then
		return false
	end
	local profs = 0
	for line, rank in pairs(data.p) do
		profs = profs + 1
		if profs > MAX_PROFS or not num(line) or type(rank) ~= "table" or not num(rank.r) or not num(rank.m) then
			return false
		elseif not only(rank, "r", "m") then
			return false
		end
	end
	for line, recipes in pairs(data.k) do
		if data.p[line] == nil or type(recipes) ~= "table" then
			return false
		end
		local n = 0
		for recipeID, itemID in pairs(recipes) do
			n = n + 1
			if n > MAX_RECIPES or not num(recipeID) or not num(itemID) then
				return false
			end
		end
	end
	return true
end

Domains.prof = { validate = validProf, num = num, MAX_PROFS = MAX_PROFS, MAX_RECIPES = MAX_RECIPES }

-- Cooldowns: { c = { [recipeID] = the server time it is ready } }, for recipes seen on cooldown.
local MAX_COOLDOWNS, MAX_WAIT = 100, 30 * 86400

local function validCooldowns(data)
	if type(data.c) ~= "table" or not only(data, "c") then
		return false
	end
	local n, latest = 0, GetServerTime() + MAX_WAIT
	for recipeID, ready in pairs(data.c) do
		n = n + 1
		if n > MAX_COOLDOWNS or not num(recipeID) or not num(ready) or ready > latest then
			return false
		end
	end
	return true
end

Domains.cd = { validate = validCooldowns, MAX = MAX_COOLDOWNS, MAX_WAIT = MAX_WAIT }
