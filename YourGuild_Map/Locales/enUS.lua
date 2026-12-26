local _, ns = ...

-- This feature's own text; anything else comes from the core's.
ns.L = setmetatable({
	MAP = "Map",
	MAP_SETTING = "Show guildmates on the map, and show your guild where you are",
	LEVEL_FMT = "Level %d",
	PLACE_FMT = "%s  %.1f, %.1f", -- "Westfall  45.2, 61.0"
	-- Help
	HELP_MAP = "See guildmates on the map",
	HELP_MAP_HOW = "Use {OpenMap} or {MapUtils}. Your guild sees you too: to stop that, turn off sharing there, or Map in the {settings} if you use neither",
}, { __index = YourGuild.L })
