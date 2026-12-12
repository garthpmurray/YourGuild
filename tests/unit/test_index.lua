-- Professions index against fake game APIs, roster and alts.
local function boot(t, env)
	local frame = {
		RegisterEvent = function() end,
		SetScript = function(self, _, fn)
			self.onEvent = fn
		end,
	}
	env.timers, env.requests = {}, {}
	local ns = t.load({ "Locales/enUS.lua", "Modules/Professions/Index.lua" }, {
		CreateFrame = function()
			return frame
		end,
		issecretvalue = function()
			return false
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
local function rec(k)
	return { ts = 1, data = { p = {}, k = k } }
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
	test_item_and_recipe_name_match = function(t)
		local env = base()
		local Index, roster, alts = boot(t, env)
		Index.Rebuild({ a = rec({ [164] = { [1] = 100 }, [333] = { [2] = 0 } }) }, roster, alts)
		t.eq(ids(Index.Search("BRACER")), "item100,recipe2")
		t.eq(#Index.Search("  "), 0)
	end,
	test_link_exact = function(t)
		local env = base()
		env.items[101] = "Mithril Bracers II"
		local Index, roster, alts = boot(t, env)
		Index.Rebuild({ a = rec({ [164] = { [1] = 100, [4] = 101 } }) }, roster, alts)
		t.eq(ids(Index.Search("|cff|Hitem:100::::|h[Mithril Bracers]|h|r")), "item100")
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
		local c = Index.Search("mithril")[1].crafters
		local order = {}
		for _, x in ipairs(c) do
			order[#order + 1] = x.guid .. ":" .. x.status
		end
		t.eq(table.concat(order, " "), "on:online alt:alt recent:offline old:offline")
		t.eq(c[2].via, "altMain")
		t.eq(c[3].lastOnline, 50)
		t.eq(c[1].ts, 1)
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
		local m = Index.Search("mithril")[1].mayCraft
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
		t.eq(#Index.Search("mithril"), 0)
		env.items[100], env.items[101] = "Mithril Bracers", "Mithril Belt"
		env.frame.onEvent(env.frame, "ITEM_DATA_LOAD_RESULT", 100, true)
		env.frame.onEvent(env.frame, "ITEM_DATA_LOAD_RESULT", 101, true)
		env.frame.onEvent(env.frame, "ITEM_DATA_LOAD_RESULT", 999, true)
		t.eq(fired, 0)
		env.flush()
		t.eq(fired, 1)
		t.eq(ids(Index.Search("mithril")), "item100,item101")
		t.eq(Index.Search("belt")[1].name, "Mithril Belt")
	end,
	test_unnamed_recipe_falls_back = function(t)
		local env = base()
		env.spells = {}
		local Index, roster, alts = boot(t, env)
		Index.Rebuild({ a = rec({ [164] = { [1] = 100 } }) }, roster, alts)
		t.eq(Index.Search("mithril")[1].name, "Mithril Bracers")
		env.items = {}
		Index.Rebuild({ a = rec({ [333] = { [7] = 0 } }) }, roster, alts)
		t.eq(#Index.Search("recipe"), 0)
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
	test_result_cap_and_short_query = function(t)
		local env = base()
		local k = {}
		for i = 1, 250 do
			k[i + 1000] = 0
			env.spells[i + 1000] = "Widget " .. i
		end
		local Index, roster, alts = boot(t, env)
		Index.Rebuild({ a = rec({ [164] = k }) }, roster, alts)
		t.eq(#Index.Search("widget"), 200)
		t.eq(#Index.Search("w"), 0)
	end,
}
