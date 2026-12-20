local _, ns = ...

-- Guild crafters: the members officers chose for a profession, who come first when the guild hands out materials. Synced
-- as the core domain "crafters": { c = { [skillLine] = { [guid] = { on = bool, at = server time } } } }.
-- Each officer's record holds every choice they know of, not only their own: a record goes when its owner leaves the
-- guild, and the choices in it should not. Undoing one is a choice too (on = false), so an older copy can't bring it back.
-- Who made a choice goes apart, as "crby": { b = { [skillLine] = { [guid] = at } } }, the choices an officer made themselves.
-- Versions before it refuse anything extra in "crafters", and ignore a domain they don't know.
local Crafters = {}
ns.Crafters = Crafters
local L = ns.L
local num = ns.Domains.prof.num

local NAME, BY = "crafters", "crby"
local OFFICER_FLAG = 22 -- "officer" among a rank's permissions: the checkbox's id in Blizzard_GuildControlUI.xml
local MAX_CHOICES, MAX_GUID = 200, 40 -- per record
local FUTURE = 600 -- a choice made further ahead of our clock than this is ignored, or it could never be undone

local choices -- the newest choice for each profession and member; nil after anything that can change it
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

local function validChoice(guid, c)
	if type(guid) ~= "string" or #guid > MAX_GUID or type(c) ~= "table" then
		return false
	end
	for key in pairs(c) do
		if key ~= "on" and key ~= "at" then
			return false
		end
	end
	return type(c.on) == "boolean" and num(c.at)
end

local function validate(data)
	if type(data) ~= "table" or type(data.c) ~= "table" then
		return false
	end
	for key in pairs(data) do
		if key ~= "c" then
			return false
		end
	end
	local n = 0
	for line, guids in pairs(data.c) do
		if not num(line) or type(guids) ~= "table" or next(guids) == nil then
			return false
		end
		for guid, c in pairs(guids) do
			n = n + 1
			if n > MAX_CHOICES or not validChoice(guid, c) then
				return false
			end
		end
	end
	return true
end

local function current()
	if choices then
		return choices
	end
	choices = {}
	local latest = GetServerTime() + FUTURE
	for owner, rec in pairs(ns.DB.Store(NAME) or {}) do
		if Crafters.IsOfficer(owner) and type(rec) == "table" and validate(rec.data) then
			for line, guids in pairs(rec.data.c) do
				choices[line] = choices[line] or {}
				for guid, c in pairs(guids) do
					local best = choices[line][guid]
					if c.at <= latest and (not best or c.at > best.at or (c.at == best.at and not c.on)) then
						choices[line][guid] = c
					end
				end
			end
		end
	end
	return choices
end

-- An officer's record: every choice about someone still in the guild, the newest ones if there are too many.
local function collect()
	if not Crafters.IsOfficer(UnitGUID("player")) then
		return nil
	end
	local list, complete = {}, ns.Roster.IsComplete()
	for line, guids in pairs(current()) do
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
	return { c = out }
end

local function profName(line)
	local name = C_TradeSkillUI.GetTradeSkillDisplayName(line)
	return name and not issecretvalue(name) and name ~= "" and name or L.PROFESSION_FMT:format(line)
end

local function joined(lines)
	local names = {}
	for i, line in ipairs(lines) do
		names[i] = profName(line)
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

-- The professions someone is a guild crafter for, as text; empty for none.
function Crafters.Names(guid)
	local lines = {}
	for line in pairs(current()) do
		if Crafters.Is(guid, line) then
			lines[#lines + 1] = line
		end
	end
	return joined(lines)
end

-- The choices this character made: { [skillLine] = { [guid] = at } }.
local function madeBy(me)
	local db = ns.Core:ModuleDB(NAME)
	db.mine = db.mine or {}
	db.mine[me] = db.mine[me] or {}
	return db.mine[me]
end

local function validBy(data)
	if type(data) ~= "table" or type(data.b) ~= "table" or next(data, next(data)) ~= nil then
		return false -- b and nothing else
	end
	local n = 0
	for line, guids in pairs(data.b) do
		if not num(line) or type(guids) ~= "table" or next(guids) == nil then
			return false
		end
		for guid, at in pairs(guids) do
			n = n + 1
			if n > MAX_CHOICES or type(guid) ~= "string" or #guid > MAX_GUID or not num(at) then
				return false
			end
		end
	end
	return true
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
	choices = nil
	ns.SyncWiring.Refresh(NAME)
	ns.SyncWiring.Refresh(BY)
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

-- Every profession we know a member has, and any they are chosen for, so that can be undone; by name.
local function professionsOf(guid)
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

-- In the game's own menu for a guild member, which our lists open too.
local function addToMenu(_, root, context)
	local guid = context and context.guid
	if guid == nil or issecretvalue(guid) or not ns.Roster.Get(guid) or not Crafters.IsOfficer(UnitGUID("player")) then
		return
	end
	local lines = professionsOf(guid)
	if #lines == 0 then
		return
	end
	root:CreateDivider()
	local menu = root:CreateButton(L.GUILD_CRAFTER)
	for _, line in ipairs(lines) do
		menu:CreateCheckbox(profName(line), function()
			return Crafters.Is(guid, line)
		end, function()
			Crafters.Set(guid, line, not Crafters.Is(guid, line))
		end)
	end
end

function Crafters.Init()
	ns.Roster.OnChange(update)
	Menu.ModifyMenu("MENU_UNIT_COMMUNITIES_GUILD_MEMBER", addToMenu)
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

ns.Core:RegisterModule(BY, {
	core = true,
	sync = { domain = BY, collect = collectBy, apply = fire, validate = validBy, trusts = Crafters.IsOfficer },
})
