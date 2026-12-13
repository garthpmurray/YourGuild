local _, ns = ...
-- Who joined and who left: each complete roster read is compared with the members we knew, which are saved, so changes
-- made while we were offline are found at the next login.
local Log = {}
ns.Members.Log = Log

local NAME = "roster"
local KEEP_DAYS, KEEP_MAX = 60, 200 -- what is left of someone after they go: a name in this list, for this long
local MASS_READS = 5 -- reads in a row before most of the guild being gone is believed

Log.KEEP_DAYS = KEEP_DAYS

local missed, missedKey = {}, nil
local seenKey -- the guild whose first read this session is done: changes found after it happen while we watch

-- { known = { [guid] = { name, class } }, log = { { kind = "joined" | "left", guid, name, class, at } } }, oldest first.
local function guild()
	local key = ns.DB.GuildKey()
	local guilds = ns.Core:ModuleDB(NAME).guilds
	return key and guilds[key], key
end

local function prune(log, now)
	while log[1] and (#log > KEEP_MAX or now - log[1].at > KEEP_DAYS * 86400) do
		table.remove(log, 1)
	end
end

-- Returns who joined and who left since the last call, as log entries, and whether we were watching when it happened.
function Log.Update()
	if not ns.Roster.IsComplete() then
		return {}, {}, false
	end
	local now = GetServerTime()
	local g, key = guild()
	if missedKey ~= key then
		missed, missedKey = {}, key
	end
	local watching = seenKey == key
	seenKey = key
	if not g then -- the first look at this guild: everyone is simply known
		g = { known = {}, log = {} }
		for guid, m in ns.Roster.All() do
			g.known[guid] = { name = m.name, class = m.class }
		end
		ns.Core:ModuleDB(NAME).guilds[key] = g
		return {}, {}, false
	end

	local joined, left, gone, total = {}, {}, {}, 0
	for guid, m in ns.Roster.All() do
		missed[guid] = nil
		if not g.known[guid] then
			joined[#joined + 1] = { kind = "joined", guid = guid, name = m.name, class = m.class, at = now }
		end
		g.known[guid] = { name = m.name, class = m.class }
	end
	for guid in pairs(g.known) do
		total = total + 1
		if not ns.Roster.Get(guid) then
			gone[#gone + 1] = guid
		end
	end
	-- Most of the guild missing at once is far more likely a bad read than an exodus, so it takes longer to believe.
	-- The core drops a member only after two misses, but at login it has nobody to drop yet, so we ask for a second look.
	local reads = #gone > 5 and #gone * 2 > total and MASS_READS or watching and 1 or 2
	for _, guid in ipairs(gone) do
		missed[guid] = (missed[guid] or 0) + 1
		if missed[guid] >= reads then
			local was = g.known[guid]
			left[#left + 1] = { kind = "left", guid = guid, name = was.name, class = was.class, at = now }
			g.known[guid], missed[guid] = nil, nil
		end
	end
	local function byName(a, b)
		return a.name < b.name
	end
	table.sort(joined, byName)
	table.sort(left, byName)
	for _, list in ipairs({ left, joined }) do
		for _, entry in ipairs(list) do
			g.log[#g.log + 1] = entry
		end
	end
	prune(g.log, now)
	return joined, left, watching
end

-- We stopped looking (switched off, or out of the guild): what the next read finds may be hours old.
function Log.Pause()
	seenKey = nil
end

-- Newest first.
function Log.Entries()
	local g, out = guild(), {}
	for i = g and #g.log or 0, 1, -1 do
		out[#out + 1] = g.log[i]
	end
	return out
end
