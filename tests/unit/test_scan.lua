-- Professions scan against fake game APIs.
local function boot(t, env, files)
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
		IsTradeSkillGuildMember = env.flag == "member" and function()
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
	return t.load(files or { "YourGuild_Professions/Scan.lua" }, {
		C_TradeSkillUI = api,
		C_SpellBook = {
			IsSpellKnown = function(id)
				return env.spells and env.spells[id] or false
			end,
		},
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

local CATALOG = { "YourGuild_Professions/Catalog.lua", "YourGuild_Professions/Scan.lua" }
local COOKING = { profs = { 1 }, info = { { name = "Cooking", rank = 300, max = 300, line = 185 } }, recipes = {} }

return {
	test_recipes_without_opening_a_window = function(t)
		local env = setmetatable({ spells = {} }, { __index = COOKING })
		local ns = boot(t, env, CATALOG)
		local list, tailoring = ns.Prof.Catalog[185], ns.Prof.Catalog[197]
		env.spells[list[1]], env.spells[list[6]], env.spells[tailoring[1]] = true, true, true
		local r = ns.Prof.Scan.Record(nil)
		t.eq(r.k[185][list[1]], 0, "known from the spellbook; the catalogue says what it makes")
		t.eq(r.k[185][list[6]], 0)
		t.eq(r.k[185][list[11]], nil, "not the ones we don't know")
		t.eq(r.k[197], nil, "nor a profession we don't have")
	end,

	test_learned_recipes_when_the_spellbook_knows_none = function(t)
		local env = setmetatable({ recipes = {} }, { __index = COOKING })
		local ns = boot(t, env, CATALOG)
		local id = ns.Prof.Catalog[185][1]
		env.recipes[id] = { learned = true }
		t.eq(ns.Prof.Scan.Record(nil).k[185][id], 0)
		env.flag = "linked"
		ns = boot(t, env, CATALOG)
		t.eq(ns.Prof.Scan.Record(nil).k[185], nil, "someone else's window says nothing about us")
	end,

	test_only_unusual_items_are_sent = function(t)
		local env = setmetatable({ spells = {} }, { __index = COOKING })
		local ns = boot(t, env, CATALOG)
		local list = ns.Prof.Catalog[185]
		local prev = { p = {}, k = { [185] = { [list[1]] = list[2], [list[6]] = 77, [5] = 99 } } }
		local k = ns.Prof.Scan.Record(prev).k[185]
		t.eq(k[list[1]], 0, "the catalogue already says so")
		t.eq(k[list[6]], 77, "it says something else")
		t.eq(k[5], 99, "it has never heard of it")
	end,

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

	test_recipes_of_another_profession = function(t)
		local env = {
			profs = { 1, 2 },
			info = {
				{ name = "Tailoring", rank = 1, max = 75, line = 197 },
				{ name = "Cooking", rank = 1, max = 75, line = 185 },
			},
			base = { professionID = 197 },
			ids = { 1, 2 },
			recipes = { [1] = { learned = true, item = 10 }, [2] = { learned = true, item = 20 } },
		}
		local ns = boot(t, env)
		ns.Prof.CatalogLine = { [1] = 197, [2] = 185, [3] = 185 }
		local k = ns.Prof.Scan.Record({ k = { [197] = { [3] = 30 }, [185] = { [3] = 30 } } }).k
		t.eq(k[197][1], 10)
		t.eq(k[197][2], nil, "a cooking recipe in the list is not stored under Tailoring")
		t.eq(k[197][3], nil, "one stored earlier is removed")
		t.eq(k[185][3], 30, "its own profession keeps it")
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
		for _, flag in ipairs({ "linked", "guild", "member", "npc" }) do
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
		t.eq(boot(t, env).Prof.Scan.Recipes({ [197] = { [1] = 10 } })[197][1], 10, "an item read earlier is kept")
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
		t.eq(n, 1500)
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

	-- The largest record Scan can produce, with worst-case ids (random 31-bit), still crosses the wire whole.
	test_largest_record_round_trip = function(t)
		local seed = 7
		local function id()
			seed = (seed * 1103515245 + 12345) % 2147483648
			return seed
		end
		local env = { profs = { 1, 2, 3, 4, 5 }, info = {}, recipes = {} }
		local files = { "YourGuild/Core/Codec.lua", "YourGuild/Core/Sync.lua", "YourGuild_Professions/Scan.lua" }
		local ns = boot(t, env, files)
		local record
		for i = 1, 5 do
			env.info[i] = { name = "P" .. i, rank = 300, max = 300, line = id() }
		end
		for i = 1, 5 do
			env.base, env.ids = { professionID = env.info[i].line }, {}
			for j = 1, 1000 do
				local r = id()
				env.ids[j], env.recipes[r] = r, { learned = true, item = id() }
			end
			record = ns.Prof.Scan.Record(record)
		end
		local total = 0
		for _, recipes in pairs(record.k) do
			for _ in pairs(recipes) do
				total = total + 1
			end
		end
		t.ok(total > 1000 and total < 5000, "the total across professions is capped: " .. total)
		local msg =
			{ t = "REC", d = "prof", o = "Player-4444-0ABCDEF0", ts = 2 ^ 31 - 1, h = "ffffffff", data = record }
		local chunks = ns.Codec.Chunk(ns.Codec.Encode(msg), string.rep("z", 16))
		t.ok(#chunks <= ns.Codec.MAX_PARTS, #chunks .. " chunks")
		local size = #t.lib("YourGuild-LibSerialize"):SerializeEx({ stable = true }, record)
		t.ok(size <= ns.Sync.MAX_RECORD, size .. " serialized bytes fit Sync.MAX_RECORD")
		local rx, out = ns.Codec.NewReassembler(), nil
		for _, c in ipairs(chunks) do
			out = rx:Add("S", c, 0) or out
		end
		local got = assert(ns.Codec.Decode(out))
		t.eq(ns.Sync.Hash(got.data), ns.Sync.Hash(record), "decoded record matches")
	end,
}
