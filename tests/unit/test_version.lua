-- The message that a guildmate has a newer version.
local function boot(t, version, theirs)
	local env = { said = {}, timers = {}, store = {}, combat = false }
	for guid, v in pairs(theirs or {}) do
		env.store[guid] = { data = { v = v } }
	end
	local ns = t.load({ "YourGuild/Locales/enUS.lua", "YourGuild/Core/Version.lua" }, {
		C_AddOns = {
			GetAddOnMetadata = function()
				return version
			end,
		},
		C_Timer = {
			After = function(_, fn)
				env.timers[#env.timers + 1] = fn
			end,
		},
		InCombatLockdown = function()
			return env.combat
		end,
		print = function(text)
			env.said[#env.said + 1] = text
		end,
	}, {
		Domains = {},
		DB = {
			Store = function()
				return env.store
			end,
		},
		Core = {
			RegisterModule = function(_, _, spec)
				env.spec = spec
			end,
		},
	})
	function env.flush()
		local q = env.timers
		env.timers = {}
		for _, fn in ipairs(q) do
			fn()
		end
	end
	return env, ns
end

return {
	test_says_the_newest_once = function(t)
		local env, ns = boot(t, "0.9.0", { A = "0.10.0", B = "0.9.5", C = "0.8.1" })
		t.eq(env.spec.sync.collect().v, "0.9.0", "shares our own")
		env.spec.sync.apply()
		t.eq(#env.timers, 1, "one look per burst")
		env.flush()
		t.eq(#env.said, 1)
		t.eq(env.said[1], ns.L.UPDATE_FMT:format("0.10.0", "0.9.0"), "0.10 is newer than 0.9")
		env.spec.sync.apply()
		env.flush()
		t.eq(#env.said, 1, "and not again")
	end,

	test_says_nothing_when_up_to_date = function(t)
		local env = boot(t, "0.9.0", { A = "0.9.0", B = "0.8.1" })
		env.spec.sync.collect()
		env.flush()
		t.eq(#env.said, 0)
		env.store.C = { data = { v = "1.0.0" } }
		env.spec.sync.apply()
		env.flush()
		t.eq(#env.said, 1, "until someone updates")
	end,

	test_waits_for_the_end_of_a_fight = function(t)
		local env = boot(t, "0.9.0", { A = "1.0.0" })
		env.combat = true
		env.spec.sync.collect()
		env.flush()
		t.eq(#env.said, 0)
		env.combat = false
		env.spec.events.PLAYER_REGEN_ENABLED()
		env.flush()
		t.eq(#env.said, 1)
	end,

	test_only_real_versions = function(t)
		local env, ns = boot(t, nil, { A = "1.0.0" })
		t.eq(env.spec.sync.collect(), nil, "ours can't be read")
		env.flush()
		t.eq(#env.said, 0)
		local ok = ns.Domains.ver.validate
		t.ok(ok({ v = "0.10.0" }))
		for _, v in ipairs({ "1.0", "1.0.0 |cffff0000free gold", "v1.0.0", "1.0.1000", "", 5 }) do
			t.ok(not ok({ v = v }), tostring(v))
		end
		t.ok(not ok({}))
		t.ok(not ok({ v = "1.0.0", x = 1 }), "an extra field")
	end,
}
