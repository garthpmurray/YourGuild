-- The Roster feature on the real core: joins, leaves, the welcome prompt, the page and choosing a main.
local helpers = ...
local env, ns, fire, flushTimers, check = helpers.env, helpers.ns, helpers.fire, helpers.flushTimers, helpers.check

local ME = "Player-1-00000001"
local members = {
	{ "Tester", ME, "Member", 30 },
	{ "Ann Vale", "Player-1-00000002", "Officer", 60 },
	{ "Bo Reed", "Player-1-00000003", "Member", 12 },
}
helpers.fake(env, "UnitGUID", function()
	return ME
end)
helpers.fake(env, "IsInGuild", function()
	return true
end)
helpers.fake(env, "GetGuildInfo", function()
	return "Night Watch"
end)
helpers.fake(env, "GetNumGuildMembers", function()
	return #members
end)
helpers.fake(env, "GetGuildRosterInfo", function(i)
	local m = members[i]
	return m[1], m[3], 1, m[4], "Mage", "Elwynn", "", "", true, nil, "MAGE", nil, nil, nil, nil, nil, m[2]
end)
helpers.fake(env.C_ClassColor, "GetClassColor", function()
	return { r = 0.2, g = 0.8, b = 1 }
end)
local toasts, sent = {}, {}
helpers.fake(ns.UI, "Toast", function(text)
	toasts[#toasts + 1] = text
end)
helpers.fake(env.C_ChatInfo, "SendChatMessage", function(text, kind)
	sent[#sent + 1] = { text, kind }
end)

-- The prompt's own time limit is kept apart: read() runs every other timer at once.
local timers, realAfter = {}, env.C_Timer.After
helpers.fake(env.C_Timer, "After", function(seconds, fn)
	if seconds == 30 then
		timers[#timers + 1] = fn
	else
		realAfter(seconds, fn)
	end
end)

local M = ns.Members
local function read()
	fire("GUILD_ROSTER_UPDATE")
	flushTimers("roster")
end

fire("PLAYER_GUILD_UPDATE", "player")
read()
check(#toasts == 0 and M.Welcome.Prompt() == nil, "the members already here are not announced")

local skin = ns.UI.Skin
helpers.fake(ns.UI, "Skin", function(kind)
	assert(kind ~= "Button", "skin fails")
end)
check(
	not pcall(M.Welcome.Offer, { "Cy Marsh" }) and M.Welcome.Prompt() == nil,
	"a prompt that fails half built is dropped"
)
helpers.fake(ns.UI, "Skin", skin)
M.Welcome.Cancel()

members[#members + 1] = { "Cy Marsh", "Player-1-00000004", "Initiate", 5 }
read()
local prompt = M.Welcome.Prompt()
check(prompt and prompt:IsShown(), "a new member opens the welcome prompt")
check(#toasts == 0, "and no second notice")
check(#sent == 0, "nothing is sent by itself")
members[#members + 1] = { "Di Fenn", "Player-1-00000005", "Initiate", 5 }
read()
helpers.fake(env.C_ChatInfo, "InChatMessagingLockdown", function()
	return true
end)
prompt.send.__scripts.OnClick(prompt.send)
check(#sent == 0 and prompt:IsShown(), "while the game blocks addon chat, the prompt stays")
helpers.fake(env.C_ChatInfo, "InChatMessagingLockdown", function()
	return false
end)
prompt.send.__scripts.OnClick(prompt.send)
check(
	#sent == 1 and sent[1][1] == "Welcome to the guild, Cy Marsh and Di Fenn!" and sent[1][2] == "GUILD",
	"one click welcomes everyone who is waiting, in guild chat"
)
check(not prompt:IsShown(), "and the prompt closes")

helpers.fake(env, "InCombatLockdown", function()
	return true
end)
members[#members + 1] = { "Ed Holt", "Player-1-00000006", "Initiate", 5 }
read()
check(not prompt:IsShown(), "in combat the prompt waits")
helpers.fake(env, "InCombatLockdown", function()
	return false
end)
fire("PLAYER_REGEN_ENABLED")
check(prompt:IsShown(), "and opens after the fight")
prompt.dismiss.__scripts.OnClick(prompt.dismiss)
check(not prompt:IsShown() and #sent == 1, "Not now sends nothing")

local over = true
timers = {}
prompt.IsMouseOver = function()
	return over
end
M.Welcome.Offer({ "Ed Holt" })
M.Welcome.Offer({ "Cy Marsh" })
over = false
timers[1]()
check(prompt:IsShown(), "another name starts the prompt's time again")
over = true
timers[2]()
check(prompt:IsShown() and #timers == 3, "it stays while the mouse is on it")
over = false
timers[3]()
check(not prompt:IsShown() and #sent == 1, "then closes by itself and sends nothing")

M.Welcome.Offer({ "Ed Holt" })
helpers.fake(env, "InCombatLockdown", function()
	return true
end)
local shown
prompt.text.SetText = function(_, text) -- the fake client keeps no text
	shown = text
end
M.Welcome.Offer({ "Cy Marsh" })
check(shown == "Welcome to the guild, Ed Holt and Cy Marsh!", "a prompt already open in a fight takes new names")
M.Welcome.Save(1, "Changed, {name}")
prompt.send.__scripts.OnClick(prompt.send)
check(#sent == 2 and sent[2][1] == shown, "a click sends exactly what the prompt shows")
M.Welcome.Save(1, ns.L.WELCOME_DEFAULT)
helpers.fake(env, "InCombatLockdown", function()
	return false
end)

ns.DB.Store("alts")["Player-1-00000002"] = { ts = 1, h = "x", data = { a = { "Player-1-00000003" } } }
table.remove(members, 2)
read()
read()
read()
check(#toasts == 1 and toasts[1] == ns.L.LEFT_FMT:format("Ann Vale"), "you get a notice of who left")
check(ns.DB.Store("alts")["Player-1-00000002"] == nil, "and what they shared is deleted")
local entry = M.Log.Entries()[1]
check(entry.kind == "left" and entry.name == "Ann Vale", "their name stays in the history")

ns.Core:ModuleDB("roster").welcome = false
members[#members + 1] = { "Gil Reed", "Player-1-00000008", "Initiate", 5 }
read()
check(
	toasts[2] == ns.L.JOINED_FMT:format("Gil Reed") and not prompt:IsShown(),
	"without the welcome prompt, a notice says who joined"
)
ns.Core:ModuleDB("roster").notices = false
members[#members + 1] = { "Flo Birch", "Player-1-00000007", "Initiate", 5 }
read()
check(#toasts == 2 and not prompt:IsShown(), "both can be turned off")
check(#sent == 2, "and none of it was sent to the guild")

ns.UI.Open("roster")
local view = ns.UI.BuildView("roster")
check(view.members:Lines()[1].kind == "member", "the page lists members")
view.SetFilter({ show = "history" })
check(view.history.frame:IsShown() and not view.members.frame:IsShown(), "the history takes the list's place")
check(view.history:Lines()[1].entry.name == "Flo Birch", "newest first")
view.SetFilter({ show = "all" })

local function click(row, button)
	row.__scripts.OnMouseDown(row, button)
end
helpers.fake(env, "IsModifiedClick", function()
	return false
end)
local row = view.members.rows[1]
local guid = row.line.guid
check(not view.panel.frame:IsShown(), "no player is open at first")
click(row, "LeftButton")
check(view.panel.frame:IsShown() and view.panel.guid == guid, "a click opens the player")
local told
local realChat = env.ChatFrameUtil
env.ChatFrameUtil = {
	ChooseBoxForSend = function()
		return {
			SetTellTarget = function(_, name)
				told = name
			end,
			SetChatType = function() end,
		}
	end,
	OpenChat = function(text)
		told = told .. "|" .. text
	end,
}
view.panel.whisper.__scripts.OnClick(view.panel.whisper)
env.ChatFrameUtil = realChat
check(told == row.line.member.name .. "|", "Whisper opens the chat box to them, with nothing in it")
view.panel.Draw(ME)
check(view.panel.addon:IsShown(), "the panel marks a player who has the addon")
check(view.panel.Draw("Player-1-00000007") and not view.panel.addon:IsShown(), "and not one who doesn't")

local FLO = "Player-1-00000007"
local profNames = { [182] = "Herbalism", [185] = "Cooking", [197] = "Tailoring", [333] = "Enchanting" }
local realName = env.C_TradeSkillUI.GetTradeSkillDisplayName
env.C_TradeSkillUI.GetTradeSkillDisplayName = function(line)
	return profNames[line]
end
ns.DB.Store("alts")[FLO] = { ts = 1, h = "x", data = { a = { ME } } }
read()
ns.Roster.Get(ME).profs, ns.Roster.Get(FLO).profs = { 182, 197 }, { 182, 333 }
ns.DB.Store("prof")[ME] = { ts = 1, h = "x", data = { p = { [197] = { r = 225, m = 300 } }, k = {} } }
ns.DB.Store("prof")[FLO] = { ts = 1, h = "x", data = { p = { [333] = { r = 180, m = 225 } }, k = {} } }
local function drawn(who)
	local crafts, height = {}, {}
	for _, r in ipairs(view.panel.chars) do
		r.crafts.SetText = function(_, text)
			r.text = text
		end
		r.SetHeight = function(_, h)
			r.tall = h
		end
	end
	view.panel.Draw(who)
	for _, r in ipairs(view.panel.chars) do
		if r:IsShown() then
			crafts[r.line], height[r.line] = r.text, r.tall
		end
	end
	return crafts, height
end
local fact
for _, f in ipairs(M.Lines.Facts(ME)) do
	fact = f[1] == ns.L.PROFESSIONS and f[2] or fact
end
check(fact == "Herbalism\nTailoring 225", "the details give a profession's level when it is known")
local crafts, height = drawn(ME)
check(crafts[FLO] == "Enchanting 180" and crafts[ME] == "", "an alt's row lists what it crafts, without gathering")
check(height[FLO] > height[ME], "and is taller for it")
crafts = drawn(FLO)
check(crafts[ME] == "Tailoring 225" and crafts[FLO] == "", "on the alt's own page, the main's row does")
env.C_TradeSkillUI.GetTradeSkillDisplayName = realName
ns.DB.Store("alts")[FLO], ns.DB.Store("prof")[ME], ns.DB.Store("prof")[FLO] = nil, nil, nil
read()
view.panel.Draw(guid)
click(row, "LeftButton")
check(not view.panel.frame:IsShown(), "a second click closes them")
local menu
helpers.fake(env, "UnitPopup_OpenMenu", function(which, context)
	menu = { which, context }
end)
helpers.fake(env.C_Club, "GetGuildClubId", function()
	return 7
end)
helpers.fake(env.C_Club, "GetClubMembers", function()
	return { 1 }
end)
helpers.fake(env.C_Club, "GetClubInfo", function()
	return { clubId = 7 }
end)
helpers.fake(env.C_Club, "GetMemberInfo", function()
	return { guid = guid, isSelf = false }
end)
click(row, "RightButton")
check(
	menu and menu[1] == "COMMUNITIES_GUILD_MEMBER" and menu[2].guid == guid,
	"a right click opens the game's own menu"
)
helpers.fake(env.C_ChatInfo, "InChatMessagingLockdown", function()
	return true
end)
click(row, "RightButton")
check(menu[1] == "FRIEND", "or the plain one when the guild's data isn't there")

local function marked()
	local out = {}
	for _, r in ipairs(view.members.rows) do
		if r:IsShown() and r.tabard:IsShown() then
			out[#out + 1] = r.line.guid
		end
	end
	return table.concat(out, " ")
end
local function crowns()
	local n = 0
	for _, r in ipairs(view.members.rows) do
		n = n + (r:IsShown() and r.crown:IsShown() and 1 or 0)
	end
	return n
end
check(crowns() == 0, "members have no crown")
ns.Crafters.Set(guid, 197, true)
check(marked() == "", "members can't choose guild crafters")
-- A list filed under Di Fenn, sent by Bo Reed.
local function passOn()
	local owner, data = "Player-1-00000005", { c = { [185] = { [ME] = { on = false, at = 1 } } } }
	local msg = { t = "REC", d = "crafters", o = owner, ts = env.GetServerTime(), h = ns.Sync.Hash(data), data = data }
	ns.SyncWiring.OnMessage("Bo Reed", msg)
	return ns.DB.Store("crafters")[owner] ~= nil
end
check(not passOn(), "or pass them on")
helpers.fake(env.C_GuildInfo, "GuildControlGetRankFlags", function()
	return { [22] = true }
end)
read()
check(crowns() == #view.members:Lines(), "a rank with officer rights has one, whatever it is called")
ns.UI.Open("roster", { show = view.members:Lines()[1].member.rankIndex })
check(crowns() == 0, "but not in the list of a single rank")
ns.UI.Open("roster", { show = "all" })
ns.Crafters.Set(guid, 197, true)
check(marked() == guid, "an officer's choice puts the tabard beside the name at once")
check(ns.DB.Store("crafters")[ME].data.c[197][guid].on, "and is saved to be shared")
check(passOn(), "officers can pass them on")
ns.Crafters.Set(guid, 197, false)
check(marked() == "", "and undoing it takes it away")

local level = view.headers.members.buttons[2]
level.__scripts.OnClick(level)
local first = view.members:Lines()[1].member.level
level.__scripts.OnClick(level)
check(first > view.members:Lines()[1].member.level, "a heading sorts, and turns the order around")
check(level.arrow:IsShown(), "with an arrow")
level.__scripts.OnClick(level)
check(not level.arrow:IsShown() and view.members:Lines()[1].guid == guid, "a third click goes back to the first order")

local area
for _, group in ipairs(ns.UI.SettingGroups()) do
	for _, r in ipairs(group.rows) do
		area = r.help and ns.UI.Widgets.makeTextFields(env.UIParent, r) or area
	end
end
check(area ~= nil, "the welcome messages are in the settings")
check(#area.boxes == 5, "a box each")
area.boxes[4].GetText = function()
	return "Hello {name}"
end
area.boxes[4].__scripts.OnTextChanged(area.boxes[4], true)
check(M.Welcome.Saved()[4] == "Hello {name}", "and saved as they are typed")
ns.Core:SetEnabled("roster", false)
check(not prompt:IsShown(), "turning the feature off closes the prompt")
members[#members + 1] = { "Hal Dunn", "Player-1-00000009", "Initiate", 5 }
read()
ns.Core:ModuleDB("roster").welcome = true
ns.Core:SetEnabled("roster", true)
check(M.Log.Entries()[1].name == "Hal Dunn", "who joined while it was off is found when it is back on")
check(not prompt:IsShown(), "but not offered a late welcome")
M.Welcome.Offer({ "Hal Dunn" })

helpers.fake(env, "IsInGuild", function()
	return false
end)
helpers.fake(env, "GetGuildInfo", function() end)
fire("PLAYER_GUILD_UPDATE", "player")
read()
check(not prompt:IsShown(), "leaving the guild closes the prompt")
view.SetFilter({ show = "all" })
check(
	view.members:Lines()[1].text == "You're not in a guild.",
	"without a guild the list says so, not that it is loading"
)
view.SetFilter({ show = "history" })
check(view.history:Lines()[1].text == "You're not in a guild.", "and so does the history")
