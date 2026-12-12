local addonName, ns = ...

-- Missing keys fall back to the key itself, so untranslated strings stay readable.
ns.L = setmetatable({
	ADDON_TITLE = addonName,
}, {
	__index = function(_, key)
		return key
	end,
})
