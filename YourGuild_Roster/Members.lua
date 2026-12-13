local _, ns = ...
-- Registers the Roster feature: watches the roster, tells you about changes and offers to welcome new members.
local L, Core = ns.L, ns.Core
local Log, Welcome, Page = ns.Members.Log, ns.Members.Welcome, ns.Members.Page

local NAME = "roster"

local function names(entries)
	local out = {}
	for i, entry in ipairs(entries) do
		out[i] = entry.name
	end
	return out
end

local function onRoster()
	if not Core:IsEnabled(NAME) then
		return
	end
	local db = Core:ModuleDB(NAME)
	local joined, left, watching = Log.Update()
	if db.notices then
		if #joined > 0 then
			print(L.JOINED_FMT:format(Welcome.Names(names(joined))))
		end
		if #left > 0 then
			print(L.LEFT_FMT:format(Welcome.Names(names(left))))
		end
	end
	-- People who joined while we were away may have been welcomed hours ago: those are offered in the list instead.
	if db.welcome and watching and #joined > 0 then
		Welcome.Offer(names(joined))
	end
	Page.Refresh()
end

ns.Roster.OnChange(onRoster)

local function toggle(label, key)
	return {
		label,
		function()
			return Core:ModuleDB(NAME)[key] ~= false
		end,
		function(on)
			Core:ModuleDB(NAME)[key] = on and true or false
		end,
	}
end

Core:RegisterModule(NAME, {
	defaults = { guilds = {}, messages = { L.WELCOME_DEFAULT }, welcome = true, notices = true },
	schema = 1,
	page = Page,
	events = { PLAYER_REGEN_ENABLED = Welcome.Show },
	onEnable = onRoster,
	onDisable = Welcome.Cancel,
	settings = { toggle(L.WELCOME_SETTING, "welcome"), toggle(L.NOTICE_SETTING, "notices") },
})
