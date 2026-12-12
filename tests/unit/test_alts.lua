-- Boots DB + Core + Alts against stubs; roster and sync wiring are fakes on ns.
local function boot(t, env)
	env.guild = env.guild or "Hearth"
	env.refreshed = 0
	local noop = function() end
	local frame = { RegisterEvent = noop, UnregisterEvent = noop, SetScript = noop }
	local ns = t.load({ "Core/DB.lua", "Core/Core.lua", "Core/Alts.lua" }, {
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
	ns.Roster = {
		IsReady = function()
			return env.ready ~= false
		end,
		Get = function(guid)
			return env.members[guid]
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
end

return {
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
		t.eq(ns.Alts.OnlineAs("P-crafter"), "P-alt")
		t.eq(ns.Alts.OnlineAs("P-alt"), nil)
		env.members["P-alt"].online = false
		t.eq(ns.Alts.OnlineAs("P-crafter"), nil)
	end,

	test_departed_alt_removed = function(t)
		local env = { members = { ["P-a"] = {}, ["P-b"] = {} } }
		local ns = boot(t, env)
		record(ns, "P-a", { "P-b" })
		t.eq(#ns.Alts.PlayerOf("P-a"), 2)
		env.members["P-b"] = nil
		t.eq(#ns.Alts.PlayerOf("P-a"), 1)
		env.members, env.ready = {}, false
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
}
