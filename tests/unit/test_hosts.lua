-- The settings with a feature that has no page, such as Map.
local function load(t, on)
	local toasts = {}
	local modules = {
		{ name = "prof", spec = { page = { title = "Professions" } } },
		{ name = "map", spec = { title = "Map", use = "Show guildmates" } },
	}
	local ns = t.load({ "YourGuild/Locales/enUS.lua", "YourGuild/UI/Hosts.lua" }, nil, {
		Core = {
			Modules = function()
				return modules
			end,
			IsEnabled = function(_, name)
				return on[name] == true
			end,
			SetEnabled = function(_, name, value)
				on[name] = value
			end,
		},
	})
	ns.UI.Window = { Refresh = function() end }
	ns.UI.Toast = function(text)
		toasts[#toasts + 1] = text
	end
	return ns, toasts, modules
end

return {
	test_hosts_all_off_waits_for_the_last_feature = function(t)
		local ns, toasts = load(t, { prof = true, map = true })
		local groups = ns.UI.SettingGroups()
		groups[1].rows[1][3](false)
		t.eq(#toasts, 0, "the map still shares your place")
		groups[2].rows[1][3](false)
		t.eq(toasts[1], ns.L.ALL_OFF)
		groups[2].rows[1][3](true)
		t.eq(#toasts, 1)
	end,
	test_hosts_only_a_feature_without_a_page = function(t)
		local ns, _, modules = load(t, { map = true })
		table.remove(modules, 1)
		t.ok(ns.UI.AllOff(), "it opens the settings")
	end,
}
