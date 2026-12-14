-- Boots DB + Core + Alts against stubs; roster and sync wiring are fakes on ns.
local function boot(t, env)
	env.guild = env.guild or "Hearth"
	env.refreshed = 0
	local noop = function() end
	local frame = { RegisterEvent = noop, UnregisterEvent = noop, SetScript = noop }
	local ns = t.load({ "YourGuild/Core/DB.lua", "YourGuild/Core/Core.lua", "YourGuild/Core/Alts.lua" }, {
		CreateFrame = function()
			return frame
		end,
		GetGuildInfo = function()
			return env.guild
		end,
		UnitGUID = function()
			return env.me or "P-me"
		end,
		UnitName = function()
			return env.name or "Me"
		end,
	})
	ns.DB.Init()
	env.members = env.members or {}
	local stores = 0
	local store = ns.DB.Store
	ns.DB.Store = function(...)
		stores = stores + 1
		return store(...)
	end
	env.storeReads = function()
		return stores
	end
	env.rosterChanged = function()
		for _, fn in ipairs(env.onChange) do
			fn()
		end
	end
	env.onChange = {}
	ns.Roster = {
		OnChange = function(fn)
			env.onChange[#env.onChange + 1] = fn
		end,
		OnDeparted = function() end,
		IsReady = function()
			return env.ready ~= false
		end,
		Get = function(guid)
			return env.members[guid]
		end,
		All = function()
			for guid, m in pairs(env.members) do
				m.name = m.name or guid -- every real member has one
			end
			return pairs(env.members)
		end,
	}
	ns.SyncWiring = {
		Refresh = function(name)
			env.refreshed = env.refreshed + 1
			env.lastRefresh = name
		end,
	}
	return ns
end

-- Puts a synced record for `owner` in the alts store.
local function record(ns, owner, a)
	ns.DB.Store("alts")[owner] = { ts = 1, h = "x", data = { a = a } }
	ns.Core:Modules()[1].spec.sync.apply(owner, { a = a }, 1)
end

-- Members named and noted as { guid = { name, note, officerNote, level } }.
local function noted(t, list)
	local env = { members = {} }
	for guid, m in pairs(list) do
		env.members[guid] = { name = m[1], note = m[2], officerNote = m[3], level = m[4] or 1 }
	end
	local ns = boot(t, env)
	return function(guid)
		return table.concat(ns.Alts.PlayerOf(guid), " "), ns.Alts.Main(ns.Alts.PlayerOf(guid))
	end,
		ns,
		env
end

return {
	test_notes_link_alts = function(t)
		for _, note in ipairs({
			"alt of Daz Lee",
			"Daz Lee's alt",
			"Daz’s alt",
			"DAZ alt",
			"Main: Daz Lee",
			"main - daz",
			"Daz Lee",
			"daz",
			"Enchanter, alt of Daz",
			"One of Daz's alts",
			"Alts of Daz",
		}) do
			local of =
				noted(t, { A = { "Zoe Vale", note, nil, 60 }, B = { "Daz Lee", nil, nil, 20 }, C = { "Cy Marsh" } })
			local all, main = of("A")
			t.eq(all, "A B", note)
			t.eq(main, "B", note .. ": the one named is the main, whatever the levels")
			t.eq((of("B")), "A B", note .. ": seen from the main")
			t.eq((of("C")), "C")
		end
	end,

	test_notes_that_link_nobody = function(t)
		for _, note in ipairs({
			"",
			"main tank, loves Daz",
			"Friend of Daz Lee",
			"alt",
			"My main",
			"alt of Nobody Here",
			"alt of Sam",
			"Zoe Vale's alt",
		}) do
			local of = noted(t, { A = { "Zoe Vale", note }, B = { "Daz Lee" }, D = { "Sam One" }, E = { "Sam Two" } })
			t.eq((of("A")), "A", note)
		end
	end,

	test_note_listing_alts = function(t)
		local of = noted(
			t,
			{ A = { "Zoe Vale", "Alts: Daz, Bo and Cy" }, B = { "Daz Lee" }, C = { "Bo Reed" }, D = { "Cy Marsh" } }
		)
		local all, main = of("D")
		t.eq(all, "A B C D")
		t.eq(main, "A")
	end,

	test_the_same_note_on_every_character = function(t)
		local note = "Main: Daz, alts: Bo, Cy"
		local of =
			noted(t, { A = { "Daz Lee", note, nil, 20 }, B = { "Bo Reed", note, nil, 60 }, C = { "Cy Marsh", note } })
		local all, main = of("C")
		t.eq(all, "A B C")
		t.eq(main, "A", "the one it calls main, not the highest level")
	end,

	test_own_note_beats_a_list = function(t)
		local of = noted(t, {
			A = { "Ann Vale", "alts: Cy" },
			B = { "Bo Reed" },
			C = { "Cy Marsh", "alt of Bo" },
		})
		t.eq((of("C")), "B C")
	end,

	test_notes_join_up = function(t)
		local of, ns = noted(t, {
			A = { "Ann Vale" },
			B = { "Bo Reed", "alt of Ann" },
			C = { "Cy Marsh", nil, "alt of Bo Reed" },
			X = { "Xan One", "alt of Yve" },
			Y = { "Yve Two", "alt of Xan" },
			P = { "Pip Own" },
		})
		local all, main = of("C")
		t.eq(all, "A B C", "an alt's note may name another alt, and officer notes count")
		t.eq(main, "A")
		t.eq((of("X")), "X Y", "two naming each other are linked")
		t.ok(ns.Alts.Noted("C") and not ns.Alts.Noted("P"), "it knows a note did it")
		record(ns, "A", { "P" })
		t.eq((of("B")), "A B C P", "a note adds to what the addon shares")
		ns.DB.Store("alts").A = { ts = 5, h = "x", data = { a = { "P" }, m = "P" } }
		ns.Core:Modules()[1].spec.sync.apply()
		t.eq(select(2, of("C")), "P", "a choice made in the addon beats a note")
		t.eq(ns.Alts.OnlineAs("B"), nil, "and a note never redirects a whisper")
	end,

	test_main = function(t)
		local env = { members = { P1 = { level = 20 }, P2 = { level = 60 }, P3 = { level = 60 } } }
		local ns = boot(t, env)
		record(ns, "P1", { "P2", "P3" })
		local player = ns.Alts.PlayerOf("P1")
		t.eq(ns.Alts.Main(player), "P2", "nobody chose: the highest level, then the lowest guid")
		ns.DB.Store("alts").P1 = { ts = 5, h = "x", data = { a = { "P2", "P3" }, m = "P1" } }
		ns.DB.Store("alts").P3 = { ts = 9, h = "x", data = { a = { "P1", "P2" }, m = "P3" } }
		ns.DB.Store("alts").P2 = { ts = 99, h = "x", data = { a = { "P1", "P3" }, m = "STRANGER" } }
		ns.Core:Modules()[1].spec.sync.apply()
		t.eq(
			ns.Alts.Main(ns.Alts.PlayerOf("P1")),
			"P3",
			"the newest choice wins; one outside the player's own list is ignored"
		)
	end,
	test_set_main = function(t)
		local env = {}
		local ns = boot(t, env)
		ns.DB.Root().account.chars =
			{ ["P-a"] = { name = "A", guild = "Hearth" }, ["P-b"] = { name = "B", guild = "Other" } }
		ns.Alts.SetMain("P-b")
		ns.Alts.SetMain("P-stranger")
		t.eq(ns.Core:Modules()[1].spec.sync.collect().m, nil, "only my characters in this guild can be my main")
		ns.Alts.SetMain("P-a")
		t.eq(env.lastRefresh, "alts", "the choice is shared")
		t.eq(ns.Core:Modules()[1].spec.sync.collect().m, "P-a")
		env.guild = "Other"
		t.eq(ns.Core:Modules()[1].spec.sync.collect().m, nil, "each guild has its own main")
	end,
	test_account_chars_in_guild_only = function(t)
		local env = {}
		local ns = boot(t, env)
		ns.DB.Root().account.chars = {
			["P-a"] = { name = "A", guild = "Hearth" },
			["P-b"] = { name = "B", guild = "Other" },
		}
		ns.Alts.Init()
		local data = ns.Core:Modules()[1].spec.sync.collect()
		t.eq(#data.a, 1)
		t.eq(data.a[1], "P-a")
		t.eq(ns.DB.Root().account.chars["P-me"].guild, "Hearth")
		t.eq(env.lastRefresh, "alts")
		env.guild = nil
		t.eq(ns.Core:Modules()[1].spec.sync.collect(), nil)
	end,

	test_guild_name_after_login = function(t)
		local env = {}
		local ns = boot(t, env)
		env.guild = nil
		ns.Alts.Init()
		env.guild = "Hearth"
		env.rosterChanged()
		t.ok(ns.Alts.IsMine("P-me"), "this character counts once the guild's name is known")
		local before = env.refreshed
		env.rosterChanged()
		t.eq(env.refreshed, before, "and is recorded once")
	end,

	test_collect_is_capped = function(t)
		local ns = boot(t, {})
		for i = 1, 60 do
			ns.DB.Root().account.chars["P-" .. i] = { name = "C" .. i, guild = "Hearth" }
		end
		local sync = ns.Core:Modules()[1].spec.sync
		t.eq(#sync.collect().a, 50)
		t.ok(sync.validate(sync.collect()), "guildmates accept it")
	end,

	test_collect_empty_list_when_alone = function(t)
		local ns = boot(t, {})
		ns.Alts.Init()
		local data = ns.Core:Modules()[1].spec.sync.collect()
		t.eq(#data.a, 0)
	end,

	test_left_guild_keeps_entry_without_guild = function(t)
		local env = {}
		local ns = boot(t, env)
		ns.Alts.Init()
		env.guild = nil
		ns.Core:Modules()[1].spec.events.PLAYER_GUILD_UPDATE()
		t.eq(ns.DB.Root().account.chars["P-me"].name, "Me")
		t.eq(ns.DB.Root().account.chars["P-me"].guild, nil)
	end,

	test_links_symmetric = function(t)
		local ns = boot(t, { members = { ["P-a"] = {}, ["P-b"] = {}, ["P-c"] = {} } })
		record(ns, "P-a", { "P-b" })
		local of = {}
		for _, g in ipairs(ns.Alts.PlayerOf("P-b")) do
			of[g] = true
		end
		t.ok(of["P-a"] and of["P-b"], "B sees A and itself")
		t.eq(#ns.Alts.PlayerOf("P-c"), 1)
	end,

	test_online_as = function(t)
		local env = { members = { ["P-crafter"] = { online = false }, ["P-alt"] = { online = true } } }
		local ns = boot(t, env)
		record(ns, "P-alt", { "P-crafter" })
		record(ns, "P-crafter", { "P-alt" })
		t.eq(ns.Alts.OnlineAs("P-crafter"), "P-alt")
		t.eq(ns.Alts.OnlineAs("P-alt"), nil)
		env.members["P-alt"].online = false
		t.eq(ns.Alts.OnlineAs("P-crafter"), nil)
	end,

	test_departed_alt_removed = function(t)
		local env = { members = { ["P-a"] = {}, ["P-b"] = {} } }
		local ns = boot(t, env)
		ns.Alts.Init()
		record(ns, "P-a", { "P-b" })
		t.eq(#ns.Alts.PlayerOf("P-a"), 2)
		env.members["P-b"] = nil
		env.rosterChanged()
		t.eq(#ns.Alts.PlayerOf("P-a"), 1)
		env.members, env.ready = {}, false
		env.rosterChanged()
		t.eq(#ns.Alts.PlayerOf("P-a"), 2, "an unready roster removes nothing")
	end,

	test_invalid_records_ignored = function(t)
		local ns = boot(t, { members = { ["P-a"] = {}, ["P-b"] = {} } })
		record(ns, "P-a", { "P-b", 5 })
		t.eq(#ns.Alts.PlayerOf("P-b"), 1)
		local big = {}
		for i = 1, 51 do
			big[i] = "P-" .. i
		end
		record(ns, "P-a", big)
		t.eq(#ns.Alts.PlayerOf("P-a"), 1)
		ns.Core:Modules()[1].spec.sync.apply("P-a", { a = { 1 } }, 1) -- must not error
	end,

	test_index_built_once_and_invalidated = function(t)
		local env = { members = { ["P-a"] = {}, ["P-b"] = {} } }
		local ns = boot(t, env)
		ns.Alts.Init()
		record(ns, "P-a", { "P-b" })
		local before = env.storeReads()
		ns.Alts.PlayerOf("P-a")
		ns.Alts.PlayerOf("P-b")
		ns.Alts.PlayerOf("P-a")
		t.eq(env.storeReads(), before + 1, "one scan for repeated calls")
		record(ns, "P-b", { "P-a" }) -- apply drops the index (the helper itself reads the store once)
		before = env.storeReads()
		ns.Alts.PlayerOf("P-a")
		t.eq(env.storeReads(), before + 1)
		env.rosterChanged()
		ns.Alts.PlayerOf("P-a")
		t.eq(env.storeReads(), before + 2)
	end,

	test_online_as_needs_mutual_records = function(t)
		local env = {
			members = { ["P-v"] = { online = false }, ["P-s"] = { online = true } },
		}
		local ns = boot(t, env)
		record(ns, "P-x", { "P-v", "P-s" }) -- forged: a third party claims both
		record(ns, "P-s", { "P-v" })
		t.eq(ns.Alts.OnlineAs("P-v"), nil, "victim's own record does not list the stranger")
		record(ns, "P-v", { "P-s" })
		t.eq(ns.Alts.OnlineAs("P-v"), "P-s")
	end,

	test_who_has_the_addon = function(t)
		local members = {}
		for _, g in ipairs({ "P-me", "P-a", "P-b", "P-c", "P-d" }) do
			members[g] = {}
		end
		local ns = boot(t, { members = members })
		record(ns, "P-a", { "P-b" })
		record(ns, "P-c", {})
		t.ok(ns.Alts.HasAddon("P-a"))
		t.ok(ns.Alts.HasAddon("P-b"), "an alt that never logged in with it")
		t.ok(ns.Alts.HasAddon("P-c"), "an empty list still says they have it")
		t.ok(not ns.Alts.HasAddon("P-d"))
		ns.DB.Root().account.chars["P-me"] = { name = "Me", guild = ns.DB.GuildKey() }
		t.ok(ns.Alts.HasAddon("P-me"), "this player, before their own record is stored")
		t.eq(ns.Alts.CountAddon(), 3, "each player once")
		members["P-c"] = nil
		t.eq(ns.Alts.CountAddon(), 2, "only members")
	end,

	test_guild_update_only_for_player = function(t)
		local env = {}
		local ns = boot(t, env)
		local handler = ns.Core:Modules()[1].spec.events.PLAYER_GUILD_UPDATE
		handler("PLAYER_GUILD_UPDATE", "party1")
		t.eq(env.refreshed, 0)
		handler("PLAYER_GUILD_UPDATE", "player")
		handler("PLAYER_GUILD_UPDATE")
		t.eq(env.refreshed, 2)
	end,

	test_sync_validate = function(t)
		local ns = boot(t, {})
		local validate
		for _, m in ipairs(ns.Core:Modules()) do
			if m.name == "alts" then
				validate = m.spec.sync.validate
			end
		end
		t.ok(validate, "alts declares spec.sync.validate")
		t.ok(validate({ a = { "P-1", "P-2" } }))
		t.ok(not validate({ a = { 5 } }), "non-string guid")
		t.ok(not validate({ a = "P-1" }), "a is not a list")
		t.ok(not validate({}), "no list")
		t.ok(validate({ a = {}, m = "P-1" }))
		t.ok(not validate({ a = {}, m = 5 }))
		t.ok(not validate({ a = {}, x = {} }), "an extra field")
		t.ok(not validate({ a = { "P-1", x = "P-2" } }), "an extra key in the list")
		t.ok(not validate({ a = { "P-1", [3] = "P-2" } }), "a gap")
		t.ok(not validate({ a = { ("x"):rep(41) } }), "too long for a guid")
		local long = {}
		for i = 1, 51 do
			long[i] = "P-" .. i
		end
		t.ok(not validate({ a = long }), "too many links")
	end,
}
