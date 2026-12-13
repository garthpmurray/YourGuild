local FILES = { "YourGuild/Core/DB.lua" }

local function setup(stubs)
	stubs = stubs or {}
	local state = { guild = "Alpha" }
	stubs.GetGuildInfo = stubs.GetGuildInfo or function()
		return state.guild
	end
	return state, stubs
end

return {
	test_guild_scoped_store = function(t)
		local state, stubs = setup()
		local ns = t.load(FILES, stubs)
		ns.DB.Init()
		local a = ns.DB.Store("prof")
		a.x = 1
		state.guild = "Beta"
		local b = ns.DB.Store("prof")
		t.ok(b ~= a, "different table for another guild")
		t.eq(next(b), nil, "other guild's store is empty")
		state.guild = "Alpha"
		t.eq(ns.DB.Store("prof").x, 1, "first guild's data untouched")
	end,

	test_no_guild = function(t)
		local state, stubs = setup()
		local ns = t.load(FILES, stubs)
		ns.DB.Init()
		state.guild = nil
		t.eq(ns.DB.Store("prof"), nil)
		state.guild = ""
		t.eq(ns.DB.GuildKey(), nil)
		stubs.issecretvalue = function()
			return true
		end
		state.guild = "Alpha"
		t.eq(ns.DB.GuildKey(), nil, "secret guild name is ignored")
	end,

	test_init_shape_keeps_existing = function(t)
		local _, stubs = setup()
		stubs.YourGuildDB = { account = { chars = { g1 = { name = "A B" } } } }
		local ns = t.load(FILES, stubs)
		ns.DB.Init()
		local db = ns.DB.Root()
		t.eq(db.version, 1)
		t.eq(db.account.chars.g1.name, "A B")
		t.ok(db.settings.modules and db.modules and db.guilds, "top-level tables created")
	end,
}
