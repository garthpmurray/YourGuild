local _, ns = ...

-- Guild crafters: the members officers chose for a profession, who come first when the guild hands out materials. Synced
-- as the core domain "crafters": { c = { [skillLine] = { [guid] = { on = bool, at = server time } } } }.
-- Each officer's record holds every choice they know of, not only their own: a record goes when its owner leaves the
-- guild, and the choices in it should not. Undoing one is a choice too (on = false), so an older copy can't bring it back.
-- Who made a choice goes apart, as "crby": { b = { [skillLine] = { [guid] = at } } }, the choices an officer made themselves.
-- A guild crafter's school, such as Tribal Leatherworking, goes apart too, as "crsch":
-- { s = { [skillLine] = { [guid] = { id = spell ID, 0 for none, at = server time } } } }, the newest winning.
-- The school each character learned, which only their own addon can see, goes in their own record, as "sch":
-- { s = { [skillLine] = spell ID } }.
-- Versions before it refuse anything extra in "crafters", and ignore a domain they don't know.
local Crafters = {}
ns.Crafters = Crafters
local L = ns.L
local num = ns.Domains.prof.num

local NAME, BY, SCHOOL, LEARNED = "crafters", "crby", "crsch", "sch"
local OFFICER_FLAG = 22 -- "officer" among a rank's permissions: the checkbox's id in Blizzard_GuildControlUI.xml
local MAX_CHOICES, MAX_GUID = 200, 40 -- per record
local FUTURE = 600 -- a choice made further ahead of our clock than this is ignored, or it could never be undone

-- The professions with schools, each school by the spell a character knows once they learn it.
local SCHOOLS = {
	[165] = { 10660, 10658, 10656 }, -- Leatherworking: Tribal, Elemental, Dragonscale
	[164] = { 9788, 9787, 17041, 17040, 17039 }, -- Blacksmithing: Armorsmith, Weaponsmith, the Master smiths
	[202] = { 20219, 20222 }, -- Engineering: Gnomish, Goblin
}

local choices, schools -- the newest choice and school for each profession and member; nil after anything that can change them
local listeners = {}

-- The guild master, or a rank with the officer permission. Who may choose and whose choices count are the same question.
function Crafters.IsOfficer(guid)
	local m = ns.Roster.Get(guid)
	local index = m and m.rankIndex
	if not index then
		return false
	elseif index == 0 then
		return true
	end
	local flags = C_GuildInfo.GuildControlGetRankFlags(index + 1) -- ranks count from 1 here
	local flag = flags and flags[OFFICER_FLAG]
	return not issecretvalue(flag) and flag == true
end

-- True when c is a table with no keys but these two.
local function only(c, a, b)
	if type(c) ~= "table" then
		return false
	end
	for key in pairs(c) do
		if key ~= a and key ~= b then
			return false
		end
	end
	return true
end

-- A record that is { [key] = { [skillLine] = { [guid] = value } } } and nothing else, with valid(value) for each.
local function validRecord(data, key, valid)
	if type(data) ~= "table" or type(data[key]) ~= "table" or next(data, next(data)) ~= nil then
		return false
	end
	local n = 0
	for line, guids in pairs(data[key]) do
		if not num(line) or type(guids) ~= "table" or next(guids) == nil then
			return false
		end
		for guid, v in pairs(guids) do
			n = n + 1
			if n > MAX_CHOICES or type(guid) ~= "string" or #guid > MAX_GUID or not valid(v) then
				return false
			end
		end
	end
	return true
end

local function validate(data)
	return validRecord(data, "c", function(c)
		return only(c, "on", "at") and type(c.on) == "boolean" and num(c.at)
	end)
end

local function validSchools(data)
	return validRecord(data, "s", function(c)
		return only(c, "id", "at") and num(c.id) and num(c.at)
	end)
end

local function validLearned(data)
	if type(data) ~= "table" or type(data.s) ~= "table" or next(data, next(data)) ~= nil then
		return false
	end
	for line, id in pairs(data.s) do
		local ok = false
		for _, known in ipairs(SCHOOLS[line] or {}) do
			ok = ok or known == id
		end
		if not ok then
			return false
		end
	end
	return true
end

-- Our record of the schools we learned. Kept once there was one, empty, so dropping a profession reaches the guild.
local function collectLearned()
	local s, any = {}, false
	for line, ids in pairs(SCHOOLS) do
		for _, id in ipairs(ids) do -- a Master smith knows Weaponsmith too: the last one known is the narrowest
			local known = C_SpellBook.IsSpellKnown(id)
			if issecretvalue(known) then
				return nil -- can't tell now: keep what we shared rather than drop the school
			elseif known then
				s[line], any = id, true
			end
		end
	end
	local own = (ns.DB.Store(LEARNED) or {})[UnitGUID("player")]
	return (any or own) and { s = s } or nil
end

-- The newest choice for each profession and member in the officers' records of a domain; beats(c, best) breaks a tie.
local function newest(domain, valid, key, beats)
	local out, latest = {}, GetServerTime() + FUTURE
	for owner, rec in pairs(ns.DB.Store(domain) or {}) do
		if Crafters.IsOfficer(owner) and type(rec) == "table" and valid(rec.data) then
			for line, guids in pairs(rec.data[key]) do
				out[line] = out[line] or {}
				for guid, c in pairs(guids) do
					local best = out[line][guid]
					if c.at <= latest and (not best or c.at > best.at or (c.at == best.at and beats(c, best))) then
						out[line][guid] = c
					end
				end
			end
		end
	end
	return out
end

local function current()
	choices = choices or newest(NAME, validate, "c", function(c)
		return not c.on
	end)
	return choices
end

local function currentSchools()
	schools = schools or newest(SCHOOL, validSchools, "s", function(c, best)
		return c.id < best.id
	end)
	return schools
end

-- An officer's record: every choice about someone still in the guild, the newest ones if there are too many.
local function trimmed(all)
	if not Crafters.IsOfficer(UnitGUID("player")) then
		return nil
	end
	local list, complete = {}, ns.Roster.IsComplete()
	for line, guids in pairs(all) do
		for guid, c in pairs(guids) do
			if not complete or ns.Roster.Get(guid) then
				list[#list + 1] = { line = line, guid = guid, choice = c }
			end
		end
	end
	if #list == 0 then
		return nil
	end
	table.sort(list, function(a, b)
		if a.choice.at ~= b.choice.at then
			return a.choice.at > b.choice.at
		elseif a.guid ~= b.guid then
			return a.guid < b.guid
		end
		return a.line < b.line
	end)
	local out = {}
	for i = 1, math.min(#list, MAX_CHOICES) do
		local e = list[i]
		out[e.line] = out[e.line] or {}
		out[e.line][e.guid] = e.choice
	end
	return out
end

local function collect()
	local out = trimmed(current())
	return out and { c = out }
end

local function collectSchools()
	local out = trimmed(currentSchools())
	return out and { s = out }
end

local function profName(line)
	local name = C_TradeSkillUI.GetTradeSkillDisplayName(line)
	return name and not issecretvalue(name) and name ~= "" and name or L.PROFESSION_FMT:format(line)
end

-- With guid, each profession says the school that member was given, as "Leatherworking (Tribal)".
local function joined(lines, guid)
	local names = {}
	for i, line in ipairs(lines) do
		local school = guid and Crafters.School(guid, line)
		names[i] = school and ("%s (%s)"):format(profName(line), L.SCHOOLS[school]) or profName(line)
	end
	table.sort(names)
	return table.concat(names, ", ")
end

-- A member's level in a profession, which only the addon shares: the game's guild list says 1 for everyone.
function Crafters.Level(guid, skillLine)
	local rec = (ns.DB.Store("prof") or {})[guid]
	local rank = rec and rec.data and rec.data.p and rec.data.p[skillLine]
	return rank and rank.r or nil
end

function Crafters.Is(guid, skillLine)
	local c = (current()[skillLine] or {})[guid]
	return c ~= nil and c.on and ns.Roster.Get(guid) ~= nil
end

-- The schools a profession has, as spell IDs; nil for a profession without.
function Crafters.Schools(skillLine)
	return SCHOOLS[skillLine]
end

-- The school a guild crafter was given, as a spell ID; nil for none, or someone who is no guild crafter for it.
function Crafters.School(guid, skillLine)
	local c = (currentSchools()[skillLine] or {})[guid]
	if c and Crafters.Is(guid, skillLine) then
		for _, id in ipairs(SCHOOLS[skillLine] or {}) do
			if id == c.id then
				return id
			end
		end
	end
	return nil
end

-- The professions someone is a guild crafter for, as text; empty for none.
function Crafters.Names(guid)
	local lines = {}
	for line in pairs(current()) do
		if Crafters.Is(guid, line) then
			lines[#lines + 1] = line
		end
	end
	return joined(lines, guid)
end

-- The choices this character made: { [skillLine] = { [guid] = at } }.
local function madeBy(me)
	local db = ns.Core:ModuleDB(NAME)
	db.mine = db.mine or {}
	db.mine[me] = db.mine[me] or {}
	return db.mine[me]
end

local function validBy(data)
	return validRecord(data, "b", num)
end

-- Our "crby" record: the choices we made that are still the newest. Older ones are forgotten.
local function collectBy()
	local me = UnitGUID("player")
	if not Crafters.IsOfficer(me) then
		return nil
	end
	local mine, own = madeBy(me), (ns.DB.Store(BY) or {})[me]
	if type(own) == "table" and validBy(own.data) then -- it can hold choices made on another computer
		for line, guids in pairs(own.data.b) do
			mine[line] = mine[line] or {}
			for guid, at in pairs(guids) do
				mine[line][guid] = math.max(mine[line][guid] or 0, at)
			end
		end
	end
	local out, n = {}, 0
	for line, guids in pairs(mine) do
		for guid, at in pairs(guids) do
			local c = (current()[line] or {})[guid]
			if c and c.at == at and n < MAX_CHOICES then
				n = n + 1
				out[line] = out[line] or {}
				out[line][guid] = at
			else
				guids[guid] = nil
			end
		end
	end
	return n > 0 and { b = out } or nil
end

-- Every choice we know of, oldest first: { guid, line, prof, on, at, by }, by = the officer who made it, if they said.
function Crafters.History()
	local made = {}
	for owner, rec in pairs(ns.DB.Store(BY) or {}) do
		if Crafters.IsOfficer(owner) and type(rec) == "table" and validBy(rec.data) then
			for line, guids in pairs(rec.data.b) do
				for guid, at in pairs(guids) do
					made[line .. guid .. at] = owner
				end
			end
		end
	end
	local out = {}
	for line, guids in pairs(current()) do
		for guid, c in pairs(guids) do
			out[#out + 1] = {
				guid = guid,
				line = line,
				prof = profName(line),
				on = c.on,
				at = c.at,
				by = made[line .. guid .. c.at],
			}
		end
	end
	table.sort(out, function(a, b)
		if a.at ~= b.at then
			return a.at < b.at
		end
		return a.guid < b.guid
	end)
	return out
end

-- Saves which of the choices about the character we are on it knows of: { [skillLine] = at }.
local function markTold(me, line, at)
	local told = ns.Core:ModuleDB(NAME).told
	local mine = told[me] or {}
	mine[line], told[me] = at, mine
end

-- Tells us, once for each choice, that an officer chose the character we are on.
local function notice()
	local me, new = UnitGUID("player"), {}
	local told = ns.Core:ModuleDB(NAME).told[me] or {}
	for line, guids in pairs(current()) do
		local c = guids[me]
		if c and c.on and c.at > (told[line] or 0) and ns.Roster.Get(me) then
			markTold(me, line, c.at)
			new[#new + 1] = line
		end
	end
	if #new > 0 then
		ns.UI.Toast(L.CHOSEN_FMT:format(joined(new)))
	end
end

-- Reads the records anew; an officer also takes over what is new in them.
local function update()
	choices, schools = nil, nil
	ns.SyncWiring.Refresh(NAME)
	ns.SyncWiring.Refresh(BY)
	ns.SyncWiring.Refresh(SCHOOL)
	notice()
end

local function fire()
	for _, fn in ipairs(listeners) do
		fn()
	end
end

-- fn() after a choice. Not after a roster change, which the pages listen for themselves.
function Crafters.OnChange(fn)
	listeners[#listeners + 1] = fn
end

function Crafters.Set(guid, skillLine, on)
	local me = UnitGUID("player")
	if not Crafters.IsOfficer(me) then
		return
	end
	local all, at = current(), GetServerTime()
	all[skillLine] = all[skillLine] or {}
	local old = all[skillLine][guid]
	at = old and math.max(at, old.at + 1) or at
	all[skillLine][guid] = { on = on, at = at }
	local made = madeBy(me)
	made[skillLine] = made[skillLine] or {}
	made[skillLine][guid] = at
	if guid == me then
		markTold(me, skillLine, at)
	end
	ns.SyncWiring.Refresh(NAME) -- collects what we just changed
	update()
	fire()
end

-- The school a member learned, as a spell ID, from what their addon shares; nil for none or not known.
function Crafters.Learned(guid, skillLine)
	local rec = (ns.DB.Store(LEARNED) or {})[guid]
	return rec and validLearned(rec.data) and rec.data.s[skillLine] or nil
end

-- Every school a member learned, as spell IDs, in a set order; empty for none.
function Crafters.LearnedList(guid)
	local out = {}
	for _, line in ipairs({ 164, 165, 202 }) do -- the professions in SCHOOLS, so the order holds
		out[#out + 1] = Crafters.Learned(guid, line)
	end
	return out
end

-- Gives a member a school in a profession that has them, or none with 0; makes them its guild crafter if they aren't.
function Crafters.SetSchool(guid, skillLine, id)
	if not Crafters.IsOfficer(UnitGUID("player")) then
		return
	end
	local all, at = currentSchools(), GetServerTime()
	all[skillLine] = all[skillLine] or {}
	local old = all[skillLine][guid]
	at = old and math.max(at, old.at + 1) or at
	all[skillLine][guid] = { id = id, at = at }
	ns.SyncWiring.Refresh(SCHOOL) -- collects what we just changed
	if Crafters.Is(guid, skillLine) then
		update()
		fire()
	else
		Crafters.Set(guid, skillLine, true)
	end
end

-- Every profession we know a member has, and any they are chosen for, so that can be undone; by name.
function Crafters.ProfessionsOf(guid)
	local seen, lines = {}, {}
	local function add(line)
		if not seen[line] then
			seen[line] = true
			lines[#lines + 1] = line
		end
	end
	for _, line in ipairs((ns.Roster.Get(guid) or {}).profs or {}) do
		add(line)
	end
	local rec = (ns.DB.Store("prof") or {})[guid]
	for line in pairs(rec and rec.data and rec.data.p or {}) do
		add(line)
	end
	for line in pairs(current()) do
		if Crafters.Is(guid, line) then
			add(line)
		end
	end
	table.sort(lines, function(a, b)
		return profName(a) < profName(b)
	end)
	return lines
end

function Crafters.Init()
	ns.Roster.OnChange(update)
end

ns.Core:RegisterModule(NAME, {
	core = true,
	defaults = { told = {} },
	sync = {
		domain = NAME,
		collect = collect,
		apply = function()
			update()
			fire()
		end,
		validate = validate,
		trusts = Crafters.IsOfficer, -- or any member could pass on a made-up record as the guild master's
	},
})

ns.Core:RegisterModule(SCHOOL, {
	core = true,
	sync = {
		domain = SCHOOL,
		collect = collectSchools,
		apply = function()
			update()
			fire()
		end,
		validate = validSchools,
		trusts = Crafters.IsOfficer,
	},
})

ns.Core:RegisterModule(LEARNED, {
	core = true,
	events = {
		SPELLS_CHANGED = function() -- also when a school is learned or a profession dropped
			ns.SyncWiring.Refresh(LEARNED)
		end,
	},
	sync = { domain = LEARNED, collect = collectLearned, apply = fire, validate = validLearned },
})

ns.Core:RegisterModule(BY, {
	core = true,
	sync = { domain = BY, collect = collectBy, apply = fire, validate = validBy, trusts = Crafters.IsOfficer },
})
