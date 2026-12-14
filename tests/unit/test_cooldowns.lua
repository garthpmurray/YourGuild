-- Crafting cooldowns: what a shared record may hold, and how ours is read.

-- A tailor who knows recipes 1 to 3. env.recipe and env.spell are what the game's two calls answer for an id.
local function boot(t)
	local env = { now = 1000000, clock = 5000, recipe = {}, spell = {}, on = true, timers = {}, refreshed = 0 }
	env.stores = { prof = { ME = { data = { p = {}, k = { [197] = { [1] = 0, [2] = 0, [3] = 0 } } } } }, cd = {} }
	local ns = t.load({ "YourGuild/Core/Domains.lua", "YourGuild_Professions/Cooldowns.lua" }, {
		issecretvalue = function(v)
			return env.secret ~= nil and v == env.secret
		end,
		UnitGUID = function()
			return "ME"
		end,
		GetServerTime = function()
			return env.now
		end,
		GetTime = function()
			return env.clock
		end,
		C_Timer = {
			After = function(_, fn)
				env.timers[#env.timers + 1] = fn
			end,
		},
		C_TradeSkillUI = {
			GetRecipeCooldown = function(id)
				return unpack(env.recipe[id] or {})
			end,
		},
		C_Spell = {
			GetSpellCooldown = function(id)
				local s = env.spell[id]
				return s and { startTime = s[1], duration = s[2] }
			end,
		},
	}, {
		Prof = {
			Page = {
				Refresh = function()
					env.redrawn = (env.redrawn or 0) + 1
				end,
			},
		},
		DB = {
			Store = function(domain)
				return env.stores[domain]
			end,
		},
		Core = {
			IsEnabled = function()
				return env.on
			end,
			RegisterModule = function(_, _, spec)
				env.spec = spec
			end,
		},
		SyncWiring = {
			Refresh = function()
				env.refreshed = env.refreshed + 1
			end,
		},
	})
	-- Reads, and stores what came back as the sync engine would.
	function env.read()
		local data = env.spec.sync.collect()
		if data then
			t.ok(ns.Domains.cd.validate(data), "guildmates accept it")
			env.stores.cd.ME = { data = data }
		end
		return data
	end
	return env, ns.Prof.Cooldowns
end

return {
	test_read_both_ways = function(t)
		local env, Cooldowns = boot(t)
		t.eq(env.read(), nil, "nothing on cooldown, nothing to share")
		env.recipe[1] = { 3600.4, true, 0, 0 }
		env.spell[2] = { 4000, 345600 }
		env.spell[3] = { 4999, 1.5 }
		env.read()
		t.eq(Cooldowns.Ready("ME", 1), 1003600, "from the recipe")
		t.eq(Cooldowns.Ready("ME", 2), 1000000 + 345600 - 1000, "from the spell")
		t.eq(Cooldowns.Ready("ME", 3), nil, "the pause after a cast is no cooldown")
		t.eq(Cooldowns.Ready("OTHER", 1), nil)
		env.spec.sync.apply()
		t.eq(#env.timers, 1)
		env.timers[1]()
		t.eq(env.redrawn, 1, "one redraw for our own and a guildmate's")
	end,

	test_kept_until_the_next_craft = function(t)
		local env, Cooldowns = boot(t)
		env.recipe[1] = { 3600, true, 0, 0 }
		env.read()
		env.now, env.recipe[1] = env.now + 60, { 3541, true, 0, 0 }
		t.eq(env.read(), nil, "the same cooldown read again is not sent again")
		env.recipe[1] = nil
		t.eq(env.read(), nil, "no answer changes nothing")
		env.now = env.now + 7200
		t.eq(Cooldowns.Ready("ME", 1), 1003600, "and it stays known once it is over")
		env.recipe[1] = { 7200, true, 0, 0 }
		env.read()
		t.eq(Cooldowns.Ready("ME", 1), env.now + 7200, "until it is made again")
	end,

	test_odd_readings = function(t)
		local env = boot(t)
		env.recipe[1] = { 3600, false, 1, 2 }
		t.eq(env.read(), nil, "charges left: it can be made")
		env.recipe[1], env.secret = { 777, true, 0, 0 }, 777
		t.eq(env.read(), nil, "a secret value")
		env.recipe[1], env.secret = { 90 * 86400, true, 0, 0 }, nil
		t.eq(env.read(), nil, "longer than guildmates would believe")
		env.recipe[1], env.spell[1] = nil, { 2 ^ 32 / 1000 - 1000, 345600 }
		t.eq(env.read().c[1], 1000000 + 345600 - 6000, "started before the computer did")
		env.on, env.spell[1] = false, { 4000, 600 }
		t.eq(env.read(), nil, "Professions is off")
		env.on, env.stores.prof = true, {}
		t.eq(env.read(), nil, "no recipes read yet")
	end,

	test_read_after_our_own_craft = function(t)
		local env = boot(t)
		local cast = env.spec.events.UNIT_SPELLCAST_SUCCEEDED
		cast("E", "player", "cast", 999)
		cast("E", "party1", "cast", 1)
		env.secret = "party1"
		cast("E", "party1", "cast", 1)
		t.eq(#env.timers, 0, "another spell, or another player")
		cast("E", "player", "cast", 1)
		cast("E", "player", "cast", 2)
		t.eq(#env.timers, 1, "one read for several crafts")
		env.timers[1]()
		t.eq(env.refreshed, 1)
	end,

	test_valid_record = function(t)
		local ns = t.load({ "YourGuild/Core/Domains.lua" }, {
			issecretvalue = function()
				return false
			end,
			GetServerTime = function()
				return 1000
			end,
		})
		local ok = ns.Domains.cd.validate
		t.ok(ok({ c = { [18560] = 346600, [17187] = 5 } }), "waiting, and one that is ready")
		t.ok(ok({ c = {} }))
		t.ok(not ok({}), "no list")
		t.ok(not ok({ c = {}, x = 1 }), "an extra field")
		t.ok(not ok({ c = { Mooncloth = 5 } }), "a name for an id")
		t.ok(not ok({ c = { [18560] = "soon" } }))
		t.ok(not ok({ c = { [18560] = 1.5 } }))
		t.ok(not ok({ c = { [18560] = 1000 + 31 * 86400 } }), "no cooldown is that long")
		local many = {}
		for i = 1, ns.Domains.cd.MAX + 1 do
			many[i] = 5
		end
		t.ok(not ok({ c = many }), "too many")
	end,
}
