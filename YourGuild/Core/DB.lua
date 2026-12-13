-- luacheck: ignore 211/addonName
local addonName, ns = ...

local DB = {}
ns.DB = DB

local VERSION = 1

local function ensure(parent, key)
	if type(parent[key]) ~= "table" then
		parent[key] = {}
	end
	return parent[key]
end

-- Creates the SavedVariables shape (see the plan's "Data shapes"); existing values are kept.
function DB.Init()
	YourGuildDB = type(YourGuildDB) == "table" and YourGuildDB or {}
	local db = YourGuildDB
	db.version = db.version or VERSION
	ensure(ensure(db, "account"), "chars")
	ensure(ensure(db, "settings"), "modules")
	ensure(db.settings, "minimap") -- LibDBIcon keeps the icon's position here too
	ensure(db, "modules")
	ensure(db, "guilds")
end

function DB.Root()
	return YourGuildDB
end

-- Guild name (Forever has no realm suffix), or nil when unguilded or the value is secret.
function DB.GuildKey()
	local name = GetGuildInfo and GetGuildInfo("player")
	if name == nil or (issecretvalue and issecretvalue(name)) or name == "" then
		return nil
	end
	return name
end

-- The sync table for a domain in the current guild; nil when not in a guild.
function DB.Store(domain)
	local key = DB.GuildKey()
	if not key or not YourGuildDB then
		return nil
	end
	local guild = ensure(YourGuildDB.guilds, key)
	return ensure(ensure(guild, "sync"), domain)
end
