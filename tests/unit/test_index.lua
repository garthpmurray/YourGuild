-- Professions index against fake game APIs, roster and alts.
local function boot(t, env)
	local frame = {
		RegisterEvent = function() end,
		SetScript = function(self, _, fn)
			self.onEvent = fn
		end,
	}
	env.timers, env.requests = {}, {}
	local ns = t.load({
		"YourGuild/Locales/enUS.lua",
		"YourGuild_Professions/Locales/enUS.lua",
		"YourGuild/Core/Domains.lua",
		"YourGuild_Professions/Match.lua",
		"YourGuild_Professions/Index.lua",
	}, {
		CreateFrame = function()
			return frame
		end,
		issecretvalue = function()
			return false
		end,
		GetServerTime = function()
			return 1000
		end,
		C_Item = {
			GetItemNameByID = function(id)
				return env.items[id]
			end,
			RequestLoadItemDataByID = function(id)
				env.requests[#env.requests + 1] = id
			end,
		},
		C_Spell = {
			GetSpellName = function(id)
				return env.spells[id]
			end,
		},
		C_Timer = {
			After = function(_, fn)
				env.timers[#env.timers + 1] = fn
			end,
		},
	})
	ns.Prof.Cooldowns = {
		Ready = function(guid, recipeID)
			return env.ready and recipeID == 1 and env.ready[guid] or nil
		end,
	}
	ns.Crafters = {
		Is = function(guid, skillLine)
			return env.chosen ~= nil and env.chosen[guid] == skillLine
		end,
	}
	env.frame, env.ns = frame, ns
	env.flush = function()
		local q = env.timers
		env.timers = {}
		for _, fn in ipairs(q) do
			fn()
		end
	end
	local roster = {
		Get = function(g)
			return env.members[g]
		end,
		All = function()
			return pairs(env.members)
		end,
	}
	local alts = {
		PlayerOf = function(g)
			return env.groups[g] or { g }
		end,
		OnlineAs = function(g)
			return env.onlineAs and env.onlineAs[g]
		end,
	}
	return ns.Prof.Index, roster, alts
end
-- A record whose p lists every profession in k (as Scan writes it).
local function rec(k)
	local p = {}
	for line in pairs(k) do
		p[line] = { r = 1, m = 300 }
	end
	return { ts = 1, data = { p = p, k = k } }
end
local function ids(res)
	local out = {}
	for _, r in ipairs(res) do
		out[#out + 1] = r.kind .. r.id
	end
	table.sort(out)
	return table.concat(out, ",")
end
local function base()
	return {
		items = { [100] = "Mithril Bracers" },
		spells = { [1] = "Mithril Bracers", [2] = "Enchant Bracer - Strength", [3] = "Cooking Thing" },
		members = {},
		groups = {},
	}
end
return {
	test_search_order = function(t)
		local env = base()
		local Index, roster, alts = boot(t, env)
		env.items = { [101] = "Silk Vest", [102] = "Bolt of Silk", [103] = "Silk Bag", [104] = "Black Silk Pack" }
		-- The hardest is Silk Vest; only the pack (recipe 4) has a crafter.
		env.ns.Prof.Catalog = {
			[164] = { 1, 101, 7, 90, "", 2, 102, 7, 80, "", 3, 103, 7, 10, "", 4, 104, 7, 5, "" },
		}
		Index.Rebuild({ a = rec({ [164] = { [4] = 104 } }) }, roster, alts)
		local function names(list)
			local out = {}
			for n, e in ipairs(list) do
				out[n] = e.name
			end
			return table.concat(out, ", ")
		end
		t.eq(
			names(Index.List("silk")),
			"Black Silk Pack, Silk Bag, Silk Vest, Bolt of Silk",
			"one someone can make, then those starting with it, then A to Z"
		)
		t.eq(
			names(Index.List("", 164)),
			"Black Silk Pack, Silk Vest, Bolt of Silk, Silk Bag",
			"browsing stays hardest first"
		)
	end,
	test_catalog = function(t)
		local env = base()
		local Index, roster, alts = boot(t, env)
		env.ns.Prof.Catalog = { [164] = { 1, 100, 7, 50, "", 4, 104, 7, 60, "" }, [185] = { 3, 103, 8, 1, "" } }
		-- 3 is a cooking recipe an earlier version also stored under 164.
		Index.Rebuild({ a = rec({ [164] = { [1] = 100, [3] = 103 }, [185] = { [3] = 103 } }) }, roster, alts)
		t.eq(ids(Index.List("", 164)), "item100,item104", "lists recipes nobody has, and no foreign ones")
		t.eq(#Index.List("cooking thing")[1].owners, 1, "an owner counts once")
		local s = Index.Stats()[164]
		t.eq(s.known .. "/" .. s.total, "1/2")
		t.eq(#Index.CraftersFor(104), 0, "an item nobody makes has no crafters, but is known")
		local owners, recipe = Index.CraftersOf(1)
		t.eq(#owners .. ":" .. recipe.recipeID, "1:1", "crafters by recipe")
		t.eq(#Index.CraftersOf(4), 0)
		t.eq(Index.CraftersOf(999), nil, "a spell that is no recipe")
		t.eq(table.concat(env.requests, ","), "103", "only known items are asked for")
		Index.LoadNames()
		t.eq(table.concat(env.requests, ","), "103,104", "until the page opens")
		env.items[104] = "Aaa"
		env.frame.onEvent(env.frame, "ITEM_DATA_LOAD_RESULT", 104, true)
		local list = Index.List("", 164)
		t.eq(list[1].id .. " " .. list[2].name, "100 Aaa", "a late name shows, after the recipes someone can make")
		Index.Rebuild({}, roster, alts)
		t.eq(Index.List("", 164)[1].id, 104, "hardest first, before names")
		t.eq(Index.ItemName(555), nil, "an item that isn't loaded")
		t.eq(env.requests[#env.requests], 555, "is asked for")
		local fired = #env.requests
		env.items[555] = "Thread"
		env.frame.onEvent(env.frame, "ITEM_DATA_LOAD_RESULT", 555, true)
		t.eq(Index.ItemName(555), "Thread")
		t.eq(#env.requests, fired, "and not again once it is there")
	end,
	test_uses = function(t)
		local env = base()
		local Index, roster, alts = boot(t, env)
		env.items = { [100] = "Sword", [200] = "Iron Bar", [201] = "Gridiron Bar", [203] = "Bar of Iron" }
		env.spells = { [1] = "Sword", [2] = "Axe", [3] = "Mace", [4] = "Iron Bar" }
		env.ns.Prof.Catalog = {
			[164] = { 1, 100, 7, 50, "200,2,201,1", 2, 0, 7, 60, "200,1", 3, 0, 7, 70, "200,1,202,3,203,1" },
			[186] = { 4, 200, 7, 5, "" },
		}
		Index.Rebuild({ a = rec({ [164] = { [1] = 100 } }) }, roster, alts)
		local function shape(query)
			local out = {}
			for i, m in ipairs(Index.Uses(query)) do
				out[i] = m.name .. ":"
				for _, e in ipairs(m.recipes) do
					out[i] = out[i] .. " " .. e.name
				end
			end
			return table.concat(out, ", ")
		end
		t.eq(
			shape("iron BAR"),
			"Iron Bar: Sword Axe Mace, Bar of Iron: Mace, Gridiron Bar: Sword",
			"whole words first; recipes someone can make first, then by name"
		)
		t.eq(shape("|Hitem:200:0|h[Iron Bar]|h"), "Iron Bar: Sword Axe Mace", "a link is that item alone")
		t.eq(shape("|Hitem:100|h[Sword]|h"), "", "an item that is no material")
		t.eq(shape("i"), "", "too short to search")
		t.eq(shape("coal"), "", "a name that isn't loaded")
		Index.LoadNames()
		t.eq(table.concat(env.requests, ","), "202", "materials are asked for, those already there are not")
		local told = 0
		Index.OnNamesLoaded(function()
			told = told + 1
		end)
		env.items[202] = "Coal"
		env.frame.onEvent(env.frame, "ITEM_DATA_LOAD_RESULT", 202, true)
		env.flush()
		t.eq(shape("coal") .. " " .. told, "Coal: Mace 1", "a late name is found, and the page told")
	end,
	test_material_names_load_a_few_each_frame = function(t)
		local env = base()
		local Index, roster, alts = boot(t, env)
		local reagents = {}
		for i = 1, 120 do
			reagents[i] = (1000 + i) .. ",1"
		end
		env.ns.Prof.Catalog = { [164] = { 1, 0, 7, 50, table.concat(reagents, ",") } }
		Index.Rebuild({}, roster, alts)
		t.eq(#env.requests, 0, "none before the page opens")
		Index.LoadNames()
		t.eq(#env.requests, 50)
		env.flush()
		t.eq(#env.requests, 100)
		env.flush()
		t.eq(#env.requests, 120)
	end,
	test_names_asked_for_before_the_first_rebuild = function(t)
		local env = base()
		local Index, roster, alts = boot(t, env)
		env.ns.Prof.Catalog = { [164] = { 4, 104, 7, 60, "" } }
		Index.LoadNames() -- the page opened before there was an index
		t.eq(#env.requests, 0)
		Index.Rebuild({}, roster, alts)
		t.eq(table.concat(env.requests, ","), "104", "are asked for once there is one")
	end,
	test_item_and_recipe_name_match = function(t)
		local env = base()
		local Index, roster, alts = boot(t, env)
		Index.Rebuild({ a = rec({ [164] = { [1] = 100 }, [333] = { [2] = 0 } }) }, roster, alts)
		t.eq(ids(Index.List("BRACER")), "item100,recipe2")
		t.eq(#Index.List("  "), 2)
	end,
	test_crafters_for = function(t)
		local env = base()
		env.members = {
			on = { name = "On", online = true },
			off = { name = "Off", online = false, lastOnline = 9000 },
		}
		local Index, roster, alts = boot(t, env)
		local k = { [164] = { [1] = 100 } }
		Index.Rebuild({ off = rec(k), on = rec(k) }, roster, alts)
		local c = Index.CraftersFor(100)
		t.eq(c[1].guid .. ":" .. c[1].status .. " " .. c[2].guid .. ":" .. c[2].status, "on:online off:offline")
		t.eq(Index.CraftersFor(999), nil)
	end,
	test_crafter_order = function(t)
		local env = base()
		env.members = {
			on = { name = "On", online = true },
			alt = { name = "Alt", online = false, lastOnline = 10 },
			old = { name = "Old", online = false, lastOnline = 9000 },
			recent = { name = "Recent", online = false, lastOnline = 50 },
			altMain = { name = "Main", online = true },
		}
		env.onlineAs = { alt = "altMain" }
		local Index, roster, alts = boot(t, env)
		local k = { [164] = { [1] = 100 } }
		Index.Rebuild({ old = rec(k), recent = rec(k), alt = rec(k), on = rec(k) }, roster, alts)
		local c = Index.Crafters(Index.List("mithril")[1])
		local order = {}
		for _, x in ipairs(c) do
			order[#order + 1] = x.guid .. ":" .. x.status
		end
		t.eq(table.concat(order, " "), "on:online alt:alt recent:offline old:offline")
		t.eq(c[2].via, "altMain")
		t.eq(c[3].lastOnline, 50)
		t.eq(c[1].ts, 1)
	end,
	test_crafters_who_wait_go_below = function(t)
		local env = base()
		env.members = {
			a = { name = "A", online = true },
			b = { name = "B", online = true },
			c = { name = "C", online = true },
			d = { name = "D", online = false, lastOnline = 5 },
			e = { name = "E", online = false, lastOnline = 9 },
		}
		env.ready = { a = 5000, c = 900, d = 5000 }
		local Index, roster, alts = boot(t, env)
		local k = { [164] = { [1] = 100 } }
		Index.Rebuild({ a = rec(k), b = rec(k), c = rec(k), d = rec(k), e = rec(k) }, roster, alts)
		local order = {}
		for i, x in ipairs(Index.Crafters(Index.List("mithril")[1])) do
			order[i] = x.guid
		end
		t.eq(table.concat(order, " "), "b c a d e", "of those online; offline ones stay by when they were last on")
	end,
	test_crafters_who_can_make_it_now_come_first = function(t)
		local env = base()
		env.members = {
			a = { name = "A", online = true },
			b = { name = "B", online = true },
			c = { name = "C", online = false, lastOnline = 5 },
			d = { name = "D", online = false, lastOnline = 9 },
			e = { name = "E", online = true },
			main = { name = "Main", online = true },
		}
		env.onlineAs = { c = "main" }
		env.ready = { a = 5000, e = 5000 }
		local Index, roster, alts = boot(t, env)
		local k = { [164] = { [1] = 100 } }
		Index.Rebuild({ a = rec(k), b = rec(k), c = rec(k), d = rec(k), e = rec(k) }, roster, alts)
		local function order()
			local out = {}
			for i, x in ipairs(Index.Crafters(Index.List("mithril")[1])) do
				out[i] = x.guid
			end
			return table.concat(out, " ")
		end
		t.eq(order(), "b c a e d", "an alt who is free goes above someone who waits")
		env.chosen = { c = 164, d = 164, e = 164 }
		t.eq(order(), "c b a e d", "a guild crafter leads, but not while offline or waiting")
		env.chosen = { c = 185 }
		t.eq(order(), "b c a e d", "nor for another profession")
	end,
	test_guild_crafter_of_an_item_two_professions_make = function(t)
		local env = base()
		env.members = { a = { name = "A", online = true }, b = { name = "B", online = true } }
		local Index, roster, alts = boot(t, env)
		-- Recipe 1 is Mining's, 2 Alchemy's; both make item 100.
		Index.Rebuild({ a = rec({ [186] = { [1] = 100 } }), b = rec({ [171] = { [2] = 100 } }) }, roster, alts)
		for guid, line in pairs({ a = 186, b = 171 }) do
			env.chosen = { [guid] = line }
			t.eq(Index.CraftersFor(100)[1].guid, guid, "leads, whichever of the two they were chosen for")
		end
	end,
	test_may_craft_excludes_crafters_and_alts = function(t)
		local env = base()
		env.members = {
			crafter = { name = "C", online = true, profs = { 164 } },
			crafterAlt = { name = "CA", online = true, profs = { 164 } },
			other = { name = "O", online = true, profs = { 164 } },
			wrong = { name = "W", online = true, profs = { 185 } },
		}
		env.groups = { crafter = { "crafter", "crafterAlt" } }
		local Index, roster, alts = boot(t, env)
		Index.Rebuild({ crafter = rec({ [164] = { [1] = 100 } }) }, roster, alts)
		local entry = Index.List("mithril")[1]
		local m = Index.MayCraft(entry, Index.Crafters(entry))
		t.eq(#m, 1)
		t.eq(m[1], "other")
	end,
	test_uncached_item_resolves_later = function(t)
		local env = base()
		env.items = {}
		env.spells = {}
		local Index, roster, alts = boot(t, env)
		local fired = 0
		Index.OnNamesLoaded(function()
			fired = fired + 1
		end)
		Index.Rebuild({ a = rec({ [164] = { [1] = 100, [2] = 101 } }) }, roster, alts)
		Index.Rebuild({ a = rec({ [164] = { [1] = 100, [2] = 101 } }) }, roster, alts)
		t.eq(#env.requests, 2, "one request per item id")
		env.frame.onEvent(env.frame, "ITEM_DATA_LOAD_RESULT", 100, false)
		Index.LoadNames()
		t.eq(#env.requests, 3, "a failed one is asked for again")
		t.eq(#Index.List("mithril"), 0)
		env.items[100], env.items[101] = "Mithril Bracers", "Mithril Belt"
		env.frame.onEvent(env.frame, "ITEM_DATA_LOAD_RESULT", 100, true)
		env.frame.onEvent(env.frame, "ITEM_DATA_LOAD_RESULT", 101, true)
		env.frame.onEvent(env.frame, "ITEM_DATA_LOAD_RESULT", 999, true)
		t.eq(fired, 0)
		env.flush()
		t.eq(fired, 1)
		t.eq(ids(Index.List("mithril")), "item100,item101")
		t.eq(Index.List("belt")[1].name, "Mithril Belt")
	end,
	test_unnamed_recipe_falls_back = function(t)
		local env = base()
		env.spells = {}
		local Index, roster, alts = boot(t, env)
		Index.Rebuild({ a = rec({ [164] = { [1] = 100 } }) }, roster, alts)
		t.eq(Index.List("mithril")[1].name, "Mithril Bracers")
		env.items = {}
		Index.Rebuild({ a = rec({ [333] = { [7] = 0 } }) }, roster, alts)
		t.eq(#Index.List("recipe"), 0)
	end,
	test_by_profession_includes_roster_only = function(t)
		local env = base()
		env.members = {
			a = { name = "A", online = true, profs = { 164 } },
			b = { name = "B", online = true, profs = { 164 } },
		}
		local Index, roster, alts = boot(t, env)
		local store =
			{ a = { ts = 1, data = { p = { [164] = { r = 200, m = 300 } }, k = { [164] = { [1] = 100, [5] = 0 } } } } }
		Index.Rebuild(store, roster, alts)
		local list = Index.ByProfession()[164]
		t.eq(#list, 2)
		local by = {}
		for _, e in ipairs(list) do
			by[e.guid] = e
		end
		t.eq(by.a.rank, 200)
		t.eq(by.a.recipes, 2)
		t.eq(by.b.rank, nil)
		t.eq(by.b.recipes, nil)
	end,
	test_browse_ranks_from_p = function(t)
		local env = base()
		local Index, roster, alts = boot(t, env)
		local data =
			{ p = { [164] = { r = 200, m = 300 }, [356] = { r = 75, m = 150 } }, k = { [164] = { [1] = 100 } } }
		Index.Rebuild({ a = { ts = 1, data = data } }, roster, alts)
		local by = Index.ByProfession()
		t.eq(by[164][1].rank, 200)
		t.eq(by[164][1].recipes, 1)
		t.ok(by[356], "a profession without recipes (fishing, unopened window) is listed")
		t.eq(by[356][1].guid, "a")
		t.eq(by[356][1].rank, 75)
		t.eq(by[356][1].recipes, 0)
	end,
	test_rejects_malformed_records = function(t)
		local env = base()
		local Index, roster, alts = boot(t, env)
		local store = {
			good = rec({ [164] = { [1] = 100 } }),
			strKey = rec({ [164] = { ["x"] = 100 }, [165] = { [2] = 0 } }),
			strLine = rec({ ["164"] = { [3] = 0 } }),
			tableVal = rec({ [164] = { [1] = {} } }),
			badData = { ts = 1, data = "x" },
			nan = rec({ [164] = { [1] = 0 / 0, [5] = -math.huge } }),
			inf = rec({ [164] = { [2] = math.huge, [math.huge] = 0 } }),
			frac = rec({ [164] = { [1.5] = 0, [4] = 1.5 } }),
			badK = { ts = 1, data = { p = {}, k = 5 } },
			badP = { ts = 1, data = { p = "x", k = { [164] = { [1] = 100 } } } },
			badRank = { ts = 1, data = { p = { [164] = { r = "high", m = {} } }, k = { [164] = { [1] = 100 } } } },
		}
		Index.Rebuild(store, roster, alts)
		local by = {}
		for _, e in ipairs(Index.ByProfession()[164]) do
			by[e.guid] = e
		end
		t.ok(by.good and not by.strLine and not by.badData and not by.badK and not by.badP)
		t.eq(by.good.recipes, 1)
		t.eq(by.nan.recipes, 0, "NaN is skipped")
		t.eq(by.inf.recipes, 0, "infinity is skipped")
		t.eq(by.frac.recipes, 0, "fractions are skipped")
		t.eq(by.strKey.recipes, 0, "a string recipe key is skipped")
		t.eq(by.tableVal.recipes, 0, "a table item value is skipped")
		t.eq(by.badRank.rank, nil, "a non-number rank is dropped")
		t.eq(ids(Index.List("bracer")), "item100,recipe2")
		t.eq(#Index.List("cooking"), 0, "a string profession key is skipped")
	end,
	test_failed_rebuild_keeps_old_index = function(t)
		local env = base()
		local Index, roster, alts = boot(t, env)
		Index.Rebuild({ a = rec({ [164] = { [1] = 100 } }) }, roster, alts)
		env.spells = setmetatable({}, {
			__index = function()
				error("boom")
			end,
		})
		local ok = pcall(Index.Rebuild, { b = rec({ [164] = { [2] = 0 } }) }, roster, alts)
		t.ok(not ok)
		t.eq(ids(Index.List("mithril")), "item100", "the previous index survives")
	end,
	test_oversized_record_is_capped = function(t)
		local env = base()
		local Index, roster, alts = boot(t, env)
		local k, big = {}, {}
		for line = 1, 25 do
			k[line] = { [line] = 0 }
		end
		for i = 1, 2005 do
			big[i + 1000] = 0
		end
		Index.Rebuild({ a = rec(k), b = rec({ [164] = big }) }, roster, alts)
		local lines = 0
		for line, list in pairs(Index.ByProfession()) do
			if line ~= 164 then
				lines = lines + #list
			end
		end
		t.eq(lines, 20, "only 20 professions are read")
		t.eq(Index.ByProfession()[164][1].recipes, 2000, "only 2000 recipes per profession are read")
	end,

	test_valid_record = function(t)
		local ns = t.load({ "YourGuild/Core/Domains.lua" }, {
			issecretvalue = function()
				return false
			end,
		})
		local validate = ns.Domains.prof.validate
		local ok =
			{ p = { [164] = { r = 200, m = 300 }, [356] = { r = 1, m = 75 } }, k = { [164] = { [1] = 100, [2] = 0 } } }
		t.ok(validate(ok), "a Scan-shaped record passes")
		local bad = {
			nan = { p = { [164] = { r = 0 / 0, m = 300 } }, k = {} },
			frac = { p = { [164] = { r = 1, m = 300 } }, k = { [164] = { [1.5] = 0 } } },
			strLine = { p = { ["164"] = { r = 1, m = 300 } }, k = {} },
			strItem = { p = { [164] = { r = 1, m = 300 } }, k = { [164] = { [1] = "x" } } },
			noP = { k = { [164] = { [1] = 0 } } },
			kWithoutP = { p = {}, k = { [164] = { [1] = 0 } } },
			extra = { p = {}, k = {}, pad = string.rep("x", 100) },
			rankNotTable = { p = { [164] = 5 }, k = {} },
		}
		for name, data in pairs(bad) do
			t.ok(not validate(data), name)
		end
		local many = { p = {}, k = {} }
		for line = 1, 21 do
			many.p[line] = { r = 1, m = 75 }
		end
		t.ok(not validate(many), "more than 20 professions")
	end,

	test_roster_refresh_without_rebuild = function(t)
		local env = base()
		env.members = { b = { name = "B", online = true, profs = { 164 } } }
		local lookups = 0
		local spells = env.spells
		env.spells = setmetatable({}, {
			__index = function(_, id)
				lookups = lookups + 1
				return spells[id]
			end,
		})
		local Index, roster, alts = boot(t, env)
		local store = { a = rec({ [164] = { [1] = 100 } }) }
		Index.Rebuild(store, roster, alts)
		local before = lookups
		env.members.c = { name = "C", online = true, profs = { 164 } }
		Index.RefreshRoster(roster)
		t.eq(lookups, before, "no recipe is re-read")
		local by = {}
		for _, e in ipairs(Index.ByProfession()[164]) do
			by[e.guid] = e
		end
		t.ok(by.a and by.a.recipes == 1, "record rows kept")
		t.ok(by.b and by.c, "roster-only rows refreshed")
		store.a = nil
		Index.RefreshRoster(roster)
		t.eq(#Index.ByProfession()[164], 2, "a record purged since the rebuild drops its row")
		t.eq(Index.Stats()[164], nil, "and its recipes no longer count as known")
	end,
	test_ts_read_at_render = function(t)
		local env = base()
		local Index, roster, alts = boot(t, env)
		local store = { a = rec({ [164] = { [1] = 100 } }) }
		Index.Rebuild(store, roster, alts)
		store.a.ts = 99
		t.eq(Index.Crafters(Index.List("mithril")[1])[1].ts, 99, "ts comes from the store when rendering")
		store.a = nil
		t.eq(#Index.Crafters(Index.List("mithril")[1]), 0, "an owner whose record is gone is skipped")
	end,

	test_prefers_nonzero_item = function(t)
		-- the zero-item record goes to each owner in turn, so pairs order puts it first in some of these
		for _, names in ipairs({ { "a", "b" }, { "b", "a" }, { "x", "y" }, { "y", "x" } }) do
			local env = base()
			local Index, roster, alts = boot(t, env)
			local store = { [names[1]] = rec({ [164] = { [1] = 0 } }), [names[2]] = rec({ [164] = { [1] = 100 } }) }
			Index.Rebuild(store, roster, alts)
			local hit = Index.List("mithril")[1]
			t.eq(hit.kind .. hit.id, "item100", names[1] .. " has item 0")
			t.eq(#Index.Crafters(hit), 2)
			t.eq(#Index.CraftersFor(100), 2)
		end
	end,
	test_list_all = function(t)
		local Index, roster, alts = boot(t, base())
		Index.Rebuild({ a = rec({ [164] = { [1] = 100 }, [333] = { [2] = 0 } }) }, roster, alts)
		t.eq(#Index.List(""), 2)
		t.eq(#Index.List("b"), 2)
		t.eq(Index.List("")[1].name, "Enchant Bracer - Strength")
		t.eq(Index.List("")[2].name, "Mithril Bracers")
	end,
	test_list_by_profession = function(t)
		local Index, roster, alts = boot(t, base())
		Index.Rebuild({ a = rec({ [164] = { [1] = 100 }, [333] = { [2] = 0 } }) }, roster, alts)
		local res = Index.List("", 164)
		t.eq(#res, 1)
		t.eq(res[1].recipeID, 1)
		t.eq(#Index.List("strength", 164), 0)
	end,
	test_list_link = function(t)
		local env = base()
		env.items[101] = "Mithril Bracers II"
		local Index, roster, alts = boot(t, env)
		Index.Rebuild({ a = rec({ [164] = { [1] = 100, [4] = 101 } }) }, roster, alts)
		local link = "|cff|Hitem:100::::|h[x]|h|r"
		t.eq(ids(Index.List(link)), "item100")
		t.eq(ids(Index.List(link, 164)), "item100", "a link within its own profession")
		t.eq(#Index.List(link, 333), 0, "a link within another profession")
	end,
	test_list_2000 = function(t)
		local env = base()
		local Index, roster, alts = boot(t, env)
		local k = { [164] = {}, [333] = {} }
		for i = 1, 2000 do
			k[i % 2 == 0 and 164 or 333][i] = 0
		end
		Index.Rebuild({ a = rec(k) }, roster, alts)
		local gets = 0
		roster.Get = function()
			gets = gets + 1
		end
		t.eq(#Index.List(""), 2000)
		t.eq(#Index.List("", 164), 1000)
		t.eq(gets, 0)
	end,
	test_crafters = function(t)
		local env = base()
		env.members = {
			on = { name = "On", online = true, profs = { 164 } },
			off = { name = "Off", online = false, lastOnline = 9000, profs = { 164 } },
			alt = { name = "Alt", online = false, profs = { 164 } },
			crafterAlt = { name = "CA", online = true, profs = { 164 } },
			other = { name = "O", online = true, profs = { 164 } },
		}
		env.groups = { off = { "off", "crafterAlt" } }
		env.onlineAs = { alt = "on" }
		local Index, roster, alts = boot(t, env)
		local k = { [164] = { [1] = 100 } }
		Index.Rebuild({ off = rec(k), on = rec(k), alt = rec(k) }, roster, alts)
		local entry = Index.List("")[1]
		local crafters = Index.Crafters(entry)
		local may = Index.MayCraft(entry, crafters)
		t.eq(crafters[1].guid .. " " .. crafters[2].guid .. " " .. crafters[3].guid, "on alt off")
		t.eq(#may, 1)
		t.eq(may[1], "other")
	end,
	test_forgiving_search = function(t)
		local env = base()
		env.spells = {}
		local Index, roster, alts = boot(t, env)
		env.items = {
			[101] = "Elixir of the Mongoose",
			[102] = "Thorium-Plated Bracers",
			[103] = "Dragon\226\128\153s Breath Tonic",
			[104] = "Greater Elixir of Might",
			[105] = "Mongoose Elixir Notes",
		}
		env.ns.Prof.Catalog = {
			[164] = { 1, 101, 7, 90, "", 2, 102, 7, 80, "", 3, 103, 7, 70, "" },
			[165] = { 4, 104, 7, 60, "", 5, 105, 7, 50, "" },
		}
		Index.Rebuild({}, roster, alts)
		t.eq(ids(Index.List("elixir mongoose")), "item101,item105", "any order, every word")
		t.eq(ids(Index.List("mongoose elixir")), "item101,item105", "the other order")
		t.eq(ids(Index.List("elixir sword")), "", "every word is needed")
		t.eq(ids(Index.List("thorium plated")), "item102", "a dash in the name, a space in the query")
		t.eq(ids(Index.List("thorium-plated")), "item102", "a dash on both sides")
		t.eq(ids(Index.List("dragons breath")), "item103", "an apostrophe in the name, none in the query")
		t.eq(ids(Index.List("dragon's")), "item103", "an apostrophe in the query")
		t.eq(ids(Index.List("dragon\226\128\153s")), "item103", "a curly apostrophe in the query")
		t.eq(ids(Index.List("|Hitem:102:0:0|h[Thorium-Plated Bracers]|h")), "item102", "a shift-clicked link")
		t.eq(ids(Index.List("|Hitem:999|h[Nothing]|h")), "", "a link to an unknown item")
		t.eq(Index.List("elixir")[1].name, "Elixir of the Mongoose", "names starting with the query first")
		t.eq(Index.List("elixir")[2].name, "Greater Elixir of Might", "then by name")
		t.eq(#Index.List("e"), 5, "a query under the minimum matches all")
		t.eq(#Index.List("--"), 0, "only dashes matches nothing")
		t.eq(ids(Index.List("elixir", 165)), "item104,item105", "a profession tab searches that profession")
		t.eq(ids(Index.List("elixir mongoose", 164)), "item101", "the other profession's match stays out")
		t.eq(ids(Index.List("thorium", 165)), "", "no fallback to other professions")
		t.eq(#Index.List("elixir"), 3, "no profession searches all")
	end,
}
