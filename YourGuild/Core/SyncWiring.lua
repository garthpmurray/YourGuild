local addonName, ns = ... -- luacheck: ignore 211

-- Connects the sync engine to the guild transport, roster, saved data and modules' sync specs.
-- One engine per guild session; combat and chat lockdown pause it.
local SyncWiring = {}
ns.SyncWiring = SyncWiring

local POLL = 5 -- seconds between lockdown checks after combat ends

local engine, guildKey, me
local added = {} -- [domain] = true for domains of the current engine
local online = 1
local inCombat = false
local polling -- pending lockdown poll timer
local purgedKey -- guild whose stores were purged against a complete roster
local frame

local function report(err)
	local handler = geterrorhandler and geterrorhandler()
	if handler then
		handler(err)
	end
end

local function onlineCount()
	local n = 0
	for _, rec in ns.Roster.All() do
		n = n + (rec.online and 1 or 0)
	end
	online = math.max(n, 1)
end

local function chatLocked()
	return C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() or false
end

-- Pauses or resumes the engine to match combat and chat lockdown; polls while only lockdown holds it.
local function evaluate()
	if not engine then
		return
	end
	local locked = chatLocked()
	if inCombat or locked then
		engine:Pause()
		if locked and not inCombat and not polling then
			polling = C_Timer.NewTimer(POLL, function()
				polling = nil
				evaluate()
			end)
		end
	else
		engine:Resume()
	end
end

-- What the engine carries: [domain] = { validate, module }. Every domain in Domains.lua, with or without a module that
-- uses it, and whatever else the enabled modules sync.
local function carried()
	local out = {}
	for domain, rules in pairs(ns.Domains) do
		out[domain] = { validate = rules.validate }
	end
	for _, m in ipairs(ns.Core:Modules()) do
		local sync = m.spec.sync
		if sync and ns.Core:IsEnabled(m.name) then
			out[sync.domain] = out[sync.domain] or { validate = sync.validate }
			out[sync.domain].module = m
		end
	end
	return out
end

-- Every domain with a store: those we carry and those of modules that are off.
local function allDomains()
	local out = carried()
	for _, m in ipairs(ns.Core:Modules()) do
		if m.spec.sync then
			out[m.spec.sync.domain] = out[m.spec.sync.domain] or {}
		end
	end
	return out
end

-- Drops every stored owner who is neither on a complete roster nor me, in every store, its module enabled or not:
-- members who left while we were offline never show up as a departure.
local function purge()
	local self, key = UnitGUID("player"), ns.DB.GuildKey()
	if not (self and key and ns.Roster.IsComplete()) then
		return
	end
	purgedKey = key
	for domain in pairs(allDomains()) do
		local store = ns.DB.Store(domain)
		for owner in pairs(store or {}) do
			if owner ~= self and not ns.Roster.Get(owner) then
				if engine and added[domain] then
					engine:Drop(owner) -- keeps the engine's bucket index in step
				end
				store[owner] = nil
			end
		end
	end
end

local function collect(m)
	local ok, data = pcall(m.spec.sync.collect)
	if not ok then
		report(data)
	elseif data ~= nil then
		engine:SetOwn(m.spec.sync.domain, data)
	end
end

local function stop()
	if polling then
		polling:Cancel()
		polling = nil
	end
	engine, guildKey = nil, nil
	added = {}
end

local function start()
	stop()
	if not IsInGuild() then
		return
	end
	local key = ns.DB.GuildKey()
	if not key then
		return
	end
	purge()
	local domains = carried()
	for domain, d in pairs(domains) do
		d.store = ns.DB.Store(domain)
		if not d.store then
			return
		end
	end
	me = UnitGUID("player")
	if not me then
		return -- the next roster change or PLAYER_GUILD_UPDATE retries
	end
	guildKey = key
	onlineCount()
	local e
	e = ns.Sync.New({
		self = me,
		send = function(msg)
			if engine == e then
				ns.Comm.Send(msg)
			end
		end,
		now = GetServerTime,
		random = math.random,
		after = function(seconds, fn)
			local timer = C_Timer.NewTimer(seconds, function()
				if engine == e then
					fn()
				end
			end)
			return function()
				timer:Cancel()
			end
		end,
		onlineCount = function()
			return online
		end,
		-- Once the roster is known, ignore owners who are not on it: a peer may relay back someone who left.
		accept = function(owner)
			return owner == me or not ns.Roster.IsReady() or ns.Roster.Get(owner) ~= nil
		end,
	})
	engine = e
	for domain, d in pairs(domains) do
		e:AddDomain(domain, { store = d.store, onApply = d.module and d.module.spec.sync.apply, validate = d.validate })
		added[domain] = true
	end
	for _, d in pairs(domains) do
		if d.module then
			collect(d.module)
		end
	end
	evaluate()
	e:Login()
end

-- Starts, restarts or stops the engine when the guild we are in has changed.
local function checkGuild()
	local key = IsInGuild() and ns.DB.GuildKey() or nil
	if key ~= guildKey or (key and not engine) then
		start()
	end
end

-- Rebuilds the engine, e.g. after a module with a sync spec was enabled or disabled.
function SyncWiring.Restart()
	if frame then
		start()
	end
end

-- Re-collects a module's record and hands it to the engine; a nil collect() result changes nothing.
function SyncWiring.Refresh(moduleName)
	if not engine then
		return
	end
	for _, m in ipairs(ns.Core:Modules()) do
		if m.name == moduleName and m.spec.sync and added[m.spec.sync.domain] and ns.Core:IsEnabled(m.name) then
			return collect(m)
		end
	end
end

-- Comm handler: resolves the sender to a roster GUID; unknown senders and our own echo are dropped.
function SyncWiring.OnMessage(senderName, msg)
	local guid = engine and ns.Roster.GuidByName(senderName)
	if guid and guid ~= me then
		engine:Receive(guid, msg)
	end
end

function SyncWiring.Init()
	if frame then
		return
	end
	ns.Comm.OnMessage(SyncWiring.OnMessage)
	ns.Roster.OnChange(function()
		onlineCount()
		checkGuild()
		if purgedKey ~= ns.DB.GuildKey() then
			purge() -- the first complete read of this guild in this session
		end
	end)
	ns.Roster.OnDeparted(function(guid)
		if not engine then
			return
		end
		engine:Drop(guid)
		for domain in pairs(allDomains()) do
			local store = ns.DB.Store(domain)
			if store then
				store[guid] = nil
			end
		end
	end)
	inCombat = InCombatLockdown()
	frame = CreateFrame("Frame")
	frame:RegisterEvent("PLAYER_REGEN_DISABLED")
	frame:RegisterEvent("PLAYER_REGEN_ENABLED")
	frame:RegisterEvent("PLAYER_GUILD_UPDATE")
	frame:RegisterEvent("ADDON_RESTRICTION_STATE_CHANGED")
	frame:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_GUILD_UPDATE" then
			checkGuild()
		else
			if event ~= "ADDON_RESTRICTION_STATE_CHANGED" then
				inCombat = event == "PLAYER_REGEN_DISABLED"
			end
			evaluate()
		end
	end)
	checkGuild()
end
