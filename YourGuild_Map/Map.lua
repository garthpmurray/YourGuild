local _, ns = ...
local L = ns.L
local Share, Dots = ns.Map.Share, ns.Map.Dots

-- The Map feature: guildmates on the map, whichever of OpenMap and MapUtils each of you uses.
local TICK = 2 -- seconds between looks at where you are
local ticker

local events = {}

if Dots.Wanted() then -- both load before us
	function events.CHAT_MSG_ADDON(_, ...)
		Dots.OnMessage(...)
	end
end

ns.Core:RegisterModule("map", {
	title = L.MAP,
	use = L.MAP_SETTING,
	events = events,
	onEnable = function()
		if ticker then -- still waiting to say you stopped
			ticker:Cancel()
		end
		ticker = C_Timer.NewTicker(TICK, Share.Tick)
		if Dots.Wanted() then
			C_ChatInfo.RegisterAddonMessagePrefix("MapUtils")
			C_ChatInfo.RegisterAddonMessagePrefix("OpenMapLoc")
			Dots.Start()
		end
	end,
	onDisable = function()
		ticker:Cancel()
		if not Share.Stop() then
			ticker = C_Timer.NewTicker(TICK, function()
				if Share.Stop() then
					ticker:Cancel()
				end
			end)
		end
		Dots.Stop()
	end,
	help = {
		column = 2,
		rows = { { "Interface\\Icons\\INV_Misc_Map_01", L.HELP_MAP, L.HELP_MAP_HOW } },
	},
})
