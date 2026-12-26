local _, ns = ...

-- Tells the guild where you are, in OpenMap's message format: OpenMap and MapUtils both read it.
local Share = {}
ns.Map.Share = Share

local PREFIX = "OpenMapLoc"
local QUEUE = "YourGuildMap"
local MOVING, STILL = 10, 60 -- seconds between messages while you move, and while you don't
local SLOWEST = 30 -- while you move, however big the guild
local MOVED = 0.002 -- a smaller step on the zone's map doesn't count

local last -- { map, x, y, at } as last sent, while the guild has our place
local queued = false -- one is waiting to go out

local function usable(v)
	return v ~= nil and not issecretvalue(v)
end

-- False while OpenMap runs, as it sends your place itself if you let it, and when you turned sharing off in MapUtils.
function Share.Allowed()
	if C_AddOns.IsAddOnLoaded("OpenMap") then
		return false
	end
	if C_AddOns.IsAddOnLoaded("MapUtils") and type(MAUTTAB) == "table" then
		return MAUTTAB.GUILDMEMBERSHARE == nil or MAUTTAB.GUILDMEMBERSHARE == true
	end
	return true
end

-- Your zone's map and x, y on it; nil when the game won't say.
local function here()
	local map = C_Map.GetBestMapForUnit("player")
	if not map or not usable(map) then
		return
	end
	local position = C_Map.GetPlayerMapPosition(map, "player")
	if not position then
		return
	end
	local x, y = position:GetXY()
	if usable(x) and usable(y) and (x > 0 or y > 0) then
		return map, x, y
	end
end

-- The more are online, the less often each one sends.
local function movingGap()
	local _, online = GetNumGuildMembers()
	return math.min(math.max(MOVING, usable(online) and online / 5 or 0), SLOWEST)
end

local function send(text, done)
	ChatThrottleLib:SendAddonMessage("BULK", PREFIX, text, "GUILD", nil, QUEUE, done)
end

-- Takes your place off the guild's maps. False while messages are locked: `last` stays, so call it again later.
function Share.Stop()
	if last and C_ChatInfo.InChatMessagingLockdown() then
		return false
	end
	if last and IsInGuild() then
		send("L0")
	end
	last = nil
	return true
end

function Share.Tick()
	if not IsInGuild() or not Share.Allowed() or IsInInstance() then
		Share.Stop()
		return
	end
	if queued or C_ChatInfo.InChatMessagingLockdown() then
		return
	end
	local map, x, y = here()
	if not map then
		return
	end
	local now = GetTime()
	if last then
		local moved = map ~= last.map or math.abs(x - last.x) > MOVED or math.abs(y - last.y) > MOVED
		if now - last.at < (moved and movingGap() or STILL) then
			return
		end
	end
	local _, class = UnitClass("player")
	local level = UnitLevel("player")
	last = { map = map, x = x, y = y, at = now }
	queued = true
	send(
		("L1\t%d\t%.4f\t%.4f\t%s\t%d"):format(map, x, y, usable(class) and class or "", usable(level) and level or 0),
		function()
			queued = false
		end
	)
end
