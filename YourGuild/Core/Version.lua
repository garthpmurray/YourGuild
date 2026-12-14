local addonName, ns = ...

-- Tells the player when a guildmate has a newer version: each copy shares its own as the core domain "ver", { v = "1.2.3" },
-- as an addon can't look online. Once per login or reload, in this player's chat window alone.
local DOMAIN, WAIT = "ver", 5 -- seconds: the first records come in a burst
local told, waiting

-- A number to compare by, nil for anything but three plain numbers.
local function rank(v)
	local major, minor, patch = (type(v) == "string" and v or ""):match("^(%d%d?%d?)%.(%d%d?%d?)%.(%d%d?%d?)$")
	return major and major * 1e6 + minor * 1e3 + patch or nil
end

local function mine()
	return C_AddOns.GetAddOnMetadata(addonName, "Version")
end

local function check()
	waiting = false
	local newest = mine()
	local have = rank(newest)
	if told or not have or InCombatLockdown() then
		return -- after a fight, PLAYER_REGEN_ENABLED asks again
	end
	for _, rec in pairs(ns.DB.Store(DOMAIN) or {}) do
		local v = rec.data and rec.data.v
		if (rank(v) or 0) > rank(newest) then
			newest = v
		end
	end
	if rank(newest) > have then
		told = true
		print(ns.L.UPDATE_FMT:format(newest, mine()))
	end
end

local function later()
	if not (told or waiting) then
		waiting = true
		C_Timer.After(WAIT, check)
	end
end

ns.Domains[DOMAIN] = {
	validate = function(data)
		return rank(data.v) ~= nil and next(data, next(data)) == nil -- v and nothing else
	end,
}

ns.Core:RegisterModule("version", {
	core = true,
	events = { PLAYER_REGEN_ENABLED = later },
	sync = {
		domain = DOMAIN,
		-- Asked for as soon as the guild is known, when what was saved last time may already hold a newer one.
		collect = function()
			later()
			return rank(mine()) and { v = mine() } or nil
		end,
		apply = later,
	},
})
