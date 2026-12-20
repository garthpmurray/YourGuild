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

local function stop()
	Log.Pause()
	Welcome.Cancel()
end

local function onRoster()
	if not Core:IsEnabled(NAME) then
		return
	end
	if not IsInGuild() then -- no guild chat to welcome anyone in
		stop()
	end
	local db = Core:ModuleDB(NAME)
	local joined, left, watching = Log.Update()
	-- People who joined while we were away may have been welcomed hours ago: those are offered in the list instead.
	local offer = db.welcome and watching and #joined > 0
	if offer then
		Welcome.Offer(names(joined))
	end
	if db.notices then
		if #joined > 0 and not offer then -- the welcome prompt says so itself
			ns.UI.Toast(L.JOINED_FMT:format(Welcome.Names(names(joined))))
		end
		if #left > 0 then
			ns.UI.Toast(L.LEFT_FMT:format(Welcome.Names(names(left))))
		end
	end
	Page.Refresh()
end

local function onGameLog()
	Log.Read()
	Page.Refresh()
end

-- Listens from login on, not from loading: the alts index must hear of a change first, or we would draw the old one.
local listening = false
local function onEnable()
	if not listening then
		listening = true
		ns.Roster.OnChange(onRoster)
		ns.Crafters.OnChange(function()
			if Core:IsEnabled(NAME) then
				Log.Crafters()
				Page.Refresh()
			end
		end)
	end
	onRoster()
end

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
	members = true,
	events = { PLAYER_REGEN_ENABLED = Welcome.Show, GUILD_EVENT_LOG_UPDATE = onGameLog },
	onEnable = onEnable,
	onDisable = stop,
	settings = {
		toggle(L.NOTICE_SETTING, "notices"),
		toggle(L.WELCOME_SETTING, "welcome"),
		{ L.MESSAGES, Welcome.Saved, Welcome.Save, help = L.WELCOME_HELP, hint = L.WELCOME_HINT },
	},
	help = {
		column = 2,
		rows = {
			{ "Interface\\Icons\\INV_Scroll_03", L.HELP_SORT, L.HELP_SORT_HOW },
			{ "Interface\\Icons\\INV_Letter_15", L.HELP_MENU, L.HELP_MENU_HOW },
			{ "Interface\\Icons\\INV_Crown_01", L.HELP_MAIN, L.HELP_MAIN_HOW },
			{ "Interface\\Icons\\INV_Misc_Note_01", L.HELP_ALT, L.HELP_ALT_HOW },
			{ "Interface\\Icons\\INV_Misc_Book_09", L.HELP_LOG, L.HELP_LOG_HOW },
			{ "Interface\\Icons\\INV_Hammer_20", L.HELP_CRAFTER, L.HELP_CRAFTER_HOW, officers = true },
			{ "Interface\\Icons\\INV_Misc_Book_07", L.HELP_OFFICER_LOG, L.HELP_OFFICER_LOG_HOW, officers = true },
		},
	},
})
