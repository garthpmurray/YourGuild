local addonName, ns = ... -- luacheck: ignore 211
-- What the Professions lists show, as plain line tables with no frames: professions, recipes, crafters.
ns.Prof = ns.Prof or {}
local Lines = {}
ns.Prof.Lines = Lines
local L = ns.L
local Index, Match = ns.Prof.Index, ns.Prof.Match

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

-- A request to one person, where Ask guild calls out to everyone; like it, only fills in the chat box. Opened the way the
-- game's own reply key does it: SendTell writes its text a frame later, over any message put in before that, and has to
-- guess where a name with a space ends.
function Lines.Whisper(line)
	local name = Lines.WhisperTarget(line)
	if not (name and ChatFrameUtil and ChatFrameUtil.ChooseBoxForSend) then
		return
	end
	local box = ChatFrameUtil.ChooseBoxForSend()
	box:SetTellTarget(name)
	box:SetChatType("WHISPER")
	-- Naming the frame keeps the text out of the Communities window's own box.
	ChatFrameUtil.OpenChat(line.entry and Lines.WhisperText(line.entry) or "", box.chatFrame)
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

-- Whether none of a profession's crafters has the addon: what they can make is not known, rather than nothing.
local function unshared(rows)
	for _, row in ipairs(rows) do
		if row.recipes then -- only those with a record have a count
			return false
		end
	end
	return #rows > 0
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
			share = unshared(rows) and L.NOT_SHARED or s and percent(s) or "",
			tip = unshared(rows) and L.NOT_SHARED_WHY or nil,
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
-- search) shows everything, and across professions puts the one with the best match first.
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
	if closed or skillLine then -- else they are already in the order of their best match
		table.sort(list, function(a, b)
			if a.order ~= b.order then
				return a.order < b.order
			elseif a.text ~= b.text then
				return a.text < b.text
			end
			return a.key < b.key
		end)
	end
	local out = {}
	for _, g in ipairs(list) do
		g.detail = L.GROUP_FMT:format(g.known, #g.recipes)
		g.open, g.canClose = not (closed and closed[g.key]), closed ~= nil
		out[#out + 1] = g
		for _, line in ipairs(g.open and g.recipes or {}) do
			out[#out + 1] = line
		end
	end
	return out
end

local function append(to, list)
	for _, v in ipairs(list) do
		to[#to + 1] = v
	end
end

-- A search's recipes and lines, with a heading below them for each material that matches and the recipes that use it.
-- Each recipe is listed once, in the first place it fits, as the selection and the arrow keys go by recipe.
-- opened = { [material's item id] = boolean } holds the headings clicked; else one opens only when it is alone.
function Lines.WithUses(query, recipes, lines, opened)
	local groups, seen = {}, {}
	for _, line in ipairs(recipes) do
		if line.entry then
			seen[line.entry.recipeID] = true
		end
	end
	for _, m in ipairs(Index.Uses(query)) do
		local g = { kind = "group", material = m.id, canClose = true, text = L.USES_FMT:format(m.name), recipes = {} }
		local known = 0
		for _, e in ipairs(m.recipes) do
			if not seen[e.recipeID] then
				seen[e.recipeID] = true
				g.recipes[#g.recipes + 1] = { kind = "recipe", entry = e, text = e.name }
				known = known + (#e.owners > 0 and 1 or 0)
			end
		end
		if #g.recipes > 0 then
			g.detail = L.GROUP_FMT:format(known, #g.recipes)
			groups[#groups + 1] = g
		end
	end
	if #groups == 0 then
		return recipes, lines
	end
	local all, out = {}, {}
	if recipes[1].kind == "recipe" then -- else the note that nothing matched
		append(all, recipes)
		append(out, lines)
	end
	for _, g in ipairs(groups) do
		g.open = opened[g.material]
		if g.open == nil then
			g.open = #groups == 1
		end
		out[#out + 1] = g
		append(all, g.recipes)
		append(out, g.open and g.recipes or {})
	end
	return all, out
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
-- What "Ask guild" and Whisper put in the chat box. The plain name stands in while the game has no link yet.
function Lines.AskText(entry)
	return L.ASK_FMT:format(Lines.Link(entry) or entry.name, profName(entry.skillLine))
end

function Lines.WhisperText(entry)
	return L.WHISPER_FMT:format(Lines.Link(entry) or entry.name)
end

-- Only fills in the chat box: the player reads it, edits it and presses Enter.
function Lines.AskGuild(line)
	if ChatFrameUtil and ChatFrameUtil.OpenChat then
		ChatFrameUtil.OpenChat("/g " .. Lines.AskText(line.entry))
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

-- A crafter's name, and in gold their level in the recipe's profession.
function Lines.CrafterName(line)
	local level = ns.Crafters.Level(line.guid, line.entry.skillLine)
	return Lines.Name(line.guid) .. (level and L.LEVEL_FMT:format(level) or "")
end

-- "ready", or how long until then, and its colour; nil for a recipe not known to have a cooldown.
function Lines.Cooldown(line)
	local left = line.ready and line.ready - GetServerTime()
	if not left then
		return nil
	elseif left <= 0 then
		return L.READY, 0.2, 0.9, 0.2
	end
	return L.READY_IN_FMT:format(ns.Age(left)), 1, 0.63, 0.25
end

-- What the mouse over a crafter says: what their tabard, the number after their name and "ready" mean.
function Lines.CrafterTip(line)
	local skillLine, tip = line.entry.skillLine, {}
	if ns.Crafters.Is(line.guid, skillLine) then
		tip[1] = L.GUILD_CRAFTER_FMT:format(ns.Crafters.Names(line.guid))
	end
	local level, cooldown = ns.Crafters.Level(line.guid, skillLine), Lines.Cooldown(line)
	if level then
		tip[#tip + 1] = L.LEVEL_TIP_FMT:format(profName(skillLine), level)
	end
	if cooldown then
		tip[#tip + 1] = L.COOLDOWN_TIP_FMT:format(cooldown)
	end
	tip[#tip + 1] = L.CRAFTER_CLICK
	return tip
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
			ready = c.ready,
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

-- Whether a crafter is on, in words.
local function presence(c)
	if c.status == "online" then
		return L.ONLINE
	elseif c.status == "alt" then
		return L.ONLINE_AS_FMT:format(Lines.Name(c.via))
	end
	return L.LAST_ONLINE_FMT:format(ns.Age(c.lastOnline))
end

-- What a recipe's row says of its crafters: { who, status, info, action }. It names the first, or us when we can make it
-- now. action is what its button does: "whisper", "ask" (the guild) or nil when it is us. status is nil with no crafter.
function Lines.Best(line)
	local crafters, me = Lines.CraftersOf(line), UnitGUID("player")
	local best = crafters[1]
	if not best then
		return { who = L.NO_CRAFTER, action = "ask" }
	end
	for _, c in ipairs(crafters) do
		if c.free and Lines.Reach(c) == me then
			best = c
			break
		end
	end
	local who = Lines.IsMe(best) and L.YOU or Lines.Name(best.guid)
	local info = not Lines.IsMe(best) and presence(best) or nil
	if best.ready and best.ready > GetServerTime() then
		local wait = Lines.Cooldown(best)
		info = info and info .. " - " .. wait or wait
	end
	local ours = best.status ~= "offline" and Lines.Reach(best) == me
	return {
		who = #crafters > 1 and L.CRAFTER_MORE_FMT:format(who, #crafters - 1) or who,
		status = best.status,
		info = info,
		action = not ours and (Lines.WhisperTarget(best) and "whisper" or "ask") or nil,
		crafter = best,
	}
end

function Lines.Info(line)
	local parts = { presence(line) }
	if type(line.ts) == "number" then
		parts[#parts + 1] = L.UPDATED_FMT:format(ns.Age(GetServerTime() - line.ts))
	end
	return table.concat(parts, " - ")
end

-- For officers: every member by profession, to choose guild crafters from. A member is listed under each profession
-- they have, and under one they were chosen for and no longer have, so that can be undone. Within a profession: highest
-- level first, then by name; members without the addon, whose level we can't know, last.
-- closed: the professions whose members are hidden. A query leaves the members whose name matches it, all of them shown.
function Lines.GuildCrafters(closed, query)
	local words = Match.Words(query)
	local searching = #words > 0
	local byLine, stats = {}, Index.Stats()
	local function add(line, guid, row)
		local m = ns.Roster.Get(guid)
		if not m then
			return
		end
		byLine[line] = byLine[line] or {}
		if byLine[line][guid] or (searching and not Match.Has(Match.Norm(Lines.Name(guid)), words)) then
			return
		end
		local total = stats[line] and stats[line].total or 0
		local recipes = row and row.recipes
		byLine[line][guid] = {
			kind = "member",
			guid = guid,
			skillLine = line,
			text = Lines.Name(guid),
			addon = row ~= nil,
			level = row and row.rank,
			known = recipes and total > 0 and percent({ known = recipes, total = total }) or nil,
			chosen = ns.Crafters.Is(guid, line),
		}
	end
	for line, rows in pairs(Index.ByProfession()) do
		for _, row in ipairs(rows) do
			add(line, row.guid, row.recipes and row or nil) -- a roster-only row has no recipe count
		end
	end
	for guid in ns.Roster.All() do
		for _, line in ipairs(ns.Crafters.ProfessionsOf(guid)) do
			add(line, guid, nil)
		end
	end
	local profs = {}
	for line, members in pairs(byLine) do
		if next(members) then -- a search can leave none
			profs[#profs + 1] = line
		end
	end
	if searching and #profs == 0 then
		return { { kind = "note", text = L.NO_MEMBERS } }
	end
	table.sort(profs, function(a, b)
		return profName(a) < profName(b)
	end)
	local out = {}
	for _, line in ipairs(profs) do
		local members, chosen = {}, 0
		for _, member in pairs(byLine[line]) do
			members[#members + 1] = member
			chosen = chosen + (member.chosen and 1 or 0)
		end
		table.sort(members, function(a, b)
			if (a.level or -1) ~= (b.level or -1) then
				return (a.level or -1) > (b.level or -1)
			end
			return a.text < b.text
		end)
		local open = searching or not (closed and closed[line])
		out[#out + 1] = {
			kind = "group",
			key = line,
			skillLine = line,
			text = profName(line),
			open = open,
			canClose = not searching,
			info = (#members == 1 and L.ONE_MEMBER or L.MEMBERS_FMT:format(#members))
				.. (chosen > 0 and L.CHOSEN_COUNT_FMT:format(chosen) or ""),
		}
		if open then
			for _, member in ipairs(members) do
				out[#out + 1] = member
			end
		end
	end
	return out
end
