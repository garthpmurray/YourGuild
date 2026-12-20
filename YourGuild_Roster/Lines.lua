local _, ns = ...
-- What the Roster page's lists show, as plain line tables with no frames.
local Lines = {}
ns.Members.Lines = Lines
local L = ns.L

local WELCOME_DAYS = 7 -- how long after joining someone can still be welcomed from the list

-- The game leaves the officer note empty for anyone who may not read it.
local function matches(m, query)
	local function has(text)
		return text ~= nil and text:lower():find(query, 1, true) ~= nil
	end
	return query == "" or has(m.name) or has(m.rank) or has(m.note) or has(m.officerNote)
end

-- How recently a player was on, with whichever character: online is now. The order until a heading is clicked.
local function recent(lines)
	local least = math.huge
	for _, line in ipairs(lines) do
		local m = line.member
		least = math.min(least, m.online and -1 or m.lastOnline or math.huge)
	end
	return least
end

-- What a heading sorts by: the value of a player, taken from the first of their characters shown.
local SORTS = {
	name = function(lines)
		return lines[1].member.name
	end,
	level = function(lines)
		return lines[1].member.level or 0
	end,
	rank = function(lines)
		return lines[1].member.rankIndex or 99
	end,
	-- What the column shows: zones from A to Z, then who was on last. A digit in front keeps the two apart.
	seen = function(lines)
		local m = lines[1].member
		return m.online and "0" .. (m.zone or "") or ("1%012.0f"):format(m.lastOnline or 1e11)
	end,
}
Lines.DESCENDS = { level = true } -- what the first click on a heading gives: the highest level, but A before Z

-- show = "all", "online" or a rank index. Everyone lists all of a player's characters, Online those who are on and the
-- main they belong to, and a rank only the characters that have it.
local function fits(m, show)
	return show == "all" or (show == "online" and m.online) or m.rankIndex == show
end

-- A player's characters: their main, then the others, highest level first.
local function family(guid)
	local guids = {}
	for _, g in ipairs(ns.Alts.PlayerOf(guid)) do
		if ns.Roster.Get(g) then
			guids[#guids + 1] = g
		end
	end
	local main = ns.Alts.Main(guids)
	table.sort(guids, function(a, b)
		if (a == main) ~= (b == main) then
			return a == main
		end
		local x, y = ns.Roster.Get(a), ns.Roster.Get(b)
		if (x.level or 0) ~= (y.level or 0) then
			return (x.level or 0) > (y.level or 0)
		end
		return x.name < y.name
	end)
	return guids, main
end
Lines.Family = family

-- One line per character, a player's together: the main first, then the others on a branch under it (alt; last on the
-- final one). An alt listed without its main says whose it is (of). opts = { query, show, sort, desc }. A search keeps
-- every character of a player it finds. Sorted by "seen", every character is listed apart: an alt online now would
-- otherwise sit under a main who was on weeks ago, and the column would look out of order.
function Lines.Members(opts)
	local query, show = strtrim(opts.query or ""):lower(), opts.show or "all"
	local value = SORTS[opts.sort] or recent
	local apart = opts.sort == "seen"
	local guids, placed, players = {}, {}, {}
	for guid in ns.Roster.All() do
		guids[#guids + 1] = guid
	end
	table.sort(guids)
	for _, guid in ipairs(guids) do
		if not placed[guid] then
			local group, main = family(guid)
			local found, lines, withMain, around = false, {}, false, false
			for _, g in ipairs(group) do
				around = around or ns.Roster.Get(g).online
			end
			for _, g in ipairs(group) do
				if not placed[g] then
					placed[g] = true
					local m = ns.Roster.Get(g)
					found = found or matches(m, query)
					if fits(m, show) or (show == "online" and g == main and around and not apart) then
						withMain = not apart and (withMain or g == main)
						lines[#lines + 1] = {
							kind = "member",
							guid = g,
							member = m,
							alt = g ~= main and withMain,
							of = g ~= main and not withMain and ns.Roster.Get(main).name or nil,
							around = around, -- the player is on, with whichever character
						}
					end
				end
			end
			for i, line in ipairs(found and lines or {}) do
				if apart or i == 1 then
					local block = apart and { line } or lines
					block[#block].last = true
					players[#players + 1] = { lines = block, value = value(block), now = recent(block) < 0 }
				end
			end
		end
	end
	table.sort(players, function(a, b)
		if a.value ~= b.value then
			if opts.desc then
				return a.value > b.value
			end
			return a.value < b.value
		elseif a.now ~= b.now then
			return a.now
		end
		local x, y = a.lines[1], b.lines[1]
		if x.member.name ~= y.member.name then
			return x.member.name < y.member.name
		end
		return x.guid < y.guid
	end)
	local out = {}
	for _, player in ipairs(players) do
		for _, line in ipairs(player.lines) do
			out[#out + 1] = line
		end
	end
	if #out == 0 then
		out[1] = { kind = "note", text = not IsInGuild() and L.NO_GUILD or #guids == 0 and L.NO_ROSTER or L.NO_MEMBER }
	end
	return out
end

-- The left column: everyone, who is online, each rank from the top, and the history.
function Lines.Side()
	local total, online, ranks, order = 0, 0, {}, {}
	for _, m in ns.Roster.All() do
		total, online = total + 1, online + (m.online and 1 or 0)
		if m.rankIndex then
			if not ranks[m.rankIndex] then
				ranks[m.rankIndex] = { key = m.rankIndex, text = m.rank or "", count = 0 }
				order[#order + 1] = m.rankIndex
			end
			ranks[m.rankIndex].count = ranks[m.rankIndex].count + 1
		end
	end
	table.sort(order)
	local new = ns.Members.Log.New()
	local out = {
		{ key = "all", text = L.EVERYONE, count = total },
		{ key = "online", text = L.ONLINE_NOW, count = online },
	}
	if #order > 0 then
		out[#out + 1] = { text = L.RANKS }
	end
	for _, i in ipairs(order) do
		out[#out + 1] = ranks[i]
	end
	out[#out + 1] = { key = "log", text = L.GUILD_LOG, count = new > 0 and new or nil, new = true, pinned = true }
	return out
end

-- "Dec 9", or "no data" when it may have been earlier, and what the tooltip adds: how long ago and about when, or why
-- that isn't known.
local function when(at, sure)
	local now = GetServerTime()
	local today = date("%Y%j", at) == date("%Y%j", now)
	local day = today and L.TODAY or tostring(date("%b %d", at)):gsub(" 0", " ")
	local ago = L.AGO_FMT:format(ns.Age(now - at))
	if not sure then
		return L.NO_DATA, { L.AGO_OR_MORE_FMT:format(ago), L.NOT_SURE }
	end
	local clock = GameTime_GetFormattedTime(tonumber(date("%H", at)), tonumber(date("%M", at)), true)
	return day, { L.AGO_ABOUT_FMT:format(ago, clock) }
end

-- What both history lists show of a change: here = they are in the guild and this isn't them leaving it.
local function eventLine(entry, text, sure, gone)
	local m = not gone and ns.Roster.Get(entry.guid) or nil
	local day, tip = when(entry.at, sure)
	return {
		kind = "event",
		entry = entry,
		text = text,
		level = m and m.level or entry.level or "-",
		date = day,
		unsure = not sure or nil,
		tip = tip,
		here = m ~= nil,
	}
end

-- lines are newest first. A note instead when there are none.
local function orNote(lines, query, none)
	if #lines == 0 then
		lines[1] = { kind = "note", text = not IsInGuild() and L.NO_GUILD or query ~= "" and L.NO_MEMBER or none }
	end
	return lines
end

local EVENTS = {
	invite = L.INVITED,
	promote = L.PROMOTED_FMT,
	demote = L.DEMOTED_FMT,
	crafter = L.MADE_CRAFTER_FMT,
	uncrafter = L.UNMADE_CRAFTER_FMT,
}

-- For officers: who did it, from the game's log, newest first. A join's is the newest invite before it, not yet taken.
-- since = when they last joined or left before this: what was done earlier led to that.
local function doer(events, used, kind, entry, since)
	local slack = ns.Members.Log.Slack(entry.at, GetServerTime())
	for _, e in ipairs(events) do
		local inTime = e.at <= entry.at + slack and e.at >= since - slack
		if not used[e] and e.kind == kind and e.name == entry.name and inTime then
			used[e] = true
			return e.by
		end
	end
end

-- For officers: what the game's log and guild crafter choices hold besides who joined and left, as lines.
local function officerLines(events, used, entries)
	local people, out = {}, {} -- people: what we know of a name, as the game's log has nothing else
	for i = #entries, 1, -1 do
		people[entries[i].name] = entries[i].level and entries[i] or people[entries[i].name]
	end
	for guid, m in ns.Roster.All() do
		people[m.name] = { guid = guid, class = m.class, level = m.level }
	end
	for _, e in ipairs(events) do
		if EVENTS[e.kind] and not used[e] then
			local who = people[e.name] or {}
			local text = EVENTS[e.kind]:format(e.rank or "?")
			local entry = { name = e.name, guid = who.guid, class = who.class, level = who.level, at = e.at }
			local line = eventLine(entry, text, true, false)
			line.by = e.by
			table.insert(line.tip, 1, text) -- too long for the column when a player's details are open
			out[#out + 1] = line
		end
	end
	return out
end

-- The guild's log, newest first. Everyone sees who joined and who left; officers also see invites, promotions and guild
-- crafter choices, and who did each.
function Lines.GuildLog(query)
	query = strtrim(query or ""):lower()
	local officer = ns.Crafters.IsOfficer(UnitGUID("player"))
	local entries, now = ns.Members.Log.Entries(), GetServerTime()
	local events, used = officer and ns.Members.Log.Events() or {}, {}
	local left = {} -- who had left before, going from the oldest up
	local back, last, since = {}, {}, {}
	for i = #entries, 1, -1 do
		local entry = entries[i]
		back[entry] = entry.kind == "joined" and left[entry.name]
		left[entry.name] = entry.kind == "left"
		since[entry], last[entry.name] = last[entry.name] or 0, entry.at
	end
	local all, seen = {}, {}
	for _, entry in ipairs(entries) do
		local joined = entry.kind == "joined"
		local text = joined and (back[entry] and L.CAME_BACK or L.JOINED) or entry.removed and L.REMOVED or L.LEFT
		local line = eventLine(entry, text, entry.sure, not joined)
		line.welcome = line.here
			and not seen[entry.name]
			and now - entry.at < WELCOME_DAYS * 86400
			and entry.guid ~= UnitGUID("player")
		if line.here then
			local _, main = family(entry.guid)
			line.of = main ~= entry.guid and ns.Roster.Get(main).name or nil
		end
		if officer and (joined or entry.removed) then
			line.by = doer(events, used, joined and "invite" or "remove", entry, since[entry])
		end
		seen[entry.name] = true
		all[#all + 1] = line
	end
	for _, line in ipairs(officer and officerLines(events, used, entries) or {}) do
		all[#all + 1] = line
	end
	local order = {}
	for i, line in ipairs(all) do
		order[line] = line.entry.kind and #all + i or i -- in the same hour, a promotion comes after joining
	end
	table.sort(all, function(a, b)
		if a.entry.at ~= b.entry.at then
			return a.entry.at > b.entry.at
		end
		return order[a] < order[b]
	end)
	local out = {}
	for _, line in ipairs(all) do
		if (line.entry.name .. "\n" .. line.text .. "\n" .. (line.by or "")):lower():find(query, 1, true) then
			out[#out + 1] = line
		end
	end
	return orNote(out, query, L.NO_HISTORY)
end

-- Where someone is, or how long ago they were.
function Lines.Seen(m)
	if m.online then
		return m.zone or L.ONLINE
	end
	return m.lastOnline and L.AGO_FMT:format(ns.Age(m.lastOnline)) or ""
end

local CRAFTING = { [164] = true, [165] = true, [171] = true, [197] = true, [202] = true, [333] = true }

-- A member's two main professions, each with its level when they share it: "Tailoring 225".
local function professions(guid, crafting)
	local out = {}
	for _, line in ipairs(ns.Roster.Get(guid).profs or {}) do
		local name = C_TradeSkillUI.GetTradeSkillDisplayName(line)
		if name and not issecretvalue(name) and name ~= "" and (CRAFTING[line] or not crafting) then
			local level = ns.Crafters.Level(guid, line)
			out[#out + 1] = level and L.PROFESSION_LEVEL_FMT:format(name, level) or name
		end
	end
	return out
end

-- What a character can craft, for its row under another's details; "" when that is nothing we know of.
function Lines.Crafts(guid)
	return table.concat(professions(guid, true), ", ")
end

-- The player panel's facts, as { label, text }: only what is known.
function Lines.Facts(guid)
	local m, out = ns.Roster.Get(guid), {}
	local function add(label, value)
		if value and value ~= "" then
			out[#out + 1] = { label, value }
		end
	end
	add(L.RANK, m.rank)
	add(m.online and L.ZONE or L.LAST_SEEN, Lines.Seen(m))
	add(L.PROFESSIONS, table.concat(professions(guid), "\n")) -- one a line, so a level stays with its name
	add(L.GUILD_CRAFTER, ns.Crafters.Names(guid))
	for _, entry in ipairs(ns.Members.Log.Entries()) do
		if entry.guid == guid and entry.kind == "joined" then
			add(L.JOINED_ON, L.AGO_FMT:format(ns.Age(GetServerTime() - entry.at)))
			break
		end
	end
	add(L.NOTE, m.note)
	add(L.OFFICER_NOTE, m.officerNote)
	return out
end

function Lines.ClassColor(class)
	local color = class and C_ClassColor.GetClassColor(class)
	if color then
		return color.r, color.g, color.b
	end
	return 1, 1, 1
end
