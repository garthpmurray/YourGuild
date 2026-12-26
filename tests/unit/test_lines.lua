-- Professions page lines against fake game APIs, roster and alts.
local function boot(t, env)
	local ns = t.load({
		"YourGuild/Locales/enUS.lua",
		"YourGuild_Professions/Locales/enUS.lua",
		"YourGuild/Core/Domains.lua",
		"YourGuild/Core/Text.lua",
		"YourGuild_Professions/Match.lua",
		"YourGuild_Professions/Index.lua",
		"YourGuild_Professions/Lines.lua",
	}, {
		CreateFrame = function()
			return { RegisterEvent = function() end, SetScript = function() end }
		end,
		issecretvalue = function(v)
			return env.secret ~= nil and v == env.secret
		end,
		ChatFrameUtil = {
			OpenChat = function(text)
				env.sent[#env.sent + 1] = text
			end,
			ChooseBoxForSend = function()
				return {
					SetTellTarget = function(_, name)
						env.sent[#env.sent + 1] = name
					end,
					SetChatType = function(_, chatType)
						env.sent[#env.sent + 1] = chatType
					end,
				}
			end,
		},
		UnitGUID = function()
			return env.me
		end,
		GetServerTime = function()
			return 1000
		end,
		C_Item = {
			GetItemNameByID = function(id)
				return env.items and env.items[id]
			end,
			GetItemCount = function()
				return 2
			end,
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
	ns.Prof.Cooldowns = { Ready = function() end }
	ns.Crafters = { Is = function() end }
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
	test_guild_crafters = function(t)
		local env = base()
		local ns, roster, alts = boot(t, env)
		local store = {
			A = rec({ [185] = { [10] = 0 } }),
			B = rec({ [185] = { [10] = 0 } }),
			C = rec({ [185] = { [10] = 0, [11] = 0 } }),
		}
		store.C.data.p[185].r = 200
		ns.Crafters = {
			Is = function(guid, line)
				return (guid == "A" and line == 185) or (guid == "Me" and line == 164)
			end,
			ProfessionsOf = function(guid)
				return guid == "Me" and { 164 } or {}
			end,
		}
		ns.Prof.Index.Rebuild(store, roster, alts)
		local out = {}
		for _, line in ipairs(ns.Prof.Lines.GuildCrafters({})) do
			out[#out + 1] = line.kind == "group" and (line.text .. ": " .. line.info)
				or ("%s %s %s %s"):format(
					line.text,
					line.level or "-",
					line.known or "-",
					line.chosen and "chosen" or ""
				)
		end
		t.eq(out[1], "Blacksmithing: 1 member, 1 chosen", "one they were chosen for and no longer have")
		t.eq(out[2], "Me - - chosen")
		t.eq(out[3], "Cooking: 4 members, 1 chosen")
		t.eq(
			table.concat(out, "; ", 4),
			"Cid 200 100% ; Anna 1 50% chosen; Bob 1 50% ; Rae - - ",
			"highest level first"
		)
		local rae = ns.Prof.Lines.GuildCrafters({})[7]
		t.eq(rae.addon, false, "a member without the addon")
		t.eq(#ns.Prof.Lines.GuildCrafters({ [185] = true }), 3, "a closed profession shows its heading only")
	end,

	test_professions_counts = function(t)
		local Lines = indexed(t, base())
		local list = Lines.Professions()
		t.eq(list[1].text, "All professions", "All comes first")
		t.eq(list[1].skillLine, nil)
		t.eq(#list, 3)
		t.eq(list[2].kind .. " " .. list[2].text, "section Secondary", "only headings with something under them")
		t.eq(list[3].skillLine, 185)
		t.eq(list[3].text, "Cooking")
		t.eq(list[3].icon, 685)
		t.eq(list[3].count, 4, "three records and one roster-only member")
		t.eq(list[3].detail .. " " .. list[3].share, "4 crafters 100%")
		t.eq(list[3].mine, false)
		local env = base()
		env.me = "R"
		t.eq(indexed(t, env).Professions()[3].detail, "You and 3 others", "a profession you have says so")
		env.members = { R = env.members.R }
		local ns, roster, alts = boot(t, env)
		ns.Prof.Index.Rebuild({}, roster, alts)
		t.eq(ns.Prof.Lines.Professions()[3].detail, "Only you")
		t.eq(ns.Prof.Lines.Professions()[3].mine, true)
	end,

	test_grouped = function(t)
		local env = base()
		local ns, roster, alts = boot(t, env)
		-- Groups 7 and 8 in the game's order; 13 is in none, 10 is the only one someone can make.
		ns.Prof.Catalog = {
			[185] = { 10, 0, 7, 50, "", 11, 0, 7, 90, "", 12, 0, 8, 10, "", 13, 0, 0, 5, "" },
			[164] = { 20, 0, 9, 1, "" },
		}
		ns.Prof.Groups = { [7] = { 20, "Bags" }, [8] = { 10, "Cloaks" }, [9] = { 1, "Camping" } }
		ns.Prof.Index.Rebuild({ A = rec({ [185] = { [10] = 0 } }) }, roster, alts)
		local Lines = ns.Prof.Lines
		local function shape(skillLine, closed)
			local out = {}
			for i, line in ipairs(Lines.Grouped(Lines.Recipes("", skillLine), skillLine, closed)) do
				out[i] = line.kind == "group" and line.text or line.entry.recipeID
			end
			return table.concat(out, ",")
		end
		t.eq(shape(185), "Cloaks,12,Bags,10,11,Other,13", "the game's groups, those someone can make first in each")
		t.eq(shape(185, { [7] = true }), "Cloaks,12,Bags,Other,13", "a closed heading hides its recipes")
		t.eq(shape(nil, {}), "Blacksmithing,20,Cooking,10,11,12,13", "all professions: a heading each")
		local heading = Lines.Grouped(Lines.Recipes("", 185), 185)[3]
		t.eq(heading.detail, "1 of 2 craftable")
		t.eq(#Lines.Grouped(Lines.Recipes("zzz"), nil), 1, "a note stays alone")
		t.eq(shape(164, { [9] = true }), "20", "a single group has no heading, so it can't stay closed")
	end,

	test_grouped_search = function(t)
		local env = base()
		env.spells = { [10] = "Linen Bag", [11] = "Kodo Bag", [20] = "Bagh Nakh" }
		local ns, roster, alts = boot(t, env)
		ns.Prof.Catalog = { [185] = { 11, 0, 0, 1, "" } }
		ns.Prof.Index.Rebuild({ A = rec({ [185] = { [10] = 0 }, [164] = { [20] = 0 } }) }, roster, alts)
		local out = {}
		for i, line in ipairs(ns.Prof.Lines.Grouped(ns.Prof.Lines.Recipes("bag"))) do
			out[i] = line.text
		end
		t.eq(
			table.concat(out, ","),
			"Cooking,Linen Bag,Kodo Bag,Blacksmithing,Bagh Nakh",
			"whole words first, even over one someone can make, and their profession with them"
		)
	end,

	test_with_uses = function(t)
		local env = base()
		env.items = { [200] = "Iron Bar", [201] = "Iron Strut", [202] = "Coal" }
		env.spells = { [1] = "Iron Bar", [2] = "Iron Axe", [3] = "Sword", [4] = "Mace" }
		local ns, roster, alts = boot(t, env)
		ns.Prof.Catalog = {
			[164] = { 1, 200, 0, 9, "", 2, 0, 0, 8, "200,1", 3, 0, 0, 7, "200,1,201,1,202,1", 4, 0, 0, 6, "201,1" },
		}
		ns.Prof.Index.Rebuild({ A = rec({ [164] = { [3] = 0 } }) }, roster, alts)
		local Lines = ns.Prof.Lines
		local function shape(query, opened)
			local found = Lines.Recipes(query)
			local all, lines = Lines.WithUses(query, found, Lines.Grouped(found), opened or {})
			local out = {}
			for i, line in ipairs(lines) do
				out[i] = line.text .. (line.material and " (" .. line.detail .. ")" or "")
			end
			return table.concat(out, ", "), #all
		end
		local text, count = shape("iron")
		t.eq(
			text,
			"Iron Axe, Iron Bar, Uses Iron Bar (1 of 1 craftable), Uses Iron Strut (0 of 1 craftable)",
			"several materials start closed, and no recipe is listed twice"
		)
		t.eq(count, 4, "recipes under closed headings can stay selected")
		t.eq(
			shape("iron", { [201] = true }),
			"Iron Axe, Iron Bar, Uses Iron Bar (1 of 1 craftable), Uses Iron Strut (0 of 1 craftable), Mace"
		)
		t.eq(
			shape("|Hitem:200|h[Iron Bar]|h"),
			"Iron Bar, Uses Iron Bar (1 of 2 craftable), Sword, Iron Axe",
			"made and used: both show, and a single material opens"
		)
		t.eq(shape("coal"), "Uses Coal (1 of 1 craftable), Sword", "no note when only a material matches")
		t.eq(shape("coal", { [202] = false }), "Uses Coal (1 of 1 craftable)", "and it can be closed")
		t.eq(shape("zzz"), ns.L.NO_RESULTS)
	end,

	test_panel_reagents = function(t)
		local env = base()
		local ns, roster, alts = boot(t, env)
		ns.Prof.Catalog = { [185] = { 10, 0, 7, 50, "1,3,2,2,3,1,4,12" } }
		ns.Prof.Groups = { [7] = { 20, "Bags" } }
		ns.Prof.Index.Rebuild({}, roster, alts)
		local Lines = ns.Prof.Lines
		local line = Lines.Recipes("", 185)[1]
		local list = Lines.Reagents(line.entry)
		t.eq(#list, 4)
		t.eq(Lines.Panel(line)[1].text, ns.L.NO_CRAFTER)
		t.eq(Lines.Source(line.entry), "Cooking, Bags")
		t.eq(Lines.Source({ skillLine = 185 }), "Cooking", "a recipe outside the game's groups")
		t.eq(Lines.QualityColor(line.entry), nil, "a recipe that makes no item has no quality")
		local name, count, enough = Lines.Reagent(list[1])
		t.eq(name .. " " .. count, "... 2/3", "a name still loading")
		t.eq(enough, false)
		t.eq(select(3, Lines.Reagent(list[2])), true)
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
		t.eq(Lines.Icon(recipes[1]), 910)
		t.eq(recipes[1].entry.recipeID, 10)
	end,

	test_recipes_any_order_without_profession = function(t)
		local env = base()
		env.spells[10] = "Spiced Wheat Bread"
		local Lines = indexed(t, env)
		local found = Lines.Recipes("bread spiced")
		t.eq(#found, 1, "Blizzard's window passes no profession")
		t.eq(found[1].text, "Spiced Wheat Bread")
		t.eq(Lines.Recipes("bread cake")[1].kind, "note", "every word is needed")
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

	test_profession_sections = function(t)
		local env = base()
		env.profs = { [164] = "Tailoring", [185] = "Cooking" }
		local ns, roster, alts = boot(t, env)
		local function ranked(line, r)
			return { ts = 1, data = { p = { [line] = { r = r, m = 300 } }, k = { [line] = { [10] = 0 } } } }
		end
		ns.Prof.Index.Rebuild({ C = ranked(185, 50), B = ranked(185, 50), A = ranked(164, 9) }, roster, alts)
		local Lines = ns.Prof.Lines
		local list = Lines.Professions()
		t.eq(list[2].text .. " " .. list[3].text, "Crafting Tailoring", "crafting professions come first")
		t.eq(list[4].text .. " " .. list[5].text, "Secondary Cooking", "then the secondary ones")
	end,

	test_unshared_profession = function(t)
		local env = base()
		env.profs = { [164] = "Tailoring", [185] = "Cooking" }
		local ns, roster, alts = boot(t, env)
		local anna = { ts = 1, data = { p = { [185] = { r = 1, m = 300 } }, k = {} } }
		env.members.B.profs = { 164 }
		ns.Prof.Index.Rebuild({ A = anna }, roster, alts)
		local by = {}
		for _, line in ipairs(ns.Prof.Lines.Professions()) do
			by[line.text] = line
		end
		t.eq(by.Tailoring.share, "?", "its one crafter has no addon")
		t.eq(by.Tailoring.tip, ns.L.NOT_SHARED_WHY)
		t.ok(by.Cooking.share ~= "?" and by.Cooking.tip == nil, "someone with the addon knows none")
	end,

	test_best = function(t)
		local env = base()
		local Lines, ns = indexed(t, env)
		local function best(name)
			local b = Lines.Best(Lines.Recipes(name)[1])
			return ("%s|%s|%s|%s"):format(b.who, b.status or "-", b.info or "-", b.action or "-")
		end
		t.eq(best("Bread"), "Anna +2|online|online|whisper")
		t.eq(best("Cake"), "Cid|offline|last online under 1h ago|ask", "nobody on: ask the guild")
		env.members.A.online = false
		t.eq(best("Bread"), "Bob +2|alt|online as Bobalt|whisper", "someone on another character")
		env.me = "Cx"
		t.eq(best("Bread"), "Bob +2|alt|online as Bobalt|-", "nobody whispers themselves")
		env.me, env.members.A.online = "A", true
		t.eq(best("Bread"), "You +2|online|-|-", "we can make it")
		env.members.B.online, env.me = true, "B"
		t.eq(best("Bread"), "You +2|online|-|-", "we come before someone else who can")
		ns.Prof.Cooldowns.Ready = function(guid)
			return guid ~= "C" and 1000 + 18 * 3600 or nil
		end
		env.me = "Me"
		t.eq(best("Bread"), "Anna +2|online|online - ready in 18h|whisper", "on, but still waiting")
		local none = Lines.Best({ entry = { skillLine = 185, recipeID = 99, owners = {} } })
		t.eq(none.who .. "|" .. tostring(none.status) .. "|" .. none.action, ns.L.NO_CRAFTER .. "|nil|ask")
	end,

	test_info = function(t)
		local Lines = indexed(t, base())
		t.eq(Lines.Info({ kind = "crafter", status = "online", ts = 1000 }), "online - updated under 1h ago")
		t.eq(
			Lines.Info({ kind = "crafter", status = "offline", lastOnline = 7200, ts = 1000 - 172800 }),
			"last online 2h ago - updated 2d ago"
		)
		t.eq(Lines.Info({ kind = "crafter", status = "offline" }), "last online ? ago")
	end,

	test_ask_guild = function(t)
		local env = { sent = {}, spells = {}, profs = { [333] = "Enchanting" }, members = {}, onlineAs = {}, me = "ME" }
		local Lines = boot(t, env).Prof.Lines
		Lines.AskGuild({ entry = { kind = "item", id = 7, name = "Runed Rod", skillLine = 333, recipeID = 1 } })
		t.eq(env.sent[1], "/g Looking for a crafter: item:7 (Enchanting).", "links the item")
		Lines.AskGuild({ entry = { kind = "spell", name = "Enchant Boots", skillLine = 333, recipeID = 1 } })
		t.eq(env.sent[2], "/g Looking for a crafter: spell:1 (Enchanting).", "or the recipe that makes no item")
		env.secret = "item:7"
		Lines.AskGuild({ entry = { kind = "item", id = 7, name = "Runed Rod", skillLine = 333, recipeID = 1 } })
		t.eq(env.sent[3], "/g Looking for a crafter: Runed Rod (Enchanting).", "or the name while there is no link")
	end,

	test_whisper = function(t)
		local env = base()
		local Lines = indexed(t, env)
		local entry = { kind = "item", id = 7, name = "Runed Rod", skillLine = 164 }
		Lines.Whisper({ guid = "A", status = "online", entry = entry })
		t.eq(table.concat(env.sent, "|"), "Anna|WHISPER|" .. "Hi! Could you make item:7 for me?", "asks them directly")
		env.sent = {}
		Lines.Whisper({ guid = "B", status = "alt", via = "Cx" })
		Lines.Whisper({ guid = "C", status = "offline", entry = entry })
		t.eq(table.concat(env.sent, "|"), "Bobalt|WHISPER|", "an alt who is online, and nobody who is offline")
	end,

	test_crafter_name = function(t)
		local Lines, ns = indexed(t, base())
		local asked
		ns.Crafters = {
			Level = function(guid, skillLine)
				asked = skillLine
				return guid == "A" and 210 or nil
			end,
		}
		t.eq(Lines.CrafterName({ guid = "A", entry = { skillLine = 164 } }), "Anna" .. ns.L.LEVEL_FMT:format(210))
		t.eq(asked, 164, "the recipe's profession")
		t.eq(Lines.CrafterName({ guid = "B", entry = { skillLine = 164 } }), Lines.Name("B"), "no level known")
	end,

	test_crafter_tip = function(t)
		local Lines, ns = indexed(t, base())
		local is, level = true, 210 ---@type boolean, integer?
		ns.Crafters = {
			Is = function()
				return is
			end,
			Names = function()
				return "Tailoring"
			end,
			Level = function()
				return level
			end,
		}
		local line = { guid = "A", ready = 1000, entry = { skillLine = 185 } }
		t.eq(
			table.concat(Lines.CrafterTip(line), "|"),
			"Guild crafter: Tailoring|Cooking level: 210|Cooldown: ready|" .. ns.L.CRAFTER_CLICK
		)
		is, level = false, nil
		t.eq(
			table.concat(Lines.CrafterTip({ guid = "A", entry = line.entry }), "|"),
			ns.L.CRAFTER_CLICK,
			"nothing else is known"
		)
	end,

	test_headings_close_only_while_browsing = function(t)
		local Lines = indexed(t, base())
		local two = {
			{ kind = "recipe", entry = { skillLine = 164, owners = {} } },
			{ kind = "recipe", entry = { skillLine = 185, owners = {} } },
		}
		t.eq(Lines.Grouped(two, nil, {})[1].canClose, true)
		t.eq(Lines.Grouped(two, nil, nil)[1].canClose, false, "a search shows everything")
	end,

	test_cooldown = function(t)
		local Lines, ns = indexed(t, base())
		t.eq(Lines.Cooldown({}), nil, "none known")
		t.eq(Lines.Cooldown({ ready = 1000 }), ns.L.READY)
		t.eq(Lines.Cooldown({ ready = 1000 + 18 * 3600 }), ns.L.READY_IN_FMT:format("18h"))
		t.eq(Lines.Cooldown({ ready = 1060 }), ns.L.READY_IN_FMT:format(ns.L.AGE_UNDER_HOUR))
	end,

	test_secret_values = function(t)
		local env = base()
		local Lines, ns = indexed(t, env)
		env.secret = "Anna"
		t.eq(Lines.Name("A"), ns.L.UNKNOWN_MEMBER, "a secret name is not shown")
		t.eq(Lines.WhisperTarget({ guid = "A", status = "online" }), nil, "nor whispered")
		env.secret = "Cooking"
		t.eq(Lines.Professions()[3].text, ns.L.PROFESSION_FMT:format(185))
		env.secret = 685
		t.eq(Lines.Professions()[3].icon, 134400)
		env.secret = 910
		t.eq(Lines.Icon(Lines.Recipes("Bread")[1]), 134400)
		env.secret = "item:7"
		t.eq(Lines.Link({ kind = "item", id = 7 }), nil, "a secret link is not used")
	end,
}
