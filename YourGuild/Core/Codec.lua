local addonName, ns = ... -- luacheck: ignore 211

-- Wire codec: table -> LibSerialize -> LibDeflate -> addon-channel-safe string, split into <= 255-byte chunks.
local Codec = { PROTOCOL = 1, MAX_PARTS = 64 } -- MAX_PARTS: declared chunks per message a receiver accepts
ns.Codec = Codec

local MAX = 255
local MAX_ID = 16 -- chunk id bytes
local MAX_PARTS = Codec.MAX_PARTS
local MAX_PENDING = 8 -- unfinished messages kept per sender
local MAX_RAW = 65536 -- decompressed bytes a receiver accepts
ns.LIBSERIALIZE = "YourGuild-LibSerialize" -- our private LibSerialize copy, also used by Sync
local LS = LibStub(ns.LIBSERIALIZE)
local LD = LibStub("LibDeflate")

function Codec.Encode(msg)
	local copy = {}
	for k, v in pairs(msg) do
		copy[k] = v
	end
	copy.v = Codec.PROTOCOL
	return LD:EncodeForWoWAddonChannel(LD:CompressDeflate(LS:Serialize(copy)))
end

function Codec.Decode(s)
	local ok, msg = pcall(function()
		local packed = LD:DecodeForWoWAddonChannel(s)
		local raw = packed and LD:DecompressDeflate(packed)
		if not raw or #raw > MAX_RAW then
			return nil
		end
		local good, value = LS:Deserialize(raw)
		return good and value or nil
	end)
	-- v is a whole number >= 1 (NaN and infinities fail % 1 == 0)
	if not ok or type(msg) ~= "table" or type(msg.v) ~= "number" or msg.v < 1 or msg.v % 1 ~= 0 then
		return nil, "corrupt"
	end
	if msg.v > Codec.PROTOCOL then
		return nil, "newer"
	end
	return msg
end

-- Single chunk: "S"..enc. Otherwise "M"<id>":"<i>":"<n>":"<part>, header counted at its widest (n's digit count).
function Codec.Chunk(encoded, id)
	assert(not id:find(":", 1, true) and #id <= MAX_ID, "bad chunk id")
	if #encoded + 1 <= MAX then
		return { "S" .. encoded }
	end
	local digits = 1
	while true do
		local size = MAX - (#id + 4 + 2 * digits) -- "M" id ":" i ":" n ":"
		local n = math.ceil(#encoded / size)
		if #tostring(n) <= digits then
			local chunks = {}
			for i = 1, n do
				chunks[i] = "M" .. id .. ":" .. i .. ":" .. n .. ":" .. encoded:sub((i - 1) * size + 1, i * size)
			end
			return chunks
		end
		digits = digits + 1
	end
end

-- Pending messages are keyed by sender, then id, so two senders reusing an id never mix.
function Codec.NewReassembler(timeout)
	timeout = timeout or 30
	local pending = {} -- [sender][id] = { n, got, parts, t = when its last chunk came, seq }
	local seq = 0
	local r = {}

	function r.Add(_, sender, chunk, now)
		if type(chunk) ~= "string" then
			return nil
		end
		for s, ids in pairs(pending) do
			for id, e in pairs(ids) do
				if now - e.t > timeout then
					ids[id] = nil
				end
			end
			if next(ids) == nil then
				pending[s] = nil
			end
		end
		if chunk:sub(1, 1) == "S" then
			return chunk:sub(2)
		end
		local id, i, n, part = chunk:match("^M([^:]+):(%d+):(%d+):(.*)$")
		i, n = tonumber(i), tonumber(n)
		if not (id and i and n and n >= 1 and n <= MAX_PARTS and i >= 1 and i <= n) then
			return nil
		end
		local ids = pending[sender] or {}
		pending[sender] = ids
		local e = ids[id]
		if not e or e.n ~= n then
			seq = seq + 1
			e = { n = n, got = 0, parts = {}, t = now, seq = seq }
			ids[id] = e
			local count, oldest = 0, nil
			for k, o in pairs(ids) do
				count = count + 1
				if not oldest or o.seq < ids[oldest].seq then
					oldest = k
				end
			end
			if count > MAX_PENDING then
				ids[oldest] = nil
			end
		end
		if not e.parts[i] then
			e.got = e.got + 1
		end
		e.parts[i] = part
		e.t = now -- a long message can take longer than the timeout to send
		if e.got < n then
			return nil
		end
		ids[id] = nil
		return table.concat(e.parts)
	end

	return r
end
