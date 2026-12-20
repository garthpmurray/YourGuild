local _, ns = ...
-- Fixed text, for places that can't follow the player's guild; the window title uses the guild's real name.
local TITLE = "<Your Guild>"

-- Missing keys fall back to the key itself, so untranslated strings stay readable. Each feature addon has its own text.
ns.L = setmetatable({
	ADDON_TITLE = TITLE,
	IN_COMBAT = "The guild window can't open during combat.",
	SETTINGS = "Settings",
	GUILD_ADDONS = "Guild addons",
	USE_FMT = "Use %s", -- %s: a feature, such as Professions
	NO_FEATURES = "No features are turned on.\nPick some in the game's AddOns list, such as "
		.. TITLE
		.. " Professions.",
	NO_FEATURES_SHORT = "No features are turned on",
	MODULE_OFF_FMT = "%s is turned off. Use the gear to turn it on.", -- %s: the page title
	ALL_OFF = "Everything is turned off. Type /yg to open these settings and turn something on again.",
	HELP_FMT = "%s toggles the window. %s <text> searches the guild directory. %s users counts who has the addon.", -- %s: the slash command
	USERS_FMT = "Players in your guild who have used " .. TITLE .. ": %d",
	UPDATE_FMT = TITLE .. " %s is out. You have %s. Update it in the CurseForge app.", -- %s: version numbers
	HAS_ADDON = "Has used " .. TITLE,
	LAUNCHER_HINT = "Click to open or close.",
	MINIMAP = "Minimap",
	MINIMAP_ICON = "Show minimap icon",
	TAB_TOOLTIP = "Open the " .. TITLE .. " window",
	BINDING_TOGGLE = "Toggle window",
	YOU = "You",
	LAST_ONLINE_FMT = "last online %s ago",
	WHISPER = "Whisper",
	AGE_UNDER_HOUR = "under 1h",
	AGE_HOURS_FMT = "%dh",
	AGE_DAYS_FMT = "%dd",
	ONLINE = "online",
	OFFLINE = "offline",
	PROFESSION_FMT = "Profession %d", -- one the game gives no name for
	GUILD_CRAFTER = "Guild crafter",
	GUILD_CRAFTER_FMT = "Guild crafter: %s", -- %s: professions
	CHOSEN_FMT = "Your officers made you a guild crafter: %s",
	HELP = "Help",
	HELP_GENERAL = "General",
	HELP_OFFICERS = "Officers",
	-- Help: what you want to do, then how. {} is around the words you press or type.
	HELP_OPEN = "Open or close the window",
	HELP_OPEN_HOW = "{/yg}, the minimap icon, or the tab on the guild window",
	HELP_MINIMAP = "Move or hide the minimap icon",
	HELP_MINIMAP_HOW = "{Drag} it, or turn it off in the {settings}",
	HELP_FIND = "Find who can make something",
	HELP_FIND_HOW = "{/yg} and its name, such as {/yg silk bag}",
	HELP_USERS = "Count the players with the addon",
	HELP_USERS_HOW = "{/yg users}",
	HELP_SETTINGS = "Change settings",
	HELP_SETTINGS_HOW = "The {gear} in this corner",
	NEWER_VERSION = "A guildmate runs a newer " .. TITLE .. ". Update the addon to keep syncing with them.",
}, {
	__index = function(_, key)
		return key
	end,
})
