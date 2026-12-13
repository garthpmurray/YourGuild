local addonName, ns = ... -- luacheck: ignore 211

-- Generic sync engine. Pure: the bus, clock, random and timers come in through opts.
-- Each owner's record spreads by ANN/DIG, hash-then-pull and relay; the newest owner ts wins.
-- Replies are jittered and suppressed when someone else sends the equivalent first.
-- MAX_RECORD: serialized bytes of a received record's data; past it the record is neither stored nor relayed.
-- The largest record Professions' Scan can produce is about 15 KB (tests/unit/test_scan.lua checks).
local Sync = { MAX_RECORD = 16384 }
ns.Sync = Sync

local BUCKETS = 16
local MAX_LIST = 200 -- entries in a BKT list or PULL owner list, both sent and accepted
local MAX_QUEUE = 200 -- messages held while paused
local ANN_DEBOUNCE, LOGIN_ANN, LOGIN_DIG = 10, 5, 10
local JITTER_MIN, JITTER_MAX = 1, 6
local OWN_REC_MIN, OWN_REC_MAX = 1, 2 -- the owner answers first
local RELAY_REC_MIN, RELAY_REC_MAX, RELAY_PER_ONLINE = 2, 6, 1 / 30 -- relays spread wider in big guilds
local FUTURE = 600 -- a ts further ahead of our clock than this is forged or broken, and is ignored
local HEAL_EVERY = 60 -- seconds between owner self-heals, so a hostile peer can't make us loop
local NONE = -math.huge
local LS = LibStub(ns.LIBSERIALIZE) -- set by Codec.lua, which loads first
local LD = LibStub("LibDeflate")
local STABLE = { stable = true }

local function hex(s)
	return string.format("%08x", LD:Adler32(s))
end

-- Stable serialization sorts map keys, so equal contents hash equal whatever the insertion order.
function Sync.Hash(data)
	return hex(LS:SerializeEx(STABLE, data))
end

local bucketCache = {}
local function bucketOf(owner)
	local k = bucketCache[owner]
	if not k then
		k = LD:Adler32(owner) % BUCKETS + 1
		bucketCache[owner] = k
	end
	return k
end

-- Hash of a { [owner] = ts } bucket list: its sorted "owner:ts" strings.
local function listHash(l)
	local parts = {}
	for o, ts in pairs(l) do
		parts[#parts + 1] = o .. ":" .. ts
	end
	table.sort(parts)
	return hex(table.concat(parts, ","))
end

local function isNum(v)
	return type(v) == "number" and v > NONE and v < math.huge -- also rejects NaN
end

local function strNum(k, v)
	return type(k) == "string" and isNum(v)
end

local function numStr(k, v)
	return type(k) == "number" and type(v) == "string"
end

-- A table of at most MAX_LIST pairs, each passing check(k, v).
local function listOk(t, check)
	if type(t) ~= "table" then
		return false
	end
	local n = 0
	for k, v in pairs(t) do
		n = n + 1
		if n > MAX_LIST or not check(k, v) then
			return false
		end
	end
	return true
end

-- Sorted keys: Lua's pairs order varies between runs, and it decides which owner draws which jitter.
local function sortedKeys(t)
	local keys = {}
	for k in pairs(t) do
		keys[#keys + 1] = k
	end
	table.sort(keys)
	return keys
end

local function held(D, o)
	local r = D.store[o]
	return r and r.ts or NONE
end

-- Anyone may ask, and say what they hold, but only a trusted sender can announce or pass on a record.
local function trusted(D, guid)
	return not D.trusts or D.trusts(guid)
end

-- Takes back our REC about o if it is still in the send queue, which can be minutes long when a newcomer needs everything.
local function retract(D, o)
	if D.out[o] then
		D.out[o].cancel()
		D.out[o] = nil
	end
end

-- The only store writer: keeps the bucket index and cached bucket hashes in step.
local function put(D, o, r)
	retract(D, o)
	local k = bucketOf(o)
	D.store[o] = r
	D.members[k][o] = r and true or nil
	D.bh[k] = nil
end

local function bucketList(D, k)
	local l, n = {}, 0
	for o in pairs(D.members[k]) do
		l[o] = D.store[o].ts
		n = n + 1
	end
	if n > MAX_LIST then
		-- shortcut: sends the newest MAX_LIST only; reachable past ~3,200 owners (16 x 200), far over the guild cap
		local owners = {}
		for o in pairs(l) do
			owners[#owners + 1] = o
		end
		table.sort(owners, function(a, b)
			return l[a] > l[b]
		end)
		for i = MAX_LIST + 1, #owners do
			l[owners[i]] = nil
		end
	end
	return l
end

local function bucketHash(D, k)
	D.bh[k] = D.bh[k] or listHash(bucketList(D, k))
	return D.bh[k]
end

local function cancel(timers, key)
	if timers[key] then
		timers[key]()
		timers[key] = nil
	end
end

local Engine = {}
Engine.__index = Engine

-- opts = { self = guid, send = fn(msg) -> optional { waiting, cancel } as Comm.Send returns, now = fn() -> seconds, after = fn(seconds, fn) -> cancel,
--   random = fn() -> float in [0, 1) (math.random works), onlineCount = optional fn() -> online guildmates }
-- Without onlineCount the relay window assumes 1 online, i.e. 2-6 s.
-- accept = optional fn(owner) -> bool: false drops ANN/BKT entries and RECs about that owner (e.g. not on the roster).
function Sync.New(opts)
	return setmetatable({
		me = opts.self,
		send = opts.send,
		now = opts.now,
		random = opts.random,
		onlineCount = opts.onlineCount or function()
			return 1
		end,
		after = opts.after,
		accept = opts.accept,
		domains = {},
		queue = {},
		deferred = {}, -- timer callbacks that came due while paused
	}, Engine)
end

function Engine:AddDomain(name, spec)
	local D = {
		name = name,
		store = spec.store,
		onApply = spec.onApply,
		validate = spec.validate, -- optional fn(data) -> bool, run before a received record is stored or relayed
		trusts = spec.trusts, -- optional fn(guid) -> bool: whose word on this domain counts, for any owner's record
		members = {}, -- [bucket] = { [owner] = true }
		bh = {}, -- [bucket] = cached hash
		want = {}, -- [owner] = newest ts heard of that we don't hold
		pulls = {}, -- [owner] = true, waiting for the PULL timer
		recs = {}, -- [owner] = cancel, pending REC
		out = {}, -- [owner] = what send returned for our last REC
		bkts = {}, -- [bucket] = cancel, pending BKT
		retried = {}, -- [owner] = want ts already retried once
	}
	for k = 1, BUCKETS do
		D.members[k] = {}
	end
	for o in pairs(D.store) do
		D.members[bucketOf(o)][o] = true
	end
	self.domains[name] = D
end

-- Every engine timer goes through here. One that comes due while paused waits for Resume, then runs
-- after a fresh jitter (fixed delays get the default window), so queued messages can still suppress it.
function Engine:jitter(fn, lo, hi)
	lo, hi = lo or JITTER_MIN, hi or JITTER_MAX
	local live = true
	local function run()
		if not live then
			return
		elseif self.paused then
			if lo == hi then
				lo, hi = JITTER_MIN, JITTER_MAX
			end
			self.deferred[#self.deferred + 1] = function()
				self.after(lo + (hi - lo) * self.random(), run)
			end
		else
			live = false
			fn()
		end
	end
	local cancelTimer = self.after(lo + (hi - lo) * self.random(), run)
	return function()
		live = false
		cancelTimer()
	end
end

-- One retry per wanted ts: if a pulled record still hasn't come once every relay has had its turn, pull again. After
-- that nobody online has it (its owner logged off first, say): stop waiting, or we'd never relay the copy we do hold.
function Engine:recheck(D, owners)
	local wait = RELAY_REC_MAX + self.onlineCount() * RELAY_PER_ONLINE + 2
	self:jitter(function()
		for _, o in ipairs(owners) do
			local w = D.want[o]
			if w and w > held(D, o) and not D.pulls[o] then
				if D.retried[o] ~= w then
					D.retried[o] = w
					self:want(D, o, w)
				else
					D.want[o] = nil
				end
			end
		end
	end, wait, wait)
end

function Engine:announce(D)
	local r = D.store[self.me]
	if r then
		self.send({ t = "ANN", d = D.name, o = self.me, ts = r.ts, h = r.h })
	end
end

function Engine:future(ts)
	return ts > self.now() + FUTURE
end

-- Stores our own record at ts and announces it after the debounce.
function Engine:publish(D, ts, h, data)
	put(D, self.me, { ts = ts, h = h, data = data })
	cancel(D, "annTimer")
	D.annTimer = self:jitter(function()
		D.annTimer = nil
		self:announce(D)
	end, ANN_DEBOUNCE, ANN_DEBOUNCE)
end

-- A peer claims our own record at ts with hash h (nil from a BKT, which carries no hash). Unless it is ours,
-- republish ours above it, so a forged or stale copy can't outlive us.
function Engine:claim(D, ts, h)
	local r, now = D.store[self.me], self.now()
	if not r or ts < r.ts or h == r.h or (h == nil and ts == r.ts) or self:future(ts) then
		return
	end
	if D.healed and now - D.healed < HEAL_EVERY then
		return
	end
	D.healed = now
	self:publish(D, math.max(now, ts + 1), r.h, r.data)
end

-- Asks for owner o's record at ts or newer, batched into one jittered PULL. Our own only while we hold none (saved data
-- lost, or another computer): a guildmate's copy is then the only one left.
function Engine:want(D, o, ts)
	if o == self.me and D.store[o] then
		return
	elseif ts <= held(D, o) or self:future(ts) or (self.accept and not self.accept(o)) then
		return
	end
	D.want[o] = math.max(D.want[o] or NONE, ts)
	D.pulls[o] = true
	D.pullTimer = D.pullTimer
		or self:jitter(function()
			D.pullTimer = nil
			local list, sent = {}, {}
			for _, p in ipairs(sortedKeys(D.pulls)) do
				D.pulls[p] = nil
				if (D.want[p] or NONE) > held(D, p) then
					list[#list + 1] = p
					sent[#sent + 1] = p
				end
				if #list == MAX_LIST then
					self.send({ t = "PULL", d = D.name, o = list })
					list = {}
				end
			end
			if #list > 0 then
				self.send({ t = "PULL", d = D.name, o = list })
			end
			self:recheck(D, sent)
		end)
end

-- Sends our copy of o's record after a jitter, unless we know it is stale.
function Engine:offer(D, o)
	local r = D.store[o]
	if
		not r
		or not trusted(D, self.me)
		or D.recs[o]
		or (D.out[o] and D.out[o].waiting)
		or (D.want[o] or NONE) > r.ts
	then
		return
	end
	local lo, hi = OWN_REC_MIN, OWN_REC_MAX
	if o ~= self.me then
		lo, hi = RELAY_REC_MIN, RELAY_REC_MAX + self.onlineCount() * RELAY_PER_ONLINE
	end
	D.recs[o] = self:jitter(function()
		D.recs[o] = nil
		local cur = D.store[o]
		if cur then
			D.out[o] = self.send({ t = "REC", d = D.name, o = o, ts = cur.ts, h = cur.h, data = cur.data })
		end
	end, lo, hi)
end

local handle = {}

function handle.ANN(E, D, sender, m)
	local o = m.o
	if type(o) ~= "string" or not isNum(m.ts) or type(m.h) ~= "string" or not trusted(D, sender) then
		return
	elseif o == E.me and D.store[o] then
		return E:claim(D, m.ts, m.h)
	end
	E:want(D, o, m.ts)
end

function handle.DIG(E, D, _, m)
	local b = m.b
	if type(b) ~= "table" then
		return
	end
	for k = 1, BUCKETS do
		if type(b[k]) ~= "string" then
			return
		end
	end
	for k = 1, BUCKETS do
		if b[k] ~= bucketHash(D, k) and not D.bkts[k] then
			D.bkts[k] = E:jitter(function()
				D.bkts[k] = nil
				E.send({ t = "BKT", d = D.name, k = k, l = bucketList(D, k) })
			end)
		end
	end
end

function handle.BKT(E, D, sender, m)
	local k, l = m.k, m.l
	if type(k) ~= "number" or not D.members[k] or not listOk(l, strNum) then
		return
	end
	if trusted(D, sender) then
		if D.bkts[k] and listHash(l) == bucketHash(D, k) then
			cancel(D.bkts, k)
		end
		if l[E.me] then
			E:claim(D, l[E.me], nil)
		end
		for o, ts in pairs(l) do
			E:want(D, o, ts)
		end
	end
	for _, o in ipairs(sortedKeys(D.members[k])) do
		if (l[o] or NONE) < D.store[o].ts then
			E:offer(D, o)
		end
	end
end

function handle.PULL(E, D, _, m)
	if not listOk(m.o, numStr) then
		return
	end
	local suppressed = {}
	for _, o in ipairs(m.o) do
		if D.pulls[o] then
			D.pulls[o] = nil -- someone else asked first
			suppressed[#suppressed + 1] = o
		end
		E:offer(D, o)
	end
	if #suppressed > 0 then
		E:recheck(D, suppressed)
	end
end

function handle.REC(E, D, sender, m)
	local o, ts, h, data = m.o, m.ts, m.h, m.data
	if not trusted(D, sender) then
		return
	end
	if type(o) ~= "string" or not isNum(ts) or type(h) ~= "string" or type(data) ~= "table" or E:future(ts) then
		return
	elseif o == E.me and D.store[o] then
		return E:claim(D, ts, h)
	end
	if E.accept and not E.accept(o) then
		return
	end
	local mine = held(D, o)
	if ts < mine then
		return
	end
	if ts == mine then
		if h == D.store[o].h then
			cancel(D.recs, o) -- our copy is already out
			retract(D, o)
		end
		return -- equal ts: keep ours
	end
	local ok, s = pcall(LS.SerializeEx, LS, STABLE, data) -- a crafted payload could still fail to serialize
	if not ok or #s > Sync.MAX_RECORD or hex(s) ~= h or (D.validate and not D.validate(data)) then
		return
	end
	cancel(D.recs, o)
	put(D, o, { ts = ts, h = h, data = data })
	if (D.want[o] or NONE) <= ts then
		D.want[o] = nil
	end
	if D.onApply then
		D.onApply(o, data, ts)
	end
end

function Engine:Receive(sender, msg)
	if self.paused then
		local q = self.queue
		q[#q + 1] = { sender, msg }
		if #q > MAX_QUEUE then
			table.remove(q, 1)
		end
		return
	end
	if type(msg) ~= "table" or sender == self.me then
		return
	end
	local D, fn = self.domains[msg.d], handle[msg.t]
	if D and fn then
		fn(self, D, sender, msg)
	end
end

function Engine:SetOwn(domain, data)
	local D = self.domains[domain]
	local h = Sync.Hash(data)
	local r = D.store[self.me]
	if r and r.h == h then
		return
	end
	-- max() keeps ts rising past a stored ts from a skewed clock, and past a second change in the same second
	self:publish(D, math.max(self.now(), r and r.ts + 1 or NONE), h, data)
end

function Engine:Login()
	self:jitter(function()
		for _, D in pairs(self.domains) do
			self:announce(D)
		end
	end, LOGIN_ANN, LOGIN_ANN)
	self:jitter(function()
		for _, D in pairs(self.domains) do
			local b = {}
			for k = 1, BUCKETS do
				b[k] = bucketHash(D, k)
			end
			self.send({ t = "DIG", d = D.name, b = b })
		end
	end, LOGIN_DIG, LOGIN_DIG)
end

-- Forgets an owner who left. accept() is what keeps a relayed copy out, so one who comes back is welcome again.
function Engine:Drop(owner)
	for _, D in pairs(self.domains) do
		if D.store[owner] then
			put(D, owner, nil)
		end
		cancel(D.recs, owner)
		D.want[owner], D.pulls[owner] = nil, nil
	end
end

function Engine:Pause()
	self.paused = true
end

function Engine:Resume()
	self.paused = false
	local q = self.queue
	self.queue = {}
	for _, e in ipairs(q) do
		self:Receive(e[1], e[2])
	end
	-- after the queue, so the messages in it can still cancel these
	local deferred = self.deferred
	self.deferred = {}
	for _, fn in ipairs(deferred) do
		fn()
	end
end
