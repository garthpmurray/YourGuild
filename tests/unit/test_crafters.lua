-- Who the officers chose as guild crafters: one client of Crafters on a fake roster, store and sync wiring.
-- Rank 0 is the guild master, 1 the officers, 2 everyone else.
local function boot(t, me, members)
	local env = {
		me = me,
		members = members,
		now = 1000,
		complete = true,
		store = {},
		by = {},
		schools = {},
		learned = {},
		known = {},
		prof = {},
		toasts = {},
		fired = 0,
	}
	local db = { told = {} }
	local ns = t.load({ "YourGuild/Locales/enUS.lua", "YourGuild/Core/Codec.lua", "YourGuild/Core/Domains.lua" }, {
		issecretvalue = function()
			return false
		end,
	})
	t.load({ "YourGuild/Core/Sync.lua" }, nil, ns)
	ns.DB = {
		Store = function(domain)
			return ({ prof = env.prof, crby = env.by, crsch = env.schools, sch = env.learned })[domain] or env.store
		end,
	}
	ns.Roster = {
		Get = function(guid)
			return env.members[guid]
		end,
		IsComplete = function()
			return env.complete
		end,
		OnChange = function(fn)
			env.rosterChanged = fn
		end,
	}
	ns.UI = {
		Toast = function(text)
			env.toasts[#env.toasts + 1] = text
		end,
	}
	ns.Core = {
		RegisterModule = function(_, name, spec)
			env.specs = env.specs or {}
			env.specs[name], env.spec = spec, env.spec or spec
		end,
		ModuleDB = function()
			return db
		end,
	}
	ns.SyncWiring = {
		Refresh = function(name) -- what the engine's SetOwn does: equal contents are not published again
			local spec = env.specs[name]
			local data, store = spec.sync.collect(), ns.DB.Store(spec.sync.domain)
			local own = store[env.me]
			local h = data and ns.Sync.Hash(data)
			if data and not (own and own.h == h) then
				store[env.me] = { ts = env.now, h = h, data = data }
				env.published = (env.published or 0) + (store == env.store and 1 or 0)
			end
		end,
	}
	t.load({ "YourGuild/Core/Crafters.lua" }, {
		issecretvalue = function(v)
			return env.secret ~= nil and v == env.secret
		end,
		UnitGUID = function()
			return env.me
		end,
		GetServerTime = function()
			return env.now
		end,
		C_GuildInfo = {
			GuildControlGetRankFlags = function(order)
				return { [22] = order == 2 }
			end,
		},
		C_TradeSkillUI = {
			GetTradeSkillDisplayName = function(line)
				return ({ [197] = "Tailoring", [185] = "Cooking", [171] = "Alchemy", [165] = "Leatherworking" })[line]
			end,
		},
		C_SpellBook = {
			IsSpellKnown = function(id)
				return env.known[id] == true
			end,
		},
	}, ns)
	ns.Crafters.OnChange(function()
		env.fired = env.fired + 1
	end)
	ns.Crafters.Init()
	-- A record arriving from a guildmate.
	function env.receive(owner, data)
		env.store[owner] = { ts = env.now, h = ns.Sync.Hash(data), data = data }
		env.spec.sync.apply(owner, data, env.now)
	end
	-- An officer's record of the choices they made themselves.
	function env.receiveBy(owner, data)
		env.by[owner] = { ts = env.now, h = ns.Sync.Hash(data), data = data }
		env.specs.crby.sync.apply(owner, data, env.now)
	end
	-- An officer's record of the schools they know of.
	function env.receiveSchools(owner, data)
		env.schools[owner] = { ts = env.now, h = ns.Sync.Hash(data), data = data }
		env.specs.crsch.sync.apply(owner, data, env.now)
	end
	return ns.Crafters, env, ns
end

local function guild()
	return {
		GM = { name = "Gil", rankIndex = 0 },
		O1 = { name = "Ann", rankIndex = 1 },
		O2 = { name = "Bo", rankIndex = 1 },
		M1 = { name = "Cy", rankIndex = 2, profs = { 197 } },
		M2 = { name = "Di", rankIndex = 2 },
	}
end

local function school(line, guid, id, at)
	return { s = { [line] = { [guid] = { id = id, at = at } } } }
end

local function choice(line, guid, on, at)
	return { c = { [line] = { [guid] = { on = on, at = at } } } }
end

-- "guid profession on/off by" of each choice, oldest first.
local function history(C)
	local out = {}
	for i, h in ipairs(C.History()) do
		out[i] = ("%s %s %s %s"):format(h.guid, h.prof, h.on and "on" or "off", h.by or "-")
	end
	return table.concat(out, "; ")
end

return {
	test_who_chose = function(t)
		local C, env = boot(t, "O1", guild())
		C.Set("M1", 197, true)
		env.now = 1100
		env.receive("O2", choice(171, "M2", true, 1050))
		t.eq(history(C), "M1 Tailoring on O1; M2 Alchemy on -", "an officer on an older version doesn't say")
		t.eq(env.by.O1.data.b[197].M1, 1000, "we share the choices we made")
		local fired = env.fired
		env.receiveBy("O2", { b = { [171] = { M2 = 1050 } } })
		t.eq(history(C), "M1 Tailoring on O1; M2 Alchemy on O2")
		t.eq(env.fired, fired + 1, "the pages hear of it")
		env.receiveBy("M1", { b = { [171] = { M2 = 1050 } } })
		env.receiveBy("O2", { b = { [171] = { M2 = 1049 } } })
		t.eq(history(C), "M1 Tailoring on O1; M2 Alchemy on -", "only an officer, and only for that choice")
		env.now = 1200
		C.Set("M2", 171, false)
		t.eq(history(C), "M1 Tailoring on O1; M2 Alchemy off O1", "undoing one is a choice too")
	end,

	test_who_chose_on_another_computer = function(t)
		local C, env = boot(t, "O1", guild())
		env.receive("O2", choice(171, "M2", true, 900))
		env.receiveBy("O1", { b = { [171] = { M2 = 900 } } }) -- our own record, back from a guildmate
		C.Set("M1", 197, true)
		t.eq(env.by.O1.data.b[197].M1, 1000)
		t.eq((env.by.O1.data.b[171] or {}).M2, 900, "a new choice keeps those made elsewhere")
	end,

	test_validate_who_chose = function(t)
		local _, env = boot(t, "M1", guild())
		local ok = env.specs.crby.sync.validate
		t.ok(ok({ b = { [197] = { M1 = 900 } } }))
		t.ok(not ok({ b = { [197] = { M1 = 900 } }, x = 1 }), "an extra field")
		t.ok(not ok({ b = { ["197"] = { M1 = 900 } } }))
		t.ok(not ok({ b = { [197] = {} } }))
		t.ok(not ok({ b = { [197] = { M1 = "900" } } }))
		t.ok(not ok({ b = { [197] = { [("x"):rep(41)] = 900 } } }))
		t.eq(env.specs.crby.sync.trusts, env.spec.sync.trusts, "only officers' records count")
	end,

	test_who_is_an_officer = function(t)
		local C, env = boot(t, "M1", guild())
		t.ok(C.IsOfficer("GM"), "the guild master, whatever the rank's flags")
		t.ok(C.IsOfficer("O1"))
		t.ok(not C.IsOfficer("M1"))
		t.ok(not C.IsOfficer("NOBODY"))
		t.ok(not C.IsOfficer(nil))
		env.members.M2.rankIndex = nil
		t.ok(not C.IsOfficer("M2"), "an unreadable rank")
	end,

	test_set_and_clear = function(t)
		local C, env = boot(t, "O1", guild())
		C.Set("M1", 197, true)
		C.Set("M2", 197, true)
		C.Set("M1", 185, true)
		t.ok(C.Is("M1", 197) and C.Is("M2", 197), "a profession can have several")
		t.ok(not C.Is("M2", 185))
		t.eq(C.Names("M1"), "Cooking, Tailoring")
		t.eq(C.Names("GM"), "")
		t.eq(env.fired, 3, "the pages hear of each")
		C.Set("M1", 197, false)
		t.ok(not C.Is("M1", 197), "undone in the same second")
		t.ok(C.Is("M2", 197), "the other stays")
	end,

	test_school = function(t)
		local C, env = boot(t, "O1", guild())
		t.eq(C.Schools(165)[1], 10660, "Leatherworking has schools")
		t.eq(C.Schools(197), nil, "Tailoring has none")
		C.SetSchool("M1", 165, 10660)
		t.ok(C.Is("M1", 165), "a school makes them its guild crafter")
		t.eq(C.School("M1", 165), 10660)
		t.eq(C.Names("M1"), "Leatherworking (Tribal)")
		t.eq(env.schools.O1.data.s[165].M1.id, 10660, "saved to be shared")
		C.Set("M1", 197, true)
		t.eq(C.Names("M1"), "Leatherworking (Tribal), Tailoring")
		C.SetSchool("M1", 165, 0)
		t.eq(C.School("M1", 165), nil, "no school")
		t.eq(C.Names("M1"), "Leatherworking, Tailoring")
		C.SetSchool("M1", 165, 10656)
		C.Set("M1", 165, false)
		t.eq(C.School("M1", 165), nil, "no longer a guild crafter")
		t.eq(C.Names("M1"), "Tailoring")
		C.Set("M1", 165, true)
		t.eq(C.School("M1", 165), 10656, "back as it was")
		env.now = 1100
		env.receiveSchools("O2", school(165, "M1", 20219, 1100))
		t.eq(C.School("M1", 165), nil, "a school of another profession")
	end,

	test_only_officers_give_schools = function(t)
		local C, env = boot(t, "M1", guild())
		C.SetSchool("M1", 165, 10660)
		t.ok(not C.Is("M1", 165))
		env.receive("O1", choice(165, "M2", true, 900))
		env.receiveSchools("M2", school(165, "M2", 10660, 900))
		t.eq(C.School("M2", 165), nil, "a record from someone who is no officer")
		env.receiveSchools("O1", school(165, "M2", 10660, 900))
		t.eq(C.School("M2", 165), 10660)
		env.receiveSchools("O2", school(165, "M2", 10658, 899))
		t.eq(C.School("M2", 165), 10660, "an older one")
		env.receiveSchools("O2", school(165, "M2", 10658, 901))
		t.eq(C.School("M2", 165), 10658, "the newest wins")
		env.receiveSchools("GM", school(165, "M2", 10660, env.now + 601))
		t.eq(C.School("M2", 165), 10658, "a time far ahead of ours is ignored")
	end,

	test_validate_schools = function(t)
		local _, env = boot(t, "M1", guild())
		local ok = env.specs.crsch.sync.validate
		t.ok(ok(school(165, "M1", 10660, 900)))
		t.ok(ok(school(165, "M1", 0, 900)), "no school")
		t.ok(not ok({ s = {}, x = 1 }), "an extra field")
		t.ok(not ok(school("165", "M1", 10660, 900)))
		t.ok(not ok(school(165, "M1", -1, 900)))
		t.ok(not ok(school(165, "M1", "Tribal", 900)))
		t.ok(not ok({ s = { [165] = { M1 = { id = 10660, at = 900, x = 1 } } } }))
		t.ok(not ok({ s = { [165] = {} } }))
		t.eq(env.specs.crsch.sync.trusts, env.spec.sync.trusts, "only officers' records count")
	end,

	test_only_officers_choose = function(t)
		local C, env = boot(t, "M1", guild())
		C.Set("M1", 197, true)
		t.ok(not C.Is("M1", 197))
		t.eq(env.published, nil)
		env.receive("M2", choice(197, "M2", true, 900))
		t.ok(not C.Is("M2", 197), "a record from someone who is no officer")
		env.receive("O1", choice(197, "M2", true, 900))
		t.ok(C.Is("M2", 197))
		t.eq(env.published, nil, "members only read")
		env.members.O1.rankIndex = 2
		env.rosterChanged()
		t.ok(not C.Is("M2", 197), "demoted, and nobody else had a copy")
	end,

	test_newest_choice_wins = function(t)
		local C, env = boot(t, "M1", guild())
		env.receive("O1", choice(197, "M1", true, 900))
		env.receive("O2", choice(197, "M1", false, 800))
		t.ok(C.Is("M1", 197), "an older removal")
		env.receive("O2", choice(197, "M1", false, 900))
		t.ok(not C.Is("M1", 197), "a tie goes to the removal")
		env.receive("O1", choice(197, "M1", true, 901))
		t.ok(C.Is("M1", 197))
		env.receive("O2", choice(197, "M1", false, env.now + 601))
		t.ok(C.Is("M1", 197), "a time far ahead of ours is ignored")
	end,

	test_choice_outlives_its_officer = function(t)
		local C, env = boot(t, "O2", guild())
		env.receive("O1", choice(197, "M1", true, 900))
		t.eq(env.store.O2.data.c[197].M1.at, 900, "taken over as it was")
		env.members.O1, env.store.O1 = nil, nil
		env.rosterChanged()
		t.ok(C.Is("M1", 197))
	end,

	test_officers_settle = function(t)
		local members = guild()
		local A, a = boot(t, "O1", members)
		local B, b = boot(t, "O2", members)
		A.Set("M1", 197, true)
		B.Set("M2", 185, true)
		for _ = 1, 3 do
			b.receive("O1", a.store.O1.data)
			a.receive("O2", b.store.O2.data)
		end
		t.eq(a.store.O1.h, b.store.O2.h, "both hold the same")
		t.ok(A.Is("M2", 185) and B.Is("M1", 197))
		t.eq(a.published, 2)
		t.eq(b.published, 2, "and go quiet")
	end,

	test_members_who_left_are_dropped = function(t)
		local C, env = boot(t, "O1", guild())
		C.Set("M1", 197, true)
		C.Set("M2", 197, true)
		env.members.M1 = nil
		t.ok(not C.Is("M1", 197))
		env.complete = false
		env.rosterChanged()
		t.ok(env.store.O1.data.c[197].M1, "not on a roster we could only read in part")
		env.complete = true
		env.rosterChanged()
		t.eq(env.store.O1.data.c[197].M1, nil)
		t.ok(env.store.O1.data.c[197].M2)
	end,

	test_validate = function(t)
		local _, env, ns = boot(t, "M1", guild())
		local ok = env.spec.sync.validate
		t.ok(ok(choice(197, "M1", true, 900)))
		t.ok(not ok({}), "no choices table")
		t.ok(not ok({ c = {}, x = 1 }), "an extra field")
		t.ok(not ok({ c = { [197] = 5 } }))
		t.ok(not ok({ c = { [197] = {} } }), "a profession with no one")
		t.ok(not ok(choice("197", "M1", true, 900)))
		t.ok(not ok(choice(197, 5, true, 900)))
		t.ok(not ok(choice(197, ("x"):rep(41), true, 900)))
		t.ok(not ok(choice(197, "M1", 1, 900)))
		t.ok(not ok(choice(197, "M1", true, -1)))
		t.ok(not ok(choice(197, "M1", true, 0 / 0)))
		t.ok(not ok({ c = { [197] = { M1 = { on = true, at = 900, x = 1 } } } }))
		local big = { c = { [197] = {} } }
		for i = 1, 200 do
			big.c[197][("%040d"):format(i)] = { on = true, at = 1800000000 + i }
		end
		t.ok(ok(big))
		local LS = t.lib(ns.LIBSERIALIZE)
		t.ok(#LS:SerializeEx({ stable = true }, big) <= ns.Sync.MAX_RECORD, "a full record fits")
		big.c[197].M1 = { on = true, at = 900 }
		t.ok(not ok(big), "one too many")
	end,

	test_newest_are_kept_when_full = function(t)
		local C, env = boot(t, "O1", guild())
		local c = {}
		for i = 1, 200 do
			local guid = "P" .. i
			env.members[guid] = { name = guid, rankIndex = 2 }
			c[guid] = { on = true, at = 100 + i }
		end
		env.receive("O2", { c = { [197] = c } })
		C.Set("M1", 197, true)
		local mine = env.store.O1.data
		t.ok(env.spec.sync.validate(mine), "guildmates will accept it")
		t.ok(mine.c[197].M1)
		t.eq(mine.c[197].P1, nil, "the oldest made room")
	end,

	test_notice = function(t)
		local _, env = boot(t, "M1", guild())
		env.receive("O1", choice(197, "M2", true, 900))
		t.eq(#env.toasts, 0, "someone else")
		env.receive("O1", choice(197, "M1", true, 901))
		t.eq(#env.toasts, 1)
		t.ok(env.toasts[1]:find("Tailoring", 1, true))
		env.receive("O2", choice(197, "M1", true, 901))
		env.rosterChanged()
		t.eq(#env.toasts, 1, "told once")
		env.receive("O1", choice(197, "M1", false, 902))
		t.eq(#env.toasts, 1, "not told of a removal")
		env.receive("O1", choice(197, "M1", true, 903))
		t.eq(#env.toasts, 2, "chosen again")
	end,

	test_no_notice_for_your_own_choice = function(t)
		local C, env = boot(t, "O1", guild())
		C.Set("O1", 197, true)
		env.rosterChanged()
		t.eq(#env.toasts, 0)
	end,

	test_professions_of = function(t)
		local C, env = boot(t, "O1", guild())
		env.prof.M1 = { data = { p = { [185] = { r = 1, m = 75 } }, k = {} } }
		C.Set("M1", 171, true)
		local lines = C.ProfessionsOf("M1")
		t.eq(table.concat(lines, ","), "171,185,197", "the roster's, those they share, and those they were chosen for")
		t.eq(#C.ProfessionsOf("M2"), 0)
	end,

	test_learned = function(t)
		local C, env = boot(t, "M1", guild())
		local spec = env.specs.sch
		t.eq(spec.sync.collect(), nil, "no school, and nothing shared before")
		env.known = { [9787] = true, [17041] = true, [10660] = true }
		local data = spec.sync.collect()
		t.eq(data.s[164], 17041, "a Master smith over Weaponsmith")
		t.eq(data.s[165], 10660)
		env.learned.M1 = { data = data }
		env.known = {}
		t.eq(next(spec.sync.collect().s), nil, "dropped, and the guild hears of it")
		t.eq(C.Learned("M1", 165), 10660)
		t.eq(C.Learned("M1", 202), nil)
		t.eq(C.Learned("M2", 165), nil, "someone without the addon")
		local ok = spec.sync.validate
		t.ok(ok({ s = {} }))
		t.ok(not ok({ s = { [165] = 20219 } }), "a school of another profession")
		t.ok(not ok({ s = { [197] = 10660 } }), "a profession without schools")
		t.ok(not ok({ s = {}, x = 1 }))
		t.eq(spec.sync.trusts, nil, "everyone shares their own")
	end,

	test_level = function(t)
		local C, env = boot(t, "ME", {})
		env.prof.M1 = { data = { p = { [197] = { r = 225, m = 300 } }, k = {} } }
		t.eq(C.Level("M1", 197), 225)
		t.eq(C.Level("M1", 171), nil, "a profession they don't share")
		t.eq(C.Level("M2", 197), nil, "someone without the addon")
	end,
}
