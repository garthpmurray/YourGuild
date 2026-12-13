-- usage: luajit tests/sim.lua   (run from the addon directory)
-- Offline sync simulation: CLIENTS clients on one in-memory GUILD bus with a virtual clock.
-- Phase 1: owners A (first half) log in, 100 at a time over 10 minutes.
-- Phase 2: owners B (second half) log in while A logs out; B's last wave sees only B, so it learns A by relay.
-- Phase 3: A logs back in (half with changed records) while B logs out; A's last wave learns B by relay.
-- After each phase every online client must hold the newest ts of every owner within 15 virtual minutes.
local env = dofile("tests/env.lua")
local ns = env.load({ "YourGuild/Core/Codec.lua", "YourGuild/Core/Sync.lua" })
local Codec, Sync = ns.Codec, ns.Sync

local CLIENTS = 300
local WAVE = 100 -- clients logging in (or out) together
local PHASE = 600 -- seconds a phase's waves are spread over
local SPREAD = 30 -- seconds within a wave
local DEADLINE = 900 -- convergence limit after a phase's last login
local LATENCY_MAX = tonumber(arg and arg[1]) or 0.4 -- luajit tests/sim.lua [max latency s]
local LATENCY_MIN = LATENCY_MAX / 4
local MAX_BYTES = 25 * 1024 * 1024
local D = "prof"

math.randomseed(7)
local function uniform(a, b)
	return a + (b - a) * math.random()
end

-- Virtual clock: a binary heap of { at, seq, fn }.
local now, seq, heap = 0, 0, {}
local function before(x, y)
	return x.at < y.at or (x.at == y.at and x.seq < y.seq)
end
local function push(at, fn)
	seq = seq + 1
	local e = { at = at, seq = seq, fn = fn }
	heap[#heap + 1] = e
	local i = #heap
	while i > 1 and before(heap[i], heap[math.floor(i / 2)]) do
		local p = math.floor(i / 2)
		heap[i], heap[p] = heap[p], heap[i]
		i = p
	end
	return e
end
local function pop()
	local top, last = heap[1], table.remove(heap)
	if #heap > 0 then
		heap[1] = last
		local i = 1
		while true do
			local l, r, m = 2 * i, 2 * i + 1, i
			if heap[l] and before(heap[l], heap[m]) then
				m = l
			end
			if heap[r] and before(heap[r], heap[m]) then
				m = r
			end
			if m == i then
				break
			end
			heap[i], heap[m] = heap[m], heap[i]
			i = m
		end
	end
	return top
end
local function runUntil(t)
	while heap[1] and heap[1].at <= t do
		local e = pop()
		now = e.at
		if e.fn then
			e.fn()
		end
	end
	now = t
end

-- About 1.5 KB serialized: every profession plus learned recipes.
local function makeData(i, version)
	local data = { p = {}, k = {} }
	for s = 1, 4 do
		local skill = 160 + s * 7 + i % 5
		data.p[skill] = { r = (i * s + version) % 300, m = 300 }
		data.k[skill] = {}
		for _ = 1, 50 do
			data.k[skill][math.random(2000, 60000)] = math.random(0, 1) * math.random(2000, 60000)
		end
	end
	return data
end

local clients, online, onlineCount = {}, {}, 0
local stats = { msgs = 0, chunks = 0, bytes = 0, byType = {} }
local wire = {} -- encoded size and decoded copy per identical REC, so each record version compresses once

local function deliver(from, msg)
	local key = msg.t == "REC" and msg.o .. ":" .. msg.ts
	local w = wire[key or 0]
	if not w then
		local encoded = Codec.Encode(msg)
		w = { chunks = Codec.Chunk(encoded, "zz9"), msg = assert(Codec.Decode(encoded)) }
		if key then
			wire[key] = w
		end
	end
	local bytes = 0
	for _, chunk in ipairs(w.chunks) do
		assert(#chunk <= 255)
		bytes = bytes + #chunk
	end
	stats.msgs, stats.chunks, stats.bytes = stats.msgs + 1, stats.chunks + #w.chunks, stats.bytes + bytes
	stats.byType[msg.t] = (stats.byType[msg.t] or 0) + bytes
	push(now + uniform(LATENCY_MIN, LATENCY_MAX), function()
		for _, c in ipairs(clients) do -- index order keeps runs reproducible
			if online[c] and c ~= from then
				c.engine:Receive(from.guid, w.msg)
			end
		end
	end)
end

local function login(c)
	c.gen = c.gen + 1
	local gen = c.gen
	c.engine = Sync.New({
		self = c.guid,
		send = function(msg)
			deliver(c, msg)
		end,
		now = function()
			return now
		end,
		random = math.random,
		onlineCount = function()
			return onlineCount
		end,
		after = function(seconds, fn)
			local e = push(now + seconds, function()
				if c.gen == gen then
					fn()
				end
			end)
			return function()
				e.fn = nil
			end
		end,
	})
	c.engine:AddDomain(D, { store = c.store })
	c.engine:SetOwn(D, c.data)
	c.engine:Login()
	online[c] = true
	onlineCount = onlineCount + 1
end

local function logout(c)
	c.gen = c.gen + 1
	c.engine = nil
	online[c] = nil
	onlineCount = onlineCount - 1
end

for i = 1, CLIENTS do
	clients[i] = { guid = string.format("Player-4372-%08X", i * 7919), store = {}, gen = 0, data = makeData(i, 0) }
end
local half = CLIENTS / 2
local groupA, groupB = {}, {}
for i = 1, CLIENTS do
	table.insert(i <= half and groupA or groupB, clients[i])
end

-- Schedules fn(c) for each client in waves of WAVE, waves spread evenly over span, clients over SPREAD.
-- Returns the time of the last call.
local function waves(start, group, fn, span)
	local count = math.ceil(#group / WAVE)
	local last = start
	for i, c in ipairs(group) do
		local wave = math.floor((i - 1) / WAVE)
		local at = start + (count > 1 and wave * span / (count - 1) or 0) + uniform(0, SPREAD)
		last = math.max(last, at)
		push(at, function()
			fn(c)
		end)
	end
	return last
end

-- The newest ts of every owner that has published, taken from the owners' own stores.
local function converged(owners)
	for c in pairs(online) do
		for _, o in ipairs(owners) do
			local r = c.store[o.guid]
			if not r or r.ts ~= o.store[o.guid].ts then
				return false
			end
		end
	end
	return true
end

local function settle(name, lastLogin, owners)
	runUntil(lastLogin)
	local t = lastLogin
	while not converged(owners) do
		if t - lastLogin > DEADLINE then
			print(string.format("FAIL %s: not converged %d s after the last login", name, DEADLINE))
			os.exit(1)
		end
		t = t + 5
		runUntil(t)
	end
	local n = 0
	for _ in pairs(online) do
		n = n + 1
	end
	print(
		string.format("%s: %d online converged on %d owners %d s after the last login", name, n, #owners, t - lastLogin)
	)
	runUntil(t + 120) -- let leftover timers drain before the next phase
	return t + 120
end

local clock = os.clock()

local last = waves(0, groupA, login, PHASE)
local t = settle("phase 1", last, groupA)

-- Phase 2: B's waves at t and t+PHASE; A logs out between them, so B's last wave never sees an A client.
last = waves(t, groupB, login, PHASE)
waves(t + PHASE / 2, groupA, logout, PHASE / 2 - 2 * SPREAD)
t = settle("phase 2", last, clients)
for _, c in ipairs(groupA) do
	assert(not online[c], "A is offline by phase 2's end")
end

-- Phase 3: A returns, half of it with changed records; B logs out between A's waves.
for i, c in ipairs(groupA) do
	if i % 2 == 0 then
		c.data = makeData(i, 1)
	end
end
last = waves(t, groupA, login, PHASE)
waves(t + PHASE / 2, groupB, logout, PHASE / 2 - 2 * SPREAD)
t = settle("phase 3", last, clients)

local types = {}
for kind, bytes in pairs(stats.byType) do
	types[#types + 1] = string.format("%s %.0f KB", kind, bytes / 1024)
end
table.sort(types)
print(string.format("bytes %.2f MB (%s)", stats.bytes / 1048576, table.concat(types, ", ")))
print(
	string.format(
		"messages %d (%.1f per client), chunks %d (%.1f per client)",
		stats.msgs,
		stats.msgs / CLIENTS,
		stats.chunks,
		stats.chunks / CLIENTS
	)
)
print(string.format("%d clients, %.0f virtual s, %.1f real s", CLIENTS, t, os.clock() - clock))
if stats.bytes >= MAX_BYTES then
	print("FAIL bus bytes over budget")
	os.exit(1)
end
print("converged")
