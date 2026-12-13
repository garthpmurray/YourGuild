local function deepEq(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for k, v in pairs(a) do
		if not deepEq(v, b[k]) then
			return false
		end
	end
	for k in pairs(b) do
		if a[k] == nil then
			return false
		end
	end
	return true
end

-- Deterministic incompressible-ish payload so chunk counts are stable.
local function bigPayload(n)
	local seed, parts = 12345, {}
	for i = 1, n do
		seed = (seed * 1103515245 + 12345) % 2147483648
		parts[i] = string.char(33 + seed % 90)
	end
	return table.concat(parts)
end

local function codec(t)
	return t.load({ "YourGuild/Core/Codec.lua" }).Codec
end

return {
	test_roundtrip = function(t)
		local C = codec(t)
		local x = {
			t = "REC",
			d = "prof",
			o = "Player-1-ABC",
			ts = 12345,
			ok = true,
			no = false,
			data = { p = { [171] = { r = 300, m = 300 } }, list = { 1, 2, "three" } },
		}
		local got, err = C.Decode(C.Encode(x))
		t.eq(err, nil)
		x.v = C.PROTOCOL
		t.ok(deepEq(got, x), "roundtrip differs")
	end,

	test_chunks_fit = function(t)
		local C = codec(t)
		local chunks = C.Chunk(C.Encode({ blob = bigPayload(5000) }), "a1")
		t.ok(#chunks > 1, "expected multiple chunks")
		for _, c in ipairs(chunks) do
			t.ok(#c <= 255, "chunk too long: " .. #c)
		end
	end,

	test_two_digit_indexes_fit = function(t)
		local C = codec(t)
		local chunks = C.Chunk(C.Encode({ blob = bigPayload(4000) }), "zz9")
		t.ok(#chunks >= 10, "need >= 10 chunks, got " .. #chunks)
		for _, c in ipairs(chunks) do
			t.ok(#c <= 255, "chunk too long: " .. #c)
		end
		local r = C.NewReassembler()
		local out
		for _, c in ipairs(chunks) do
			out = r:Add("A", c, 0) or out
		end
		t.ok(out ~= nil, "did not reassemble")
	end,

	test_single_chunk = function(t)
		local C = codec(t)
		local enc = C.Encode({ a = 1 })
		local chunks = C.Chunk(enc, "x")
		t.eq(#chunks, 1)
		t.eq(chunks[1], "S" .. enc)
		t.eq(C.NewReassembler():Add("A", chunks[1], 0), enc)
	end,

	test_out_of_order = function(t)
		local C = codec(t)
		local enc = C.Encode({ blob = bigPayload(2000) })
		local chunks = C.Chunk(enc, "b2")
		local r, out = C.NewReassembler(), nil
		for i = #chunks, 1, -1 do
			local res = r:Add("A", chunks[i], 0)
			if i > 1 then
				t.eq(res, nil)
			else
				out = res
			end
		end
		t.eq(out, enc)
	end,

	test_senders_do_not_mix = function(t)
		local C = codec(t)
		local e1, e2 = C.Encode({ blob = bigPayload(1500) }), C.Encode({ blob = bigPayload(1600) })
		local c1, c2 = C.Chunk(e1, "id"), C.Chunk(e2, "id")
		local r = C.NewReassembler()
		local got = {}
		for i = 1, math.max(#c1, #c2) do
			if c1[i] then
				got.A = r:Add("A", c1[i], 0) or got.A
			end
			if c2[i] then
				got.B = r:Add("B", c2[i], 0) or got.B
			end
		end
		t.eq(got.A, e1)
		t.eq(got.B, e2)
	end,

	test_partial_expires = function(t)
		local C = codec(t)
		local enc = C.Encode({ blob = bigPayload(800) })
		local chunks = C.Chunk(enc, "p")
		t.ok(#chunks >= 3, "need >= 3 chunks, got " .. #chunks)
		local r = C.NewReassembler()
		t.eq(r:Add("A", chunks[1], 0), nil)
		t.eq(r:Add("A", chunks[2], 1), nil)
		-- after expiry the stale parts are gone: the remaining chunks alone cannot complete it
		t.eq(r:Add("A", chunks[3], 32), nil)
		for i = 4, #chunks do
			t.eq(r:Add("A", chunks[i], 33), nil)
		end
		-- a fresh full run still works
		local out
		for _, c in ipairs(chunks) do
			out = r:Add("A", c, 40) or out
		end
		t.eq(out, enc)
	end,

	test_slow_message_completes = function(t)
		local C = codec(t)
		local enc = C.Encode({ blob = bigPayload(14000) })
		local chunks = C.Chunk(enc, "s")
		t.ok(#chunks > 31 and #chunks <= C.MAX_PARTS, #chunks .. " chunks")
		local r, out = C.NewReassembler(), nil
		for i, c in ipairs(chunks) do
			out = r:Add("A", c, i) or out -- one a second: the whole takes longer than the timeout
		end
		t.eq(out, enc)
	end,

	test_malformed_chunks_ignored = function(t)
		local C = codec(t)
		local r = C.NewReassembler()
		for _, bad in ipairs({
			"",
			"Q123",
			"M",
			"Mid:x:3:abc",
			"Mid:4:3:abc",
			"Mid:0:3:abc",
			"Mid:1:0:abc",
			"Mid:1:3",
			"Mid:-1:2:z",
		}) do
			local ok, res = pcall(r.Add, r, "A", bad, 0)
			t.ok(ok, "raised on " .. bad)
			t.eq(res, nil)
		end
	end,

	test_newer_version = function(t)
		local C = codec(t)
		local LD = t.lib("LibDeflate")
		local enc = LD:EncodeForWoWAddonChannel(
			LD:CompressDeflate(t.lib("YourGuild-LibSerialize"):Serialize({ v = 2, t = "ANN" }))
		)
		local msg, err = C.Decode(enc)
		t.eq(msg, nil)
		t.eq(err, "newer")
	end,

	test_chunk_rejects_bad_ids = function(t)
		local C = codec(t)
		local big = bigPayload(1000)
		t.ok(not pcall(C.Chunk, big, "a:b"), "colon in id")
		t.ok(not pcall(C.Chunk, big, string.rep("x", 17)), "id over 16 bytes")
		t.ok(pcall(C.Chunk, big, string.rep("x", 16)), "16-byte id is fine")
	end,

	test_reassembler_caps = function(t)
		local C = codec(t)
		local r = C.NewReassembler()
		-- declared n > 64 is ignored outright
		t.eq(r:Add("A", "Mbig:1:65:x", 0), nil)
		t.eq(r:Add("A", "Mbig:65:65:x", 0), nil)
		t.eq(r:Add("A", "Mbig:1:64:x", 0), nil) -- 64 is allowed (pending)
		-- at most 8 pending ids per sender: the oldest is dropped
		local r2 = C.NewReassembler()
		for i = 1, 9 do
			r2:Add("A", "Mid" .. i .. ":1:2:a", i)
		end
		t.eq(r2:Add("A", "Mid1:2:2:b", 10), nil, "oldest id was evicted, so its tail cannot complete it")
		t.eq(r2:Add("A", "Mid9:2:2:b", 10), "ab", "newest id survives")
	end,

	test_decode_rejects_oversized_and_wrong_shape = function(t)
		local C = codec(t)
		local LD, LS = t.lib("LibDeflate"), t.lib("YourGuild-LibSerialize")
		local function enc(value)
			return LD:EncodeForWoWAddonChannel(LD:CompressDeflate(LS:Serialize(value)))
		end
		local msg, err = C.Decode(enc({ v = 1, pad = string.rep("a", 70000) }))
		t.eq(msg, nil)
		t.eq(err, "corrupt")
		msg, err = C.Decode(enc("just a string"))
		t.eq(msg, nil)
		t.eq(err, "corrupt")
		msg, err = C.Decode(enc({ t = "ANN" }))
		t.eq(msg, nil)
		t.eq(err, "corrupt")
	end,

	test_garbage = function(t)
		local C = codec(t)
		local msg, err = C.Decode("xyz")
		t.eq(msg, nil)
		t.eq(err, "corrupt")
	end,

	test_version_must_be_whole_and_positive = function(t)
		local C = codec(t)
		local LD, LS = t.lib("LibDeflate"), t.lib("YourGuild-LibSerialize")
		for _, v in ipairs({ 0, -1, 0.5, 0 / 0, -math.huge }) do
			local msg, err =
				C.Decode(LD:EncodeForWoWAddonChannel(LD:CompressDeflate(LS:Serialize({ v = v, t = "ANN" }))))
			t.eq(msg, nil, tostring(v))
			t.eq(err, "corrupt", tostring(v))
		end
	end,
}
