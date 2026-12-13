-- Shared by tests/run.lua and tests/sim.lua: loads the libraries once and runs addon files against stubs.
local ADDON = "YourGuild"

-- Pure-Lua and WoW-light libraries, loaded once into a shared env so LibStub registrations persist.
-- ChatThrottleLib is not loaded: it needs CreateFrame/GetTime/C_ChatInfo; add stubs when a test needs it.
local LIBS = {
	"YourGuild/Libs/LibStub/LibStub.lua",
	"YourGuild/Libs/CallbackHandler-1.0/CallbackHandler-1.0.lua",
	"YourGuild/Libs/LibSerialize/LibSerialize.lua",
	"YourGuild/Libs/LibDeflate/LibDeflate.lua",
	"YourGuild/Libs/LibDataBroker-1.1/LibDataBroker-1.1.lua",
}

-- Blizzard's global aliases for string/table/math functions, which the libraries use.
local libenv = setmetatable({
	strmatch = string.match,
	strfind = string.find,
	strsub = string.sub,
	strlen = string.len,
	format = string.format,
	gsub = string.gsub,
	strbyte = string.byte,
	strchar = string.char,
	strrep = string.rep,
	strlower = string.lower,
	strupper = string.upper,
	gmatch = string.gmatch,
	tinsert = table.insert,
	tremove = table.remove,
	wipe = function(t)
		for k in pairs(t) do
			t[k] = nil
		end
		return t
	end,
	geterrorhandler = function()
		return error
	end,
}, { __index = _G })
local function runFile(path, env, ...)
	local chunk = assert(loadfile(path))
	setfenv(chunk, env)
	return chunk(...)
end
for _, path in ipairs(LIBS) do
	runFile(path, libenv, "lib", {})
end

local M = {}

-- Fetches a loaded library by LibStub name.
function M.lib(name)
	return libenv.LibStub(name)
end

-- Runs addon files in order with one shared ns (or the one given); env falls back to stubs, then loaded Libs, then _G.
function M.load(paths, stubs, ns)
	stubs = stubs or {}
	ns = ns or {} -- one table for the core and its features, which is what Init.lua makes it look like in the game
	local env = setmetatable({ YourGuild = ns }, {
		__index = function(_, k)
			local v = stubs[k]
			if v == nil then
				v = libenv[k]
			end
			return v
		end,
	})
	for _, path in ipairs(paths) do
		runFile(path, env, ADDON, ns)
	end
	return ns
end

return M
