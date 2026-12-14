local addonName, ns = ... -- luacheck: ignore 211

-- Automatic alt links: characters on this account in the same guild, and which of them is the main, synced as the core
-- domain "alts": { a = { guid }, m = guid | nil }.
local Alts = {}
ns.Alts = Alts

local MAX_LINKS, MAX_GUID = 50, 40 -- per record

local function chars()
	return ns.DB.Root().account.chars
end

-- Lazily built from the synced store: validated once per rebuild, dropped by anything that can change the answer.
local index, cache -- index = { lists = { [owner] = { [guid] = true } }, groups = { [guid] = { [guid] = true } }, mains = { [owner] = { guid, ts } },
-- noted = { [guid] = true } }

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

local function validGuid(g)
	return type(g) == "string" and #g <= MAX_GUID
end

local function validList(a)
	if type(a) ~= "table" then
		return false
	end
	local n = 0
	for i, g in pairs(a) do
		n = n + 1
		if n > MAX_LINKS or type(i) ~= "number" or not validGuid(g) then
			return false
		end
	end
	return n == #a -- no gaps
end

-- Sync's gate for a received record: exactly collect's shape.
local function validate(data)
	for key in pairs(data) do
		if key ~= "a" and key ~= "m" then
			return false
		end
	end
	return validList(data.a) and (data.m == nil or validGuid(data.m))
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
	for i = #a, MAX_LINKS + 1, -1 do -- deleted characters stay in the list, and guildmates refuse a longer one
		a[i] = nil
	end
	local main = (ns.DB.Root().account.mains or {})[key]
	local known = main and chars()[main]
	return { a = a, m = known and known.guild == key and main or nil }
end

-- The words of a name or note, lower case: "Daz's alt" -> "daz", "s", "alt".
local function words(s)
	local out = {}
	for w in s:lower():gsub("’", "'"):gmatch("[^%s%p%c]+") do
		out[#out + 1] = w
	end
	return out
end

local MARKS = { alt = true, alts = true, main = true }
local BEFORE = { alt = true, alts = true, main = true, of = true } -- "alt of Daz", "main: Daz"
local AFTER = { alt = true, alts = true, main = true, s = true } -- "Daz alt", "Daz's alt"

-- What a note says: the main it points to, and the alts it lists after "alts" ("alts: Daz, Bo"). In "Daz's alts" and
-- "alts of Daz", Daz is the main. A full name counts anywhere in a note that says alt or main, a first name only beside
-- such a word, and a note that is nothing but a name points to that member.
local function named(note, self, byFull, byFirst)
	local w, marked = words(note), false
	for _, word in ipairs(w) do
		marked = marked or MARKS[word]
	end
	if not marked then
		local whole = byFull[table.concat(w, " ")] or (#w == 1 and byFirst[w[1]])
		return whole and whole ~= self and whole or nil, {}
	end
	local main, list = nil, {}
	local i, listing, after = 1, false, false -- after: the word before was a listed name, so the list goes on
	while w[i] do
		if w[i] == "alts" and w[i + 1] ~= "of" then
			listing = true
		elseif w[i] == "main" then
			listing = false
		end
		local full = w[i + 1] and byFull[w[i] .. " " .. w[i + 1]]
		local beside = BEFORE[w[i - 1]] or AFTER[w[i + 1]] or (listing and after)
		local hit = full or (not MARKS[w[i]] and beside and (byFull[w[i]] or byFirst[w[i]]))
		after = hit and true or (after and w[i] == "and")
		if hit and hit ~= self then
			if listing then
				list[#list + 1] = hit
			else
				main = main or hit
			end
		end
		i = i + (full and 2 or 1)
	end
	return main, list
end

-- { [guid] = the main its guild note points to }.
local function notedMains()
	local byFull, byFirst, out = {}, {}, {}
	for guid, m in ns.Roster.All() do
		local w = words(m.name)
		byFull[table.concat(w, " ")] = guid
		if w[1] then
			byFirst[w[1]] = byFirst[w[1]] == nil and guid or false -- false: two members share it, so it names neither
		end
	end
	local lists = {}
	for guid, m in ns.Roster.All() do
		for _, note in ipairs({ m.note or "", m.officerNote or "" }) do
			local main, list = named(note, guid, byFull, byFirst)
			out[guid] = out[guid] or main
			if list[1] then
				lists[#lists + 1] = { of = main or guid, list = list }
			end
		end
	end
	table.sort(lists, function(a, b)
		return a.of < b.of
	end)
	for _, l in ipairs(lists) do -- after everyone's own note, which knows better
		for _, g in ipairs(l.list) do
			if g ~= l.of then
				out[g] = out[g] or l.of
			end
		end
	end
	return out
end

-- Adds the links guild notes make, which work for players without the addon. A choice made in the addon beats a note.
local function addNotes(groups, mains, noted)
	local of, sets = notedMains(), {}
	for guid, main in pairs(of) do
		local root = main
		for _ = 1, 5 do -- an alt's note may name another alt
			root = of[root] or root
		end
		if root == guid then -- two notes naming each other: linked, but neither is the main
			root = main
		else
			mains[guid] = mains[guid] or { guid = root, ts = 0 }
		end
		sets[root] = sets[root] or { [root] = true }
		sets[root][guid] = true
		noted[guid], noted[root] = true, true
	end
	for _, set in pairs(sets) do
		local all = {}
		for g in pairs(set) do
			all[g] = true
			for h in pairs(groups[g] or {}) do
				all[h] = true
			end
		end
		for g in pairs(all) do
			groups[g] = groups[g] or {}
			for h in pairs(all) do
				groups[g][h] = true
			end
		end
	end
end

local function build()
	local lists, groups, mains, noted = {}, {}, {}, {}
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
	addNotes(groups, mains, noted)
	index, cache = { lists = lists, groups = groups, mains = mains, noted = noted }, {}
	return index
end

-- All guids linked to `guid` (itself included): every stored record that mentions it, owner and list alike, and every
-- guild note that does.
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

-- True when a guild note is what links this character to another.
function Alts.Noted(guid)
	return (index or build()).noted[guid] == true
end

-- True when this player has used the addon with any of their characters: each shares an alts record, even an empty one.
function Alts.HasAddon(guid)
	local lists = (index or build()).lists
	for _, g in ipairs(Alts.PlayerOf(guid)) do
		if lists[g] or Alts.IsMine(g) then
			return true
		end
	end
	return false
end

-- How many players in the guild have used the addon, each counted once however many characters they have.
function Alts.CountAddon()
	local n, counted = 0, {}
	for guid in ns.Roster.All() do
		if not counted[guid] and Alts.HasAddon(guid) then
			n = n + 1
			for _, g in ipairs(Alts.PlayerOf(guid)) do
				counted[g] = true
			end
		end
	end
	return n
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
	ns.Roster.OnChange(function()
		invalidate()
		local c, key = chars()[UnitGUID("player")], ns.DB.GuildKey()
		if c and key and c.guild ~= key then -- the guild's name can arrive after login
			record()
		end
	end)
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
		validate = validate,
	},
})
