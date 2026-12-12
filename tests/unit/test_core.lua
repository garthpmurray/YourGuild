local FILES = { "Core/DB.lua", "Core/Core.lua" }

-- Loads the addon files with a fake frame; returns ns, fire(event, ...), and the registered-event set.
local function boot(t, stubs)
	stubs = stubs or {}
	local frame = { events = {} }
	function frame:RegisterEvent(e)
		self.events[e] = true
	end
	function frame:UnregisterEvent(e)
		self.events[e] = nil
	end
	function frame:SetScript(_, fn)
		self.onEvent = fn
	end
	stubs.CreateFrame = function()
		return frame
	end
	stubs.GetGuildInfo = stubs.GetGuildInfo or function()
		return "Alpha"
	end
	local errors = {}
	stubs.geterrorhandler = function()
		return function(e)
			errors[#errors + 1] = e
		end
	end
	local ns = t.load(FILES, stubs)
	local function fire(e, ...)
		if frame.events[e] and frame.onEvent then
			frame.onEvent(frame, e, ...)
		end
	end
	return ns, fire, frame, errors
end

return {
	test_register_order = function(t)
		local ns = boot(t)
		ns.Core:RegisterModule("one", {})
		ns.Core:RegisterModule("two", {})
		local m = ns.Core:Modules()
		t.eq(#m, 2)
		t.eq(m[1].name, "one")
		t.eq(m[2].name, "two")
	end,

	test_defaults_merge = function(t)
		local ns, fire = boot(t, { HearthsteadDB = { modules = { one = { keep = 5 } } } })
		ns.Core:RegisterModule("one", { defaults = { keep = 1, fill = { a = 1 } } })
		fire("ADDON_LOADED", "Hearthstead")
		local db = ns.Core:ModuleDB("one")
		t.eq(db.keep, 5)
		t.eq(db.fill.a, 1)
	end,

	test_migrate_called = function(t)
		local ns, fire = boot(t, { HearthsteadDB = { modules = { one = { _schema = 1 } } } })
		local calls = {}
		ns.Core:RegisterModule("one", {
			schema = 2,
			migrate = function(_, from)
				calls[#calls + 1] = from
			end,
		})
		fire("ADDON_LOADED", "Hearthstead")
		ns.Core:ModuleDB("one")
		ns.Core:ModuleDB("one")
		t.eq(#calls, 1)
		t.eq(calls[1], 1)
	end,

	test_disable = function(t)
		local ns, fire, _, errors = boot(t)
		local hits, enabled, disabled = 0, 0, 0
		ns.Core:RegisterModule("one", {
			events = {
				FOO = function()
					hits = hits + 1
				end,
			},
			onEnable = function()
				enabled = enabled + 1
			end,
			onDisable = function()
				disabled = disabled + 1
			end,
		})
		ns.Core:RegisterModule("bad", {
			events = {
				FOO = function()
					error("boom")
				end,
			},
		})
		fire("ADDON_LOADED", "Hearthstead")
		fire("PLAYER_LOGIN")
		t.eq(enabled, 1)
		fire("FOO")
		t.eq(hits, 1, "other module still runs after a failing handler")
		t.eq(#errors, 1)
		ns.Core:SetEnabled("one", false)
		t.eq(ns.Core:IsEnabled("one"), false)
		t.eq(disabled, 1)
		fire("FOO")
		t.eq(hits, 1, "disabled module gets no events")
		ns.Core:SetEnabled("one", true)
		t.eq(enabled, 2)
		fire("FOO")
		t.eq(hits, 2)
	end,

	test_core_module_cannot_disable = function(t)
		local ns, fire = boot(t)
		ns.Core:RegisterModule("alts", { core = true })
		fire("ADDON_LOADED", "Hearthstead")
		ns.Core:SetEnabled("alts", false)
		t.ok(ns.Core:IsEnabled("alts"))
		t.eq(#ns.Core:Modules(), 1)
	end,

	test_login_init_order = function(t)
		local ns, fire = boot(t)
		local order = {}
		for _, k in ipairs({ "Comm", "Roster", "Alts", "SyncWiring", "UI" }) do
			ns[k] = {
				Init = function()
					order[#order + 1] = k
				end,
			}
		end
		ns.Alts = nil -- absent tables are skipped
		ns.Core:RegisterModule("one", {
			onEnable = function()
				order[#order + 1] = "enable"
			end,
		})
		fire("ADDON_LOADED", "Hearthstead")
		fire("PLAYER_LOGIN")
		t.eq(table.concat(order, ","), "Comm,Roster,SyncWiring,UI,enable")
	end,

	test_register_after_login_enables = function(t)
		local ns, fire = boot(t)
		fire("ADDON_LOADED", "Hearthstead")
		fire("PLAYER_LOGIN")
		local n = 0
		ns.Core:RegisterModule("late", {
			onEnable = function()
				n = n + 1
			end,
		})
		t.eq(n, 1)
	end,

	test_migrate_failure_retries = function(t)
		local db = { modules = { one = { _schema = 1 } } }
		local ns, fire, _, errors = boot(t, { HearthsteadDB = db })
		local fail, calls = true, 0
		ns.Core:RegisterModule("one", {
			schema = 2,
			migrate = function()
				calls = calls + 1
				if fail then
					error("boom")
				end
			end,
		})
		fire("ADDON_LOADED", "Hearthstead")
		ns.Core:ModuleDB("one")
		t.eq(#errors, 1)
		t.eq(db.modules.one._schema, 1, "failed migrate keeps the old schema")
		-- next load: a fresh Core retries against the same saved data
		fail = false
		local ns2, fire2 = boot(t, { HearthsteadDB = db })
		ns2.Core:RegisterModule("one", {
			schema = 2,
			migrate = function()
				calls = calls + 1
			end,
		})
		fire2("ADDON_LOADED", "Hearthstead")
		ns2.Core:ModuleDB("one")
		t.eq(calls, 2)
		t.eq(db.modules.one._schema, 2)
	end,

	test_lifecycle_events_not_module_events = function(t)
		local ns, fire, frame = boot(t)
		local hits = 0
		local function hit()
			hits = hits + 1
		end
		ns.Core:RegisterModule("one", { events = { PLAYER_LOGIN = hit, ADDON_LOADED = hit, FOO = hit } })
		fire("ADDON_LOADED", "Hearthstead")
		fire("PLAYER_LOGIN")
		t.eq(hits, 0, "lifecycle events never reach modules")
		t.ok(frame.events.FOO)
		t.eq(frame.events.PLAYER_LOGIN, nil, "not re-registered for the module")
		t.eq(frame.events.ADDON_LOADED, nil)
	end,
}
