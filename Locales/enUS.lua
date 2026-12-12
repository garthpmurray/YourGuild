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
	ALL = "All",
	RECIPES = "Recipes",
	CRAFTERS = "Crafters",
	NO_RECIPES = "No recipes shared here yet. Crafters shows who has the profession.",
	SEARCH = "Search",
	BROWSE = "Browse",
	SEARCH_HINT = "Search items and recipes",
	TYPE_MORE = "Type at least 2 letters of an item or recipe name.",
	NO_RESULTS = "No known guildmate can craft that.",
	REFINE_FMT = "Showing the first %d results. Refine your search.",
	ONLINE_AS_FMT = "online as %s",
	LAST_ONLINE_FMT = "last online %s ago",
	UPDATED_FMT = "updated %s ago",
	WHISPER = "Whisper",
	MAY_CRAFT_FMT = "May be able to craft: %s",
	MAY_CRAFT_MORE_FMT = "%s and %d more",
	RANK_FMT = "Rank %d",
	RECIPES_FMT = "%d recipes",
	PROFESSION_FMT = "Profession %d",
	UNKNOWN_MEMBER = "Unknown",
	AGE_UNDER_HOUR = "under 1h",
	AGE_HOURS_FMT = "%dh",
	AGE_DAYS_FMT = "%dd",
	TOOLTIP_FMT = "Guild crafters: %s",
	TOOLTIP_MORE_FMT = "%s (+%d)",
	TOOLTIP_SETTING = "Show crafters in item tooltips",
	NEWER_VERSION = "A guildmate runs a newer " .. TITLE .. ". Update the addon to keep syncing with them.",
}, {
	__index = function(_, key)
		return key
	end,
})
