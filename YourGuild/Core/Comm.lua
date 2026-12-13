local addonName, ns = ... -- luacheck: ignore 211

-- Guild transport: encode, chunk and send in order through ChatThrottleLib; reassemble and decode what arrives.
local Comm = { lastError = nil }
ns.Comm = Comm

local PREFIX = "YOURGUILD"
local QUEUE = "YourGuild"
local RETRY_HELD = 2 -- seconds between tries while addon messages are locked down
local BACKOFF = { 1, 2, 4, 8 } -- seconds before each retry of a throttled chunk, then drop
local MAX_QUEUED = 500 -- chunks held in memory; past this the oldest whole messages are dropped

local resultEnum = type(Enum) == "table"
		and type(Enum.SendAddonMessageResult) == "table"
		and Enum.SendAddonMessageResult
	or {}
local function enumValue(name, fallback)
	local v = resultEnum[name]
	return type(v) == "number" and v or fallback
end
local LOCKDOWN = enumValue("AddOnMessageLockdown", 11)
local THROTTLE = enumValue("AddonMessageThrottle", 3)

local queue = {} -- FIFO of { text, msg, tries }; the head stays until it is sent so order survives holds
local busy = false -- a send, or a retry wait, is outstanding
local token = 0 -- bumps to cancel a pending retry timer
local waiting = false -- a retry timer is pending (as opposed to a send in flight)
local counter = 0
local handler
local reassembler
local warnedNewer = false
local frame

local function nextId()
	counter = counter + 1
	local n, digits = counter, ""
	repeat
		local d = n % 36
		digits = ("0123456789abcdefghijklmnopqrstuvwxyz"):sub(d + 1, d + 1) .. digits
		n = math.floor(n / 36)
	until n == 0
	return digits
end

local function dropMessage(msg)
	local kept = {}
	for _, e in ipairs(queue) do
		if e.msg ~= msg then
			kept[#kept + 1] = e
		end
	end
	queue = kept
	msg.waiting = false
end

local pump

local function retryLater(seconds)
	busy = true
	waiting = true
	token = token + 1
	local mine = token
	C_Timer.After(seconds, function()
		if token == mine then
			busy, waiting = false, false
			pump()
		end
	end)
end

local function onResult(entry, didSend, result)
	busy = false
	if queue[1] ~= entry then -- dropped while in flight
		return pump()
	end
	if didSend then
		table.remove(queue, 1)
		entry.msg.waiting = queue[1] ~= nil and queue[1].msg == entry.msg
	elseif result == LOCKDOWN then
		return retryLater(RETRY_HELD)
	elseif result == THROTTLE and BACKOFF[entry.tries + 1] then
		entry.tries = entry.tries + 1
		return retryLater(BACKOFF[entry.tries])
	else
		Comm.lastError = result
		dropMessage(entry.msg)
	end
	pump()
end

function pump()
	local entry = queue[1]
	if busy or not entry then
		return
	end
	busy = true
	entry.msg.started = true
	ChatThrottleLib:SendAddonMessage("BULK", PREFIX, entry.text, "GUILD", nil, QUEUE, function(_, didSend, result)
		onResult(entry, didSend, result)
	end)
end

-- Returns { waiting = true until all of it is sent or dropped, cancel = fn() that takes it back unless part of it is out }.
function Comm.Send(msg)
	local chunks = ns.Codec.Chunk(ns.Codec.Encode(msg), nextId())
	if #chunks > ns.Codec.MAX_PARTS then -- every receiver would drop it
		Comm.lastError = "too large"
		return
	end
	local m = { waiting = true }
	function m.cancel()
		if m.waiting and not m.started then
			dropMessage(m)
		end
	end
	for _, text in ipairs(chunks) do
		queue[#queue + 1] = { text = text, msg = m, tries = 0 }
	end
	while #queue > MAX_QUEUED and queue[1] do
		dropMessage(queue[1].msg)
		Comm.lastError = "queue full"
	end
	pump()
	return m
end

function Comm.OnMessage(fn)
	handler = fn
end

local function onAddon(prefix, text, channel, sender)
	if
		issecretvalue
		and (issecretvalue(prefix) or issecretvalue(text) or issecretvalue(channel) or issecretvalue(sender))
	then
		return
	end
	if prefix ~= PREFIX or channel ~= "GUILD" or type(sender) ~= "string" then
		return
	end
	local encoded = reassembler:Add(sender, text, GetTime())
	if not encoded then
		return
	end
	local msg, err = ns.Codec.Decode(encoded)
	if err == "newer" and not warnedNewer then
		warnedNewer = true
		print(ns.L.NEWER_VERSION)
	end
	if msg and handler then
		handler(sender, msg)
	end
end

function Comm.Init()
	if frame then
		return
	end
	reassembler = ns.Codec.NewReassembler()
	C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
	frame = CreateFrame("Frame")
	frame:RegisterEvent("CHAT_MSG_ADDON")
	frame:RegisterEvent("ADDON_RESTRICTION_STATE_CHANGED")
	frame:SetScript("OnEvent", function(_, event, ...)
		if event == "CHAT_MSG_ADDON" then
			onAddon(...)
		elseif waiting then -- restriction changed: retry now instead of waiting out the timer
			token = token + 1
			busy, waiting = false, false
			pump()
		end
	end)
end
