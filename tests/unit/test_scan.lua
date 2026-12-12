-- Professions scan against fake game APIs.
local function boot(t, env)
	local api = {
		GetBaseProfessionInfo = function()
			return env.base
		end,
		GetFilteredRecipeIDs = function()
			return env.ids or {}
		end,
		IsTradeSkillLinked = env.flag == "linked" and function()
			return true
		end or nil,
		IsTradeSkillGuild = env.flag == "guild" and function()
			return true
		end or nil,
		IsNPCCrafting = env.flag == "npc" and function()
			return true
		end or nil,
		GetRecipeInfo = function(id)
			local r = env.recipes[id]
			return r and { learned = r.learned }
		end,
		GetRecipeSchematic = function(id)
			if env.noSchematic then
				return nil
			end
			return { outputItemID = env.recipes[id].item }
		end,
	}
	return t.load({ "Modules/Professions/Scan.lua" }, {
		C_TradeSkillUI = api,
		GetProfessions = function()
			return unpack(env.profs or {}, 1, 5)
		end,
		GetProfessionInfo = function(i)
			local p = env.info[i]
			return p.name, 0, p.rank, p.max, 0, 0, p.line
		end,
		issecretvalue = function(v)
			return env.secret and env.secret[v] or false
		end,
	})
end

return {
	test_profs_include_secondary = function(t)
		local env = {
			profs = { 1, 2, nil, nil, 3 },
			info = {
				{ name = "Tailoring", rank = 300, max = 300, line = 197 },
				{ name = "Enchanting", rank = 120, max = 225, line = 333 },
				{ name = "Cooking", rank = 50, max = 75, line = 185 },
			},
		}
		local p = boot(t, env).Prof.Scan.Professions()
		t.eq(p[197].r, 300)
		t.eq(p[333].m, 225)
		t.eq(p[185].r, 50)
		local n = 0
		for _ in pairs(p) do
			n = n + 1
		end
		t.eq(n, 3)
	end,

	test_learned_only = function(t)
		local env = {
			base = { professionID = 197 },
			ids = { 1, 2 },
			recipes = { [1] = { learned = true, item = 10 }, [2] = { learned = false, item = 20 } },
		}
		local k = boot(t, env).Prof.Scan.Recipes({})
		t.eq(k[197][1], 10)
		t.eq(k[197][2], nil)
	end,

	test_enchant_zero_item = function(t)
		local env = { base = { professionID = 333 }, ids = { 7 }, recipes = { [7] = { learned = true } } }
		t.eq(boot(t, env).Prof.Scan.Recipes({})[333][7], 0)
	end,

	test_other_profession_kept = function(t)
		local env = {
			base = { professionID = 197 },
			ids = { 1 },
			recipes = { [1] = { learned = true, item = 10 } },
		}
		local prev = { [333] = { [7] = 0 } }
		local k = boot(t, env).Prof.Scan.Recipes(prev)
		t.eq(k[333][7], 0)
		t.eq(k[197][1], 10)
	end,

	test_foreign_views_return_prev = function(t)
		for _, flag in ipairs({ "linked", "guild", "npc" }) do
			local env = {
				flag = flag,
				base = { professionID = 197 },
				ids = { 1 },
				recipes = { [1] = { learned = true, item = 10 } },
			}
			local prev = { [197] = { [2] = 20 } }
			t.eq(boot(t, env).Prof.Scan.Recipes(prev), prev, flag)
		end
	end,

	test_missing_schematic_is_zero = function(t)
		local env = { base = { professionID = 197 }, ids = { 1 }, recipes = { [1] = { learned = true } } }
		env.noSchematic = true
		t.eq(boot(t, env).Prof.Scan.Recipes({})[197][1], 0)
	end,

	test_empty_read_keeps_entry = function(t)
		local env = { base = { professionID = 197 }, ids = {}, recipes = {} }
		local prev = { [197] = { [1] = 10 } }
		t.eq(boot(t, env).Prof.Scan.Recipes(prev)[197][1], 10)
		env.ids = { 1 }
		env.recipes[1] = { learned = false }
		t.eq(boot(t, env).Prof.Scan.Recipes(prev)[197][1], 10, "no learned recipes read")
	end,

	test_no_window_returns_prev = function(t)
		local prev = { [197] = { [1] = 10 } }
		t.eq(boot(t, { base = nil }).Prof.Scan.Recipes(prev), prev)
		t.eq(boot(t, { base = {} }).Prof.Scan.Recipes(prev), prev)
	end,

	test_cap_and_secret = function(t)
		local env = { base = { professionID = 197 }, ids = {}, recipes = {}, secret = { [5] = true } }
		for i = 1, 2100 do
			env.ids[i] = i + 10
			env.recipes[i + 10] = { learned = true, item = 1 }
		end
		env.ids[#env.ids + 1] = 5
		env.recipes[5] = { learned = true, item = 1 }
		local n = 0
		for _ in pairs(boot(t, env).Prof.Scan.Recipes({})[197]) do
			n = n + 1
		end
		t.eq(n, 2000)
		env.ids = { 5, 6 }
		env.recipes[6] = { learned = true, item = 1 }
		local k = boot(t, env).Prof.Scan.Recipes({})
		t.eq(k[197][5], nil)
		t.eq(k[197][6], 1)
	end,

	test_filtered_scan_keeps_earlier = function(t)
		local env = {
			base = { professionID = 197 },
			ids = { 2 },
			recipes = { [2] = { learned = true, item = 20 } },
		}
		local k = boot(t, env).Prof.Scan.Recipes({ [197] = { [1] = 10 } })
		t.eq(k[197][1], 10)
		t.eq(k[197][2], 20)
	end,

	test_dropped_profession_loses_recipes = function(t)
		local env = {
			profs = { 1 },
			info = { { name = "Tailoring", rank = 1, max = 75, line = 197 } },
			base = nil,
		}
		local r = boot(t, env).Prof.Scan.Record({ p = {}, k = { [197] = { [1] = 10 }, [333] = { [7] = 0 } } })
		t.eq(r.k[197][1], 10)
		t.eq(r.k[333], nil)
	end,

	test_record = function(t)
		local env = { profs = { 1 }, info = { { name = "Cooking", rank = 50, max = 75, line = 185 } }, base = nil }
		local r = boot(t, env).Prof.Scan.Record({ p = {}, k = {} })
		t.ok(r.k)
		t.eq(r.p[185].r, 50)
	end,

	test_empty_read_keeps_stored_record = function(t)
		local env = { profs = {}, info = {}, base = nil }
		local prev = { p = { [197] = { r = 1, m = 75 } }, k = { [197] = { [1] = 10 } } }
		t.eq(boot(t, env).Prof.Scan.Record(prev), prev)
		t.eq(boot(t, env).Prof.Scan.Record(nil), nil)
	end,
}
