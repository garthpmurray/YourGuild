local FILES = { "YourGuild/Core/Codec.lua", "YourGuild/Core/Sync.lua" }
local D = "prof"

-- A virtual clock and a bus that hands each sent message straight to every other node.
local function world(t)
	local w = { now = 0, timers = {}, sent = {}, nodes = {} }
	w.Sync = t.load(FILES).Sync
	local seed = 1
	local function random()
		seed = (seed * 1103515245 + 12345) % 2147483648
		return seed / 2147483648
	end
	function w.after(seconds, fn)
		local timer = { at = w.now + seconds, fn = fn }
		w.timers[#w.timers + 1] = timer
		return function()
			timer.fn = nil
		end
	end
	function w.run(seconds)
		local stop = w.now + seconds
		while true do
			local best
			for _, timer in ipairs(w.timers) do
				if timer.fn and timer.at <= stop and (not best or timer.at < best.at) then
					best = timer
				end
			end
			if not best then
				break
			end
			w.now = best.at
			local fn = best.fn
			best.fn = nil
			fn()
		end
		w.now = stop
	end
	function w.node(guid, accept, validate)
		local n = { store = {} }
		n.e = w.Sync.New({
			self = guid,
			accept = accept,
			now = function()
				return w.now
			end,
			random = random,
			after = w.after,
			send = function(msg)
				w.sent[#w.sent + 1] = msg
				msg.from = guid
				for other, node in pairs(w.nodes) do
					if other ~= guid then
						node.e:Receive(guid, msg)
					end
				end
			end,
		})
		n.e:AddDomain(D, { store = n.store, validate = validate })
		w.nodes[guid] = n
		return n
	end
	function w.count(kind)
		local n = 0
		for _, msg in ipairs(w.sent) do
			if msg.t == kind then
				n = n + 1
			end
		end
		return n
	end
	function w.rec(owner, ts, data)
		data = data or { k = { [1] = { [100] = ts } } }
		return { t = "REC", d = D, o = owner, ts = ts, h = w.Sync.Hash(data), data = data }
	end
	return w
end

return {
	test_newest_wins = function(t)
		local w = world(t)
		local a = w.node("A")
		a.e:Receive("B", w.rec("B", 5))
		a.e:Receive("B", w.rec("B", 3))
		t.eq(a.store.B.ts, 5)
		a.e:Receive("C", w.rec("B", 5, { other = true }))
		t.eq(a.store.B.h, w.Sync.Hash({ k = { [1] = { [100] = 5 } } }), "equal ts keeps the stored copy")
	end,

	test_own_record_protected = function(t)
		local w = world(t)
		local a = w.node("A")
		a.e:SetOwn(D, { mine = 1 })
		local own = a.store.A
		a.e:Receive("B", w.rec("A", 999))
		t.eq(a.store.A, own, "REC about self from someone else is ignored")
		a.e:Receive("B", { t = "ANN", d = D, o = "A", ts = 999, h = "00000000" })
		a.e:Receive("B", { t = "BKT", d = D, k = 1, l = { A = 999 } })
		w.run(30)
		t.eq(w.count("PULL"), 0, "never pulls its own record")
	end,

	test_ann_triggers_pull_then_rec = function(t)
		local w = world(t)
		local a, b = w.node("A"), w.node("B")
		b.e:SetOwn(D, { x = 1 })
		w.run(60)
		t.eq(#w.sent, 3)
		t.eq(w.sent[1].t, "ANN")
		t.eq(w.sent[2].t, "PULL")
		t.eq(w.sent[3].t, "REC")
		t.eq(a.store.B.data.x, 1)
		t.eq(a.store.B.ts, b.store.B.ts)
	end,

	test_suppression = function(t)
		local w = world(t)
		local o = w.node("O")
		local missing = { w.node("N1"), w.node("N2"), w.node("N3") }
		o.e:SetOwn(D, { x = 1 })
		w.run(60)
		t.eq(w.count("PULL"), 1, "one PULL for three nodes missing the owner")
		t.eq(w.count("REC"), 1)
		for _, n in ipairs(missing) do
			t.eq(n.store.O.data.x, 1)
		end
	end,

	test_rejects_bad_records = function(t)
		local w = world(t)
		local a = w.node("A")
		a.e:Receive("B", w.rec("X", 5))
		local x = a.store.X
		local big = {}
		for i = 1, 201 do
			big["P" .. i] = 10
		end
		local bad = w.rec("Y", 9)
		bad.h = "deadbeef"
		local cases = {
			"not a table",
			{ t = "REC", d = D, o = 5, ts = 9, h = "x", data = {} },
			{ t = "REC", d = D, o = "Y", ts = "9", h = "x", data = {} },
			{ t = "REC", d = D, o = "Y", ts = 1 / 0, h = w.Sync.Hash({}), data = {} },
			{ t = "REC", d = D, o = "Y", ts = 9, h = w.Sync.Hash("s"), data = "s" },
			bad,
			{ t = "BKT", d = D, k = 1, l = big },
			{ t = "BKT", d = D, k = "1", l = { Y = 9 } },
			{ t = "BKT", d = D, k = 1.5, l = { Y = 9 } },
			{ t = "BKT", d = D, k = 1, l = { Y = "9" } },
			{ t = "ANN", d = D, o = "Y", ts = "9", h = "x" },
			{ t = "DIG", d = D, b = "x" },
			{ t = "DIG", d = D, b = { 1, 2, 3 } },
			{ t = "PULL", d = D, o = "X" },
			{ t = "PULL", d = D, o = { 5 } },
			{ t = "NOPE", d = D },
			{ t = "REC", d = "other", o = "Y", ts = 9 },
		}
		for _, msg in ipairs(cases) do
			a.e:Receive("B", msg)
		end
		w.run(60)
		t.eq(a.store.X, x, "stored record untouched")
		t.eq(a.store.Y, nil, "nothing accepted")
		t.eq(#w.sent, 0, "nothing answered")
	end,

	test_far_future_ts_rejected = function(t)
		local w = world(t)
		local a = w.node("A")
		a.e:Receive("B", w.rec("B", 5))
		w.now = 1000
		local far = 1000 + 601
		a.e:Receive("C", w.rec("B", far))
		t.eq(a.store.B.ts, 5, "a REC more than 10 minutes ahead is ignored")
		a.e:Receive("C", { t = "ANN", d = D, o = "B", ts = 9e15, h = "00000000" })
		a.e:Receive("C", { t = "BKT", d = D, k = 1, l = { B = far, X = far } })
		w.run(30)
		t.eq(w.count("PULL"), 0, "far-future ANN and BKT entries are ignored")
		a.e:Receive("N", { t = "PULL", d = D, o = { "B" } })
		w.run(30)
		t.eq(w.count("REC"), 1, "a forged far-future ANN does not stop us relaying our copy")
		a.e:Receive("C", w.rec("B", 1000 + 600))
		t.eq(a.store.B.ts, 1600, "10 minutes ahead is still accepted")
	end,

	test_owner_self_heal = function(t)
		local w = world(t)
		local a = w.node("A")
		a.e:SetOwn(D, { mine = 1 })
		w.run(30)
		local own = a.store.A
		local sent = #w.sent
		a.e:Receive("B", w.rec("A", own.ts + 10, { mine = 1 }))
		w.run(30)
		t.eq(#w.sent, sent, "a newer claim with our own hash changes nothing")
		a.e:Receive("B", w.rec("A", own.ts + 500, { forged = 1 }))
		t.eq(a.store.A.ts, own.ts + 501, "republished above the forged ts")
		t.eq(a.store.A.data, own.data, "with our own data")
		w.run(30)
		t.eq(w.sent[#w.sent].t, "ANN")
		t.eq(w.sent[#w.sent].ts, own.ts + 501, "and announced")
		local healed = a.store.A.ts
		a.e:Receive("B", { t = "ANN", d = D, o = "A", ts = healed + 5, h = "00000000" })
		t.eq(a.store.A.ts, healed, "at most one self-heal per 60 s")
		w.run(60)
		a.e:Receive("B", { t = "BKT", d = D, k = 1, l = { A = healed + 5 } })
		t.eq(a.store.A.ts, healed + 6, "a BKT entry above ours heals too, once the minute has passed")
		w.run(70)
		a.e:Receive("B", w.rec("A", a.store.A.ts - 1, { forged = 1 }))
		t.eq(a.store.A.ts, healed + 6, "an older claim is ignored")
	end,

	test_owner_answers_first = function(t)
		local w = world(t)
		local o, r1, r2 = w.node("O"), w.node("R1"), w.node("R2")
		o.e:SetOwn(D, { x = 1 })
		local rec = o.store.O
		for _, n in ipairs({ r1, r2 }) do
			n.e:Receive("O", { t = "REC", d = D, o = "O", ts = rec.ts, h = rec.h, data = rec.data })
		end
		w.timers = {} -- skip the owner's ANN; only the PULL matters here
		for _, n in ipairs({ o, r1, r2 }) do
			n.e:Receive("N", { t = "PULL", d = D, o = { "O" } })
		end
		w.run(60)
		t.eq(w.count("REC"), 1, "relays' RECs suppressed")
		t.eq(w.sent[1].from, "O", "owner's REC goes first")
	end,

	test_pause_holds_timers = function(t)
		local w = world(t)
		local a = w.node("A")
		a.e:Receive("B", w.rec("X", 5))
		a.e:SetOwn(D, { mine = 1 })
		a.e:Login()
		a.e:Receive("B", { t = "PULL", d = D, o = { "X" } })
		a.e:Pause()
		w.run(60)
		t.eq(#w.sent, 0, "nothing sent while paused")
		a.e:Resume()
		w.run(60)
		t.eq(w.count("REC"), 1)
		t.eq(w.count("DIG"), 1)
		t.ok(w.count("ANN") >= 1, "ANN sent after Resume")
	end,

	test_pause_queue_suppresses_deferred = function(t)
		local w = world(t)
		local a = w.node("A")
		a.e:Receive("B", w.rec("X", 5))
		a.e:Receive("B", { t = "PULL", d = D, o = { "X" } })
		a.e:Pause()
		w.run(60)
		a.e:Receive("C", w.rec("X", 5)) -- someone else answered while we were paused
		a.e:Resume()
		w.run(60)
		t.eq(#w.sent, 0, "queued REC cancels the deferred one")
	end,

	test_pull_retried_once = function(t)
		local w = world(t)
		local a = w.node("A")
		a.e:Receive("O", { t = "ANN", d = D, o = "O", ts = 5, h = "00000000" })
		a.e:Receive("N", { t = "PULL", d = D, o = { "O" } }) -- suppresses ours; no REC ever comes
		w.run(300)
		t.eq(w.count("PULL"), 1, "one retry PULL")
		t.eq(w.sent[1].o[1], "O")
	end,

	test_pause_queues = function(t)
		local w = world(t)
		local a = w.node("A")
		a.e:Pause()
		for i = 1, 201 do
			a.e:Receive("B", w.rec("P" .. i, 5))
		end
		t.eq(a.store.P2, nil, "not applied while paused")
		a.e:Resume()
		t.eq(a.store.P1, nil, "oldest dropped past 200 queued")
		t.eq(a.store.P2.ts, 5)
		t.eq(a.store.P201.ts, 5)
	end,

	test_drop = function(t)
		local w = world(t)
		local a = w.node("A")
		a.e:Receive("B", w.rec("X", 5))
		a.e:Receive("B", { t = "PULL", d = D, o = { "X" } })
		a.e:Drop("X")
		t.eq(a.store.X, nil)
		a.e:Receive("B", { t = "PULL", d = D, o = { "X" } })
		a.e:Receive("B", w.rec("X", 6))
		a.e:Receive("B", { t = "ANN", d = D, o = "X", ts = 9, h = "00000000" })
		a.e:Receive("B", { t = "BKT", d = D, k = 1, l = { X = 9 } })
		w.run(60)
		t.eq(#w.sent, 0, "dropped owner is not relayed or pulled")
		t.eq(a.store.X, nil, "a relayed copy is not taken back")
		a.e:Receive("X", { t = "ANN", d = D, o = "X", ts = 9, h = "00000000" })
		w.run(60)
		t.eq(w.sent[1].t, "PULL", "the owner's own ANN re-enables it")
		t.eq(w.sent[1].o[1], "X")
	end,

	test_login_learns_from_relay = function(t)
		local w = world(t)
		local holder = w.node("H")
		holder.e:Receive("X", w.rec("X", 5)) -- X itself is offline from here on
		holder.e:Receive("Y", w.rec("Y", 3))
		local fresh = w.node("N")
		fresh.e:Receive("Y", w.rec("Y", 7)) -- held from an earlier session; Y is offline too
		fresh.e:SetOwn(D, { n = 1 })
		fresh.e:Login()
		w.run(120)
		t.eq(fresh.store.X.ts, 5, "learned X from a relay")
		t.eq(holder.store.N.data.n, 1, "holder learned the newcomer")
		t.eq(holder.store.Y.ts, 7, "newcomer relayed its newer copy of Y")
	end,

	test_own_ts_skew = function(t)
		local w = world(t)
		local a = w.node("A")
		a.store.A = { ts = 1000, h = "00000000", data = {} }
		a.e:SetOwn(D, { x = 1 })
		t.eq(a.store.A.ts, 1001, "stored own ts in the future wins over now()")
		a.e:SetOwn(D, { x = 1 })
		t.eq(a.store.A.ts, 1001, "unchanged data keeps its ts")
	end,

	test_hash_ignores_insertion_order = function(t)
		local Sync = world(t).Sync
		local a, b = { k = {} }, { k = {} }
		for i = 1, 50 do
			a.k[i * 7] = i
		end
		for i = 50, 1, -1 do
			b.k[i * 7] = i
		end
		a.p, b.n = 1, 2
		b.p, a.n = 1, 2
		t.eq(Sync.Hash(a), Sync.Hash(b))
		t.ok(Sync.Hash(a):match("^%x%x%x%x%x%x%x%x$"), "8-digit hex")
	end,

	test_accept_filters_owners = function(t)
		local w = world(t)
		local a = w.node("A", function(o)
			return o ~= "GONE"
		end)
		a.e:Receive("B", w.rec("GONE", 5))
		t.eq(a.store.GONE, nil, "REC about an unaccepted owner is dropped")
		a.e:Receive("B", { t = "ANN", d = D, o = "GONE", ts = 5, h = "00000000" })
		a.e:Receive("B", { t = "BKT", d = D, k = 1, l = { GONE = 5, KEPT = 7 } })
		w.run(30)
		local pulled = {}
		for _, m in ipairs(w.sent) do
			for _, o in ipairs(m.t == "PULL" and m.o or {}) do
				pulled[o] = true
			end
		end
		t.ok(not pulled.GONE, "never pulls an unaccepted owner")
		t.ok(pulled.KEPT, "still pulls accepted owners from the same BKT")
		a.e:Receive("B", w.rec("OK", 5))
		t.eq(a.store.OK.ts, 5, "accepted owner applies")
	end,

	test_validate_and_size_cap = function(t)
		local w = world(t)
		local a = w.node("A", nil, function(data)
			return data.bad == nil
		end)
		a.e:Receive("B", w.rec("B", 5, { bad = true }))
		t.eq(a.store.B, nil, "a record the domain's validate rejects is not stored")
		a.e:Receive("N", { t = "PULL", d = D, o = { "B" } })
		w.run(30)
		t.eq(w.count("REC"), 0, "nor relayed")
		local pad = { pad = string.rep("x", w.Sync.MAX_RECORD) }
		a.e:Receive("B", w.rec("C", 5, pad))
		t.eq(a.store.C, nil, "a record over MAX_RECORD serialized bytes is dropped")
		a.e:Receive("B", w.rec("B", 6))
		t.eq(a.store.B.ts, 6, "a valid record still applies")
	end,
}
