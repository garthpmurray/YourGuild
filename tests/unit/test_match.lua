-- The shared name matcher: normalising and every-word matching.
local function boot(t)
	local ns = t.load({ "YourGuild_Professions/Match.lua" })
	return ns.Prof.Match
end
return {
	test_norm = function(t)
		local Match = boot(t)
		t.eq(Match.Norm("Elixir of the Mongoose"), "elixir of the mongoose", "lowercases")
		t.eq(Match.Norm("Dragon's Breath"), "dragons breath", "straight apostrophe goes")
		t.eq(Match.Norm("Dragon\226\128\153s Breath"), "dragons breath", "curly apostrophe goes")
		t.eq(Match.Norm("Dragon\202\188s Breath"), "dragons breath", "modifier apostrophe goes")
		t.eq(Match.Norm("Thorium-Plated"), "thorium plated", "hyphen becomes a space")
		t.eq(Match.Norm("Thorium\226\128\147Plated"), "thorium plated", "en dash becomes a space")
		t.eq(Match.Norm("Thorium\226\128\148Plated"), "thorium plated", "em dash becomes a space")
		t.eq(Match.Norm("  Silk   Bag \t"), "silk bag", "spaces collapse and trim")
		t.eq(Match.Norm("Enchant Bracer - Strength"), "enchant bracer strength", "a spaced dash is one space")
		t.eq(Match.Norm(nil), "", "nil")
		t.eq(Match.Norm(42), "", "a number")
		t.eq(Match.Norm({}), "", "a table")
	end,
	test_words = function(t)
		local Match = boot(t)
		t.eq(table.concat(Match.Words("Elixir  Mongoose"), "|"), "elixir|mongoose")
		t.eq(table.concat(Match.Words("Thorium-Plated"), "|"), "thorium|plated", "a dash splits")
		t.eq(#Match.Words("   "), 0, "blank")
		t.eq(#Match.Words(nil), 0, "not a string")
	end,
	test_has = function(t)
		local Match = boot(t)
		local name = Match.Norm("Elixir of the Mongoose")
		t.ok(Match.Has(name, Match.Words("mongoose elixir")), "any order")
		t.ok(Match.Has(name, Match.Words("mongoos")), "a word is a substring")
		t.ok(not Match.Has(name, Match.Words("elixir sword")), "every word is needed")
		t.ok(not Match.Has(name, {}), "no words is no match")
		t.ok(Match.Has(Match.Norm("Thorium-Plated Bracers"), Match.Words("thorium plated")), "dash in the name")
		t.ok(Match.Has(Match.Norm("Thorium Plated Bracers"), Match.Words("thorium-plated")), "dash in the query")
		t.ok(not Match.Has(Match.Norm("Thorium-Plated"), Match.Words("thoriumplated")), "no dash is not a space")
	end,
	test_has_whole = function(t)
		local Match = boot(t)
		t.ok(Match.HasWhole("linen bag", { "bag" }), "the last word")
		t.ok(Match.HasWhole("bag of linen", { "linen", "bag" }), "the first and last, any order")
		t.ok(not Match.HasWhole("bagh nakh", { "bag" }), "only the start of a word")
		t.ok(not Match.HasWhole("linen bag", { "lin", "bag" }), "every word must be whole")
		t.ok(not Match.HasWhole("linen bag", {}), "no words is no match")
	end,

	test_starts_with = function(t)
		local Match = boot(t)
		local name = Match.Norm("Elixir of the Mongoose")
		t.ok(Match.StartsWith(name, Match.Norm("Elixir of")), "a phrase at the start")
		t.ok(not Match.StartsWith(name, Match.Norm("mongoose")), "not at the start")
	end,
}
