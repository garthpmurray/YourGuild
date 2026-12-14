-- Crafting cooldowns: what a shared record may hold.
return {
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
