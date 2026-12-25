local addonName, ns = ... -- luacheck: ignore 211
-- Name matching shared by recipe search and any other search by name: every typed word must appear in the name, in any
-- order, ignoring case, apostrophes and dashes. Pure string work; it knows nothing about recipes.
ns.Prof = ns.Prof or {}
local Match = {}
ns.Prof.Match = Match
-- Lowercase; apostrophes (' U+2019 U+02BC) vanish, dashes (- U+2013 U+2014) become spaces; spaces collapse and trim.
-- Anything that isn't a plain string (nil, a secret value) gives "".
function Match.Norm(s)
	if type(s) ~= "string" then
		return ""
	end
	return (
		s:lower()
			:gsub("'", "")
			:gsub("\226\128\153", "")
			:gsub("\202\188", "")
			:gsub("%-", " ")
			:gsub("\226\128\147", " ")
			:gsub("\226\128\148", " ")
			:gsub("%s+", " ")
			:match("^ ?(.-) ?$")
	)
end
-- The query's normalised words; empty when nothing is left.
function Match.Words(query)
	local words = {}
	for w in Match.Norm(query):gmatch("%S+") do
		words[#words + 1] = w
	end
	return words
end
-- True when every word is a plain substring of normName (a Norm result). False for no words.
function Match.Has(normName, words)
	if #words == 0 then
		return false
	end
	for _, w in ipairs(words) do
		if not normName:find(w, 1, true) then
			return false
		end
	end
	return true
end
-- True when every word is a whole word of normName: "bag" is one in "linen bag", not in "bagh nakh".
function Match.HasWhole(normName, words)
	local padded = {}
	for i, w in ipairs(words) do
		padded[i] = " " .. w .. " "
	end
	return Match.Has(" " .. normName .. " ", padded)
end

-- normQuery is Norm(query): true when normName begins with it.
function Match.StartsWith(normName, normQuery)
	return normName:find(normQuery, 1, true) == 1
end
