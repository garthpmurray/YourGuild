local addonName, ns = ... -- luacheck: ignore 211
-- Search index over synced professions records: "who can craft this?". Names are resolved once per Rebuild.
-- Rebuild runs when the store changes; a roster change redoes the browse rows alone, unless a record is gone (RefreshRoster).
ns.Prof = ns.Prof or {}
local Index = {}
ns.Prof.Index = Index
local L = ns.L
local MIN_QUERY = 2
local NAMES_PER_FRAME = 50
local Rules = ns.Domains.prof -- the caps and number check the core gates received records with
local MAX_PROFS, MAX_RECIPES, num = Rules.MAX_PROFS, Rules.MAX_RECIPES, Rules.num
---@type table, table
local roster, alts = {}, {}
local entries, byItem, byRecipe, byProf, stats = {}, {}, {}, {}, {}
local usedIn, usedFrom -- { [material's item id] = { recipe ids } }, from the catalog: filled by materials()
local sorted = false -- entries are in list order: those someone can make first, then hardest first
local records, recordProf = {}, {} -- the store as of the last Rebuild, and its browse rows by profession
local requested, listeners, firePending = {}, {}, false
local namesWanted = false -- LoadNames was called: a rebuild asks for the names it finds missing
local STATUS_RANK = { online = 1, alt = 2, offline = 3 }
local function usable(v)
	return v ~= nil and not issecretvalue(v)
end
local Match = ns.Prof.Match
local function norm(s)
	return s and Match.Norm(s) or nil
end
local function itemName(id)
	local name = C_Item.GetItemNameByID(id)
	return usable(name) and name ~= "" and name or nil
end
local function setItemName(e, name)
	e.iname, e.ilower = name, norm(name)
	sorted = false
end
-- Asks the client for an uncached item once per item id; ITEM_DATA_LOAD_RESULT fills the name in.
local function request(id)
	if not requested[id] then
		requested[id] = true
		C_Item.RequestLoadItemDataByID(id)
	end
end
local function fireNamesLoaded()
	for _, fn in ipairs(listeners) do
		local ok, err = pcall(fn)
		if not ok and geterrorhandler then
			geterrorhandler()(err)
		end
	end
end
local frame = CreateFrame("Frame")
frame:RegisterEvent("ITEM_DATA_LOAD_RESULT")
frame:SetScript("OnEvent", function(_, _, id, success)
	if not usable(id) or not (byItem[id] or requested[id]) then
		return
	end
	requested[id] = nil -- a failed load may be asked for again
	local name = success and itemName(id)
	if not name then
		return
	end
	for _, e in ipairs(byItem[id] or {}) do
		setItemName(e, name)
	end
	-- One batch of item results notifies listeners once.
	if not firePending then
		firePending = true
		C_Timer.After(0, function()
			firePending = false
			fireNamesLoaded()
		end)
	end
end)
function Index.OnNamesLoaded(fn)
	listeners[#listeners + 1] = fn
end
-- An item's name, or nil while the client fetches it: OnNamesLoaded tells when it is there.
function Index.ItemName(id)
	local name = itemName(id)
	if not name then
		request(id)
	end
	return name
end
local function nameOf(e)
	return e.iname or e.rname or L.RECIPE_FMT:format(e.recipeID)
end
local function validRecord(rec)
	return type(rec) == "table"
		and type(rec.data) == "table"
		and type(rec.data.p) == "table"
		and type(rec.data.k) == "table"
end
-- Browse rows: each profession's record rows, then roster members with no record for it.
local function browseRows(rows, rosterApi)
	local out, known = {}, {}
	for line, list in pairs(rows) do
		out[line], known[line] = {}, {}
		for i, row in ipairs(list) do
			out[line][i] = row
			known[line][row.guid] = true
		end
	end
	for guid, m in rosterApi.All() do
		for _, line in ipairs(m.profs or {}) do
			if not (known[line] and known[line][guid]) then
				out[line] = out[line] or {}
				table.insert(out[line], { guid = guid })
			end
		end
	end
	return out
end
-- Every recipe in the game is listed, known to someone or not; records add their owners, and recipes we don't ship.
function Index.Rebuild(store, rosterApi, altsApi)
	local newEntries, newByItem = {}, {} -- swapped in at the end, so an error keeps the old index
	local newByRecipe, rows = {}, {}
	store = store or {}
	local function add(recipeID, line)
		local raw = C_Spell.GetSpellName(recipeID)
		local rname = usable(raw) and raw ~= "" and raw or nil
		local e = {
			kind = "recipe",
			id = recipeID,
			recipeID = recipeID,
			skillLine = line,
			rname = rname,
			rlower = norm(rname),
			level = 0,
			owners = {},
		}
		newByRecipe[recipeID] = e
		newEntries[#newEntries + 1] = e
		return e
	end
	local function setItem(e, itemID)
		e.kind, e.id = "item", itemID
		newByItem[itemID] = newByItem[itemID] or {}
		table.insert(newByItem[itemID], e)
		local name = itemName(itemID)
		if name then
			setItemName(e, name)
		end
	end
	for line, list in pairs(ns.Prof.Catalog or {}) do
		for i = 1, #list, 5 do
			local e = add(list[i], line)
			e.group, e.level, e.reagents = list[i + 2], list[i + 3], list[i + 4]
			if list[i + 1] ~= 0 then
				setItem(e, list[i + 1]) -- not asked for here: LoadNames does that when the page opens
			end
		end
	end
	for owner, rec in pairs(store) do
		if type(owner) == "string" and validRecord(rec) then
			local profs = 0
			-- p lists every profession, k only those whose window has been opened: browse rows come from p.
			for line, rank in pairs(rec.data.p) do
				if profs < MAX_PROFS and num(line) then
					profs = profs + 1
					local recipes, count = rec.data.k[line], 0
					for recipeID, itemID in pairs(type(recipes) == "table" and recipes or {}) do
						if count >= MAX_RECIPES then
							break
						end
						local e = newByRecipe[recipeID]
						-- Earlier versions could also store a recipe under a second profession: only its own counts.
						if num(recipeID) and num(itemID) and (not e or e.skillLine == line) then
							count = count + 1
							e = e or add(recipeID, line)
							-- Records can disagree (0 = the owner's schematic read failed): the first non-zero item wins.
							if itemID ~= 0 and e.kind ~= "item" then
								setItem(e, itemID)
							end
							if e.kind == "item" and not e.iname then
								request(e.id)
							end
							e.owners[#e.owners + 1] = owner -- ts is read from the store when rendering
						end
					end
					rows[line] = rows[line] or {}
					local r = type(rank) == "table" and num(rank.r) and rank.r or nil
					table.insert(rows[line], { guid = owner, rank = r, recipes = count })
				end
			end
		end
	end
	local newByProf = browseRows(rows, rosterApi)
	roster, alts, records, recordProf = rosterApi, altsApi, store, rows
	entries, byItem, byRecipe, byProf, sorted = newEntries, newByItem, newByRecipe, newByProf, false
	stats = {}
	for _, e in ipairs(entries) do
		local s = stats[e.skillLine] or { known = 0, total = 0 }
		stats[e.skillLine] = s
		s.total = s.total + 1
		s.known = s.known + (#e.owners > 0 and 1 or 0)
	end
	if namesWanted then
		Index.LoadNames()
	end
end
-- After a roster change: redo the roster-only browse rows; recipes and names are left alone. The first complete roster
-- also drops the records of members who left while we were offline, whose recipes must stop counting as known.
function Index.RefreshRoster(rosterApi)
	for _, list in pairs(recordProf) do
		for _, row in ipairs(list) do
			if not records[row.guid] then
				return Index.Rebuild(records, rosterApi, alts)
			end
		end
	end
	roster = rosterApi
	byProf = browseRows(recordProf, rosterApi)
end
function Index.ByProfession()
	return byProf
end
-- { [skillLine] = { known, total } }: recipes someone in the guild can make, of all there are.
function Index.Stats()
	return stats
end
-- The catalog never changes, so this is worked out once.
local function materials()
	if not usedIn or usedFrom ~= ns.Prof.Catalog then
		usedIn, usedFrom = {}, ns.Prof.Catalog
		for _, list in pairs(usedFrom or {}) do
			for i = 1, #list, 5 do
				for idText in list[i + 4]:gmatch("(%d+),%d+") do
					local id = tonumber(idText)
					---@cast id -nil
					usedIn[id] = usedIn[id] or {}
					table.insert(usedIn[id], list[i])
				end
			end
		end
	end
	return usedIn
end
-- Asks for the items and materials whose names aren't loaded yet, so search finds them by name; a few each frame.
function Index.LoadNames()
	namesWanted = true
	local ids = {}
	for id, list in pairs(byItem) do
		if not list[1].iname and not requested[id] then
			ids[#ids + 1] = id
		end
	end
	for id in pairs(#entries > 0 and materials() or {}) do
		if not byItem[id] and not requested[id] and not itemName(id) then
			ids[#ids + 1] = id
		end
	end
	local function nextBatch()
		for _ = 1, math.min(#ids, NAMES_PER_FRAME) do
			request(table.remove(ids))
		end
		if #ids > 0 then
			C_Timer.After(0, nextBatch)
		end
	end
	nextBatch()
end
-- First whoever can make it now: on with any character and, given a recipe, not waiting for its cooldown. Of those the
-- guild crafters lead. Then online, online as another character, and offline by most recent sighting (roster lastOnline is
-- seconds ago). list is the recipes they can make it with: an item can have one in each of two professions.
local function crafterList(owners, list, recipeID)
	local out, now = {}, recipeID and GetServerTime()
	for _, guid in ipairs(owners) do
		local rec = records[guid]
		if type(rec) == "table" then -- skips an owner purged since the rebuild
			local m = roster.Get(guid)
			local c = { guid = guid, status = "offline", lastOnline = m and m.lastOnline, ts = rec.ts }
			if m and m.online then
				c.status = "online"
			else
				local via = alts.OnlineAs(guid)
				if via then
					c.status, c.via = "alt", via
				end
			end
			c.ready = recipeID and ns.Prof.Cooldowns.Ready(guid, recipeID) or nil
			c.free = c.status ~= "offline" and not (c.ready and c.ready > now)
			c.chosen = false
			for _, e in ipairs(c.free and list or {}) do
				c.chosen = c.chosen or ns.Crafters.Is(guid, e.skillLine) == true
			end
			out[#out + 1] = c
		end
	end
	table.sort(out, function(a, b)
		if a.free ~= b.free then
			return a.free
		elseif a.chosen ~= b.chosen then
			return a.chosen
		elseif a.status ~= b.status then
			return STATUS_RANK[a.status] < STATUS_RANK[b.status]
		end
		local x, y = a.lastOnline or math.huge, b.lastOnline or math.huge
		if x ~= y then
			return x < y
		end
		return a.guid < b.guid
	end)
	return out
end
-- Roster members with the recipe's profession who are none of its crafters' characters. Walks the whole roster.
function Index.MayCraft(e, crafters)
	local skip = {}
	for _, c in ipairs(crafters) do
		for _, g in ipairs(alts.PlayerOf(c.guid)) do -- shared read-only list
			skip[g] = true
		end
		skip[c.guid] = true
	end
	local out = {}
	for guid, m in roster.All() do
		if not skip[guid] then
			for _, line in ipairs(m.profs or {}) do
				if line == e.skillLine then
					out[#out + 1] = guid
					break
				end
			end
		end
	end
	table.sort(out)
	return out
end
-- Cheap per-item lookup for tooltips (no search, no name sort): sorted crafters of an item (none when nobody can
-- make it) and the recipe, one somebody can make if there is one; nil when no recipe makes the item.
function Index.CraftersFor(itemID)
	local list = byItem[itemID]
	if not list then
		return nil
	end
	local owners, seen, entry = {}, {}, nil
	for _, e in ipairs(list) do -- several recipes can make one item
		entry = entry or (#e.owners > 0 and e) or nil
		for _, o in ipairs(e.owners) do
			if not seen[o] then
				seen[o] = true
				owners[#owners + 1] = o
			end
		end
	end
	return crafterList(owners, list), entry or list[1]
end
-- The same by recipe spell, for those that make no item, such as enchants.
function Index.CraftersOf(recipeID)
	local e = byRecipe[recipeID]
	if e then
		return crafterList(e.owners, { e }), e
	end
end
-- What was typed: an item link's id, whether it is too short to search for, its words, and all of it normalised.
local function parse(query)
	local q = type(query) == "string" and query:match("^%s*(.-)%s*$") or ""
	local link = tonumber(q:match("|Hitem:(%d+)"))
	return link, not link and #q < MIN_QUERY, Match.Words(q), Match.Norm(q)
end
local function sortEntries()
	if sorted then
		return
	end
	for _, e in ipairs(entries) do
		e.name = nameOf(e)
	end
	table.sort(entries, function(a, b)
		local x, y = #a.owners > 0, #b.owners > 0
		if x ~= y then
			return x
		end
		if a.level ~= b.level then
			return a.level > b.level
		end
		if a.name ~= b.name then
			return a.name < b.name
		end
		return a.recipeID < b.recipeID
	end)
	sorted = true
end
-- Entries matching query (and skillLine when given), those someone can make first, then hardest first as in the game's
-- own window, then by name; a short query matches all. A search puts names
-- with the typed words as whole words first, then those someone can make, those starting with it, and goes by name.
-- They are shared (callers must not change them); crafters are worked out on request by Crafters.
function Index.List(query, skillLine)
	local link, short, words, nq = parse(query)
	local hits = {}
	sortEntries()
	for _, e in ipairs(entries) do
		if skillLine == nil or e.skillLine == skillLine then
			local hit = short
			if link then
				hit = e.kind == "item" and e.id == link
			elseif not short then
				hit = (e.ilower and Match.Has(e.ilower, words)) or (e.rlower and Match.Has(e.rlower, words))
			end
			if hit then
				hits[#hits + 1] = e
			end
		end
	end
	if not short then
		local names, whole = {}, {} -- worked out once: a sort compares each many times
		for _, e in ipairs(hits) do
			names[e] = Match.Norm(e.name)
			whole[e] = Match.HasWhole(names[e], words)
		end
		table.sort(hits, function(a, b)
			local x, y = whole[a], whole[b]
			if x ~= y then
				return x
			end
			x, y = #a.owners > 0, #b.owners > 0
			if x ~= y then
				return x
			end
			local m, n = names[a], names[b]
			x, y = Match.StartsWith(m, nq), Match.StartsWith(n, nq)
			if x ~= y then
				return x
			end
			if m ~= n then
				return m < n
			end
			return a.recipeID < b.recipeID
		end)
	end
	return hits
end
-- The materials matching query, those with the typed words as whole words first, then those starting with it, then by
-- name: { id, name, recipes }. recipes are shared entries, those someone can make first, then by name.
function Index.Uses(query)
	local link, short, words, nq = parse(query)
	local out, rank = {}, {}
	if short then
		return out
	end
	sortEntries() -- which also names them
	local function add(id, name)
		local m, n = { id = id, name = name, recipes = {} }, Match.Norm(name)
		rank[m] = (Match.HasWhole(n, words) and 0 or 2) + (Match.StartsWith(n, nq) and 0 or 1)
		for _, recipeID in ipairs(materials()[id]) do
			m.recipes[#m.recipes + 1] = byRecipe[recipeID]
		end
		table.sort(m.recipes, function(a, b)
			local x, y = #a.owners > 0, #b.owners > 0
			if x ~= y then
				return x
			end
			if a.name ~= b.name then
				return a.name < b.name
			end
			return a.recipeID < b.recipeID
		end)
		out[#out + 1] = m
	end
	if link then
		if materials()[link] then
			add(link, Index.ItemName(link) or "...")
		end
		return out
	end
	for id in pairs(materials()) do
		local name = itemName(id)
		if name and Match.Has(Match.Norm(name), words) then
			add(id, name)
		end
	end
	table.sort(out, function(a, b)
		if rank[a] ~= rank[b] then
			return rank[a] < rank[b]
		elseif a.name ~= b.name then
			return a.name < b.name
		end
		return a.id < b.id
	end)
	return out
end
function Index.Crafters(e)
	return crafterList(e.owners, { e }, e.recipeID)
end
