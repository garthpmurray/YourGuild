-- Boots the Roster feature's logic against a fake core: env.members is the roster, env.players links characters.
local function boot(t)
	local env =
		{ members = {}, players = {}, now = 1000000, complete = true, guild = "Night Watch", log = {}, asked = 0 }
	local db = { guilds = {}, messages = {} }
	local ns = t.load({ "YourGuild/Locales/enUS.lua", "YourGuild/Core/Text.lua", "YourGuild_Roster/Locales/enUS.lua" })
	ns.Members, ns.UI = {}, {}
	ns.Core = {
		ModuleDB = function()
			return db
		end,
	}
	ns.DB = {
		GuildKey = function()
			return env.guild
		end,
	}
	ns.Roster = {
		IsComplete = function()
			return env.complete
		end,
		All = function()
			return pairs(env.members)
		end,
		Get = function(guid)
			return env.members[guid]
		end,
	}
	ns.Alts = {
		PlayerOf = function(guid)
			return env.players[guid] or { guid }
		end,
		Main = function(group)
			return group[1]
		end,
		IsMine = function(guid)
			return guid == "ME" or guid == "MY-ALT"
		end,
	}
	ns.Crafters = {
		Names = function(guid)
			return env.crafter == guid and "Tailoring" or ""
		end,
		Level = function(guid, skillLine)
			return guid == "B" and skillLine == 197 and 225 or nil
		end,
		IsOfficer = function()
			return env.officer or false
		end,
		History = function()
			return env.choices or {}
		end,
	}
	local stubs = {
		strtrim = function(s)
			return (s:gsub("^%s+", ""):gsub("%s+$", ""))
		end,
		GetServerTime = function()
			return env.now
		end,
		UnitGUID = function()
			return "ME"
		end,
		IsInGuild = function()
			return env.guild ~= nil
		end,
		issecretvalue = function()
			return false
		end,
		QueryGuildEventLog = function()
			env.asked = env.asked + 1
		end,
		GetNumGuildEvents = function()
			return #env.log
		end,
		GetGuildEventInfo = function(i)
			local e = env.log[i]
			local hours = math.floor((env.now - e.at) / 3600)
			return e[1], e[2], e[3], e[4], 0, 0, math.floor(hours / 24), hours % 24
		end,
		GameTime_GetFormattedTime = function(hour, minute)
			return ("%02d:%02d"):format(hour, minute)
		end,
		date = os.date,
		C_TradeSkillUI = {
			GetTradeSkillDisplayName = function(line)
				return line == 197 and "Tailoring" or nil
			end,
		},
	}
	t.load({ "YourGuild_Roster/Log.lua", "YourGuild_Roster/Welcome.lua", "YourGuild_Roster/Lines.lua" }, stubs, ns)
	return ns.Members, env, db
end

local function member(name, online, level, rank)
	local index = { Officer = 1, Member = 2 }
	return { name = name, online = online or false, level = level, rank = rank, rankIndex = index[rank] }
end

local function namesOf(entries)
	local out = {}
	for i, e in ipairs(entries) do
		out[i] = e.name
	end
	return table.concat(out, ",")
end

-- What the game's own log says: kind, who, whom, rank; hours ago.
local function event(env, hours, ...)
	env.log[#env.log + 1] = { at = env.now - hours * 3600, ... }
end

-- "name what level date" of each line.
local function said(lines)
	local out = {}
	for i, line in ipairs(lines) do
		out[i] = line.text and line.kind == "note" and line.text
			or ("%s %s %s%s"):format(line.entry.name, line.text, line.level, line.by and " by " .. line.by or "")
	end
	return table.concat(out, "; ")
end

-- Ann (officer) with her alt Zoe, who is online; Cy online; Bo offline.
local function family(env)
	env.members = {
		A = member("Ann", false, 60, "Officer"),
		A2 = member("Zoe", true, 20, "Member"),
		B = member("Bo", false, 60, "Member"),
		C = member("Cy", true, 10, "Member"),
	}
	env.players = { A = { "A", "A2" }, A2 = { "A", "A2" } }
end

-- The names listed, alts under their main marked with a star.
local function order(M, opts)
	local out = {}
	for i, line in ipairs(M.Lines.Members(opts)) do
		out[i] = line.member.name .. (line.alt and "*" or "")
	end
	return table.concat(out, " ")
end

return {
	test_first_look_is_silent = function(t)
		local M, env = boot(t)
		env.members = { A = member("Ann"), B = member("Bo") }
		local joined, left = M.Log.Update()
		t.eq(#joined + #left, 0, "everyone already here is not news")
		t.eq(#M.Log.Entries(), 0)
	end,

	test_join_and_leave_while_watching = function(t)
		local M, env = boot(t)
		env.members = { A = member("Ann"), B = member("Bo") }
		M.Log.Update()
		env.members = { A = member("Ann"), C = member("Cy") }
		local joined, left, watching = M.Log.Update()
		t.eq(namesOf(joined), "Cy")
		t.eq(namesOf(left), "Bo")
		t.ok(watching, "seen as it happened")
		t.eq(namesOf(M.Log.Entries()), "Cy,Bo", "newest first")
		joined, left = M.Log.Update()
		t.eq(#joined + #left, 0, "told once")
	end,

	test_changes_while_away = function(t)
		local M, env, db = boot(t)
		db.guilds["Night Watch"] = { known = { A = { name = "Ann" }, B = { name = "Bo" } }, log = {} }
		env.members = { A = member("Ann"), C = member("Cy") }
		local joined, left, watching = M.Log.Update()
		t.eq(namesOf(joined), "Cy", "found at login")
		t.ok(not watching, "but not seen as it happened")
		t.eq(#left, 0, "someone missing gets a second look")
		left = select(2, M.Log.Update())
		t.eq(namesOf(left), "Bo")
	end,

	test_bad_reads = function(t)
		local M, env = boot(t)
		for i = 1, 20 do
			env.members["P" .. i] = member("P" .. i)
		end
		local all = env.members
		M.Log.Update()
		env.complete, env.members = false, {}
		t.eq(select(2, M.Log.Update())[1], nil, "an incomplete read proves nothing")
		env.complete, env.members = true, { P1 = all.P1 }
		for i = 1, 4 do
			t.eq(#select(2, M.Log.Update()), 0, "most of the guild gone is not believed at read " .. i)
		end
		env.members = all
		M.Log.Update()
		env.members = { P1 = all.P1 }
		t.eq(#select(2, M.Log.Update()), 0, "the count starts again once they are back")
		for _ = 1, 3 do
			M.Log.Update()
		end
		t.eq(#select(2, M.Log.Update()), 19, "until it has held for five reads")
	end,

	test_history_is_cleaned_up = function(t)
		local M, env, db = boot(t)
		env.members = { A = member("Ann"), B = member("Bo") }
		M.Log.Update()
		env.members = { A = member("Ann") }
		M.Log.Update()
		t.eq(db.guilds["Night Watch"].known.B, nil, "a leaver is dropped from the known members")
		t.eq(#M.Log.Entries(), 1)
		env.now = env.now + 61 * 86400
		M.Log.Update()
		t.eq(#M.Log.Entries(), 0, "and their name goes from the list after 60 days")
	end,

	test_each_guild_apart = function(t)
		local M, env = boot(t)
		env.members = { A = member("Ann") }
		M.Log.Update()
		env.guild, env.members = "Other", { Z = member("Zed") }
		local joined, left = M.Log.Update()
		t.eq(#joined + #left, 0, "another guild is a first look, not an exodus")
	end,

	test_welcome_text = function(t)
		local W = boot(t).Welcome
		t.eq(W.Fill("Hi {name}!", { "Ann" }), "Hi Ann!")
		t.eq(W.Fill("Hi {name}!", { "Ann", "Bo", "Cy" }), "Hi Ann, Bo and Cy!")
		t.eq(W.Fill("Hi {name}!", { "A", "B", "C", "D", "E" }), "Hi A, B, C and 2 more!")
		t.eq(W.Fill("100% |cffff0000{name}", { "A%1" }), "100% cffff0000A%1", "no chat codes, and % is only a letter")
		t.eq(#W.Fill(("x"):rep(300), { "A" }), 255, "cut to a chat message's limit")
		t.eq(#W.Fill(("x"):rep(254) .. "é", { "A" }), 254, "never half a letter")
		t.eq(#W.Fill(("x"):rep(253) .. "é" .. "y", { "A" }), 253, "a letter at the cut goes whole")
	end,

	test_members_by_player = function(t)
		local M, env = boot(t)
		family(env)
		t.eq(order(M, {}), "Ann Zoe* Cy Bo", "players with someone online first, alts under their main")
		local lines = M.Lines.Members({})
		t.ok(lines[1].around and not lines[4].around, "a player is around when any of their characters is on")
		t.ok(lines[2].last and not lines[1].last, "the branch ends at the last alt")
		t.eq(order(M, { query = "zoe" }), "Ann Zoe*", "finding an alt shows the whole player")
		t.eq(order(M, { query = "officer" }), "Ann Zoe*", "ranks are searched too")
		t.eq(M.Lines.Members({ query = "nobody" })[1].kind, "note")
		env.members.C.note, env.members.C.officerNote = "Fishing buddy", "On trial"
		t.eq(order(M, { query = "fishing" }), "Cy", "so are guild notes")
		t.eq(order(M, { query = "trial" }), "Cy", "and officer notes, for those who can read them")
	end,

	test_sorting = function(t)
		local M, env = boot(t)
		family(env)
		t.eq(order(M, { sort = "name" }), "Ann Zoe* Bo Cy")
		t.eq(order(M, { sort = "name", desc = true }), "Cy Bo Ann Zoe*", "backwards, but alts stay under their main")
		t.eq(order(M, { sort = "level", desc = true }), "Ann Zoe* Bo Cy", "a main's level counts, not an alt's")
		t.eq(order(M, { sort = "rank" }), "Ann Zoe* Cy Bo", "equal ranks: online first")
		env.members.A2.online, env.members.A2.lastOnline = false, 900
		env.members.A.lastOnline, env.members.B.lastOnline = 50, 100
		t.eq(order(M, {}), "Cy Ann Zoe* Bo", "until a heading is clicked: whichever character was on last")
		t.eq(order(M, { sort = "seen" }), "Cy Ann Bo Zoe", "each character by what the column shows")
		t.eq(order(M, { sort = "seen", desc = true }), "Zoe Bo Ann Cy")
		t.eq(M.Lines.Members({ sort = "seen" })[4].of, "Ann", "an alt listed apart says whose it is")
		env.members.A.online, env.members.A.zone = true, "Westfall"
		env.members.C.zone = "Ashenvale"
		env.members.B.online, env.members.B.zone = true, "Duskwood"
		t.eq(order(M, { sort = "seen" }), "Cy Bo Ann Zoe", "who is online by zone, then the rest")
	end,

	test_filters = function(t)
		local M, env = boot(t)
		family(env)
		env.members.A3 = member("Yan", false, 30, "Member")
		env.players.A = { "A", "A2", "A3" }
		env.players.A2, env.players.A3 = env.players.A, env.players.A
		t.eq(order(M, { show = "online" }), "Ann Zoe* Cy", "who is online, an alt under their main, no other alts")
		t.eq(order(M, { show = "online", sort = "seen" }), "Cy Zoe", "by zone: only who is online")
		env.members.A3, env.players = nil, { A = { "A", "A2" }, A2 = { "A", "A2" } }
		local zoe = M.Lines.Members({ show = 2 })[2]
		t.eq(zoe.of, "Ann", "an alt listed alone says whose it is")
		t.ok(not zoe.alt, "and hangs on no branch")
		t.eq(order(M, { show = 1 }), "Ann", "one rank")
		local side = {}
		for i, line in ipairs(M.Lines.Side()) do
			side[i] = line.text .. (line.count or "")
		end
		t.eq(
			table.concat(side, " "),
			"Everyone4 Online2 Ranks Officer1 Member3 Guild log",
			"everyone has the guild's log"
		)
		t.ok(M.Lines.Side()[6].pinned, "pinned to the bottom")
	end,

	test_facts = function(t)
		local M, env = boot(t)
		env.members = { A = member("Ann", true, 60, "Officer") }
		M.Log.Update()
		env.members.B = member("Bo", false, 12, "Member")
		env.members.B.lastOnline, env.members.B.note, env.members.B.profs = 7200, "Ann's alt", { 197, 5 }
		M.Log.Update()
		env.now = env.now + 2 * 86400
		env.crafter = "B"
		local out = {}
		for i, fact in ipairs(M.Lines.Facts("B")) do
			out[i] = fact[1] .. "=" .. fact[2]
		end
		t.eq(
			table.concat(out, "; "),
			"Rank=Member; Last online=2h ago; Professions=Tailoring 225; Guild crafter=Tailoring; Joined=2d ago; Note=Ann's alt",
			"what is known, and nothing that isn't"
		)
	end,

	test_message_list = function(t)
		local M, _, db = boot(t)
		db.messages = { "one", nil, "three" }
		t.eq(table.concat(M.Welcome.Saved(), ","), "one,,three", "a gap left by 0.4.0 is an empty box")
		M.Welcome.Save(5, "  five ")
		t.eq(table.concat(M.Welcome.Saved(), ","), "one,,three,,  five ", "each stays in its box, as typed")
		t.eq(table.concat(M.Welcome.Messages(), ","), "one,three,five", "empty ones are never picked")
		for i = 1, 5 do
			M.Welcome.Save(i, "")
		end
		t.eq(#M.Welcome.Messages(), 0)
	end,

	test_history_welcome = function(t)
		local M, env = boot(t)
		env.members = { A = member("Ann") }
		M.Log.Update()
		env.members = { A = member("Ann"), B = member("Bo") }
		M.Log.Update()
		t.ok(M.Lines.GuildLog()[1].welcome, "a new member can be welcomed from the list")
		env.now = env.now + 8 * 86400
		t.ok(not M.Lines.GuildLog()[1].welcome, "but not a week later")
	end,

	test_levels = function(t)
		local M, env, db = boot(t)
		env.members = { A = member("Ann", true, 60), B = member("Bo", false, 12) }
		M.Log.Update()
		env.members.B.level = 14
		env.members.C = member("Cy", true, 5)
		M.Log.Update()
		env.members.C.level = 9
		env.members.B = nil
		M.Log.Update()
		t.eq(
			said(M.Lines.GuildLog()),
			"Bo Left 14; Cy Joined 9",
			"the last level of who left, and today's of who joined"
		)
		table.insert(
			db.guilds["Night Watch"].log,
			1,
			{ kind = "left", guid = "O", name = "Old", class = "MAGE", at = env.now - 9 }
		)
		t.eq(M.Lines.GuildLog()[3].level, "-", "an entry from before levels were saved")
	end,

	test_sure_times = function(t)
		local M, env, db = boot(t)
		db.guilds["Night Watch"] = { known = { A = { name = "Ann" }, B = { name = "Bo" } }, log = {} }
		env.members = { A = member("Ann"), C = member("Cy") }
		M.Log.Update()
		M.Log.Update()
		local lines = M.Lines.GuildLog()
		t.eq(said(lines), "Bo Left -; Cy Joined -")
		t.ok(not lines[1].entry.sure and not lines[2].entry.sure, "found at login: nobody knows when")
		t.eq(lines[1].date, "no data")
		t.ok(lines[1].unsure, "shown in grey")
		t.ok(lines[1].tip[2], "and the tooltip says why")
		env.members.D = member("Di")
		M.Log.Update()
		lines = M.Lines.GuildLog()
		t.ok(lines[1].entry.sure, "seen as it happened")
		t.eq(lines[1].date, "Today")
		env.now = env.now + 3 * 86400
		t.eq(M.Lines.GuildLog()[1].date, (tostring(os.date("%b %d", env.now - 3 * 86400)):gsub(" 0", " ")))
		t.ok(M.Lines.GuildLog()[1].tip[1]:find("3d ago", 1, true), "how long ago is in the tooltip")
	end,

	test_game_log_corrects = function(t)
		local M, env, db = boot(t)
		db.guilds["Night Watch"] = { known = { A = { name = "Ann" }, B = { name = "Bo", level = 30 } }, log = {} }
		env.members = { A = member("Ann"), C = member("Cy", false, 8) }
		M.Log.Update()
		t.eq(env.asked, 1, "the game is asked for its log at login")
		M.Log.Update()
		t.eq(env.asked, 2, "and when something changed")
		M.Log.Update()
		t.eq(env.asked, 2, "but not for every roster read")
		event(env, 80, "invite", "Ann", "Cy", "Guild Master")
		event(env, 79, "join", "Cy")
		event(env, 50, "remove", "Ann", "Bo")
		M.Log.Read()
		local lines = M.Lines.GuildLog()
		t.eq(said(lines), "Bo Removed 30; Cy Joined 8")
		t.eq(lines[1].entry.at, env.now - 50 * 3600, "the real time")
		t.ok(lines[1].entry.sure and lines[2].entry.sure)
		env.now = env.now + 1800
		M.Log.Read()
		t.eq(#M.Lines.GuildLog(), 2, "reading it again adds nothing")
	end,

	test_game_log_fills_gaps = function(t)
		local M, env = boot(t)
		env.members = { A = member("Ann"), B = member("Bo", false, 20) }
		M.Log.Update()
		event(env, 24 * 70, "quit", "Ancient")
		event(env, 300, "join", "Bo")
		event(env, 200, "quit", "Bo")
		event(env, 150, "join", "Cy")
		event(env, 100, "quit", "Cy")
		event(env, 99, "join", "Bo")
		M.Log.Read()
		t.eq(
			said(M.Lines.GuildLog()),
			"Bo Came Back 20; Cy Left -; Cy Joined -; Bo Left -; Bo Joined 20",
			"who came and went unseen, and nothing over 60 days old"
		)
		t.eq(M.Lines.GuildLog()[1].entry.guid, "B", "a member is known by name")
		local side = M.Lines.Side()
		t.eq(side[#side].count, nil, "what was there before us is not new")
	end,

	test_game_log_first = function(t)
		local M, env = boot(t)
		env.members = { A = member("Ann"), B = member("Bo", false, 33) }
		M.Log.Update()
		event(env, 0, "quit", "Bo")
		M.Log.Read()
		t.eq(#M.Log.Entries(), 1, "the game's log knew before the roster")
		env.members = { A = member("Ann") }
		local _, left = M.Log.Update()
		t.eq(namesOf(left), "Bo", "it is still told")
		t.eq(said(M.Lines.GuildLog()), "Bo Left 33", "and stays one line, with the level")
	end,

	test_found_late_while_watching = function(t)
		local M, env = boot(t)
		env.members = { A = member("Ann"), B = member("Bo", false, 33) }
		M.Log.Update()
		event(env, 5, "quit", "Bo")
		env.members = { A = member("Ann") }
		M.Log.Update()
		M.Log.Read()
		t.eq(said(M.Lines.GuildLog()), "Bo Left 33", "a read that came hours later is the same change")
		t.eq(M.Log.Entries()[1].at, env.now - 5 * 3600, "at its real time")
	end,

	test_old_game_log_is_not_new = function(t)
		local M, env = boot(t)
		env.members = { A = member("Ann"), B = member("Bo") }
		M.Log.Update()
		event(env, 1, "join", "Bo")
		M.Log.Read()
		t.eq(#M.Log.Entries(), 1)
		env.now = env.now + 60 * 86400 - 1800
		M.Log.Update()
		M.Log.Read()
		t.eq(#M.Log.Entries(), 0, "what just went after 60 days doesn't come back")
		t.eq(M.Log.New(), 0, "or count as new")
	end,

	test_same_hour = function(t)
		local M, env = boot(t)
		env.officer = true
		env.members = { A = member("Ann"), C = member("Cy", true, 8) }
		M.Log.Update()
		event(env, 5, "join", "Cy")
		event(env, 5, "promote", "Ann", "Cy", "Veteran")
		M.Log.Read()
		t.eq(
			said(M.Lines.GuildLog()),
			"Cy Promoted to Veteran 8 by Ann; Cy Joined 8",
			"joining comes before a promotion"
		)
	end,

	test_back_without_an_invite = function(t)
		local M, env = boot(t)
		env.officer = true
		env.members = { A = member("Ann"), C = member("Cy", true, 8) }
		M.Log.Update()
		event(env, 90, "invite", "Ann", "Cy")
		event(env, 89, "join", "Cy")
		event(env, 60, "quit", "Cy")
		event(env, 30, "join", "Cy")
		M.Log.Read()
		t.eq(
			said(M.Lines.GuildLog()),
			"Cy Came Back 8; Cy Left -; Cy Joined 8 by Ann",
			"an invite from before they left isn't why they came back"
		)
	end,

	test_officer_months_later = function(t)
		local M, env = boot(t)
		env.members = { A = member("Ann"), B = member("Bo", false, 20) }
		M.Log.Update()
		env.members = { A = member("Ann") }
		M.Log.Update()
		env.now = env.now + 35 * 86400
		event(env, 34 * 24, "remove", "Ann", "Bo") -- the game's months are rough
		env.officer = true
		M.Log.Read()
		t.eq(said(M.Lines.GuildLog()), "Bo Removed 20 by Ann", "who did it is found a month later too")
	end,

	test_renamed_guild_crafter = function(t)
		local M, env = boot(t)
		env.officer = true
		env.members = { A = member("Ann"), C = member("Cy", true, 8) }
		M.Log.Update()
		env.choices = { { guid = "C", line = 197, prof = "Tailoring", on = true, at = env.now, by = "A" } }
		M.Log.Crafters()
		env.members.C = member("Cy Marsh", true, 8)
		M.Log.Crafters()
		t.eq(said(M.Lines.GuildLog()), "Cy Marsh Made Guild Crafter (Tailoring) 8 by Ann", "one choice, one line")
	end,

	test_no_game_log = function(t)
		local M, env = boot(t)
		M.Log.Read()
		env.members = { A = member("Ann") }
		M.Log.Update()
		M.Log.Read()
		event(env, 5, "join", nil)
		event(env, 5, "quit", nil)
		event(env, 5, "remove", "Ann", nil)
		M.Log.Read()
		t.eq(#M.Log.Entries(), 0, "an event without a name is no use")
	end,

	test_history_filters = function(t)
		local M, env = boot(t)
		env.members = { A = member("Ann"), B = member("Bo") }
		M.Log.Update()
		env.members = { A = member("Ann"), C = member("Cy") }
		M.Log.Update()
		t.eq(said(M.Lines.GuildLog(" bO")), "Bo Left -", "names are searched")
		t.eq(said(M.Lines.GuildLog("joined")), "Cy Joined -", "and what happened")
		t.eq(said(M.Lines.GuildLog("zz")), "No one matches that.")
		env.players.C = { "A", "C" }
		t.eq(M.Lines.GuildLog("cy")[1].of, "Ann", "a known player's new character says whose it is")
	end,

	test_new_count = function(t)
		local M, env = boot(t)
		local function count()
			for _, line in ipairs(M.Lines.Side()) do
				if line.key == "log" then
					return line.count
				end
			end
		end
		env.members = { A = member("Ann"), B = member("Bo") }
		M.Log.Update()
		t.eq(count(), nil)
		env.now = env.now + 10
		env.members = { A = member("Ann"), C = member("Cy") }
		M.Log.Update()
		t.eq(count(), 2)
		M.Log.Looked()
		t.eq(count(), nil, "until the list is opened")
	end,

	test_guild_log = function(t)
		local M, env = boot(t)
		env.members = { A = member("Ann"), C = member("Cy", true, 8), W = member("Wren", true, 12) }
		M.Log.Update()
		event(env, 90, "quit", "Wren")
		event(env, 80, "invite", "Ann", "Cy", "Guild Master")
		event(env, 79, "join", "Cy")
		event(env, 70, "invite", "Ann", "Lark", "Guild Master")
		event(env, 60, "join", "Wren")
		event(env, 50, "promote", "Ann", "Cy", "Veteran")
		event(env, 40, "demote", "Ann", "Cy", "Member")
		event(env, 30, "remove", "Ann", "Pip")
		M.Log.Read()
		t.eq(
			said(M.Lines.GuildLog()),
			"Pip Removed -; Wren Came Back 12; Cy Joined 8; Wren Left -",
			"a member sees who joined and left, not who did it"
		)
		env.officer = true
		M.Log.Read()
		env.now = env.now + 1800
		M.Log.Read()
		t.eq(
			said(M.Lines.GuildLog()),
			"Pip Removed - by Ann; Cy Demoted to Member 8 by Ann; Cy Promoted to Veteran 8 by Ann; Wren Came Back 12; "
				.. "Lark Invited - by Ann; Cy Joined 8 by Ann; Wren Left -",
			"each once, with an accepted invite in its join"
		)
		t.eq(said(M.Lines.GuildLog("promoted")), "Cy Promoted to Veteran 8 by Ann")
		t.eq(#M.Lines.GuildLog("ann"), 5, "who did it is searched too")
		env.now = env.now + 61 * 86400
		env.log = {}
		M.Log.Update()
		t.eq(M.Lines.GuildLog()[1].kind, "note", "gone after 60 days")
	end,

	test_guild_crafters_in_the_log = function(t)
		local M, env = boot(t)
		env.members = { A = member("Ann"), C = member("Cy", true, 8) }
		M.Log.Update()
		local at = env.now - 3600
		env.choices = { { guid = "C", prof = "Tailoring", on = true, at = at } }
		M.Log.Crafters()
		t.eq(M.Lines.GuildLog()[1].kind, "note", "nothing is kept for someone who is no officer")
		env.officer = true
		M.Log.Crafters()
		t.eq(said(M.Lines.GuildLog()), "Cy Made Guild Crafter (Tailoring) 8", "who chose them isn't known yet")
		env.choices[1].by = "A"
		M.Log.Crafters()
		t.eq(said(M.Lines.GuildLog()), "Cy Made Guild Crafter (Tailoring) 8 by Ann", "until their record comes")
		t.eq(M.Lines.GuildLog()[1].tip[1], "Made Guild Crafter (Tailoring)", "and the tooltip says it in full")
		env.choices = { { guid = "C", prof = "Tailoring", on = false, at = env.now, by = "A" } }
		M.Log.Crafters()
		t.eq(
			said(M.Lines.GuildLog()),
			"Cy Removed as Guild Crafter (Tailoring) 8 by Ann; Cy Made Guild Crafter (Tailoring) 8 by Ann",
			"the earlier choice stays in the log"
		)
		env.members.C = nil
		env.choices[1].guid = "GONE"
		M.Log.Crafters()
		t.eq(#M.Lines.GuildLog(), 2, "a choice about someone we never knew is left out")
	end,
}
