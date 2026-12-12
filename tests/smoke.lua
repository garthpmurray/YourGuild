local helpers = ...
local ns, env, fire, flushTimers, check = helpers.ns, helpers.env, helpers.fire, helpers.flushTimers, helpers.check

-- Deterministic incompressible-ish payload so a message needs several chunks.
local function bigPayload(n)
	local seed, parts = 12345, {}
	for i = 1, n do
		seed = (seed * 1103515245 + 12345) % 2147483648
		parts[i] = string.char(33 + seed % 90)
	end
	return table.concat(parts)
end

-- Replaces ChatThrottleLib's addon send: the first `lockdownCount` attempts report lockdown (11), the rest succeed.
-- Returns the list of chunks that actually went out, in order.
local function fakeSend(lockdownCount)
	local sent, attempts = {}, 0
	env.ChatThrottleLib.SendAddonMessage = function(_, prio, prefix, text, chatType, target, _, callback, arg)
		attempts = attempts + 1
		local ok = attempts > lockdownCount
		if ok then
			sent[#sent + 1] = { prio = prio, prefix = prefix, text = text, chatType = chatType, target = target }
		end
		callback(arg, ok, ok and 0 or 11)
	end
	return sent
end

local function lockdown_retry()
	print("scenario lockdown_retry")
	ns.Comm.Init()
	local got = {}
	ns.Comm.OnMessage(function(sender, msg)
		got[#got + 1] = { sender = sender, msg = msg }
	end)
	local sent = fakeSend(2)
	local payload = bigPayload(1500)
	ns.Comm.Send({ t = "REC", d = "prof", blob = payload })
	check(#sent == 0, "nothing goes out while the first send reports lockdown")
	flushTimers("lockdown retry")
	check(#sent > 1, "message went out in several chunks after the retries")
	local ordered = true
	for i, c in ipairs(sent) do
		ordered = ordered and (i == 1 or c.text:match("^M[^:]+:(%d+):") == tostring(i))
		check(
			c.prio == "BULK" and c.prefix == "HEARTHSTEAD" and c.chatType == "GUILD",
			"chunk " .. i .. " uses BULK / HEARTHSTEAD / GUILD"
		)
	end
	check(ordered, "chunks went out in order despite the hold")
	for _, c in ipairs(sent) do
		fire("CHAT_MSG_ADDON", c.prefix, c.text, "GUILD", "Someone")
	end
	check(#got == 1, "message delivered exactly once")
	check(
		got[1] and got[1].sender == "Someone" and got[1].msg.blob == payload,
		"payload arrived intact from the sender"
	)

	-- a lockdown that ends by event, not by the 2 s timer
	sent = fakeSend(1)
	ns.Comm.Send({ t = "ANN", d = "prof" })
	check(#sent == 0, "second message held")
	fire("ADDON_RESTRICTION_STATE_CHANGED")
	check(#sent == 1, "restriction change retries the held chunk")
end

local function newer_nudge()
	print("scenario newer_nudge")
	local LD, LS = env.LibStub("LibDeflate"), env.LibStub("Hearthstead-LibSerialize")
	local text = "S" .. LD:EncodeForWoWAddonChannel(LD:CompressDeflate(LS:Serialize({ v = 2, t = "ANN" })))
	local printed = {}
	local realPrint = env.print
	env.print = function(...)
		printed[#printed + 1] = table.concat({ tostring((...)) }, " ")
	end
	fire("CHAT_MSG_ADDON", "HEARTHSTEAD", text, "GUILD", "Someone")
	fire("CHAT_MSG_ADDON", "HEARTHSTEAD", text, "GUILD", "Someone")
	env.print = realPrint
	local n = 0
	for _, line in ipairs(printed) do
		if line:find(ns.L.NEWER_VERSION, 1, true) then
			n = n + 1
		end
	end
	check(n == 1, "newer-version nudge printed exactly once")
end

-- A restriction event while a send is queued inside ChatThrottleLib (callback not yet fired) must not resend it.
local function async_restriction_event()
	print("scenario async_restriction_event")
	local pendingCallbacks, attempts = {}, {}
	env.ChatThrottleLib.SendAddonMessage = function(_, _, _, text, _, _, _, callback, arg)
		attempts[#attempts + 1] = text
		pendingCallbacks[#pendingCallbacks + 1] = function()
			callback(arg, true, 0)
		end
	end
	ns.Comm.Send({ t = "REC", d = "prof", blob = bigPayload(1500) })
	check(#attempts == 1, "first chunk handed to the throttle library")
	fire("ADDON_RESTRICTION_STATE_CHANGED")
	check(#attempts == 1, "restriction event does not resend the in-flight chunk")
	while #pendingCallbacks > 0 do
		table.remove(pendingCallbacks, 1)()
	end
	local seen, ordered = {}, true
	for i, text in ipairs(attempts) do
		seen[text] = (seen[text] or 0) + 1
		ordered = ordered and text:match("^M[^:]+:(%d+):") == tostring(i)
	end
	local dup = false
	for _, n in pairs(seen) do
		dup = dup or n > 1
	end
	check(#attempts > 1 and not dup, "each chunk sent exactly once")
	check(ordered, "chunks sent in order, one at a time")
end

lockdown_retry()
async_restriction_event()
newer_nudge()
