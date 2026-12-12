local addonName, ns = ... -- luacheck: ignore 211
-- What the Professions lists show, as plain line tables with no frames: professions, recipes, crafters, members.
ns.Prof = ns.Prof or {}
local Lines = {}
ns.Prof.Lines = Lines
local L = ns.L
local Index = ns.Prof.Index

local MIN_QUERY, MAY_NAMES = 2, 3
local UNKNOWN_ICON = 134400

local function usable(v)
	return v ~= nil and not issecretvalue(v)
end

local function rosterName(guid)
	local m = ns.Roster.Get(guid)
	return m and usable(m.name) and m.name or nil
end

function Lines.Name(guid)
	return rosterName(guid) or L.UNKNOWN_MEMBER
end

local function profName(line)
	local name = C_TradeSkillUI.GetTradeSkillDisplayName(line)
	return usable(name) and name ~= "" and name or L.PROFESSION_FMT:format(line)
end

local function age(seconds)
	if type(seconds) ~= "number" then
		return "?"
	elseif seconds < 3600 then
		return L.AGE_UNDER_HOUR
	elseif seconds < 172800 then
		return L.AGE_HOURS_FMT:format(math.floor(seconds / 3600))
	end
	return L.AGE_DAYS_FMT:format(math.floor(seconds / 86400))
end

local function statusOf(guid)
	local m = ns.Roster.Get(guid)
	if m and m.online then
		return "online"
	end
	local via = ns.Alts.OnlineAs(guid)
	if via then
		return "alt", via
	end
	return "offline"
end

-- The character to whisper right now: the crafter, or the online character of the same player; never ourselves.
function Lines.WhisperTarget(line)
	if line.status == "offline" then
		return nil
	end
	local guid = line.status == "alt" and line.via or line.guid
	return guid ~= UnitGUID("player") and rosterName(guid) or nil
end

-- Item link for item entries, spell link for item-less recipes; nil when the client has none (yet).
local function linkFor(entry)
	local link
	if not entry then
		return nil
	elseif entry.kind == "item" then
		link = select(2, C_Item.GetItemInfo(entry.id))
	else
		link = C_Spell.GetSpellLink(entry.recipeID)
	end
	return type(link) == "string" and not issecretvalue(link) and link or nil
end

function Lines.Whisper(line)
	local name = Lines.WhisperTarget(line)
	if not (name and ChatFrameUtil and ChatFrameUtil.SendTell) then
		return
	end
	ChatFrameUtil.SendTell(name)
	local link = linkFor(line.entry)
	if link and ChatFrameUtil.InsertLink then
		ChatFrameUtil.InsertLink(link)
	end
end

local function entryIcon(entry)
	local icon
	if entry.kind == "item" then
		icon = C_Item.GetItemIconByID(entry.id)
	else
		icon = C_Spell.GetSpellTexture(entry.recipeID)
	end
	return usable(icon) and icon or UNKNOWN_ICON
end

local function mayCraftText(guids)
	local names = {}
	for i = 1, math.min(#guids, MAY_NAMES) do
		names[i] = Lines.Name(guids[i])
	end
	local text = table.concat(names, ", ")
	if #guids > MAY_NAMES then
		text = L.MAY_CRAFT_MORE_FMT:format(text, #guids - MAY_NAMES)
	end
	return L.MAY_CRAFT_FMT:format(text)
end

-- "All", then each profession that has anyone, by name; count is everyone who has it, recorded or roster-only.
function Lines.Professions()
	local byProf, ids = Index.ByProfession(), {}
	for line, members in pairs(byProf) do
		local icon = C_TradeSkillUI.GetTradeSkillTexture(line)
		ids[#ids + 1] = {
			skillLine = line,
			text = profName(line),
			icon = usable(icon) and icon or UNKNOWN_ICON,
			count = #members,
		}
	end
	table.sort(ids, function(a, b)
		return a.text < b.text
	end)
	table.insert(ids, 1, { text = L.ALL })
	return ids
end

function Lines.Recipes(query, skillLine)
	local out = {}
	for i, e in ipairs(Index.List(query, skillLine)) do
		out[i] = { kind = "recipe", entry = e, text = e.name, icon = entryIcon(e) }
	end
	if #out == 0 then
		local q = type(query) == "string" and query:match("^%s*(.-)%s*$") or ""
		out[1] = { kind = "note", text = #q >= MIN_QUERY and L.NO_RESULTS or L.NO_RECIPES }
	end
	return out
end

-- Worked out once per line: sorting crafters is the costly part, and a redraw asks again.
function Lines.CraftersOf(line)
	if not line.crafters then
		line.crafters = Index.Crafters(line.entry)
	end
	return line.crafters
end

function Lines.Panel(line)
	local crafters = Lines.CraftersOf(line)
	local may = Index.MayCraft(line.entry, crafters)
	local out = {}
	for _, c in ipairs(crafters) do
		out[#out + 1] = {
			kind = "crafter",
			guid = c.guid,
			status = c.status,
			via = c.via,
			lastOnline = c.lastOnline,
			ts = c.ts,
			entry = line.entry,
		}
	end
	if #may > 0 then
		out[#out + 1] = { kind = "may", text = mayCraftText(may) }
	end
	return out
end

-- Each profession (or just skillLine) as a heading, then its members by rank and name.
function Lines.Members(skillLine)
	local byProf, ids, out = Index.ByProfession(), {}, {}
	for line in pairs(byProf) do
		if not skillLine or line == skillLine then
			ids[#ids + 1] = { line, profName(line) }
		end
	end
	table.sort(ids, function(a, b)
		return a[2] < b[2]
	end)
	for _, p in ipairs(ids) do
		out[#out + 1] = { kind = "prof", text = p[2], skillLine = p[1] }
		local list = {}
		for i, m in ipairs(byProf[p[1]]) do
			list[i] = { name = Lines.Name(m.guid), m = m }
		end
		table.sort(list, function(a, b)
			local x, y = a.m.rank or -1, b.m.rank or -1
			if x ~= y then
				return x > y
			end
			return a.name < b.name
		end)
		for _, e in ipairs(list) do
			local status, via = statusOf(e.m.guid)
			out[#out + 1] = {
				kind = "member",
				guid = e.m.guid,
				status = status,
				via = via,
				rank = e.m.rank,
				recipes = e.m.recipes,
			}
		end
	end
	if #out == 0 then
		out[1] = { kind = "note", text = L.NO_RESULTS }
	end
	return out
end

function Lines.Info(line)
	local parts = {}
	if line.kind == "member" then
		if line.rank then
			parts[#parts + 1] = L.RANK_FMT:format(line.rank)
		end
		if line.recipes then
			parts[#parts + 1] = L.RECIPES_FMT:format(line.recipes)
		end
		if line.status == "alt" then
			parts[#parts + 1] = L.ONLINE_AS_FMT:format(Lines.Name(line.via))
		end
		return table.concat(parts, " - ")
	end
	if line.status == "alt" then
		parts[1] = L.ONLINE_AS_FMT:format(Lines.Name(line.via))
	elseif line.status == "offline" then
		parts[1] = L.LAST_ONLINE_FMT:format(age(line.lastOnline))
	end
	if type(line.ts) == "number" then
		parts[#parts + 1] = L.UPDATED_FMT:format(age(GetServerTime() - line.ts))
	end
	return table.concat(parts, " - ")
end
