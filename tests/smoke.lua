local helpers = ...
local ns, env, fire, flushTimers, check = helpers.ns, helpers.env, helpers.fire, helpers.flushTimers, helpers.check

-- Deterministic incompressible-ish payload so a message needs several chunks.
local function bigPayload(n)
	local seed, parts = 12345, {}
	for i = 1, n do
		seed = (seed * 1103515245 + 12345) % 2147483648
		parts[i] = string.char(33 + seed % 90)
	end
	return table.concat(parts)
end

-- Replaces ChatThrottleLib's addon send: the first `lockdownCount` attempts report lockdown (11), the rest succeed.
-- Returns the list of chunks that actually went out, in order.
local function fakeSend(lockdownCount)
	local sent, attempts = {}, 0
	env.ChatThrottleLib.SendAddonMessage = function(_, prio, prefix, text, chatType, target, _, callback, arg)
		attempts = attempts + 1
		local ok = attempts > lockdownCount
		if ok then
			sent[#sent + 1] = { prio = prio, prefix = prefix, text = text, chatType = chatType, target = target }
		end
		callback(arg, ok, ok and 0 or 11)
	end
	return sent
end

local function lockdown_retry()
	print("scenario lockdown_retry")
	local got = {}
	ns.Comm.OnMessage(function(sender, msg)
		got[#got + 1] = { sender = sender, msg = msg }
	end)
	local sent = fakeSend(2)
	local payload = bigPayload(1500)
	ns.Comm.Send({ t = "REC", d = "prof", blob = payload })
	check(#sent == 0, "nothing goes out while the first send reports lockdown")
	flushTimers("lockdown retry")
	check(#sent > 1, "message went out in several chunks after the retries")
	local ordered = true
	for i, c in ipairs(sent) do
		ordered = ordered and (i == 1 or c.text:match("^M[^:]+:(%d+):") == tostring(i))
		check(
			c.prio == "BULK" and c.prefix == "HEARTHSTEAD" and c.chatType == "GUILD",
			"chunk " .. i .. " uses BULK / HEARTHSTEAD / GUILD"
		)
	end
	check(ordered, "chunks went out in order despite the hold")
	for _, c in ipairs(sent) do
		fire("CHAT_MSG_ADDON", c.prefix, c.text, "GUILD", "Someone")
	end
	check(#got == 1, "message delivered exactly once")
	check(
		got[1] and got[1].sender == "Someone" and got[1].msg.blob == payload,
		"payload arrived intact from the sender"
	)

	-- a lockdown that ends by event, not by the 2 s timer
	sent = fakeSend(1)
	ns.Comm.Send({ t = "ANN", d = "prof" })
	check(#sent == 0, "second message held")
	fire("ADDON_RESTRICTION_STATE_CHANGED")
	check(#sent == 1, "restriction change retries the held chunk")
end

local function newer_nudge()
	print("scenario newer_nudge")
	local LD, LS = env.LibStub("LibDeflate"), env.LibStub("Hearthstead-LibSerialize")
	local text = "S" .. LD:EncodeForWoWAddonChannel(LD:CompressDeflate(LS:Serialize({ v = 2, t = "ANN" })))
	local printed = {}
	local realPrint = env.print
	env.print = function(...)
		printed[#printed + 1] = table.concat({ tostring((...)) }, " ")
	end
	fire("CHAT_MSG_ADDON", "HEARTHSTEAD", text, "GUILD", "Someone")
	fire("CHAT_MSG_ADDON", "HEARTHSTEAD", text, "GUILD", "Someone")
	env.print = realPrint
	local n = 0
	for _, line in ipairs(printed) do
		if line:find(ns.L.NEWER_VERSION, 1, true) then
			n = n + 1
		end
	end
	check(n == 1, "newer-version nudge printed exactly once")
end

-- A restriction event while a send is queued inside ChatThrottleLib (callback not yet fired) must not resend it.
local function async_restriction_event()
	print("scenario async_restriction_event")
	local pendingCallbacks, attempts = {}, {}
	env.ChatThrottleLib.SendAddonMessage = function(_, _, _, text, _, _, _, callback, arg)
		attempts[#attempts + 1] = text
		pendingCallbacks[#pendingCallbacks + 1] = function()
			callback(arg, true, 0)
		end
	end
	ns.Comm.Send({ t = "REC", d = "prof", blob = bigPayload(1500) })
	check(#attempts == 1, "first chunk handed to the throttle library")
	fire("ADDON_RESTRICTION_STATE_CHANGED")
	check(#attempts == 1, "restriction event does not resend the in-flight chunk")
	while #pendingCallbacks > 0 do
		table.remove(pendingCallbacks, 1)()
	end
	local seen, ordered = {}, true
	for i, text in ipairs(attempts) do
		seen[text] = (seen[text] or 0) + 1
		ordered = ordered and text:match("^M[^:]+:(%d+):") == tostring(i)
	end
	local dup = false
	for _, n in pairs(seen) do
		dup = dup or n > 1
	end
	check(#attempts > 1 and not dup, "each chunk sent exactly once")
	check(ordered, "chunks sent in order, one at a time")
end

-- Sync wiring ------------------------------------------------------------------------------

local ME, PEER = "Player-1-00000001", "Player-1-00000002"
local guild = { name = nil, members = {} } -- members = { { name, guid } }

local function fakeGuild(name, members)
	guild.name, guild.members = name, members or {}
	env.IsInGuild = function()
		return guild.name ~= nil
	end
	env.GetGuildInfo = function()
		return guild.name
	end
	env.GetNumGuildMembers = function()
		return #guild.members
	end
	env.GetGuildRosterInfo = function(i)
		local m = guild.members[i]
		return m.name, nil, nil, nil, nil, nil, nil, nil, true, nil, nil, nil, nil, nil, nil, nil, m.guid
	end
end

local function refreshRoster()
	fire("GUILD_ROSTER_UPDATE")
	fire("GUILD_ROSTER_UPDATE")
end

-- Everything we send goes to `outbox` as decoded messages; `deliver` plays a message in as if a guildmate sent it.
local function wire()
	local outbox, rx, n = {}, ns.Codec.NewReassembler(), 0
	env.ChatThrottleLib.SendAddonMessage = function(_, _, _, text, _, _, _, callback, arg)
		local encoded = rx:Add("me", text, 0)
		if encoded then
			outbox[#outbox + 1] = ns.Codec.Decode(encoded)
		end
		callback(arg, true, 0)
	end
	local function deliver(senderName, msg)
		n = n + 1
		for _, text in ipairs(ns.Codec.Chunk(ns.Codec.Encode(msg), "t" .. n)) do
			fire("CHAT_MSG_ADDON", "HEARTHSTEAD", text, "GUILD", senderName)
		end
	end
	return outbox, deliver
end

local function countOf(outbox, kind)
	local c = 0
	for _, m in ipairs(outbox) do
		c = c + (m.t == kind and 1 or 0)
	end
	return c
end

local applied = {}
local professions = { k = { [185] = { [2550] = 6238 } } }
ns.Core:RegisterModule("prof", {
	sync = {
		domain = "prof",
		collect = function()
			return professions
		end,
		apply = function(owner, data, ts)
			applied[#applied + 1] = { owner = owner, data = data, ts = ts }
		end,
	},
})

local function no_guild_no_sends()
	print("scenario no_guild_no_sends")
	local outbox = wire()
	fakeGuild(nil)
	fire("PLAYER_GUILD_UPDATE", "player")
	ns.SyncWiring.Refresh("prof")
	fire("PLAYER_REGEN_DISABLED")
	fire("PLAYER_REGEN_ENABLED")
	flushTimers("no guild")
	check(#outbox == 0, "no addon messages sent while not in a guild")
	check(ns.DB.Store("prof") == nil, "no guild store")
end

local function two_peers_sync()
	print("scenario two_peers_sync")
	ns.Comm.OnMessage(ns.SyncWiring.OnMessage) -- an earlier scenario replaced the handler
	local outbox, deliver = wire()
	local roster = { { name = "Tester", guid = ME }, { name = "Peer Two", guid = PEER } }
	fakeGuild("Hearthfolk", roster)
	refreshRoster()
	check(ns.Roster.GuidByName("Peer-Two") == PEER, "roster resolves the peer")
	fire("PLAYER_GUILD_UPDATE", "player")
	flushTimers("login flow")
	check(countOf(outbox, "ANN") >= 1 and countOf(outbox, "DIG") >= 1, "login sends ANN and DIG")
	local store = ns.DB.Store("prof")
	check(store[ME] and store[ME].data == professions, "own record collected into the guild store")

	-- the peer announces; we pull and apply its record
	local peerData = { k = { [171] = { [3000] = 0 } } }
	local peerRec = { t = "REC", d = "prof", o = PEER, ts = 100, h = ns.Sync.Hash(peerData), data = peerData }
	deliver("Peer-Two", { t = "ANN", d = "prof", o = PEER, ts = 100, h = peerRec.h })
	flushTimers("pull")
	check(countOf(outbox, "PULL") >= 1, "we pull the peer's record") -- the harness also fires the retry timer
	deliver("Peer-Two", peerRec)
	check(store[PEER] and store[PEER].ts == 100, "peer record stored")
	check(applied[1] and applied[1].owner == PEER and applied[1].data.k[171], "module apply called")

	-- the peer pulls ours
	deliver("Peer-Two", { t = "PULL", d = "prof", o = { ME } })
	flushTimers("rec")
	check(countOf(outbox, "REC") == 1, "we answer the peer's pull with our record")

	-- unknown sender, own echo and departed owners never reach the store
	local before = #outbox
	local ghostData = { k = {} }
	local ghost =
		{ t = "REC", d = "prof", o = "Player-1-00000009", ts = 5, h = ns.Sync.Hash(ghostData), data = ghostData }
	deliver("Peer-Two", ghost)
	check(store["Player-1-00000009"] == nil, "REC about an owner off the roster is dropped")
	deliver("Stranger", { t = "REC", d = "prof", o = PEER, ts = 200, h = peerRec.h, data = peerData })
	check(store[PEER].ts == 100, "message from a sender not on the roster is dropped")
	deliver("Tester", { t = "ANN", d = "prof", o = PEER, ts = 300, h = "00000000" })
	flushTimers("echo")
	check(#outbox == before, "our own echoed message is ignored")

	-- combat pauses sync until it ends
	fire("PLAYER_REGEN_DISABLED")
	local changed = { k = { [185] = { [2550] = 6238, [2551] = 6239 } } }
	professions = changed
	ns.SyncWiring.Refresh("prof")
	flushTimers("paused")
	local held = countOf(outbox, "ANN")
	fire("PLAYER_REGEN_ENABLED")
	flushTimers("resumed")
	check(store[ME].data == changed, "Refresh stored the new record while paused")
	check(countOf(outbox, "ANN") > held, "announce goes out after combat ends")
	local annAt = countOf(outbox, "ANN")
	local locked = true
	helpers.fake(env.C_ChatInfo, "InChatMessagingLockdown", function()
		return locked
	end)
	fire("PLAYER_REGEN_ENABLED")
	professions = { k = {} }
	ns.SyncWiring.Refresh("prof")
	flushTimers("chat lockdown")
	check(countOf(outbox, "ANN") == annAt, "chat lockdown holds sync after combat ends")
	locked = false
	fire("ADDON_RESTRICTION_STATE_CHANGED") -- the harness fires poll timers at once, so end it by event
	check(countOf(outbox, "ANN") > annAt, "sync resumes once lockdown ends")

	-- disabling the module at runtime stops its domain; enabling brings it back
	ns.Core:SetEnabled("prof", false)
	flushTimers("disabled")
	local off = #outbox
	local appliedBefore = #applied
	professions = { k = { [197] = { [1] = 0 } } }
	ns.SyncWiring.Refresh("prof")
	deliver("Peer-Two", peerRec)
	flushTimers("disabled refresh")
	check(#outbox == off, "disabled module sends nothing")
	check(#applied == appliedBefore, "disabled module applies nothing")
	ns.Core:SetEnabled("prof", true)
	flushTimers("enabled")
	check(countOf(outbox, "ANN") > 0 and #outbox > off, "re-enabled module syncs again")
	check(ns.DB.Store("prof")[ME].data == professions, "re-enabled module collected its record")

	-- departure: the peer leaves the roster for two refreshes
	fakeGuild("Hearthfolk", { roster[1] })
	refreshRoster()
	check(store[PEER] == nil, "departed member's record removed")

	-- guild change: new guild, new stores
	fakeGuild("Other Guild", { roster[1] })
	fire("PLAYER_GUILD_UPDATE", "player")
	flushTimers("guild change")
	check(ns.DB.Store("prof")[PEER] == nil, "other guild does not see the first guild's data")
	check(ns.DB.Store("prof")[ME] ~= nil, "own record collected for the new guild")

	-- leaving the guild: nothing more goes out
	fakeGuild(nil)
	fire("PLAYER_GUILD_UPDATE", "player")
	local n = #outbox
	ns.SyncWiring.Refresh("prof")
	flushTimers("left guild")
	check(#outbox == n, "no sends after leaving the guild")

	-- no player GUID yet: no engine is built, so nothing is sent; it starts once the GUID is known
	local realGuid = env.UnitGUID
	helpers.fake(env, "UnitGUID", function() end)
	fakeGuild("Hearthfolk", { roster[1] })
	fire("PLAYER_GUILD_UPDATE", "player")
	ns.SyncWiring.Refresh("prof")
	flushTimers("no guid")
	check(#outbox == n, "no engine while the player GUID is unknown")
	helpers.fake(env, "UnitGUID", realGuid)
	fire("PLAYER_GUILD_UPDATE", "player")
	flushTimers("guid known")
	check(#outbox > n, "engine starts once the GUID is known")
end

lockdown_retry()
async_restriction_event()
newer_nudge()
no_guild_no_sends()
two_peers_sync()
