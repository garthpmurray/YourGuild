local addonName, ns = ... -- luacheck: ignore 211

-- Guild roster cache keyed by GUID, with departure detection. Core infrastructure (not a module).
local Roster = {}
ns.Roster = Roster

local REBUILD_DELAY, REQUEST_EVERY = 2, 60
local members, byName, missed = {}, {}, {}
local ready, complete, pending, lastRequest = false, false, false, nil
local readKey -- guild key of the members we hold
local onChange, onDeparted = {}, {}
local frame = CreateFrame("Frame")

local function fire(list, ...)
	for _, fn in ipairs(list) do
		local ok, err = pcall(fn, ...)
		if not ok and geterrorhandler then
			geterrorhandler()(err)
		end
	end
end

local function usable(v)
	return v ~= nil and not issecretvalue(v)
end

local function orNil(v)
	return usable(v) and v or nil
end

local function text(v)
	return usable(v) and v ~= "" and v or nil
end

-- Roster side: "First Surname", "Aria", optionally with "-Realm" -> name without the realm.
local function rosterKey(name)
	return (name:gsub("%-.*$", ""))
end

-- Sender side, most specific first: "First-Surname[-Realm]" -> "First Surname"; "Aria-Realm" -> "Aria".
-- shortcut: a single-word roster name can match "First-Surname" via the second candidate only if "First Surname" is absent.
local function senderKeys(name)
	local first = rosterKey(name:find(" ", 1, true) and name or (name:gsub("%-", " ", 1)))
	return first, rosterKey(name)
end

-- The guild's club, or nil when its members can't be read: the game makes them secret during chat lockdown.
function Roster.ClubId()
	if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() then
		return nil
	end
	local id = C_Club and C_Club.GetGuildClubId and C_Club.GetGuildClubId()
	return usable(id) and id or nil
end

-- Roster professions by GUID (skillLineIDs); secret or missing fields are skipped.
local function readProfs()
	local out = {}
	local clubId = Roster.ClubId()
	if not clubId then
		return out
	end
	for _, id in ipairs(C_Club.GetClubMembers(clubId) or {}) do
		local info = C_Club.GetMemberInfo(clubId, id)
		if info and usable(info.guid) then
			local profs = {}
			for _, p in ipairs({ info.profession1ID, info.profession2ID }) do
				if usable(p) then
					profs[#profs + 1] = p
				end
			end
			out[info.guid] = profs
		end
	end
	return out
end

-- Seconds since the member was last online (approximate: 30-day months, 365-day years).
local function offlineSeconds(i)
	local y, m, d, h = GetGuildRosterLastOnline(i)
	if usable(y) and usable(m) and usable(d) and usable(h) then
		return (((y * 365 + m * 30 + d) * 24) + h) * 3600
	end
end

local function rebuild()
	local key = IsInGuild() and ns.DB.GuildKey() or nil
	if key ~= readKey then -- left or switched guild: the old roster must not answer for the new one
		local was = ready
		readKey, ready, complete = key, false, false
		wipe(members)
		wipe(byName)
		wipe(missed)
		if was and not key then
			fire(onChange)
		end
	end
	-- An unloaded roster must never read as "everyone left".
	if not key then
		return
	end
	local n = GetNumGuildMembers()
	if not usable(n) or n == 0 then
		return
	end
	local profsByGuid = readProfs()
	-- With offline members hidden, every logoff would read as a departure. Another addon can switch that off [speculation].
	local seen, incomplete = {}, GetGuildRosterShowOffline() == false
	for i = 1, n do
		local name, rank, rankIndex, level, className, zone, note, officerNote, online, _, class, _, _, _, _, _, guid =
			GetGuildRosterInfo(i)
		if usable(name) and usable(guid) and usable(online) then
			seen[guid] = true
			missed[guid] = nil
			members[guid] = {
				name = name,
				online = online and true or false,
				lastOnline = not online and offlineSeconds(i) or nil,
				profs = profsByGuid[guid] or (members[guid] and members[guid].profs) or {}, -- keep them when unreadable
				rank = orNil(rank),
				rankIndex = orNil(rankIndex), -- 0 is the guild master
				level = orNil(level),
				className = orNil(className),
				class = orNil(class), -- the class's file name, e.g. "MAGE"
				zone = orNil(zone),
				note = text(note),
				officerNote = text(officerNote), -- empty unless we may read them
			}
		else
			incomplete = true
		end
	end
	local departed = {}
	-- An unreadable GUID (e.g. chat lockdown) makes this refresh unfit to judge departures.
	for guid in pairs(incomplete and {} or members) do
		if not seen[guid] then
			missed[guid] = (missed[guid] or 0) + 1
			if missed[guid] >= 2 then
				departed[#departed + 1] = guid
			end
		end
	end
	for _, guid in ipairs(departed) do
		members[guid], missed[guid] = nil, nil
	end
	wipe(byName)
	for guid, rec in pairs(members) do
		local k = rosterKey(rec.name)
		byName[k] = byName[k] == nil and guid or false -- false: two members collide, resolve neither
	end
	ready, complete = true, not incomplete
	fire(onChange)
	for _, guid in ipairs(departed) do
		fire(onDeparted, guid)
	end
end

local function request()
	lastRequest = GetTime()
	C_GuildInfo.GuildRoster()
end

local function schedule()
	if pending then
		return
	end
	pending = true
	C_Timer.After(REBUILD_DELAY, function()
		pending = false
		rebuild()
	end)
end

function Roster.Init()
	local late = false -- a request is waiting for its turn
	frame:RegisterEvent("GUILD_ROSTER_UPDATE")
	-- changed: something changed that we only see after asking. The answer to a request comes without it.
	frame:SetScript("OnEvent", function(_, _, changed)
		local wait = lastRequest and lastRequest + REQUEST_EVERY - GetTime() or 0
		if wait <= 0 then
			request()
		elseif changed and not late then
			late = true
			C_Timer.After(wait, function()
				late = false
				request()
			end)
		end
		schedule()
	end)
	request()
	schedule()
end

-- { name, online, lastOnline = seconds since last seen | nil, profs = { skillLineID }, rank, rankIndex, level, class, className,
-- zone, note, officerNote } | nil
function Roster.Get(guid)
	return members[guid]
end

function Roster.GuidByName(sender)
	if type(sender) ~= "string" then
		return nil
	end
	local first, second = senderKeys(sender)
	local hit = byName[first]
	if hit == nil then
		hit = byName[second]
	end
	return hit or nil
end

function Roster.All()
	return pairs(members)
end

function Roster.IsReady()
	return ready
end

-- True when the last read was of this guild and every row was readable: only then may absence mean "not a member".
function Roster.IsComplete()
	return complete and readKey == ns.DB.GuildKey()
end

function Roster.OnChange(fn)
	onChange[#onChange + 1] = fn
end

-- fn(guid) once per GUID absent from two consecutive non-empty refreshes.
function Roster.OnDeparted(fn)
	onDeparted[#onDeparted + 1] = fn
end
