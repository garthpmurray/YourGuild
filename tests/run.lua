-- usage: luajit tests/run.lua [tests/unit/test_x.lua]   (run from the addon directory)
-- Each test file returns { name = function(t) ... end }. Exits 1 on any failure.
local env = dofile("tests/env.lua")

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
	t.lib = env.lib -- fetches a loaded library by LibStub name (to build wire data by hand)
	t.load = env.load -- runs addon files with one shared ns; env falls back to stubs, then Libs, then _G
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
		return assert(loadfile(file))("Hearthstead", {})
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
