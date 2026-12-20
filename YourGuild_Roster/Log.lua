local _, ns = ...
-- Who joined and who left: each complete roster read is compared with the members we knew, which are saved, so changes
-- made while we were offline are found at the next login. The game's own guild log then gives the real times and adds what
-- we missed, but it never decides that someone left: that deletes what they shared (core, Roster.lua).
local Log = {}
ns.Members.Log = Log

local NAME = "roster"
local KEEP_DAYS, KEEP_MAX = 60, 200 -- what is left of someone after they go: a name in this list, for this long
local EVENTS_MAX = 500 -- the officers' list: the game itself keeps its last 100
local MASS_READS = 5 -- reads in a row before most of the guild being gone is believed

Log.KEEP_DAYS = KEEP_DAYS

local HOUR, DAY = 3600, 86400
local READ_DAYS = KEEP_DAYS - 3 -- of the game's log, whose months are rough: or what we just dropped would come back as new
local KINDS = { join = "joined", quit = "left", remove = "left" } -- the game's words for what this list shows

local missed, missedKey = {}, nil
local seenKey -- the guild whose first read this session is done: changes found after it happen while we watch

-- { known = { [guid] = { name, class, level } }, log = { entry }, events = { event }, filled, looked }, both oldest first.
-- entry = { kind = "joined" | "left", guid, name, class, level, at, sure, found, removed, unseen }: sure = it happened at
-- that time, not just before it; found = when we noticed; unseen = only the game's log has told of it, the roster hasn't.
-- event = { kind = the game's word, name, by, rank, at }, for officers; a guild crafter choice has guid and line too.
local function guild()
	local key = ns.DB.GuildKey()
	local guilds = ns.Core:ModuleDB(NAME).guilds
	return key and guilds[key], key
end

local function prune(log, now, max)
	while log[1] and (#log > max or now - log[1].at > KEEP_DAYS * DAY) do
		table.remove(log, 1)
	end
end

-- Adds these to a list and puts it in order of time; what has the same time keeps its place.
local function insert(list, new)
	local place = {}
	for _, item in ipairs(new) do
		list[#list + 1] = item
	end
	for i, item in ipairs(list) do
		place[item] = i
	end
	table.sort(list, function(a, b)
		if a.at ~= b.at then
			return a.at < b.at
		end
		return place[a] < place[b]
	end)
end

-- The entry the game's log already made for this change, if that is the last we heard of them.
local function unseen(log, kind, name)
	for i = #log, 1, -1 do
		if log[i].name == name then
			return log[i].unseen and log[i].kind == kind and log[i] or nil
		end
	end
end

local function remember(g, guid, m)
	g.known[guid] = { name = m.name, class = m.class, level = m.level }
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
			remember(g, guid, m)
		end
		ns.Core:ModuleDB(NAME).guilds[key] = g
		QueryGuildEventLog()
		return {}, {}, false
	end

	local new = {}
	local function found(kind, guid, who, sure)
		local entry = unseen(g.log, kind, who.name)
		if not entry then
			entry = { at = now, sure = sure }
			new[#new + 1] = entry
		end
		entry.kind, entry.guid, entry.name, entry.class = kind, guid, who.name, who.class
		entry.level, entry.found, entry.unseen = who.level, now, nil
		return entry
	end
	local joined, left, gone, total = {}, {}, {}, 0
	for guid, m in ns.Roster.All() do
		missed[guid] = nil
		if not g.known[guid] then
			joined[#joined + 1] = { guid, m, watching }
		end
		remember(g, guid, m)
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
		local miss = missed[guid] or { count = 0, watching = watching }
		missed[guid] = miss
		miss.count = miss.count + 1
		if miss.count >= reads then
			left[#left + 1] = { guid, g.known[guid], miss.watching }
			g.known[guid], missed[guid] = nil, nil
		end
	end
	local function record(kind, list)
		table.sort(list, function(a, b)
			return a[2].name < b[2].name
		end)
		for i, change in ipairs(list) do
			list[i] = found(kind, unpack(change))
		end
	end
	record("left", left)
	record("joined", joined)
	insert(g.log, new)
	prune(g.log, now, KEEP_MAX)
	prune(g.events or {}, now, EVENTS_MAX)
	if not watching or #joined + #left > 0 then
		QueryGuildEventLog() -- Log.Read runs when it arrives
	end
	return joined, left, watching
end

-- The game's log as { kind, name, by, rank, at }, oldest first. It gives how long ago, in whole hours.
local function gameLog(now)
	local out = {}
	for i = 1, GetNumGuildEvents() or 0 do
		local kind, who, whom, rank, years, months, days, hours = GetGuildEventInfo(i)
		if issecretvalue(kind) or issecretvalue(who) or issecretvalue(whom) then
			return {}
		end
		local alone = kind == "join" or kind == "quit" -- the others are done by the first to the second
		local name = alone and who or not alone and whom or nil
		local at = now - ((years or 0) * 365 + (months or 0) * 30 + (days or 0)) * DAY - (hours or 0) * HOUR
		if kind and name and now - at <= READ_DAYS * DAY then
			local ranked = kind == "promote" or kind == "demote"
			out[#out + 1] =
				{ kind = kind, name = name, by = not alone and who or nil, rank = ranked and rank or nil, at = at }
		end
	end
	return out
end

-- How far apart two times of the same event can be, read at different moments. Months are too rough for hours.
function Log.Slack(at, now)
	return now - at > 28 * DAY and 3 * DAY or 2 * HOUR
end

local function near(a, b, now)
	return math.abs(a - b) <= Log.Slack(a, now)
end

local OURS = { crafter = true, uncrafter = true } -- events of our own, with exact times

-- Whether an event is one we have. Ours are known by who and which profession: the names of both can change.
local function same(old, e, now)
	if old.kind ~= e.kind then
		return false
	elseif OURS[e.kind] then
		return old.at == e.at and old.guid == e.guid and old.line == e.line
	end
	return old.name == e.name
		and old.rank == e.rank
		and (old.by == e.by or not old.by or not e.by)
		and near(old.at, e.at, now)
end

-- For officers: everything, as the game forgets all but the last 100. Who did it may come later, or be forgotten.
local function keepEvents(g, events, now)
	local new, used = {}, {}
	g.events = g.events or {}
	for _, e in ipairs(events) do
		local have
		for _, old in ipairs(g.events) do
			if not used[old] and same(old, e, now) then
				have = old
				break
			end
		end
		if have then
			used[have], have.by = true, have.by or e.by
			have.name, have.rank = e.name, e.rank
		else
			new[#new + 1] = e
		end
	end
	insert(g.events, new)
	prune(g.events, now, EVENTS_MAX)
end

-- Goes through the game's log, when it has arrived: gives our entries their real time, and adds those we don't have.
function Log.Read()
	local g = guild()
	if not g or not ns.Roster.IsComplete() then
		return
	end
	local now = GetServerTime()
	local events, guids, used, new = gameLog(now), {}, {}, {}
	for guid, m in ns.Roster.All() do
		guids[m.name] = guid
	end
	-- Newest first: an entry is the last thing that happened before we noticed, which can be hours later even while we watch.
	for i = #events, 1, -1 do
		local e = events[i]
		local kind, match = KINDS[e.kind], nil
		for _, entry in ipairs(kind and g.log or {}) do
			if not match and not used[entry] and entry.kind == kind and entry.name == e.name then
				local fits = near(entry.at, e.at, now) or e.at <= entry.at
				match = fits and entry or nil
			end
		end
		if kind and not match then
			local guid = guids[e.name]
			match =
				{ kind = kind, name = e.name, guid = guid, at = e.at, unseen = true, found = g.filled and now or nil }
			match.class = guid and ns.Roster.Get(guid).class
			table.insert(new, 1, match)
		end
		if match then
			used[match] = true
			if not match.sure or not near(match.at, e.at, now) then
				match.at, match.sure = e.at, true
			end
			match.removed = match.removed or e.kind == "remove" or nil
		end
	end
	insert(g.log, new)
	prune(g.log, now, KEEP_MAX)
	if #events > 0 then
		g.filled = true
	end
	if ns.Crafters.IsOfficer(UnitGUID("player")) then
		keepEvents(g, events, now)
		Log.Crafters()
	end
end

-- For officers: who was made a guild crafter, or no longer is, and by whom. Kept, as only the newest choice is shared.
function Log.Crafters()
	local g = guild()
	if not g or not ns.Crafters.IsOfficer(UnitGUID("player")) then
		return
	end
	local function nameOf(guid)
		local m = guid and (ns.Roster.Get(guid) or g.known[guid])
		return m and m.name
	end
	local events = {}
	for _, c in ipairs(ns.Crafters.History()) do
		if nameOf(c.guid) then
			local kind = c.on and "crafter" or "uncrafter"
			local e = { kind = kind, name = nameOf(c.guid), by = nameOf(c.by), rank = c.prof, at = c.at }
			e.guid, e.line = c.guid, c.line
			events[#events + 1] = e
		end
	end
	keepEvents(g, events, GetServerTime())
end

-- The list is open: nothing in it is new any more.
function Log.Looked()
	local g = guild()
	if g then
		g.looked = GetServerTime()
	end
end

-- How many changes we found since it was last open.
function Log.New()
	local g, n = guild(), 0
	for _, entry in ipairs(g and g.log or {}) do
		n = n + ((entry.found or 0) > (g.looked or 0) and 1 or 0)
	end
	return n
end

-- We stopped looking (switched off, or out of the guild): what the next read finds may be hours old.
function Log.Pause()
	seenKey = nil
end

local function newestFirst(list)
	local out = {}
	for i = list and #list or 0, 1, -1 do
		out[#out + 1] = list[i]
	end
	return out
end

-- Who joined and left, and for officers everything the game's log has told us.
function Log.Entries()
	local g = guild()
	return newestFirst(g and g.log)
end

function Log.Events()
	local g = guild()
	return newestFirst(g and g.events)
end
