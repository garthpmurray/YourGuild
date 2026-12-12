local addonName, ns = ... -- luacheck: ignore 211
-- Search index over synced professions records: "who can craft this?". Names are resolved once per Rebuild.
-- Rebuild runs when the store changes; a roster change only redoes the browse rows (RefreshRoster).
ns.Prof = ns.Prof or {}
local Index = {}
ns.Prof.Index = Index
local L = ns.L
local MIN_QUERY = 2
Index.MAX_RESULTS = 50 -- results Search returns and the page shows
local MAX_PROFS, MAX_RECIPES = 20, 2000 -- per record: records come from any guildmate
---@type table, table
local roster, alts = {}, {}
local entries, byItem, byProf = {}, {}, {}
local records, recordProf = {}, {} -- the store as of the last Rebuild, and its browse rows by profession
local requested, listeners, firePending = {}, {}, false
local STATUS_RANK = { online = 1, alt = 2, offline = 3 }
local function usable(v)
	return v ~= nil and not issecretvalue(v)
end
local function lower(s)
	return s and s:lower() or nil
end
local function itemName(id)
	local name = C_Item.GetItemNameByID(id)
	return usable(name) and name ~= "" and name or nil
end
local function setItemName(e, name)
	e.iname, e.ilower = name, lower(name)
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
	local list = success and usable(id) and byItem[id] or nil
	local name = list and itemName(id)
	if not list or not name then
		return
	end
	requested[id] = nil
	for _, e in ipairs(list) do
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
local function nameOf(e)
	return e.iname or e.rname or L.RECIPE_FMT:format(e.recipeID)
end
local function num(v)
	-- NaN fails >= 0; ids are whole numbers in the 31-bit range
	return type(v) == "number" and not issecretvalue(v) and v >= 0 and v < 2 ^ 31 and v % 1 == 0
end
local function validRecord(rec)
	return type(rec) == "table"
		and type(rec.data) == "table"
		and type(rec.data.p) == "table"
		and type(rec.data.k) == "table"
end
-- Sync's gate for a received record: exactly Scan's shape, within the caps Rebuild reads, every number a whole id.
function Index.Valid(data)
	if type(data.p) ~= "table" or type(data.k) ~= "table" then
		return false
	end
	for key in pairs(data) do
		if key ~= "p" and key ~= "k" then
			return false
		end
	end
	local profs = 0
	for line, rank in pairs(data.p) do
		profs = profs + 1
		if profs > MAX_PROFS or not num(line) or type(rank) ~= "table" or not num(rank.r) or not num(rank.m) then
			return false
		end
	end
	for line, recipes in pairs(data.k) do
		if data.p[line] == nil or type(recipes) ~= "table" then
			return false
		end
		local n = 0
		for recipeID, itemID in pairs(recipes) do
			n = n + 1
			if n > MAX_RECIPES or not num(recipeID) or not num(itemID) then
				return false
			end
		end
	end
	return true
end
-- Browse rows: each profession's record rows whose owner is still stored, then roster members with no record for it.
local function browseRows(store, rows, rosterApi)
	local out, known = {}, {}
	for line, list in pairs(rows) do
		known[line] = {}
		for _, row in ipairs(list) do
			if store[row.guid] then
				out[line] = out[line] or {}
				table.insert(out[line], row)
				known[line][row.guid] = true
			end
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
function Index.Rebuild(store, rosterApi, altsApi)
	local newEntries, newByItem = {}, {} -- swapped in at the end, so an error keeps the old index
	local byRecipe, rows = {}, {}
	store = store or {}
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
						if num(recipeID) and num(itemID) then
							count = count + 1
							local e = byRecipe[recipeID]
							if not e then
								local raw = C_Spell.GetSpellName(recipeID)
								local rname = usable(raw) and raw ~= "" and raw or nil
								e = {
									kind = "recipe",
									id = recipeID,
									recipeID = recipeID,
									skillLine = line,
									rname = rname,
									rlower = lower(rname),
									owners = {},
								}
								byRecipe[recipeID] = e
								newEntries[#newEntries + 1] = e
							end
							-- Records can disagree (0 = the owner's schematic read failed): the first non-zero item wins.
							if itemID ~= 0 and e.kind ~= "item" then
								e.kind, e.id = "item", itemID
								newByItem[itemID] = newByItem[itemID] or {}
								table.insert(newByItem[itemID], e)
								local name = itemName(itemID)
								if name then
									setItemName(e, name)
								else
									request(itemID)
								end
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
	local newByProf = browseRows(store, rows, rosterApi)
	roster, alts, records, recordProf = rosterApi, altsApi, store, rows
	entries, byItem, byProf = newEntries, newByItem, newByProf
end
-- After a roster change: redo the roster-only browse rows; recipes and names are left alone.
function Index.RefreshRoster(rosterApi)
	roster = rosterApi
	byProf = browseRows(records, recordProf, rosterApi)
end
function Index.ByProfession()
	return byProf
end
-- Online, then online as another character, then offline by most recent sighting (roster lastOnline is seconds ago).
local function crafterList(owners)
	local out = {}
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
			out[#out + 1] = c
		end
	end
	table.sort(out, function(a, b)
		if a.status ~= b.status then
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
local function mayCraft(e, crafters)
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
-- Cheap per-item lookup for tooltips (no search, no name sort): sorted crafters of an item, or nil when unknown.
function Index.CraftersFor(itemID)
	local list = byItem[itemID]
	if not list then
		return nil
	end
	local owners, seen = {}, {}
	for _, e in ipairs(list) do -- several recipes can make one item
		for _, o in ipairs(e.owners) do
			if not seen[o] then
				seen[o] = true
				owners[#owners + 1] = o
			end
		end
	end
	return crafterList(owners)
end
-- Entries matching query (and skillLine when given), sorted by name. A short query matches all when wide is set.
local function find(query, skillLine, wide)
	local q = type(query) == "string" and query:match("^%s*(.-)%s*$") or ""
	local link = q:match("|Hitem:(%d+)")
	local hits = {}
	link = tonumber(link)
	local short = not link and #q < MIN_QUERY
	q = q:lower()
	for _, e in ipairs(entries) do
		if skillLine == nil or e.skillLine == skillLine then
			local hit
			if link then
				hit = e.kind == "item" and e.id == link
			elseif short then
				hit = wide
			else
				hit = (e.ilower and e.ilower:find(q, 1, true)) or (e.rlower and e.rlower:find(q, 1, true))
			end
			if hit then
				e.name = nameOf(e)
				hits[#hits + 1] = e
			end
		end
	end
	table.sort(hits, function(a, b)
		if a.name ~= b.name then
			return a.name < b.name
		end
		return a.recipeID < b.recipeID
	end)
	return hits
end
-- Shared entries (callers must not change them); crafters are worked out on request by Crafters.
function Index.List(query, skillLine)
	return find(query, skillLine, true)
end
function Index.Crafters(e)
	local crafters = crafterList(e.owners)
	return crafters, mayCraft(e, crafters)
end
function Index.Search(query)
	local hits = find(query)
	local out = {}
	-- Capped: more is a too-broad query, and each result costs a crafter sort. #hits lets the page say so.
	for i = 1, math.min(#hits, Index.MAX_RESULTS) do
		local e = hits[i]
		local crafters, may = Index.Crafters(e)
		out[i] = {
			kind = e.kind,
			id = e.id,
			recipeID = e.recipeID,
			skillLine = e.skillLine,
			name = e.name,
			crafters = crafters,
			mayCraft = may,
		}
	end
	return out, #hits
end
