-- Boots Roster with a fake guild: members = { { name, online, guid, last = {y,m,d,h}, p1, p2 } ... }.
local function boot(t, members, extra)
	local env = { members = members, inGuild = true, guild = "Guild", now = 1000, timers = {}, requests = 0 }
	local frame = { events = {} }
	function frame:RegisterEvent(e)
		self.events[e] = true
	end
	function frame:SetScript(_, fn)
		self.onEvent = fn
	end
	local stubs = {
		CreateFrame = function()
			return frame
		end,
		GetTime = function()
			return env.now
		end,
		IsInGuild = function()
			return env.inGuild
		end,
		GetGuildInfo = function()
			return env.inGuild and env.guild or nil
		end,
		GetNumGuildMembers = function()
			return #env.members
		end,
		GetGuildRosterInfo = function(i)
			local m = env.members[i]
			return m.name, "Rank", 1, 60, "Class", "Zone", "", "", m.online, 0, "C", 0, 0, false, false, 0, m.guid
		end,
		GetGuildRosterShowOffline = function()
			return env.showOffline ~= false
		end,
		GetGuildRosterLastOnline = function(i)
			local l = env.members[i].last
			if l then
				return l[1], l[2], l[3], l[4]
			end
		end,
		C_Timer = {
			After = function(_, fn)
				env.timers[#env.timers + 1] = fn
			end,
		},
		C_GuildInfo = {
			GuildRoster = function()
				env.requests = env.requests + 1
			end,
		},
		C_ChatInfo = {
			InChatMessagingLockdown = function()
				return env.locked
			end,
		},
		C_Club = {
			GetGuildClubId = function()
				return 7
			end,
			GetClubMembers = function()
				if env.locked then
					return "SECRET"
				end
				local ids = {}
				for i in ipairs(env.members) do
					ids[i] = i
				end
				return ids
			end,
			GetMemberInfo = function(_, i)
				local m = env.members[i]
				return { guid = m.guid, profession1ID = m.p1, profession2ID = m.p2 }
			end,
		},
		issecretvalue = function(v)
			return v == "SECRET"
		end,
	}
	for k, v in pairs(extra or {}) do
		stubs[k] = v
	end
	local ns = t.load({ "YourGuild/Core/DB.lua", "YourGuild/Core/Roster.lua" }, stubs)
	function env.flush()
		local q = env.timers
		env.timers = {}
		for _, fn in ipairs(q) do
			fn()
		end
	end
	function env.update()
		frame.onEvent(frame, "GUILD_ROSTER_UPDATE")
		env.flush()
	end
	ns.Roster.Init()
	env.flush()
	return ns.Roster, env, frame
end

local function three()
	return {
		{ name = "Aria Stone-Realm", online = true, guid = "Player-1-A", p1 = 171, p2 = 164 },
		{ name = "Bram Oak", online = false, guid = "Player-1-B", last = { 0, 1, 2, 3 } },
		{ name = "Cora Vale", online = false, guid = "Player-1-C", last = { 1, 0, 0, 0 } },
	}
end

return {
	test_chat_lockdown_keeps_professions = function(t)
		local R, env = boot(t, three())
		env.locked = true
		env.members[1].online = false
		env.update()
		t.eq(R.Get("Player-1-A").online, false, "the roster still refreshes")
		t.eq(R.Get("Player-1-A").profs[1], 171, "and the professions read before stay")
	end,

	test_reads_roster = function(t)
		local R, env, frame = boot(t, three())
		t.ok(frame.events.GUILD_ROSTER_UPDATE)
		t.ok(env.requests >= 1, "requests roster at Init")
		t.ok(R.IsReady())
		local a, b = R.Get("Player-1-A"), R.Get("Player-1-B")
		t.eq(a.name, "Aria Stone-Realm")
		t.eq(a.online, true)
		t.eq(a.lastOnline, nil)
		t.eq(a.profs[1], 171)
		t.eq(a.profs[2], 164)
		t.eq(b.online, false)
		t.eq(b.lastOnline, ((30 + 2) * 24 + 3) * 3600)
		t.eq(R.Get("Player-1-C").lastOnline, 365 * 86400)
		t.eq(R.Get("nope"), nil)
		local n = 0
		for guid, rec in R.All() do
			t.eq(R.Get(guid), rec)
			n = n + 1
		end
		t.eq(n, 3)
	end,

	test_sender_name_forms = function(t)
		local R = boot(t, three())
		t.eq(R.GuidByName("Bram-Oak"), "Player-1-B")
		t.eq(R.GuidByName("Bram Oak"), "Player-1-B")
		t.eq(R.GuidByName("Bram Oak-Realm"), "Player-1-B")
		t.eq(R.GuidByName("Aria-Stone"), "Player-1-A", "roster name with realm suffix")
		t.eq(R.GuidByName("Aria-Stone-Realm"), "Player-1-A")
		t.eq(R.GuidByName("Nobody-Here"), nil)
	end,

	test_single_word_and_collisions = function(t)
		local R = boot(t, {
			{ name = "Aria", online = true, guid = "G-A" },
			{ name = "Bram Oak-Realm", online = true, guid = "G-B" },
			{ name = "Dup One", online = true, guid = "G-D1" },
			{ name = "Dup One-Other", online = true, guid = "G-D2" },
		})
		t.eq(R.GuidByName("Aria-Realm"), "G-A")
		t.eq(R.GuidByName("Aria"), "G-A")
		t.eq(R.GuidByName("Bram-Oak-Realm"), "G-B")
		t.eq(R.GuidByName("Dup-One"), nil, "ambiguous key resolves to nobody")
	end,

	test_secret_skipped = function(t)
		---@type table
		local m = three()
		m[1].p1 = "SECRET"
		local R = boot(t, m)
		t.eq(#R.Get("Player-1-A").profs, 1)
		t.eq(R.Get("Player-1-A").profs[1], 164)
		m[1].p2 = "SECRET"
		local R2 = boot(t, m)
		t.eq(#R2.Get("Player-1-A").profs, 0)
	end,

	test_hidden_offline_members_are_not_gone = function(t)
		local R, env = boot(t, three())
		local gone = 0
		R.OnDeparted(function()
			gone = gone + 1
		end)
		env.showOffline, env.members = false, { env.members[1] }
		for _ = 1, 3 do
			env.update()
		end
		t.eq(gone, 0, "offline members are hidden, not gone")
		t.ok(not R.IsComplete(), "and nothing else may take them for gone")
		env.showOffline = true
		env.update()
		env.update()
		t.eq(gone, 2, "shown again and still missing: gone")
	end,

	test_empty_roster_deletes_nothing = function(t)
		local R, env = boot(t, three())
		local gone = {}
		R.OnDeparted(function(g)
			gone[#gone + 1] = g
		end)
		local full = env.members
		env.members = {}
		env.update()
		env.update()
		env.update()
		t.eq(#gone, 0)
		t.ok(R.IsReady())
		t.ok(R.Get("Player-1-A"))
		env.members, env.inGuild = full, false
		env.update()
		env.update()
		t.eq(#gone, 0)
	end,

	test_departure = function(t)
		local R, env = boot(t, three())
		local gone, changes = {}, 0
		R.OnDeparted(function(g)
			gone[#gone + 1] = g
		end)
		R.OnChange(function()
			changes = changes + 1
		end)
		local c = table.remove(env.members, 3)
		env.update()
		t.eq(#gone, 0, "one missed refresh is not a departure")
		t.eq(changes, 1)
		env.update()
		t.eq(#gone, 1)
		t.eq(gone[1], "Player-1-C")
		t.eq(R.Get("Player-1-C"), nil)
		t.eq(R.GuidByName("Cora Vale"), nil)
		env.update()
		t.eq(#gone, 1, "fires once")
		-- reappearing after one miss resets the count
		env.members[#env.members + 1] = c
		env.update()
		table.remove(env.members, 3)
		env.update()
		env.members[#env.members + 1] = c
		env.update()
		table.remove(env.members, 3)
		env.update()
		t.eq(#gone, 1)
	end,

	test_throttle = function(t)
		local R, env, frame = boot(t, three())
		env.requests = 0
		for _ = 1, 5 do
			frame.onEvent(frame, "GUILD_ROSTER_UPDATE")
		end
		t.eq(#env.timers, 1, "burst coalesces into one rebuild")
		env.flush()
		env.now = env.now + 30
		frame.onEvent(frame, "GUILD_ROSTER_UPDATE")
		env.flush()
		t.eq(env.requests, 0, "no roster request within 60 s")
		env.now = env.now + 31
		frame.onEvent(frame, "GUILD_ROSTER_UPDATE")
		env.flush()
		t.eq(env.requests, 1)
		t.ok(R.IsReady())
	end,

	test_change_within_throttle_is_asked_for_later = function(t)
		local _, env, frame = boot(t, three())
		env.requests = 0
		for _ = 1, 3 do
			frame.onEvent(frame, "GUILD_ROSTER_UPDATE", true)
		end
		t.eq(env.requests, 0, "not at once")
		t.eq(#env.timers, 2, "one late request and one rebuild")
		env.flush()
		t.eq(env.requests, 1, "but not forgotten")
		frame.onEvent(frame, "GUILD_ROSTER_UPDATE", false)
		env.flush()
		t.eq(env.requests, 1, "the answer asks for nothing more")
	end,

	test_secret_guids_no_departure = function(t)
		local R, env = boot(t, three())
		local gone = {}
		R.OnDeparted(function(g)
			gone[#gone + 1] = g
		end)
		for _, m in ipairs(env.members) do
			m.guid = "SECRET"
		end
		env.update()
		env.update()
		env.update()
		t.eq(#gone, 0)
		local n = 0
		for _ in R.All() do
			n = n + 1
		end
		t.eq(n, 3)
		t.ok(R.Get("Player-1-A"))
	end,

	test_complete_flag = function(t)
		local R, env = boot(t, three())
		t.ok(R.IsComplete(), "every row readable")
		env.members[2].name = "SECRET"
		env.update()
		t.ok(not R.IsComplete(), "one unreadable row makes the read partial")
		env.members[2].name = "Bram Oak"
		env.update()
		t.ok(R.IsComplete())
		env.guild = "Other"
		t.ok(not R.IsComplete(), "a read of another guild is not complete for this one")
	end,

	test_guild_change_wipes = function(t)
		local R, env = boot(t, three())
		env.guild = "Other"
		env.members = { { name = "Dara New", online = true, guid = "Player-1-D" } }
		env.update()
		t.eq(R.Get("Player-1-A"), nil, "the old guild's members are gone")
		t.ok(R.Get("Player-1-D"))
		t.eq(R.GuidByName("Aria-Stone"), nil)
		env.inGuild = false
		env.update()
		t.ok(not R.IsReady(), "leaving the guild clears the roster")
		t.eq(R.Get("Player-1-D"), nil)
	end,
}
