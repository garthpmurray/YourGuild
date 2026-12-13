return {
	missing_key_falls_back_to_key = function(t)
		local ns = t.load({ "YourGuild/Locales/enUS.lua" })
		t.eq(ns.L.SOME_UNKNOWN_KEY, "SOME_UNKNOWN_KEY")
	end,
	addon_title = function(t)
		local ns = t.load({ "YourGuild/Locales/enUS.lua" })
		t.eq(ns.L.ADDON_TITLE, "<Your Guild>")
	end,
}
