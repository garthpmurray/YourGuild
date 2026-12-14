-- The core with no feature addon beside it: it must load, say so, and still pass guildmates' records along.
local helpers = ...
local env, ns, fire, flushTimers, check = helpers.env, helpers.ns, helpers.fire, helpers.flushTimers, helpers.check

local ME, PEER = "Player-1-00000001", "Player-1-00000002"
local guildName = nil
helpers.fake(env, "UnitGUID", function()
	return ME
end)
helpers.fake(env, "IsInGuild", function()
	return guildName ~= nil
end)
helpers.fake(env, "GetGuildInfo", function()
	return guildName
end)
helpers.fake(env, "GetNumGuildMembers", function()
	return 2
end)
helpers.fake(env, "GetGuildRosterInfo", function(i)
	local name, guid = i == 1 and "Tester" or "Peer Two", i == 1 and ME or PEER
	return name, nil, nil, nil, nil, nil, nil, nil, true, nil, nil, nil, nil, nil, nil, nil, guid
end)

local function relay()
	local outbox, rx = {}, ns.Codec.NewReassembler()
	env.ChatThrottleLib.SendAddonMessage = function(_, _, _, text, _, _, _, callback, arg)
		local encoded = rx:Add("me", text, 0)
		if encoded then
			outbox[#outbox + 1] = ns.Codec.Decode(encoded)
		end
		callback(arg, true, 0)
	end
	local n = 0
	local function deliver(msg)
		n = n + 1
		for _, text in ipairs(ns.Codec.Chunk(ns.Codec.Encode(msg), "t" .. n)) do
			fire("CHAT_MSG_ADDON", "YOURGUILD", text, "GUILD", "Peer-Two")
		end
	end
	guildName = "Night Watch"
	fire("GUILD_ROSTER_UPDATE")
	fire("GUILD_ROSTER_UPDATE")
	fire("PLAYER_GUILD_UPDATE", "player")
	flushTimers("login")

	local function record(ts, data)
		return { t = "REC", d = "prof", o = PEER, ts = ts, h = ns.Sync.Hash(data), data = data }
	end
	deliver(record(100, { p = "hostile", k = {} }))
	check(ns.DB.Store("prof")[PEER] == nil, "a malformed professions record is refused without the feature")
	local data = { p = { [164] = { r = 200, m = 300 } }, k = { [164] = { [1] = 100 } } }
	deliver(record(100, data))
	check(ns.DB.Store("prof")[PEER] ~= nil, "a professions record is kept without the feature")
	deliver({ t = "PULL", d = "prof", o = { PEER } })
	flushTimers("relay")
	local sent
	for _, msg in ipairs(outbox) do
		sent = msg.t == "REC" and msg.o == PEER and msg or sent
	end
	check(sent and sent.data.k[164][1] == 100, "and passed on to a guildmate who asks for it")
	check(ns.DB.Store("prof")[ME] == nil, "we share no professions of our own")
end

local function window()
	local texts, title = {}, nil
	local realCreate = env.CreateFrame
	env.CreateFrame = function(kind, name, ...)
		local f = realCreate(kind, name, ...)
		f.CreateFontString = function()
			local fs = realCreate("Frame")
			fs.SetText = function(_, text)
				texts[text] = true
			end
			return fs
		end
		if name == "YourGuildFrame" then
			f.SetTitle = function(_, text)
				title = text
			end
		end
		return f
	end
	ns.UI.Window.Reset()
	ns.UI.Toggle()
	check(env.YourGuildFrame:IsShown() and texts[ns.L.NO_FEATURES], "the window says how to get a feature")
	check(title == "<Night Watch>", "the title is the guild's name")
	local raised = false
	env.YourGuildFrame.Raise = function()
		raised = true
	end
	ns.UI.Open()
	check(raised, "opening it again brings it in front of the game's windows")
	ns.UI.OpenSettings()
	check(
		texts[ns.L.NO_FEATURES_SHORT] and title == "<Night Watch> " .. ns.L.SETTINGS,
		"settings open, with none to set"
	)
	guildName = nil
	fire("PLAYER_GUILD_UPDATE", "player")
	check(title == ns.L.ADDON_TITLE .. " " .. ns.L.SETTINGS, "leaving the guild changes the title")
	local said
	helpers.fake(env, "print", function(text)
		said = text
	end)
	env.SlashCmdList.YOURGUILD("Users")
	check(said == ns.L.USERS_FMT:format(1), "/yg users counts who has the addon")
	env.SlashCmdList.YOURGUILD("silk")
	check(env.YourGuildFrame:IsShown(), "a search with nothing to search opens the window")
	env.CreateFrame = realCreate
	ns.UI.Window.Reset()
end

local function brokenToast()
	local frame
	local skin, realCreate = ns.UI.Skin, env.CreateFrame
	env.CreateFrame = function(...)
		frame = realCreate(...)
		return frame
	end
	helpers.fake(ns.UI, "Skin", function()
		error("skin fails")
	end)
	check(not pcall(ns.UI.Toast, "lost") and not frame:IsShown(), "a notice that fails half built is dropped")
	helpers.fake(ns.UI, "Skin", skin)
	env.CreateFrame = realCreate
end

local function toast()
	local frame, text
	local realCreate = env.CreateFrame
	env.CreateFrame = function(...)
		local f = realCreate(...)
		frame = frame or f
		f.CreateFontString = function()
			text = realCreate("Frame")
			text.SetText = function(_, words)
				text.words = words
			end
			return text
		end
		return f
	end
	local fighting, realCombat, realAfter = false, env.InCombatLockdown, env.C_Timer.After
	local timers = {}
	helpers.fake(env, "InCombatLockdown", function()
		return fighting
	end)
	helpers.fake(env.C_Timer, "After", function(_, fn)
		timers[#timers + 1] = fn
	end)
	ns.UI.Toast("one")
	ns.UI.Toast("two")
	check(frame:IsShown() and text.words == "one", "a notice shows")
	fighting = true
	timers[1]()
	check(not frame:IsShown(), "goes away by itself, and the next one waits for the end of a fight")
	fighting = false
	frame.__scripts.OnEvent(frame, "PLAYER_REGEN_ENABLED")
	check(frame:IsShown() and text.words == "two", "then shows")
	timers[2]()
	check(not frame:IsShown() and #timers == 2, "until none are left")
	helpers.fake(env, "InCombatLockdown", realCombat)
	helpers.fake(env.C_Timer, "After", realAfter)
	env.CreateFrame = realCreate
end

local function settingsScroll()
	local scroll, page, height, width
	local realCreate, realGroups = env.CreateFrame, ns.UI.SettingGroups
	env.CreateFrame = function(kind, ...)
		local f = realCreate(kind, ...)
		if kind == "ScrollFrame" then
			scroll = f
			f.SetScrollChild = function(_, child)
				page = child
				child.SetHeight = function(_, h)
					height = h
				end
				child.SetWidth = function(_, w)
					width = w
				end
			end
		elseif kind == "CheckButton" then
			check(f.__parent == page, "a switch sits on the part that scrolls")
		end
		return f
	end
	ns.UI.SettingGroups = function()
		local groups = realGroups()
		return { groups[#groups], groups[#groups] }
	end
	ns.UI.Window.Reset()
	ns.UI.OpenSettings()
	check(height == 8 + 2 * (26 + 28 + 12), "the settings page is as tall as everything on it")
	scroll.__scripts.OnSizeChanged(scroll, 800)
	check(width == 800, "and as wide as the room there is")
	env.CreateFrame, ns.UI.SettingGroups = realCreate, realGroups
	ns.UI.Window.Reset()
end

local function minimap()
	local lib = env.LibStub("LibDBIcon-1.0")
	local button, db = lib:GetMinimapButton("YourGuild"), ns.DB.Root().settings.minimap
	check(button and button:IsShown(), "the minimap icon shows until it is turned off")
	check(button.db == db, "its position is saved with our settings")
	ns.UI.Init()
	check(lib:GetMinimapButton("YourGuild") == button, "a second start keeps the same icon")
	local groups = ns.UI.SettingGroups()
	local row = groups[#groups].rows[1]
	check(row[1] == ns.L.MINIMAP_ICON and row[2]() == true, "the settings end with its switch, on")
	row[3](false)
	check(not button:IsShown() and db.hide == true and row[2]() == false, "off hides it, and is saved")
	row[3](true)
	check(button:IsShown() and not db.hide and row[2]() == true, "on shows it again")
	local toggled
	local realToggle = ns.UI.Toggle
	ns.UI.Toggle = function()
		toggled = true
	end
	button.__scripts.OnClick(button, "LeftButton")
	ns.UI.Toggle = realToggle
	check(toggled, "a click opens or closes the window")
end

check(#ns.UI.PagedModules() == 0, "no feature is loaded")
relay()
window()
minimap()
settingsScroll()
brokenToast()
toast()
