local addonName, ns = ... -- luacheck: ignore 211

-- Automatic alt links: characters on this account in the same guild, synced as the core domain "alts".
local Alts = {}
ns.Alts = Alts

local MAX_LINKS = 50

local function chars()
	return ns.DB.Root().account.chars
end

-- Records the current character, then re-announces our links.
local function record()
	local guid = UnitGUID("player")
	if guid then
		chars()[guid] = { name = UnitName("player"), guild = ns.DB.GuildKey() }
		ns.SyncWiring.Refresh("alts")
	end
end

local function validList(a)
	if type(a) ~= "table" or #a > MAX_LINKS then
		return false
	end
	for _, g in ipairs(a) do
		if type(g) ~= "string" then
			return false
		end
	end
	return true
end

local function collect()
	local key = ns.DB.GuildKey()
	if not key then
		return nil
	end
	local me, a = UnitGUID("player"), {}
	for guid, c in pairs(chars()) do
		if guid ~= me and c.guild == key then
			a[#a + 1] = guid
		end
	end
	table.sort(a)
	return { a = a }
end

-- All guids linked to `guid` (itself included): every stored record that mentions it, owner and list alike.
function Alts.PlayerOf(guid)
	local set = { [guid] = true }
	for owner, rec in pairs(ns.DB.Store("alts") or {}) do
		local a = type(rec) == "table" and type(rec.data) == "table" and rec.data.a or nil
		if a and validList(a) then
			local hit = owner == guid
			for _, g in ipairs(a) do
				hit = hit or g == guid
			end
			if hit then
				set[owner] = true
				for _, g in ipairs(a) do
					set[g] = true
				end
			end
		end
	end
	local out, ready = {}, ns.Roster.IsReady()
	for g in pairs(set) do
		if g == guid or not ready or ns.Roster.Get(g) then
			out[#out + 1] = g
		end
	end
	table.sort(out)
	return out
end

-- The online character of the same player when `guid` itself is offline; lowest guid wins.
function Alts.OnlineAs(guid)
	local me = ns.Roster.Get(guid)
	if me and me.online then
		return nil
	end
	for _, g in ipairs(Alts.PlayerOf(guid)) do
		local r = g ~= guid and ns.Roster.Get(g)
		if r and r.online then
			return g
		end
	end
end

function Alts.Init()
	record()
end

ns.Core:RegisterModule("alts", {
	core = true,
	events = { PLAYER_GUILD_UPDATE = record },
	sync = {
		domain = "alts",
		collect = collect,
		-- Records are validated where they are read (PlayerOf), so there is nothing to do on apply.
		apply = function() end,
	},
})
