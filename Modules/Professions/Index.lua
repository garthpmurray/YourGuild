local addonName, ns = ... -- luacheck: ignore 211
-- Search index over synced professions records: "who can craft this?". Names are resolved once per Rebuild.
ns.Prof = ns.Prof or {}
local Index = {}
ns.Prof.Index = Index
local L = ns.L
local MAX_RESULTS, MIN_QUERY = 200, 2
local MAX_PROFS, MAX_RECIPES = 20, 2000 -- per record: records come from any guildmate
---@type table, table
local roster, alts = {}, {}
local entries, byItem, byProf = {}, {}, {}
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
local function setIndex(e, i, p)
	entries, byItem, byProf = e, i, p
end
function Index.Rebuild(store, rosterApi, altsApi)
	local newEntries, newByItem, newByProf = {}, {}, {} -- swapped in at the end, so an error keeps the old index
	local byRecipe, known = {}, {}
	for owner, rec in pairs(store or {}) do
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
									kind = itemID ~= 0 and "item" or "recipe",
									id = itemID ~= 0 and itemID or recipeID,
									recipeID = recipeID,
									skillLine = line,
									rname = rname,
									rlower = lower(rname),
									owners = {},
								}
								byRecipe[recipeID] = e
								newEntries[#newEntries + 1] = e
								if itemID ~= 0 then
									newByItem[itemID] = newByItem[itemID] or {}
									table.insert(newByItem[itemID], e)
									local name = itemName(itemID)
									if name then
										setItemName(e, name)
									else
										request(itemID)
									end
								end
							end
							e.owners[#e.owners + 1] = { owner, rec.ts }
						end
					end
					local list = newByProf[line] or {}
					newByProf[line] = list
					local r = type(rank) == "table" and num(rank.r) and rank.r or nil
					list[#list + 1] = { guid = owner, rank = r, recipes = count }
					known[line] = known[line] or {}
					known[line][owner] = true
				end
			end
		end
	end
	for guid, m in rosterApi.All() do
		for _, line in ipairs(m.profs or {}) do
			if not (known[line] and known[line][guid]) then
				newByProf[line] = newByProf[line] or {}
				table.insert(newByProf[line], { guid = guid })
			end
		end
	end
	roster, alts = rosterApi, altsApi
	setIndex(newEntries, newByItem, newByProf)
end
function Index.ByProfession()
	return byProf
end
-- Online, then online as another character, then offline by most recent sighting (roster lastOnline is seconds ago).
local function crafterList(owners)
	local out = {}
	for _, o in ipairs(owners) do
		local guid = o[1]
		local m = roster.Get(guid)
		local c = { guid = guid, status = "offline", lastOnline = m and m.lastOnline, ts = o[2] }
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
			if not seen[o[1]] then
				seen[o[1]] = true
				owners[#owners + 1] = o
			end
		end
	end
	return crafterList(owners)
end
function Index.Search(query)
	local q = type(query) == "string" and query:match("^%s*(.-)%s*$") or ""
	local link = q:match("|Hitem:(%d+)")
	local hits = {}
	if link then
		link = tonumber(link)
		for _, e in ipairs(entries) do
			if e.kind == "item" and e.id == link then
				hits[#hits + 1] = e
			end
		end
	elseif #q >= MIN_QUERY then
		q = q:lower()
		for _, e in ipairs(entries) do
			if (e.ilower and e.ilower:find(q, 1, true)) or (e.rlower and e.rlower:find(q, 1, true)) then
				hits[#hits + 1] = e
			end
		end
	end
	for _, e in ipairs(hits) do
		e.name = nameOf(e)
	end
	table.sort(hits, function(a, b)
		if a.name ~= b.name then
			return a.name < b.name
		end
		return a.recipeID < b.recipeID
	end)
	local out = {}
	-- Capped at 200 results: more than that is a too-broad query, and each result costs a crafter sort.
	for i = 1, math.min(#hits, MAX_RESULTS) do
		local e = hits[i]
		local crafters = crafterList(e.owners)
		out[i] = {
			kind = e.kind,
			id = e.id,
			recipeID = e.recipeID,
			skillLine = e.skillLine,
			name = e.name,
			crafters = crafters,
			mayCraft = mayCraft(e, crafters),
		}
	end
	return out
end
