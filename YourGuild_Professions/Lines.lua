local addonName, ns = ... -- luacheck: ignore 211
-- What the Professions lists show, as plain line tables with no frames: professions, recipes, crafters.
ns.Prof = ns.Prof or {}
local Lines = {}
ns.Prof.Lines = Lines
local L = ns.L
local Index = ns.Prof.Index

local MIN_QUERY, MAY_NAMES = 2, 3
local UNKNOWN_ICON = 134400
local GATHERING, SECONDARY = { [182] = true, [186] = true, [393] = true }, { [129] = true, [185] = true, [356] = true }
local ALL_ICON = "Interface\\Icons\\INV_Misc_Book_09"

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

-- The character to talk to: an offline crafter's online one, if there is one.
function Lines.Reach(line)
	return line.status == "alt" and line.via or line.guid
end

-- The name to whisper right now; nil when nobody is online, or it is ourselves.
function Lines.WhisperTarget(line)
	if line.status == "offline" then
		return nil
	end
	local guid = Lines.Reach(line)
	return guid ~= UnitGUID("player") and rosterName(guid) or nil
end

-- Item link for item entries, spell link for item-less recipes; nil when the client has none (yet).
function Lines.Link(entry)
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
	local link = Lines.Link(line.entry)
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

local function percent(s)
	local p = math.floor(s.known / s.total * 100)
	return p == 0 and s.known > 0 and "<1%" or p .. "%"
end

-- How many have a profession, and whether you are one of them.
local function crafterCount(rows)
	local count, me, mine = #rows, UnitGUID("player"), false
	for _, row in ipairs(rows) do
		mine = mine or row.guid == me
	end
	if not mine then
		return count == 1 and L.ONE_CRAFTER or L.CRAFTERS_FMT:format(count), false
	elseif count == 1 then
		return L.ONLY_YOU, true
	end
	return count == 2 and L.YOU_AND_ONE or L.YOU_AND_FMT:format(count - 1), true
end

-- "All", then every profession by name under the game's own split: crafting, gathering, secondary. The crafters are
-- everyone who has it, recorded or roster-only; the share is of its recipes that someone who shares theirs can make.
function Lines.Professions()
	local byProf, stats = Index.ByProfession(), Index.Stats()
	local all, lines = { known = 0, total = 0 }, {}
	for line in pairs(byProf) do
		lines[line] = true
	end
	for line, s in pairs(stats) do
		lines[line] = true
		all.known, all.total = all.known + s.known, all.total + s.total
	end
	local sections = { { text = L.CRAFTING }, { text = L.GATHERING }, { text = L.SECONDARY } }
	for line in pairs(lines) do
		local rows, s = byProf[line] or {}, stats[line]
		local detail, mine = crafterCount(rows)
		local icon = C_TradeSkillUI.GetTradeSkillTexture(line)
		table.insert(sections[GATHERING[line] and 2 or SECONDARY[line] and 3 or 1], {
			kind = "profession",
			skillLine = line,
			text = profName(line),
			icon = usable(icon) and icon or UNKNOWN_ICON,
			count = #rows,
			detail = detail,
			mine = mine,
			known = s and s.known or 0,
			share = s and percent(s) or "",
		})
	end
	local out = {
		{
			kind = "all",
			text = L.ALL,
			icon = ALL_ICON,
			detail = L.KNOWN_FMT:format(all.known, all.total),
			known = all.known,
		},
	}
	for _, section in ipairs(sections) do
		table.sort(section, function(a, b)
			return a.text < b.text
		end)
		if #section > 0 then
			-- The first heading says what the percentages under it are.
			out[#out + 1] = { kind = "section", text = section.text, share = #out == 1 and L.RECIPES_KNOWN or nil }
		end
		for _, line in ipairs(section) do
			out[#out + 1] = line
		end
	end
	return out
end

function Lines.Recipes(query, skillLine)
	local out = {}
	for i, e in ipairs(Index.List(query, skillLine)) do
		out[i] = { kind = "recipe", entry = e, text = e.name }
	end
	if #out == 0 then
		out[1] = { kind = "note", text = Lines.IsSearch(query) and L.NO_RESULTS or L.NO_RECIPES }
	end
	return out
end

function Lines.IsSearch(query)
	return type(query) == "string" and #query:match("^%s*(.-)%s*$") >= MIN_QUERY
end

local function groupName(id)
	local T = C_TradeSkillUI
	local info = id and T.GetCategoryInfo and T.GetCategoryInfo(id) -- not in the API docs, but Blizzard's window uses it
	local name = type(info) == "table" and info.name
	if usable(name) and type(name) == "string" and name ~= "" then
		return name
	end
	return ns.Prof.Groups[id][2]
end

-- The recipes under headings: the profession window's groups and order for one profession, professions for all of them.
-- A single group needs no heading. closed = { [heading key] = true } leaves out what is under those headings; nil (a
-- search) shows everything.
function Lines.Grouped(recipes, skillLine, closed)
	if recipes[1].kind ~= "recipe" then
		return recipes
	end
	local groups, list = {}, {}
	for _, line in ipairs(recipes) do
		local e = line.entry
		local id = ns.Prof.Groups and ns.Prof.Groups[e.group] and e.group or nil
		local key = skillLine and (id or 0) or e.skillLine
		local g = groups[key]
		if not g then
			g = { kind = "group", key = key, known = 0, recipes = {} }
			if skillLine then
				g.order, g.text = id and ns.Prof.Groups[id][1] or math.huge, id and groupName(id) or L.OTHER
			else
				g.order, g.text = 0, profName(key)
			end
			groups[key] = g
			list[#list + 1] = g
		end
		g.recipes[#g.recipes + 1] = line
		g.known = g.known + (#e.owners > 0 and 1 or 0)
	end
	if #list == 1 then
		return recipes
	end
	table.sort(list, function(a, b)
		if a.order ~= b.order then
			return a.order < b.order
		elseif a.text ~= b.text then
			return a.text < b.text
		end
		return a.key < b.key
	end)
	local out = {}
	for _, g in ipairs(list) do
		g.detail = L.GROUP_FMT:format(g.known, #g.recipes)
		g.open = not (closed and closed[g.key])
		out[#out + 1] = g
		for _, line in ipairs(g.open and g.recipes or {}) do
			out[#out + 1] = line
		end
	end
	return out
end

-- recipe is the entry that makes the reagent, nil when nothing does.
function Lines.Reagents(entry)
	local out = {}
	for idText, need in (entry.reagents or ""):gmatch("(%d+),(%d+)") do
		local id = tonumber(idText)
		---@cast id -nil
		local icon = C_Item.GetItemIconByID(id)
		local _, recipe = Index.CraftersFor(id)
		out[#out + 1] =
			{ id = id, need = tonumber(need), icon = usable(icon) and icon or UNKNOWN_ICON, recipe = recipe }
	end
	return out
end

-- A reagent's name, "have/need", and whether you have enough. Read when drawn: names load late and bags change.
-- What "Ask guild" puts in the chat box: the recipe, then what I have and still need, as far as a message has room.
local MAX_MESSAGE = 255
function Lines.AskText(line)
	local have, need = {}, {}
	for _, r in ipairs(Lines.Reagents(line.entry)) do
		local name = Index.ItemName(r.id)
		if not name then -- the game hasn't sent every name yet: ask without the materials
			have, need = {}, {}
			break
		end
		local count = C_Item.GetItemCount(r.id, true, false, true)
		count = math.min(usable(count) and count or 0, r.need)
		if count > 0 then
			have[#have + 1] = L.ASK_ITEM_FMT:format(count, name)
		end
		if count < r.need then
			need[#need + 1] = L.ASK_ITEM_FMT:format(r.need - count, name)
		end
	end
	local text = L.ASK_FMT:format(line.text, profName(line.entry.skillLine))
	for _, part in ipairs({ { L.ASK_NEED_FMT, need }, { L.ASK_HAVE_FMT, have } }) do
		local more = #part[2] > 0 and " " .. part[1]:format(table.concat(part[2], ", ")) or ""
		if #text + #more <= MAX_MESSAGE then
			text = text .. more
		end
	end
	return text
end

-- Only fills in the chat box: the player reads it, edits it and presses Enter.
function Lines.AskGuild(line)
	if ChatFrameUtil and ChatFrameUtil.OpenChat then
		ChatFrameUtil.OpenChat("/g " .. Lines.AskText(line))
	end
end

function Lines.Reagent(r)
	local have = C_Item.GetItemCount(r.id, true, false, true) -- bags, bank and reagent bank
	have = usable(have) and have or 0
	return Index.ItemName(r.id) or "...", L.REAGENT_FMT:format(have, r.need), have >= r.need
end

-- "Tailoring, Bags": where the recipe is found in the game's own window.
function Lines.Source(entry)
	local prof = profName(entry.skillLine)
	local group = ns.Prof.Groups and ns.Prof.Groups[entry.group] and groupName(entry.group)
	return group and group ~= prof and L.SOURCE_FMT:format(prof, group) or prof
end

-- The item's quality colour (r, g, b); nil for a recipe that makes no item, or one not loaded yet.
function Lines.QualityColor(entry)
	local quality = entry.kind == "item" and C_Item.GetItemQualityByID(entry.id)
	if type(quality) ~= "number" or issecretvalue(quality) then
		return nil
	end
	local r, g, b = C_Item.GetItemQualityColor(quality)
	return r, g, b
end

function Lines.IsMe(line)
	return line.guid ~= nil and line.guid == UnitGUID("player")
end

-- Looked up when a row is drawn: a list can be every recipe in the game.
function Lines.Icon(line)
	line.icon = line.icon or entryIcon(line.entry)
	return line.icon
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
	if #crafters == 0 then
		out[#out + 1] = { kind = "note", text = L.NO_CRAFTER, detail = L.NO_CRAFTER_WHY }
	end
	if #may > 0 then
		out[#out + 1] = { kind = "may", text = mayCraftText(may) }
	end
	return out
end

function Lines.Info(line)
	local parts = {}
	if line.status == "alt" then
		parts[1] = L.ONLINE_AS_FMT:format(Lines.Name(line.via))
	elseif line.status == "offline" then
		parts[1] = L.LAST_ONLINE_FMT:format(ns.Age(line.lastOnline))
	end
	if type(line.ts) == "number" then
		parts[#parts + 1] = L.UPDATED_FMT:format(ns.Age(GetServerTime() - line.ts))
	end
	return table.concat(parts, " - ")
end
