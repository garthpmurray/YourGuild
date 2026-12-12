local addonName, ns = ...
local TITLE = addonName

-- Missing keys fall back to the key itself, so untranslated strings stay readable.
ns.L = setmetatable({
	ADDON_TITLE = TITLE,
	IN_COMBAT = TITLE .. " can't open during combat.",
	SETTINGS = "Settings",
	MODULES = "Modules",
	MODULE_OFF_FMT = "%s is turned off. Use the gear to turn it on.", -- %s: the page title
	HELP_FMT = "%s toggles the window. %s <text> searches the guild directory.", -- %s: the slash command
	LAUNCHER_HINT = "Click to open or close.",
	TAB_TOOLTIP = TITLE .. ": guild professions",
	BINDING_TOGGLE = "Toggle " .. TITLE,
	RECIPE_FMT = "Recipe %d",
	PROFESSIONS = "Professions",
	CRAFTING = "Crafting",
	GATHERING = "Gathering",
	SECONDARY = "Secondary",
	RECIPES_KNOWN = "recipes known",
	WHO_CAN_MAKE = "Who can make…",
	GUILD_RECIPES = "Guild recipes",
	ONLY_YOU = "Only you",
	YOU_AND_ONE = "You and 1 other",
	YOU_AND_FMT = "You and %d others",
	ALL = "All professions",
	RECIPES = "Recipes",
	CRAFTERS = "Crafters",
	NO_RECIPES = "No recipes shared here yet.",
	SEARCH_HINT = "Search items and recipes",
	NO_RESULTS = "No recipe matches that.",
	NO_CRAFTER = "No known crafter",
	ONE_CRAFTER = "1 crafter",
	CRAFTERS_FMT = "%d crafters",
	KNOWN_FMT = "%d of %d recipes",
	GROUP_FMT = "%d of %d craftable", -- beside a group of recipes: how many someone in the guild can make
	REAGENT_FMT = "%d/%d", -- have / need
	REAGENTS = "Reagents",
	MADE_BY = "Made by",
	SOURCE_FMT = "%s, %s", -- profession, its group of recipes
	YOU = "You",
	NO_CRAFTER_WHY = "Nobody who shares their recipes can make this yet.",
	OTHER = "Other",
	CRAFTER_MORE_FMT = "%s +%d", -- a recipe's first crafter, and how many more there are
	ONLINE_AS_FMT = "online as %s",
	LAST_ONLINE_FMT = "last online %s ago",
	UPDATED_FMT = "updated %s ago",
	WHISPER = "Whisper",
	MAY_CRAFT_FMT = "May be able to craft: %s",
	MAY_CRAFT_MORE_FMT = "%s and %d more",
	PROFESSION_FMT = "Profession %d",
	UNKNOWN_MEMBER = "Unknown",
	AGE_UNDER_HOUR = "under 1h",
	AGE_HOURS_FMT = "%dh",
	AGE_DAYS_FMT = "%dd",
	CRAFTED_BY = "Crafted by",
	ONLINE = "online",
	OFFLINE = "offline",
	MORE_FMT = "and %d more",
	ALT_CLICK = "Alt-click to see and whisper crafters",
	TOOLTIP_SETTING = "Show crafters in item tooltips",
	NEWER_VERSION = "A guildmate runs a newer " .. TITLE .. ". Update the addon to keep syncing with them.",
}, {
	__index = function(_, key)
		return key
	end,
})
