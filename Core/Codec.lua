local addonName, ns = ... -- luacheck: ignore 211

-- Wire codec: table -> LibSerialize -> LibDeflate -> addon-channel-safe string, split into <= 255-byte chunks.
local Codec = { PROTOCOL = 1 }
ns.Codec = Codec

local MAX = 255
local LS = LibStub("Hearthstead-LibSerialize")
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
		if not raw then
			return nil
		end
		local good, value = LS:Deserialize(raw)
		return good and value or nil
	end)
	if not ok or type(msg) ~= "table" or type(msg.v) ~= "number" then
		return nil, "corrupt"
	end
	if msg.v > Codec.PROTOCOL then
		return nil, "newer"
	end
	return msg
end

-- Single chunk: "S"..enc. Otherwise "M"<id>":"<i>":"<n>":"<part>, header counted at its widest (n's digit count).
function Codec.Chunk(encoded, id)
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
	local pending = {} -- [sender][id] = { n, got, parts, t }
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
		if not (id and i and n and n >= 1 and i >= 1 and i <= n) then
			return nil
		end
		local ids = pending[sender] or {}
		pending[sender] = ids
		local e = ids[id]
		if not e or e.n ~= n then
			e = { n = n, got = 0, parts = {}, t = now }
			ids[id] = e
		end
		if not e.parts[i] then
			e.got = e.got + 1
		end
		e.parts[i] = part
		if e.got < n then
			return nil
		end
		ids[id] = nil
		return table.concat(e.parts)
	end

	return r
end
