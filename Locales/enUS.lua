local addonName, ns = ...

-- Missing keys fall back to the key itself, so untranslated strings stay readable.
ns.L = setmetatable({
	ADDON_TITLE = addonName,
	IN_COMBAT = "Hearthstead can't open during combat.",
	SETTINGS = "Settings",
	MODULES = "Modules",
	HELP = "/hearthstead toggles the window. /hearthstead <text> searches the guild directory.",
	LAUNCHER_HINT = "Click to open or close.",
	TAB_TOOLTIP = "Hearthstead: guild professions",
	BINDING_TOGGLE = "Toggle Hearthstead",
	RECIPE_FMT = "Recipe %d",
	NEWER_VERSION = "A guildmate runs a newer Hearthstead. Update the addon to keep syncing with them.",
}, {
	__index = function(_, key)
		return key
	end,
})
