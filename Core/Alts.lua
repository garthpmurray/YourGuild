local addonName, ns = ... -- luacheck: ignore 211

-- Automatic alt links: characters on this account in the same guild, synced as the core domain "alts".
local Alts = {}
ns.Alts = Alts

local MAX_LINKS = 50

local function chars()
	return ns.DB.Root().account.chars
end

-- Lazily built from the synced store: validated once per rebuild, dropped by anything that can change the answer.
local index, cache -- index = { lists = { [owner] = { [guid] = true } }, groups = { [guid] = { [guid] = true } } }

local function invalidate()
	index, cache = nil, nil
end

-- Records the current character, then re-announces our links.
local function record()
	local guid = UnitGUID("player")
	if guid then
		chars()[guid] = { name = UnitName("player"), guild = ns.DB.GuildKey() }
		invalidate()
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

local function build()
	local lists, groups = {}, {}
	for owner, rec in pairs(ns.DB.Store("alts") or {}) do
		local a = type(rec) == "table" and type(rec.data) == "table" and rec.data.a or nil
		if a and validList(a) then
			local set = {}
			for _, g in ipairs(a) do
				set[g] = true
			end
			lists[owner] = set
			set[owner] = true
			for g in pairs(set) do
				groups[g] = groups[g] or {}
				for h in pairs(set) do
					groups[g][h] = true
				end
			end
		end
	end
	index, cache = { lists = lists, groups = groups }, {}
	return index
end

-- All guids linked to `guid` (itself included): every stored record that mentions it, owner and list alike.
function Alts.PlayerOf(guid)
	local idx = index or build()
	local hit = cache[guid]
	if not hit then
		hit = {}
		local ready = ns.Roster.IsReady()
		for g in pairs(idx.groups[guid] or { [guid] = true }) do
			if g == guid or not ready or ns.Roster.Get(g) then
				hit[#hit + 1] = g
			end
		end
		table.sort(hit)
		cache[guid] = hit
	end
	return hit
end

-- The online character of the same player when `guid` itself is offline; lowest guid wins.
-- Only mutual links count: both characters' own records must list the other, so a forged record cannot redirect whispers.
function Alts.OnlineAs(guid)
	local me = ns.Roster.Get(guid)
	if me and me.online then
		return nil
	end
	local lists = (index or build()).lists
	for _, g in ipairs(Alts.PlayerOf(guid)) do
		local r = g ~= guid and ns.Roster.Get(g)
		if r and r.online and lists[guid] and lists[guid][g] and lists[g] and lists[g][guid] then
			return g
		end
	end
end

function Alts.Init()
	ns.Roster.OnChange(invalidate)
	ns.Roster.OnDeparted(invalidate)
	record()
end

ns.Core:RegisterModule("alts", {
	core = true,
	events = {
		PLAYER_GUILD_UPDATE = function(_, unit)
			if unit == nil or unit == "player" then
				record()
			end
		end,
	},
	sync = {
		domain = "alts",
		collect = collect,
		-- Records are validated when the index is built; a new record just drops the index.
		apply = invalidate,
		validate = function(data)
			return validList(data.a)
		end,
	},
})
