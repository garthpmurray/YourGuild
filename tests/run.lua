-- usage: luajit tests/run.lua [tests/unit/test_x.lua]   (run from the addon directory)
-- Each test file returns { name = function(t) ... end }. Exits 1 on any failure.
local ADDON = "Hearthstead"

-- Pure-Lua and WoW-light libraries, loaded once into a shared env so LibStub registrations persist.
-- ChatThrottleLib is not loaded: it needs CreateFrame/GetTime/C_ChatInfo; add stubs when a test needs it.
local LIBS = {
	"Libs/LibStub/LibStub.lua",
	"Libs/CallbackHandler-1.0/CallbackHandler-1.0.lua",
	"Libs/LibSerialize/LibSerialize.lua",
	"Libs/LibDeflate/LibDeflate.lua",
	"Libs/LibDataBroker-1.1/LibDataBroker-1.1.lua",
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

local function describe(v)
	return type(v) == "string" and string.format("%q", v) or tostring(v)
end

local function newT()
	local t = {}
	function t.eq(a, b, msg)
		if a ~= b then
			error((msg and msg .. ": " or "") .. "expected " .. describe(b) .. ", got " .. describe(a), 2)
		end
	end
	function t.ok(v, msg)
		if not v then
			error(msg or "expected truthy value", 2)
		end
	end
	-- Fetches a loaded library by LibStub name (for tests that build wire data by hand).
	function t.lib(name)
		return libenv.LibStub(name)
	end
	-- Runs addon files in order with one shared ns; env falls back to stubs, then loaded Libs, then _G.
	function t.load(paths, stubs)
		stubs = stubs or {}
		local ns = {}
		local env = setmetatable({}, {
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
	return t
end

local files = {}
if arg and arg[1] then
	files[1] = arg[1]
else
	local p = assert(io.popen("ls tests/unit/*.lua 2>/dev/null"))
	for line in p:lines() do
		files[#files + 1] = line
	end
	p:close()
end

if #files == 0 then
	print("FAIL no test files found (tests/unit/*.lua); run from the addon directory")
	os.exit(1)
end

local passed, failed = 0, 0
for _, file in ipairs(files) do
	local ok, tests = pcall(function()
		return assert(loadfile(file))(ADDON, {})
	end)
	if not ok then
		failed = failed + 1
		print("FAIL " .. file .. ": " .. tostring(tests))
	else
		local names = {}
		for name in pairs(tests) do
			names[#names + 1] = name
		end
		table.sort(names)
		for _, name in ipairs(names) do
			local pok, err = pcall(tests[name], newT())
			if pok then
				passed = passed + 1
				print("PASS " .. file .. " " .. name)
			else
				failed = failed + 1
				print("FAIL " .. file .. " " .. name .. ": " .. tostring(err))
			end
		end
	end
end
print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
