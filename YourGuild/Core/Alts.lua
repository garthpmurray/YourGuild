local addonName, ns = ... -- luacheck: ignore 211

-- Automatic alt links: characters on this account in the same guild, and which of them is the main, synced as the core
-- domain "alts": { a = { guid }, m = guid | nil }.
local Alts = {}
ns.Alts = Alts

local MAX_LINKS = 50

local function chars()
	return ns.DB.Root().account.chars
end

-- Lazily built from the synced store: validated once per rebuild, dropped by anything that can change the answer.
local index, cache -- index = { lists = { [owner] = { [guid] = true } }, groups = { [guid] = { [guid] = true } }, mains = { [owner] = { guid, ts } } }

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
	local main = (ns.DB.Root().account.mains or {})[key]
	local known = main and chars()[main]
	return { a = a, m = known and known.guild == key and main or nil }
end

local function build()
	local lists, groups, mains = {}, {}, {}
	for owner, rec in pairs(ns.DB.Store("alts") or {}) do
		local a = type(rec) == "table" and type(rec.data) == "table" and rec.data.a or nil
		if a and validList(a) then
			local set = {}
			for _, g in ipairs(a) do
				set[g] = true
			end
			lists[owner] = set
			set[owner] = true
			if set[rec.data.m] then -- only one of the player's own characters
				mains[owner] = { guid = rec.data.m, ts = type(rec.ts) == "number" and rec.ts or 0 }
			end
			for g in pairs(set) do
				groups[g] = groups[g] or {}
				for h in pairs(set) do
					groups[g][h] = true
				end
			end
		end
	end
	index, cache = { lists = lists, groups = groups, mains = mains }, {}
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

-- The main among one player's characters (a PlayerOf list): the newest choice any of them made, else the highest level.
function Alts.Main(guids)
	local mains, among = (index or build()).mains, {}
	for _, g in ipairs(guids) do
		among[g] = true
	end
	local chosen, best, top
	for _, g in ipairs(guids) do
		local choice = mains[g]
		if choice and among[choice.guid] and (not chosen or choice.ts > chosen.ts) then
			chosen = choice
		end
		local level = (ns.Roster.Get(g) or {}).level or 0
		if not best or level > top then
			best, top = g, level
		end
	end
	return chosen and chosen.guid or best
end

-- True for a character of this account in the current guild.
function Alts.IsMine(guid)
	local c = chars()[guid]
	return c ~= nil and c.guild == ns.DB.GuildKey()
end

function Alts.SetMain(guid)
	local key = ns.DB.GuildKey()
	if not (key and Alts.IsMine(guid)) then
		return
	end
	local account = ns.DB.Root().account
	account.mains = account.mains or {}
	account.mains[key] = guid
	ns.SyncWiring.Refresh("alts")
	invalidate()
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
			return validList(data.a) and (data.m == nil or type(data.m) == "string")
		end,
	},
})
