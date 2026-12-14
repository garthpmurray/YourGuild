local _, ns = ...

-- When our recipes with a cooldown are ready again, synced as the domain "cd". The game doesn't say which recipes have
-- one, so a recipe is known only once it has been seen waiting.
local Cooldowns = {}
ns.Prof.Cooldowns = Cooldowns

local NAME, DOMAIN = "cooldowns", "cd"
local SHORTEST = 60 -- anything less is the pause after every cast
local SAME = 120 -- two readings this close are one cooldown, rounded differently
local READ_DELAY = 1 -- seconds after a craft
local WRAP = 2 ^ 32 / 1000 -- the game's clock counts milliseconds in 32 bits

local function usable(v)
	return type(v) == "number" and not issecretvalue(v)
end

-- Seconds until the recipe is ready; nil when the game reports no cooldown, which it also does when it doesn't know.
-- [speculation] Either source may work on Forever, and the first perhaps only while a profession window is open.
local function remaining(id)
	local left, _, charges = C_TradeSkillUI.GetRecipeCooldown(id)
	if usable(charges) and charges > 0 then
		return nil -- as Blizzard's own window has it: one with charges left can be made
	elseif usable(left) and left > SHORTEST then
		return left
	end
	local spell = C_Spell.GetSpellCooldown(id)
	if spell and usable(spell.startTime) and usable(spell.duration) and spell.duration > SHORTEST then
		local start = spell.startTime
		if start > GetTime() then -- [speculation] started before the computer did
			start = start - WRAP
		end
		left = start + spell.duration - GetTime()
		return left > SHORTEST and left or nil
	end
end

local function own(domain)
	local rec = (ns.DB.Store(domain) or {})[UnitGUID("player")]
	return rec and rec.data
end

-- One redraw of the open page per burst of records.
local redrawing
local function redraw()
	if not redrawing and ns.Core:IsEnabled("professions") then
		redrawing = true
		C_Timer.After(0.5, function()
			redrawing = false
			ns.Prof.Page.Refresh()
		end)
	end
end

-- What we stored, with every cooldown running now. A recipe with none keeps its old time: that is how others know it has
-- a cooldown, and that it is over.
local function collect()
	local recipes = own("prof")
	if not recipes or not ns.Core:IsEnabled("professions") then
		return nil
	end
	local c, n, changed = {}, 0, false
	for id, ready in pairs((own(DOMAIN) or {}).c or {}) do
		c[id], n = ready, n + 1
	end
	for _, list in pairs(recipes.k) do
		for id in pairs(list) do
			local left = remaining(id)
			-- A misread time would make guildmates refuse the whole record.
			local ready = left and left < ns.Domains.cd.MAX_WAIT - SAME and math.floor(GetServerTime() + left)
			if ready and (c[id] and math.abs(c[id] - ready) > SAME or not c[id] and n < ns.Domains.cd.MAX) then
				n = n + (c[id] and 0 or 1)
				c[id], changed = ready, true
			end
		end
	end
	if changed then
		redraw()
		return { c = c }
	end
end

local pending
local function read()
	if not pending then
		pending = true
		C_Timer.After(READ_DELAY, function()
			pending = false
			ns.SyncWiring.Refresh(NAME)
		end)
	end
end

-- The server time a member's recipe is ready, or nil when we know of no cooldown.
function Cooldowns.Ready(guid, recipeID)
	local rec = (ns.DB.Store(DOMAIN) or {})[guid]
	return rec and rec.data and rec.data.c and rec.data.c[recipeID] or nil
end

ns.Core:RegisterModule(NAME, {
	core = true, -- no switch of its own: it goes with Professions
	sync = { domain = DOMAIN, collect = collect, apply = redraw },
	events = {
		TRADE_SKILL_SHOW = read,
		TRADE_SKILL_LIST_UPDATE = read,
		UNIT_SPELLCAST_SUCCEEDED = function(_, unit, _, spellID)
			if issecretvalue(unit) or unit ~= "player" or not usable(spellID) then
				return
			end
			for _, list in pairs((own("prof") or {}).k or {}) do
				if list[spellID] then
					return read()
				end
			end
		end,
	},
})
