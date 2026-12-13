local _, ns = ...
-- What the Roster page's lists show, as plain line tables with no frames.
local Lines = {}
ns.Members.Lines = Lines
local L = ns.L

local WELCOME_DAYS = 7 -- how long after joining someone can still be welcomed from the list

local function matches(m, query)
	return query == ""
		or m.name:lower():find(query, 1, true) ~= nil
		or (m.rank ~= nil and m.rank:lower():find(query, 1, true) ~= nil)
end

-- One player per group: their main, then their other characters, highest level first. Players with someone online come
-- first, then A to Z. A search keeps every character of a player it finds. Also returns the number of players and characters.
function Lines.Members(query)
	query = strtrim(query or ""):lower()
	local guids, placed, players, characters = {}, {}, {}, 0
	for guid in ns.Roster.All() do
		guids[#guids + 1] = guid
	end
	table.sort(guids)
	local total = 0
	for _, guid in ipairs(guids) do
		characters = characters + 1
		if not placed[guid] then
			total = total + 1
			local group = {}
			for _, g in ipairs(ns.Alts.PlayerOf(guid)) do
				if not placed[g] and ns.Roster.Get(g) then
					placed[g] = true
					group[#group + 1] = g
				end
			end
			local main = ns.Alts.Main(group)
			local player = { name = ns.Roster.Get(main).name, online = false, found = false, lines = {} }
			for _, g in ipairs(group) do
				local m = ns.Roster.Get(g)
				player.online = player.online or m.online
				player.found = player.found or matches(m, query)
				player.lines[#player.lines + 1] = {
					kind = "member",
					guid = g,
					member = m,
					alt = g ~= main,
					hasAlts = #group > 1,
				}
			end
			table.sort(player.lines, function(a, b)
				if a.alt ~= b.alt then
					return b.alt
				end
				local x, y = a.member.level or 0, b.member.level or 0
				if x ~= y then
					return x > y
				end
				return a.member.name < b.member.name
			end)
			if player.found then
				players[#players + 1] = player
			end
		end
	end
	table.sort(players, function(a, b)
		if a.online ~= b.online then
			return a.online
		end
		return a.name < b.name
	end)
	local out = {}
	for _, player in ipairs(players) do
		for _, line in ipairs(player.lines) do
			out[#out + 1] = line
		end
	end
	if #out == 0 then
		out[1] = { kind = "note", text = characters == 0 and L.NO_ROSTER or L.NO_MEMBER }
	end
	return out, total, characters
end

function Lines.History()
	local out, now = {}, GetServerTime()
	for i, entry in ipairs(ns.Members.Log.Entries()) do
		out[i] = {
			kind = "event",
			entry = entry,
			ago = L.AGO_FMT:format(ns.Age(now - entry.at)),
			welcome = entry.kind == "joined"
				and now - entry.at < WELCOME_DAYS * 86400
				and ns.Roster.Get(entry.guid) ~= nil
				and entry.guid ~= UnitGUID("player"),
		}
	end
	if #out == 0 then
		out[1] = { kind = "note", text = L.NO_HISTORY }
	end
	return out
end

-- What the button on a member's row does: "whisper", "main" (make one of my characters the main), or nothing.
function Lines.Action(line)
	if ns.Alts.IsMine(line.guid) then
		return line.alt and "main" or nil
	end
	return line.member.online and "whisper" or nil
end

function Lines.ClassColor(class)
	local color = class and C_ClassColor.GetClassColor(class)
	if color then
		return color.r, color.g, color.b
	end
	return 1, 1, 1
end
