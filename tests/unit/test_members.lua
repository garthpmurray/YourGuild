-- Boots the Roster feature's logic against a fake core: env.members is the roster, env.players links characters.
local function boot(t)
	local env = { members = {}, players = {}, now = 1000000, complete = true, guild = "Night Watch" }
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
		t.eq(table.concat(side, " "), "Everyone4 Online2 Ranks Officer1 Member3 History Joined and left")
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
		t.ok(M.Lines.History()[1].welcome, "a new member can be welcomed from the list")
		env.now = env.now + 8 * 86400
		t.ok(not M.Lines.History()[1].welcome, "but not a week later")
	end,
}
