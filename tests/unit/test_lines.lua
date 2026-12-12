-- Professions page lines against fake game APIs, roster and alts.
local function boot(t, env)
	local ns = t.load({ "Locales/enUS.lua", "Modules/Professions/Index.lua", "Modules/Professions/Lines.lua" }, {
		CreateFrame = function()
			return { RegisterEvent = function() end, SetScript = function() end }
		end,
		issecretvalue = function(v)
			return env.secret ~= nil and v == env.secret
		end,
		ChatFrameUtil = {
			SendTell = function(name)
				env.sent[#env.sent + 1] = name
			end,
			InsertLink = function(link)
				env.sent[#env.sent + 1] = link
			end,
		},
		UnitGUID = function()
			return env.me
		end,
		GetServerTime = function()
			return 1000
		end,
		C_Item = {
			GetItemNameByID = function() end,
			RequestLoadItemDataByID = function() end,
			GetItemIconByID = function() end,
			GetItemInfo = function(id)
				return "Item", "item:" .. id
			end,
		},
		C_Spell = {
			GetSpellName = function(id)
				return env.spells[id]
			end,
			GetSpellTexture = function(id)
				return 900 + id
			end,
			GetSpellLink = function(id)
				return "spell:" .. id
			end,
		},
		C_TradeSkillUI = {
			GetTradeSkillDisplayName = function(line)
				return env.profs[line]
			end,
			GetTradeSkillTexture = function(line)
				return 500 + line
			end,
		},
	})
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
			return { g }
		end,
		OnlineAs = function(g)
			return env.onlineAs[g]
		end,
	}
	ns.Roster, ns.Alts = roster, alts
	return ns, roster, alts
end

local function rec(k)
	local p = {}
	for line in pairs(k) do
		p[line] = { r = 1, m = 300 }
	end
	return { ts = 1, data = { p = p, k = k } }
end

local function base()
	return {
		me = "Me",
		sent = {},
		spells = { [10] = "Bread", [11] = "Cake" },
		profs = { [164] = "Blacksmithing", [185] = "Cooking" },
		onlineAs = { B = "Cx" },
		members = {
			A = { name = "Anna", online = true, profs = { 185 } },
			B = { name = "Bob", online = false, profs = { 185 } },
			Cx = { name = "Bobalt", online = true },
			C = { name = "Cid", online = false, lastOnline = 50, profs = { 185 } },
			R = { name = "Rae", online = false, profs = { 185 } },
			Me = { name = "Me", online = true },
		},
	}
end

local function indexed(t, env)
	local ns, roster, alts = boot(t, env)
	local store = {
		A = rec({ [185] = { [10] = 0 } }),
		B = rec({ [185] = { [10] = 0 } }),
		C = rec({ [185] = { [10] = 0, [11] = 0 } }),
	}
	ns.Prof.Index.Rebuild(store, roster, alts)
	return ns.Prof.Lines, ns
end

return {
	test_professions_counts = function(t)
		local Lines = indexed(t, base())
		local list = Lines.Professions()
		t.eq(list[1].text, "All", "All comes first")
		t.eq(list[1].skillLine, nil)
		t.eq(#list, 2)
		t.eq(list[2].skillLine, 185)
		t.eq(list[2].text, "Cooking")
		t.eq(list[2].icon, 685)
		t.eq(list[2].count, 4, "three records and one roster-only member")
	end,

	test_recipes_notes = function(t)
		local env = base()
		local ns, roster, alts = boot(t, env)
		ns.Prof.Index.Rebuild({}, roster, alts)
		local Lines, L = ns.Prof.Lines, ns.L
		local notes = Lines.Recipes("", nil)
		t.eq(#notes, 1)
		t.eq(notes[1].kind, "note")
		t.eq(notes[1].text, L.NO_RECIPES)
		t.eq(Lines.Recipes("zzz", nil)[1].text, L.NO_RESULTS)
		local recipes = indexed(t, base()).Recipes("", 185)
		t.eq(#recipes, 2)
		t.eq(recipes[1].kind, "recipe")
		t.eq(recipes[1].text, "Bread")
		t.eq(recipes[1].icon, 910)
		t.eq(recipes[1].entry.recipeID, 10)
	end,

	test_panel_order = function(t)
		local Lines = indexed(t, base())
		local panel = Lines.Panel(Lines.Recipes("Bread", nil)[1])
		local got = {}
		for i, line in ipairs(panel) do
			got[i] = line.kind == "crafter" and line.status or line.kind
		end
		t.eq(table.concat(got, ","), "online,alt,offline,may")
		t.eq(panel[2].via, "Cx")
		t.eq(panel[1].entry.recipeID, 10)
	end,

	test_offline_has_no_whisper = function(t)
		local Lines = indexed(t, base())
		t.eq(Lines.WhisperTarget({ guid = "C", status = "offline" }), nil, "offline")
		t.eq(Lines.WhisperTarget({ guid = "Me", status = "online" }), nil, "yourself")
		t.eq(Lines.WhisperTarget({ guid = "B", status = "alt", via = "Cx" }), "Bobalt", "an alt")
		t.eq(Lines.WhisperTarget({ guid = "A", status = "online" }), "Anna")
	end,

	test_crafters_worked_out_once = function(t)
		local Lines, ns = indexed(t, base())
		local Index, calls = ns.Prof.Index, 0
		local real = Index.Crafters
		Index.Crafters = function(...)
			calls = calls + 1
			return real(...)
		end
		local line = Lines.Recipes("Bread", nil)[1]
		for _ = 1, 3 do
			Lines.CraftersOf(line)
		end
		Lines.Panel(line)
		t.eq(calls, 1)
	end,

	test_roster_walked_for_the_panel_only = function(t)
		local Lines, ns = indexed(t, base())
		local walks, real = 0, ns.Roster.All
		ns.Roster.All = function()
			walks = walks + 1
			return real()
		end
		local line = Lines.Recipes("Bread", nil)[1]
		t.eq(#Lines.CraftersOf(line), 3)
		t.eq(walks, 0, "a recipe row")
		local panel = Lines.Panel(line)
		t.eq(walks, 1, "the panel")
		t.eq(panel[4].text, ns.L.MAY_CRAFT_FMT:format("Rae"))
	end,

	test_members_sorted = function(t)
		local env = base()
		env.profs = { [164] = "Tailoring", [185] = "Cooking" }
		local ns, roster, alts = boot(t, env)
		local function ranked(line, r)
			return { ts = 1, data = { p = { [line] = { r = r, m = 300 } }, k = { [line] = { [10] = 0 } } } }
		end
		ns.Prof.Index.Rebuild({ C = ranked(185, 50), B = ranked(185, 50), A = ranked(164, 9) }, roster, alts)
		local Lines = ns.Prof.Lines
		local function text(lines)
			local got = {}
			for i, line in ipairs(lines) do
				got[i] = line.kind == "member" and line.guid or line.text
			end
			return table.concat(got, " ")
		end
		t.eq(text(Lines.Members()), "Cooking B C A R Tailoring A", "by name, then rank and name; no rank last")
		t.eq(text(Lines.Members(164)), "Tailoring A")
		t.eq(text(Lines.Members(999)), ns.L.NO_RESULTS)
		t.eq(Lines.Members()[2].via, "Cx")
		local list = Lines.Professions()
		t.eq(list[2].text .. " " .. list[3].text, "Cooking Tailoring", "the profession list is by name too")
	end,

	test_info = function(t)
		local Lines = indexed(t, base())
		t.eq(Lines.Info({ kind = "member", status = "offline", rank = 5, recipes = 2 }), "Rank 5 - 2 recipes")
		t.eq(Lines.Info({ kind = "member", status = "alt", via = "Cx" }), "online as Bobalt")
		t.eq(Lines.Info({ kind = "crafter", status = "online", ts = 1000 }), "updated under 1h ago")
		t.eq(
			Lines.Info({ kind = "crafter", status = "offline", lastOnline = 7200, ts = 1000 - 172800 }),
			"last online 2h ago - updated 2d ago"
		)
		t.eq(Lines.Info({ kind = "crafter", status = "offline" }), "last online ? ago")
	end,

	test_whisper = function(t)
		local env = base()
		local Lines = indexed(t, env)
		Lines.Whisper({ guid = "A", status = "online", entry = { kind = "item", id = 7 } })
		Lines.Whisper({ guid = "B", status = "alt", via = "Cx", entry = { kind = "recipe", recipeID = 10 } })
		Lines.Whisper({ guid = "A", status = "online" })
		Lines.Whisper({ guid = "C", status = "offline", entry = { kind = "item", id = 7 } })
		t.eq(table.concat(env.sent, " "), "Anna item:7 Bobalt spell:10 Anna")
	end,

	test_secret_values = function(t)
		local env = base()
		local Lines, ns = indexed(t, env)
		env.secret = "Anna"
		t.eq(Lines.Name("A"), ns.L.UNKNOWN_MEMBER, "a secret name is not shown")
		t.eq(Lines.WhisperTarget({ guid = "A", status = "online" }), nil, "nor whispered")
		env.secret = "Cooking"
		t.eq(Lines.Professions()[2].text, ns.L.PROFESSION_FMT:format(185))
		env.secret = 685
		t.eq(Lines.Professions()[2].icon, 134400)
		env.secret = 910
		t.eq(Lines.Recipes("Bread")[1].icon, 134400)
		env.secret = "item:7"
		Lines.Whisper({ guid = "A", status = "online", entry = { kind = "item", id = 7 } })
		t.eq(table.concat(env.sent, " "), "Anna", "a secret link is not inserted")
	end,
}
