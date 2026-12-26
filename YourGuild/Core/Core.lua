-- luacheck: ignore 212/self
local addonName, ns = ...

local Core = {}
ns.Core = Core
YourGuild = ns -- feature addons build on this table (their Init.lua)

local modules, byName, prepared, active = {}, {}, {}, {}
local loggedIn = false
local frame = CreateFrame("Frame")
local registered = {}

local function report(err)
	local handler = geterrorhandler and geterrorhandler()
	if handler then
		return handler(err)
	end
	return err
end

local function safe(fn, ...)
	local args, n = { ... }, select("#", ...)
	return xpcall(function()
		return fn(unpack(args, 1, n))
	end, report)
end

local function copy(v)
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in pairs(v) do
		out[k] = copy(x)
	end
	return out
end

-- Registers exactly the events wanted by active modules (plus Core's own).
local function syncEvents()
	local wanted = {}
	for name in pairs(active) do
		for event in pairs(byName[name].events or {}) do
			if event ~= "PLAYER_LOGIN" and event ~= "ADDON_LOADED" then
				wanted[event] = true
			end
		end
	end
	for event in pairs(registered) do
		if not wanted[event] then
			frame:UnregisterEvent(event)
			registered[event] = nil
		end
	end
	for event in pairs(wanted) do
		if not registered[event] then
			frame:RegisterEvent(event)
			registered[event] = true
		end
	end
end

-- Spec fields: defaults (table), schema (number, default 1), migrate(db, fromSchema),
-- sync = { domain, collect(), apply(owner, data, ts) } (a feature's domain is declared in Domains.lua), page = { title, build(parent, host) },
-- events = { [EVENT] = fn(...) }, onEnable(), onDisable(),
-- PLAYER_LOGIN and ADDON_LOADED are Core's own: they are skipped as module events (use onEnable),
-- title, use = its name and its switch's label in the settings, for one without a page,
-- search = true: its page's filter takes { query = text }, so a slash command search goes there,
-- members = true: its page lists the guild's members, so our tab on the guild window opens it,
-- core = true: internal module, always enabled; SetEnabled refuses to disable it.
function Core:RegisterModule(name, spec)
	assert(not byName[name], "module registered twice: " .. tostring(name))
	spec = spec or {}
	byName[name] = spec
	modules[#modules + 1] = { name, spec, name = name, spec = spec }
	if loggedIn and self:IsEnabled(name) then
		self:Enable(name)
	end
end

function Core:Modules()
	return modules
end

function Core:IsEnabled(name)
	local spec = byName[name]
	if not spec then
		return false
	end
	if spec.core then
		return true
	end
	local root = ns.DB.Root()
	return not (root and root.settings.modules[name] == false)
end

function Core:Enable(name)
	local spec = byName[name]
	if active[name] or not spec then
		return
	end
	active[name] = true
	syncEvents()
	if spec.onEnable then
		safe(spec.onEnable)
	end
end

function Core:Disable(name)
	local spec = byName[name]
	if not active[name] then
		return
	end
	active[name] = nil
	syncEvents()
	if spec.onDisable then
		safe(spec.onDisable)
	end
end

function Core:SetEnabled(name, on)
	local spec = byName[name]
	if not spec or spec.core then
		return false
	end
	ns.DB.Root().settings.modules[name] = on and true or false
	if byName[name].sync and ns.SyncWiring then
		ns.SyncWiring.Restart()
	end
	if loggedIn then
		if on then
			self:Enable(name)
		else
			self:Disable(name)
		end
	end
	return true
end

-- Account-wide settings for a module, filled from spec.defaults; runs migrate once when the stored schema is older.
function Core:ModuleDB(name)
	local spec = byName[name]
	local store = ns.DB.Root().modules
	local db = store[name]
	if not prepared[name] then
		prepared[name] = true
		if type(db) ~= "table" then
			db = { _schema = spec.schema or 1 }
			store[name] = db
		end
		for k, v in pairs(spec.defaults or {}) do
			if db[k] == nil then
				db[k] = copy(v)
			end
		end
		local from, to = db._schema or 1, spec.schema or 1
		if from < to then
			-- A failed migrate keeps the old schema so it retries next load.
			if not spec.migrate or safe(spec.migrate, db, from) then
				db._schema = to
			end
		end
	end
	return db
end

local function dispatch(event, ...)
	for _, m in ipairs(modules) do
		local handler = active[m.name] and m.spec.events and m.spec.events[event]
		if handler then
			safe(handler, event, ...)
		end
	end
end

local function login()
	loggedIn = true
	for _, key in ipairs({ "Comm", "Roster", "Alts", "Crafters", "SyncWiring", "UI" }) do
		local mod = ns[key]
		if type(mod) == "table" and type(mod.Init) == "function" then
			mod.Init()
		end
	end
	for _, m in ipairs(modules) do
		Core:ModuleDB(m.name)
		if Core:IsEnabled(m.name) then
			Core:Enable(m.name)
		end
	end
end

frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(_, event, ...)
	if event == "ADDON_LOADED" and ... == addonName then
		ns.DB.Init()
		frame:UnregisterEvent("ADDON_LOADED")
	elseif event == "PLAYER_LOGIN" then
		frame:UnregisterEvent("PLAYER_LOGIN")
		login()
	else
		dispatch(event, ...)
	end
end)
