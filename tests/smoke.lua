local helpers = ...
local ns, env, fire, flushTimers, check = helpers.ns, helpers.env, helpers.fire, helpers.flushTimers, helpers.check

-- Deterministic incompressible-ish payload so a message needs several chunks.
local function bigPayload(n)
	local seed, parts = 12345, {}
	for i = 1, n do
		seed = (seed * 1103515245 + 12345) % 2147483648
		parts[i] = string.char(33 + seed % 90)
	end
	return table.concat(parts)
end

-- Replaces ChatThrottleLib's addon send: the first `lockdownCount` attempts report lockdown (11), the rest succeed.
-- Returns the list of chunks that actually went out, in order.
local function fakeSend(lockdownCount)
	local sent, attempts = {}, 0
	env.ChatThrottleLib.SendAddonMessage = function(_, prio, prefix, text, chatType, target, _, callback, arg)
		attempts = attempts + 1
		local ok = attempts > lockdownCount
		if ok then
			sent[#sent + 1] = { prio = prio, prefix = prefix, text = text, chatType = chatType, target = target }
		end
		callback(arg, ok, ok and 0 or 11)
	end
	return sent
end

local function lockdown_retry()
	print("scenario lockdown_retry")
	local got = {}
	ns.Comm.OnMessage(function(sender, msg)
		got[#got + 1] = { sender = sender, msg = msg }
	end)
	local sent = fakeSend(2)
	local payload = bigPayload(1500)
	ns.Comm.Send({ t = "REC", d = "prof", blob = payload })
	check(#sent == 0, "nothing goes out while the first send reports lockdown")
	flushTimers("lockdown retry")
	check(#sent > 1, "message went out in several chunks after the retries")
	local ordered = true
	for i, c in ipairs(sent) do
		ordered = ordered and (i == 1 or c.text:match("^M[^:]+:(%d+):") == tostring(i))
		check(
			c.prio == "BULK" and c.prefix == "HEARTHSTEAD" and c.chatType == "GUILD",
			"chunk " .. i .. " uses BULK / HEARTHSTEAD / GUILD"
		)
	end
	check(ordered, "chunks went out in order despite the hold")
	for _, c in ipairs(sent) do
		fire("CHAT_MSG_ADDON", c.prefix, c.text, "GUILD", "Someone")
	end
	check(#got == 1, "message delivered exactly once")
	check(
		got[1] and got[1].sender == "Someone" and got[1].msg.blob == payload,
		"payload arrived intact from the sender"
	)

	-- a lockdown that ends by event, not by the 2 s timer
	sent = fakeSend(1)
	ns.Comm.Send({ t = "ANN", d = "prof" })
	check(#sent == 0, "second message held")
	fire("ADDON_RESTRICTION_STATE_CHANGED")
	check(#sent == 1, "restriction change retries the held chunk")
end

local function newer_nudge()
	print("scenario newer_nudge")
	local LD, LS = env.LibStub("LibDeflate"), env.LibStub("Hearthstead-LibSerialize")
	local text = "S" .. LD:EncodeForWoWAddonChannel(LD:CompressDeflate(LS:Serialize({ v = 2, t = "ANN" })))
	local printed = {}
	local realPrint = env.print
	env.print = function(...)
		printed[#printed + 1] = table.concat({ tostring((...)) }, " ")
	end
	fire("CHAT_MSG_ADDON", "HEARTHSTEAD", text, "GUILD", "Someone")
	fire("CHAT_MSG_ADDON", "HEARTHSTEAD", text, "GUILD", "Someone")
	env.print = realPrint
	local n = 0
	for _, line in ipairs(printed) do
		if line:find(ns.L.NEWER_VERSION, 1, true) then
			n = n + 1
		end
	end
	check(n == 1, "newer-version nudge printed exactly once")
end

-- A restriction event while a send is queued inside ChatThrottleLib (callback not yet fired) must not resend it.
local function async_restriction_event()
	print("scenario async_restriction_event")
	local pendingCallbacks, attempts = {}, {}
	env.ChatThrottleLib.SendAddonMessage = function(_, _, _, text, _, _, _, callback, arg)
		attempts[#attempts + 1] = text
		pendingCallbacks[#pendingCallbacks + 1] = function()
			callback(arg, true, 0)
		end
	end
	ns.Comm.Send({ t = "REC", d = "prof", blob = bigPayload(1500) })
	check(#attempts == 1, "first chunk handed to the throttle library")
	fire("ADDON_RESTRICTION_STATE_CHANGED")
	check(#attempts == 1, "restriction event does not resend the in-flight chunk")
	while #pendingCallbacks > 0 do
		table.remove(pendingCallbacks, 1)()
	end
	local seen, ordered = {}, true
	for i, text in ipairs(attempts) do
		seen[text] = (seen[text] or 0) + 1
		ordered = ordered and text:match("^M[^:]+:(%d+):") == tostring(i)
	end
	local dup = false
	for _, n in pairs(seen) do
		dup = dup or n > 1
	end
	check(#attempts > 1 and not dup, "each chunk sent exactly once")
	check(ordered, "chunks sent in order, one at a time")
end

-- Sync wiring ------------------------------------------------------------------------------

local ME, PEER = "Player-1-00000001", "Player-1-00000002"
local guild = { name = nil, members = {} } -- members = { { name, guid } }

local function fakeGuild(name, members)
	guild.name, guild.members = name, members or {}
	env.IsInGuild = function()
		return guild.name ~= nil
	end
	env.GetGuildInfo = function()
		return guild.name
	end
	env.GetNumGuildMembers = function()
		return #guild.members
	end
	env.GetGuildRosterInfo = function(i)
		local m = guild.members[i]
		return m.name, nil, nil, nil, nil, nil, nil, nil, not m.offline, nil, nil, nil, nil, nil, nil, nil, m.guid
	end
end

local function refreshRoster()
	fire("GUILD_ROSTER_UPDATE")
	fire("GUILD_ROSTER_UPDATE")
end

-- Everything we send goes to `outbox` as decoded messages; `deliver` plays a message in as if a guildmate sent it.
local function wire()
	local outbox, rx, n = {}, ns.Codec.NewReassembler(), 0
	env.ChatThrottleLib.SendAddonMessage = function(_, _, _, text, _, _, _, callback, arg)
		local encoded = rx:Add("me", text, 0)
		if encoded then
			outbox[#outbox + 1] = ns.Codec.Decode(encoded)
		end
		callback(arg, true, 0)
	end
	local function deliver(senderName, msg)
		n = n + 1
		for _, text in ipairs(ns.Codec.Chunk(ns.Codec.Encode(msg), "t" .. n)) do
			fire("CHAT_MSG_ADDON", "HEARTHSTEAD", text, "GUILD", senderName)
		end
	end
	return outbox, deliver
end

local function countOf(outbox, kind)
	local c = 0
	for _, m in ipairs(outbox) do
		c = c + (m.t == kind and 1 or 0)
	end
	return c
end

-- The stub "prof" module below owns the domain for the sync scenarios; professions_page turns the real module back on.
ns.Core:SetEnabled("professions", false)
local applied = {}
local professions = { k = { [185] = { [2550] = 6238 } } }
ns.Core:RegisterModule("prof", {
	sync = {
		domain = "prof",
		collect = function()
			return professions
		end,
		apply = function(owner, data, ts)
			applied[#applied + 1] = { owner = owner, data = data, ts = ts }
		end,
	},
})

local function no_guild_no_sends()
	print("scenario no_guild_no_sends")
	local outbox = wire()
	fakeGuild(nil)
	fire("PLAYER_GUILD_UPDATE", "player")
	ns.SyncWiring.Refresh("prof")
	fire("PLAYER_REGEN_DISABLED")
	fire("PLAYER_REGEN_ENABLED")
	flushTimers("no guild")
	check(#outbox == 0, "no addon messages sent while not in a guild")
	check(ns.DB.Store("prof") == nil, "no guild store")
end

local function two_peers_sync()
	print("scenario two_peers_sync")
	ns.Comm.OnMessage(ns.SyncWiring.OnMessage) -- an earlier scenario replaced the handler
	local outbox, deliver = wire()
	local roster = { { name = "Tester", guid = ME }, { name = "Peer Two", guid = PEER } }
	fakeGuild("Hearthfolk", roster)
	refreshRoster()
	check(ns.Roster.GuidByName("Peer-Two") == PEER, "roster resolves the peer")
	fire("PLAYER_GUILD_UPDATE", "player")
	flushTimers("login flow")
	check(countOf(outbox, "ANN") >= 1 and countOf(outbox, "DIG") >= 1, "login sends ANN and DIG")
	local store = ns.DB.Store("prof")
	check(store[ME] and store[ME].data == professions, "own record collected into the guild store")

	-- the peer announces; we pull and apply its record
	local peerData = { k = { [171] = { [3000] = 0 } } }
	local peerRec = { t = "REC", d = "prof", o = PEER, ts = 100, h = ns.Sync.Hash(peerData), data = peerData }
	deliver("Peer-Two", { t = "ANN", d = "prof", o = PEER, ts = 100, h = peerRec.h })
	flushTimers("pull")
	check(countOf(outbox, "PULL") >= 1, "we pull the peer's record") -- the harness also fires the retry timer
	deliver("Peer-Two", peerRec)
	check(store[PEER] and store[PEER].ts == 100, "peer record stored")
	check(applied[1] and applied[1].owner == PEER and applied[1].data.k[171], "module apply called")

	-- the peer pulls ours
	deliver("Peer-Two", { t = "PULL", d = "prof", o = { ME } })
	flushTimers("rec")
	check(countOf(outbox, "REC") == 1, "we answer the peer's pull with our record")

	-- unknown sender, own echo and departed owners never reach the store
	local before = #outbox
	local ghostData = { k = {} }
	local ghost =
		{ t = "REC", d = "prof", o = "Player-1-00000009", ts = 5, h = ns.Sync.Hash(ghostData), data = ghostData }
	deliver("Peer-Two", ghost)
	check(store["Player-1-00000009"] == nil, "REC about an owner off the roster is dropped")
	deliver("Stranger", { t = "REC", d = "prof", o = PEER, ts = 200, h = peerRec.h, data = peerData })
	check(store[PEER].ts == 100, "message from a sender not on the roster is dropped")
	deliver("Tester", { t = "ANN", d = "prof", o = PEER, ts = 300, h = "00000000" })
	flushTimers("echo")
	check(#outbox == before, "our own echoed message is ignored")

	-- combat pauses sync until it ends
	fire("PLAYER_REGEN_DISABLED")
	local changed = { k = { [185] = { [2550] = 6238, [2551] = 6239 } } }
	professions = changed
	ns.SyncWiring.Refresh("prof")
	flushTimers("paused")
	local held = countOf(outbox, "ANN")
	fire("PLAYER_REGEN_ENABLED")
	flushTimers("resumed")
	check(store[ME].data == changed, "Refresh stored the new record while paused")
	check(countOf(outbox, "ANN") > held, "announce goes out after combat ends")
	local annAt = countOf(outbox, "ANN")
	local locked = true
	helpers.fake(env.C_ChatInfo, "InChatMessagingLockdown", function()
		return locked
	end)
	fire("PLAYER_REGEN_ENABLED")
	professions = { k = {} }
	ns.SyncWiring.Refresh("prof")
	flushTimers("chat lockdown")
	check(countOf(outbox, "ANN") == annAt, "chat lockdown holds sync after combat ends")
	locked = false
	fire("ADDON_RESTRICTION_STATE_CHANGED") -- the harness fires poll timers at once, so end it by event
	check(countOf(outbox, "ANN") > annAt, "sync resumes once lockdown ends")

	-- disabling the module at runtime stops its domain; enabling brings it back
	ns.Core:SetEnabled("prof", false)
	flushTimers("disabled")
	local off = #outbox
	local appliedBefore = #applied
	professions = { k = { [197] = { [1] = 0 } } }
	ns.SyncWiring.Refresh("prof")
	deliver("Peer-Two", peerRec)
	flushTimers("disabled refresh")
	check(#outbox == off, "disabled module sends nothing")
	check(#applied == appliedBefore, "disabled module applies nothing")
	ns.Core:SetEnabled("prof", true)
	flushTimers("enabled")
	check(countOf(outbox, "ANN") > 0 and #outbox > off, "re-enabled module syncs again")
	check(ns.DB.Store("prof")[ME].data == professions, "re-enabled module collected its record")

	-- departure: the peer leaves the roster for two refreshes
	fakeGuild("Hearthfolk", { roster[1] })
	refreshRoster()
	check(store[PEER] == nil, "departed member's record removed")

	-- guild change: new guild, new stores
	fakeGuild("Other Guild", { roster[1] })
	fire("PLAYER_GUILD_UPDATE", "player")
	flushTimers("guild change")
	check(ns.DB.Store("prof")[PEER] == nil, "other guild does not see the first guild's data")
	check(ns.DB.Store("prof")[ME] ~= nil, "own record collected for the new guild")

	-- leaving the guild: nothing more goes out
	fakeGuild(nil)
	fire("PLAYER_GUILD_UPDATE", "player")
	local n = #outbox
	ns.SyncWiring.Refresh("prof")
	flushTimers("left guild")
	check(#outbox == n, "no sends after leaving the guild")

	-- no player GUID yet: no engine is built, so nothing is sent; it starts once the GUID is known
	local realGuid = env.UnitGUID
	helpers.fake(env, "UnitGUID", function() end)
	fakeGuild("Hearthfolk", { roster[1] })
	fire("PLAYER_GUILD_UPDATE", "player")
	ns.SyncWiring.Refresh("prof")
	flushTimers("no guid")
	check(#outbox == n, "no engine while the player GUID is unknown")
	helpers.fake(env, "UnitGUID", realGuid)
	fire("PLAYER_GUILD_UPDATE", "player")
	flushTimers("guid known")
	check(#outbox > n, "engine starts once the GUID is known")
end

-- Members who left while we were offline: purged after a complete roster read and on engine start, in every
-- sync module's store (disabled ones too), never after a partial read.
local function stale_purge()
	print("scenario stale_purge")
	wire()
	local GONE = "Player-1-00000099"
	ns.Core:RegisterModule("purgestub", { sync = { domain = "purgestub", collect = function() end } })
	ns.Core:SetEnabled("purgestub", false)
	local unreadable = { guid = "Player-1-00000098" } -- no name: the read is partial
	local members = { { name = "Tester", guid = ME }, { name = "Peer Two", guid = PEER }, unreadable }
	fakeGuild("Purgefolk", members)
	local function seed()
		for _, domain in ipairs({ "prof", "alts", "purgestub" }) do
			ns.DB.Store(domain)[GONE] = { ts = 1, h = "00000000", data = {} }
		end
		ns.DB.Store("prof")[PEER] = { ts = 1, h = "00000000", data = {} }
	end
	seed()
	refreshRoster()
	fire("PLAYER_GUILD_UPDATE", "player")
	flushTimers("partial roster")
	check(ns.DB.Store("prof")[GONE] ~= nil, "a partial roster read purges nothing")
	table.remove(members, 3)
	refreshRoster()
	check(ns.DB.Store("prof")[GONE] == nil, "first complete read purges an owner who is not on the roster")
	check(ns.DB.Store("alts")[GONE] == nil, "in every sync domain")
	check(ns.DB.Store("purgestub")[GONE] == nil, "including disabled modules' stores")
	check(ns.DB.Store("prof")[PEER] ~= nil and ns.DB.Store("prof")[ME] ~= nil, "members and I are kept")
	seed()
	ns.SyncWiring.Restart()
	flushTimers("restart")
	check(ns.DB.Store("prof")[GONE] == nil and ns.DB.Store("purgestub")[GONE] == nil, "engine start purges too")
	ns.Core:SetEnabled("purgestub", false)
end

-- A message no receiver would accept (more than Codec.MAX_PARTS chunks) is refused, not sent.
local function oversize_refused()
	print("scenario oversize_refused")
	local sent = fakeSend(0)
	ns.Comm.lastError = nil
	local seed, ids = 1, {}
	for i = 1, 4000 do
		seed = (seed * 1103515245 + 12345) % 2147483648
		ids[i] = seed -- whole 31-bit values: barely compress
	end
	ns.Comm.Send({ t = "REC", d = "prof", blob = ids })
	flushTimers("oversize")
	check(#sent == 0, "nothing goes out for a message over MAX_PARTS chunks")
	check(ns.Comm.lastError == "too large", "Comm.lastError says why")
	ns.Comm.Send({ t = "ANN", d = "prof" })
	flushTimers("after oversize")
	check(#sent == 1, "the next message still goes out")
	ns.Comm.lastError = nil
end

lockdown_retry()
async_restriction_event()
newer_nudge()
oversize_refused()
no_guild_no_sends()
two_peers_sync()
stale_purge()

-- UI window ---------------------------------------------------------------------------------

local viewFilters, proStub, focused = {}, nil, 0
local skinCallback, skinIds -- what the window handed EllesmereUI's RegisterSkin

local function stubPage()
	if proStub then
		return
	end
	proStub = true
	ns.Core:RegisterModule("pagestub", {
		page = {
			title = "Stub",
			build = function(parent)
				local view = { parent = parent }
				function view.SetFilter(filter)
					viewFilters[#viewFilters + 1] = filter
				end
				function view.Refresh() end
				function view.Focus()
					focused = focused + 1
				end
				return view
			end,
		},
	})
end

-- Enables exactly the named paged modules (the run registers several); returns a function that restores them.
local function onlyEnabled(...)
	local want, was = {}, {}
	for _, name in ipairs({ ... }) do
		want[name] = true
	end
	for _, m in ipairs(ns.Core:Modules()) do
		if m.spec.page then
			was[m.name] = ns.Core:IsEnabled(m.name)
			ns.Core:SetEnabled(m.name, want[m.name] == true)
		end
	end
	return function()
		for name, on in pairs(was) do
			ns.Core:SetEnabled(name, on)
		end
	end
end

-- Wraps CreateFrame so a scenario can see what the window makes. The fake's SetText, SetFrameLevel and GetText store nothing.
local function watchWindow()
	local seen = { templates = {}, strings = {}, gears = {}, made = {} }
	local realCreate = env.CreateFrame
	env.CreateFrame = function(kind, name, parent, template)
		seen.templates[#seen.templates + 1] = template
		if template == "ButtonFrameTemplate" and seen.noTemplate then
			error("template unavailable")
		end
		if template == "NineSlicePanelTemplate" and seen.noNine then
			error("template unavailable")
		end
		local f = realCreate(kind, name, parent, template)
		seen.made[#seen.made + 1] = { template, f }
		local make = f.CreateFontString
		f.CreateFontString = function(self, ...)
			local fs = make(self, ...)
			fs.SetText = function(_, text)
				fs.__text = text
			end
			seen.strings[#seen.strings + 1] = fs
			return fs
		end
		f.SetFrameLevel = function(_, level)
			f.__level = level
		end
		if kind == "Button" then
			f.SetEnabled = function(_, on)
				f.__enabled = on
			end
			f.SetText = function(_, text)
				f.__text = text
			end
			if not template then
				seen.gears[#seen.gears + 1] = f
			end
		end
		return f
	end
	seen.stop = function()
		env.CreateFrame = realCreate
	end
	return seen
end

local function textShown(seen, text)
	for _, fs in ipairs(seen.strings) do
		if fs.__text == text then
			return fs:IsShown()
		end
	end
end

-- The buttons the window labelled (its tabs), by label.
local function tabsByText(seen)
	local out = {}
	for _, pair in ipairs(seen.made) do
		if pair[2].__text then
			out[pair[2].__text] = pair[2]
		end
	end
	return out
end

local function standalone_window()
	print("scenario standalone_window")
	ns.UI.Window.Reset() -- the harness's own slash run already built the window
	stubPage()
	local restore = onlyEnabled("pagestub")
	local seen = watchWindow()
	seen.noTemplate = true
	focused = 0
	ns.UI.Init()
	ns.UI.Toggle()
	local frame = env.HearthsteadFrame
	seen.noTemplate = nil
	check(frame ~= nil and frame:IsShown(), "Toggle shows the window")
	local closeBtn = false
	for _, t in ipairs(seen.templates) do
		closeBtn = closeBtn or t == "UIPanelCloseButton"
	end
	check(closeBtn, "missing ButtonFrameTemplate falls back to a plain frame with a close button")
	local gear = seen.gears[1]
	check(gear ~= nil and gear.__level > 500, "the gear sits above Blizzard's border art")
	check(focused == 1, "Show focuses the page")
	local before = focused
	ns.UI.Open("pagestub", "bread")
	check(viewFilters[#viewFilters] == "bread", "Open passes the filter to the page's view")
	check(frame:IsShown() and focused == before + 1, "Open leaves the window shown and focuses the page")
	local view = ns.UI.BuildView("pagestub")
	check(view.parent:IsShown(), "the page shows")

	local checks = 0
	for _, t in ipairs(seen.templates) do
		checks = checks + (t == "UICheckButtonTemplate" and 1 or 0)
	end
	check(checks == 0, "settings are not built before they are asked for")
	ns.UI.OpenSettings()
	check(not view.parent:IsShown(), "OpenSettings hides the page")
	for _, t in ipairs(seen.templates) do
		checks = checks + (t == "UICheckButtonTemplate" and 1 or 0)
	end
	check(checks > 0, "OpenSettings shows the settings view")
	ns.UI.OpenSettings()
	check(view.parent:IsShown(), "a second OpenSettings returns to the page")
	gear.__scripts.OnClick(gear)
	check(not view.parent:IsShown(), "the gear opens the settings view")
	ns.UI.Open("pagestub")
	check(view.parent:IsShown(), "Open leaves the settings view")
	seen.stop()

	ns.UI.Toggle()
	check(not frame:IsShown(), "second Toggle hides the window")

	local said = {}
	local realPrint, realCombat = env.print, env.InCombatLockdown
	env.print = function(...)
		said[#said + 1] = tostring((...))
	end
	env.InCombatLockdown = function()
		return true
	end
	ns.UI.Toggle()
	ns.UI.Open("pagestub")
	ns.UI.OpenSettings()
	env.print, env.InCombatLockdown = realPrint, realCombat
	check(not frame:IsShown(), "nothing opens in combat")
	check(#said == 3 and said[1] == ns.L.IN_COMBAT, "combat attempts print IN_COMBAT once each")
	restore()
end

local function eui_settings_only()
	print("scenario eui_settings_only")
	stubPage()
	ns.UI.Window.Reset()
	local restore = onlyEnabled("pagestub")
	local calls, toggles = { registered = {}, opened = {} }, {}
	skinIds = {}
	local W = {}
	W.SectionHeader = function()
		return {}, 20
	end
	W.Toggle = function(_, _, label, _, get, set)
		toggles[label] = { get = get, set = set }
		return {}, 30
	end
	env.EllesmereUI = {
		RegisterPlugin = function(id, spec)
			calls.registered[#calls.registered + 1] = { id = id, spec = spec }
			return true
		end,
		OpenPlugin = function(id, key)
			calls.opened[#calls.opened + 1] = { id, key }
			return true
		end,
		RegisterSkin = function(id, fn)
			skinIds[#skinIds + 1] = id
			skinCallback = fn
		end,
		Widgets = W,
	}
	ns.UI.Init()
	ns.UI.Init()
	check(
		#calls.registered == 1 and calls.registered[1].id == "Hearthstead",
		"RegisterPlugin called once over two Init calls"
	)
	check(#skinIds == 1 and skinIds[1] == "Hearthstead", "RegisterSkin called once over two Init calls")
	local mods = calls.registered[1].spec.modules
	check(#mods == 1 and mods[1].key == "settings", "the only EllesmereUI module is settings")

	ns.UI.Open("pagestub", "iron")
	check(env.HearthsteadFrame:IsShown(), "Open shows the window, not EllesmereUI")
	check(#calls.opened == 0, "Open does not call OpenPlugin")
	check(viewFilters[#viewFilters] == "iron", "the filter reaches the page's view")
	ns.UI.OpenSettings()
	local o = calls.opened[1]
	check(
		#calls.opened == 1 and o[1] == "Hearthstead" and o[2] == "settings",
		"OpenSettings opens EllesmereUI's settings"
	)

	local parent = env.CreateFrame("Frame")
	mods[1].buildPage("Settings", parent, -10)
	local t = toggles.Stub
	check(t ~= nil, "settings page has a toggle for the stub module")
	check(t.get() == true, "toggle reads enabled")
	t.set(false)
	check(not ns.Core:IsEnabled("pagestub"), "toggle disables the module")
	t.set(true)
	check(ns.Core:IsEnabled("pagestub"), "toggle re-enables the module")
	check(toggles.alts == nil and toggles[ns.L.SETTINGS] == nil, "core modules get no toggle")

	local realCombat = env.InCombatLockdown
	env.InCombatLockdown = function()
		return true
	end
	ns.UI.OpenSettings()
	env.InCombatLockdown = realCombat
	check(#calls.opened == 1, "no OpenPlugin in combat")
	env.EllesmereUI = nil
	restore()
end

local function window_tabs()
	print("scenario window_tabs")
	stubPage()
	ns.UI.Window.Reset()
	local restore = onlyEnabled("pagestub")
	check(#ns.UI.Window.Tabs() == 0, "one enabled page gets no tabs")
	restore()
	restore = onlyEnabled("pagestub", "professions")
	local keys = ns.UI.Window.Tabs()
	local settings = false
	for _, key in ipairs(keys) do
		settings = settings or key == "settings"
	end
	check(#keys == 2 and not settings, "two enabled pages get a tab each and settings is not one")
	ns.UI.Window.Reset()
	local seen = watchWindow()
	ns.UI.Window.Show("pagestub")
	local other
	for _, m in ipairs(ns.UI.PagedModules()) do
		other = other or (m.name ~= "pagestub" and m.spec.page.title)
	end
	local buttons = tabsByText(seen)
	check(
		buttons.Stub.__enabled == false and buttons[other].__enabled == true,
		"the current page's tab is the disabled one"
	)
	buttons[other].__scripts.OnClick(buttons[other])
	check(buttons.Stub.__enabled == true and buttons[other].__enabled == false, "clicking the other tab flips them")
	seen.stop()
	restore()
end

local function settingRow(title)
	for _, r in ipairs(ns.UI.SettingRows()) do
		if r[1] == title then
			return r
		end
	end
end

local function window_module_off()
	print("scenario window_module_off")
	stubPage()
	ns.UI.Window.Reset()
	local restore = onlyEnabled("pagestub")
	local seen = watchWindow()
	local row = settingRow("Stub")
	ns.UI.Open("pagestub")
	local view = ns.UI.BuildView("pagestub")
	local off = ns.L.MODULE_OFF_FMT:format("Stub")
	check(view.parent:IsShown(), "the page shows")
	row[3](false)
	check(textShown(seen, off) == true, "turning the module off in settings shows the switched-off message")
	check(not view.parent:IsShown(), "and hides the page")
	local count = #viewFilters
	ns.UI.Open("pagestub", "copper")
	check(#viewFilters == count, "a filter for a switched-off page waits")
	local before = focused
	row[3](true)
	check(view.parent:IsShown() and textShown(seen, off) == false, "turning it on shows the page again")
	check(viewFilters[#viewFilters] == "copper", "and delivers the waiting filter")
	check(focused == before, "a module switch does not move the focus")
	seen.stop()
	restore()
end

local function gear_from_settings()
	print("scenario gear_from_settings")
	stubPage()
	ns.UI.Window.Reset()
	local restore = onlyEnabled()
	local seen = watchWindow()
	local first
	for _, m in ipairs(ns.Core:Modules()) do
		first = first or (m.spec.page and m)
	end
	local off = ns.L.MODULE_OFF_FMT:format(first.spec.page.title)
	ns.UI.Toggle()
	check(textShown(seen, off) == true, "with no module on, the window shows the first page's switched-off message")
	local gear = seen.gears[1]
	local mark = #seen.made
	gear.__scripts.OnClick(gear)
	local settingsPage = seen.made[mark + 1][2] -- the first frame made is the settings container
	check(settingsPage:IsShown(), "the gear opens the settings view")
	ns.Core:SetEnabled(first.name, true)
	mark = #seen.made
	gear.__scripts.OnClick(gear)
	local pageFrame = seen.made[mark + 1][2] -- the first frame made is the page's container
	check(not settingsPage:IsShown() and pageFrame:IsShown(), "the gear leaves settings for the page it came from")
	check(textShown(seen, off) == false, "and the switched-off message is gone")
	seen.stop()
	restore()
end

eui_settings_only()
standalone_window()
window_tabs()
window_module_off()
gear_from_settings()

local function madeWith(seen, template)
	local out = {}
	for _, pair in ipairs(seen.made) do
		if pair[1] == template then
			out[#out + 1] = pair[2]
		end
	end
	return out
end

local function window_skin()
	print("scenario window_skin")
	stubPage()
	local restore = onlyEnabled("pagestub", "professions")
	local forever_layout, calls
	env.NineSliceUtil = {
		ApplyLayoutByName = function(_, name)
			forever_layout = name
		end,
	}
	local function fakeSkin()
		calls = {}
		local S = {}
		for _, kind in ipairs({ "Shell", "CloseButton", "Tab", "SetTabSelection", "Checkbox", "Font" }) do
			calls[kind] = {}
			S[kind] = function(...)
				calls[kind][#calls[kind] + 1] = { ... }
			end
		end
		return S
	end
	-- Builds the window afresh; forever is what ForeverLookMajority says (nil: the call is missing).
	local function open(S, forever, noNine)
		ns.UI.Window.Reset()
		forever_layout = nil
		env.EllesmereUI = {}
		if forever ~= nil then
			env.EllesmereUI.ForeverLookMajority = function()
				return forever
			end
		end
		skinCallback(S)
		local seen = watchWindow()
		seen.noNine = noNine
		ns.UI.Open("pagestub")
		seen.stop()
		return seen
	end

	local seen = open(fakeSkin(), true)
	local frame = env.HearthsteadFrame
	check(#madeWith(seen, "ButtonFrameTemplate") == 0, "a skin gets a plain frame, not ButtonFrameTemplate")
	check(
		calls.Shell[1][1] == frame and calls.Shell[1][2].noBorder == true,
		"Forever style: the skin paints the shell without its own border"
	)
	check(#madeWith(seen, "NineSlicePanelTemplate") == 1, "Forever style: Blizzard's border frame is made")
	check(
		forever_layout == "ButtonFrameTemplateNoPortrait",
		"the border takes the ButtonFrameTemplateNoPortrait layout"
	)
	local close = madeWith(seen, "UIPanelCloseButton")[1]
	check(calls.CloseButton[1][1] == close, "the close button goes through the skin")
	check(close.__level == 510 and seen.gears[1].__level == 510, "close button and gear sit above the border")
	check(#calls.Tab == 2 and #calls.Font > 0, "tabs and the title go through the skin")
	local tabs = tabsByText(seen)
	check(#madeWith(seen, "UIPanelButtonTemplate") == 0, "a skinned tab is a plain button, not UIPanelButtonTemplate")
	check(tabs.Stub.__enabled == false, "the current page's tab is the disabled one")
	local picked = {}
	for _, c in ipairs(calls.SetTabSelection) do
		picked[#picked + 1] = c[2] and c[1] or nil
	end
	check(
		#calls.SetTabSelection == 2 and #picked == 1 and picked[1] == tabs.Stub,
		"the skin is told the Stub tab is selected"
	)
	local title
	for _, fs in ipairs(seen.strings) do
		title = title or (fs.__text == ns.L.ADDON_TITLE and fs)
	end
	check(title and title.__parent.__level == 510, "the title sits above the border")
	ns.UI.Open("settings")
	check(#calls.Checkbox > 0, "settings checkboxes go through the skin")

	seen = open(fakeSkin(), false)
	check(not calls.Shell[1][2].noBorder, "Forever style off: the skin paints its own border")
	check(#madeWith(seen, "NineSlicePanelTemplate") == 0, "Forever style off: no Blizzard border frame")
	seen = open(fakeSkin(), nil)
	check(not calls.Shell[1][2].noBorder, "no ForeverLookMajority: the skin paints its own border")
	check(#madeWith(seen, "NineSlicePanelTemplate") == 0, "no ForeverLookMajority: no Blizzard border frame")

	open(fakeSkin(), true, true)
	check(not calls.Shell[1][2].noBorder, "border frame fails: the skin keeps its own border")
	check(env.HearthsteadFrame:IsShown(), "border frame fails: the window still shows")

	seen = open(nil, true)
	check(#madeWith(seen, "ButtonFrameTemplate") == 1, "skins off: the window uses ButtonFrameTemplate")
	env.EllesmereUI, env.NineSliceUtil = nil, nil
	ns.UI.Window.Reset()
	restore()
end

window_skin()

local function window_position()
	print("scenario window_position")
	stubPage()
	local restore = onlyEnabled("pagestub")
	local points, userPlaced, stops = {}, {}, 0
	local realCreate = env.CreateFrame
	env.CreateFrame = function(kind, name, ...)
		local f = realCreate(kind, name, ...)
		if name == "HearthsteadFrame" then
			f.SetPoint = function(_, ...)
				points[#points + 1] = { ... }
			end
			f.StopMovingOrSizing = function()
				stops = stops + 1
			end
			f.SetUserPlaced = function(_, on)
				userPlaced[#userPlaced + 1] = on
			end
		end
		return f
	end
	local settings = ns.DB.Root().settings
	settings.window = nil
	ns.UI.Window.Reset()
	ns.UI.Window.Show()
	local frame = env.HearthsteadFrame
	check(points[#points][1] == "CENTER", "no saved position: the window opens centred")
	frame.GetPoint = function()
		return "TOPLEFT", nil, "TOPLEFT", 40, -60
	end
	frame.__scripts.OnDragStop(frame)
	local w = settings.window
	check(
		w and w.point == "TOPLEFT" and w.relPoint == "TOPLEFT" and w.x == 40 and w.y == -60,
		"a drag stop saves the four values"
	)
	check(userPlaced[#userPlaced] == false, "a drag stop clears the client's own placement")
	ns.UI.Window.Reset()
	points = {}
	ns.UI.Window.Show()
	local p = points[#points]
	check(
		p[1] == "TOPLEFT" and p[3] == "TOPLEFT" and p[4] == 40 and p[5] == -60,
		"the next build uses the saved position"
	)
	check(p[2] == env.UIParent, "the saved position is relative to UIParent")
	settings.window = nil
	stops = 0
	local shown = env.HearthsteadFrame
	shown.GetPoint = function()
		return "BOTTOM", nil, "BOTTOM", 7, 8
	end
	shown.__scripts.OnHide(shown)
	check(stops == 1, "hiding the window ends a drag in progress")
	check(
		settings.window and settings.window.point == "BOTTOM" and settings.window.y == 8,
		"hiding the window saves its position"
	)
	for _, bad in ipairs({
		{ 5, {}, "x" },
		{ point = "NOWHERE", relPoint = "CENTER", x = 1, y = 1 },
		{ point = "TOP", relPoint = "TOP", x = 0 / 0, y = 1 },
	}) do
		settings.window = bad
		ns.UI.Window.Reset()
		points = {}
		ns.UI.Window.Show()
		check(
			#points == 1 and points[1][1] == "CENTER" and points[1][2] == nil,
			"an invalid saved position opens centred"
		)
	end
	settings.window = nil
	env.CreateFrame = realCreate
	ns.UI.Window.Reset()
	restore()
end

local function window_combat()
	print("scenario window_combat")
	stubPage()
	local restore = onlyEnabled("pagestub")
	ns.UI.Window.Reset()
	ns.UI.Open("pagestub")
	local frame = env.HearthsteadFrame
	check(frame:IsShown(), "open before combat")
	fire("PLAYER_REGEN_DISABLED")
	check(not frame:IsShown(), "combat hides the window")
	local said, realPrint, realCombat = {}, env.print, env.InCombatLockdown
	env.print = function(...)
		said[#said + 1] = tostring((...))
	end
	env.InCombatLockdown = function()
		return true
	end
	ns.UI.Open("pagestub", "iron")
	env.print, env.InCombatLockdown = realPrint, realCombat
	check(said[1] == ns.L.IN_COMBAT and not frame:IsShown(), "Open in combat prints IN_COMBAT and stays hidden")
	local filters, foci = #viewFilters, focused
	fire("PLAYER_REGEN_ENABLED")
	check(frame:IsShown(), "leaving combat shows the window again")
	check(#viewFilters == filters and focused == foci, "it comes back with no new filter and no Focus")
	fire("PLAYER_REGEN_ENABLED")
	frame:Hide()
	fire("PLAYER_REGEN_DISABLED")
	fire("PLAYER_REGEN_ENABLED")
	check(not frame:IsShown(), "closed before combat stays closed after it")
	ns.UI.Window.Show()
	fire("PLAYER_REGEN_DISABLED")
	ns.UI.Window.Reset()
	ns.UI.Window.Show()
	env.HearthsteadFrame:Hide()
	fire("PLAYER_REGEN_ENABLED")
	check(not env.HearthsteadFrame:IsShown(), "Reset clears the reopen memory")
	restore()
end

window_position()
window_combat()

local function launchers()
	print("scenario launchers")
	local calls = {}
	local realToggle, realOpen = ns.UI.Toggle, ns.UI.Open
	ns.UI.Toggle = function()
		calls[#calls + 1] = "toggle"
	end
	ns.UI.Open = function(name, filter)
		calls[#calls + 1] = { name, filter }
	end

	check(
		env.SLASH_HEARTHSTEAD1 == "/hearthstead" and env.SLASH_HEARTHSTEAD2 == "/hstead",
		"both slash names registered"
	)
	local slash = env.SlashCmdList.HEARTHSTEAD
	slash("")
	check(calls[1] == "toggle", "no arguments toggles")
	local said = {}
	local realPrint = env.print
	env.print = function(...)
		said[#said + 1] = tostring((...))
	end
	slash("help")
	env.print = realPrint
	check(said[1] == ns.L.HELP_FMT:format("/hearthstead", "/hearthstead"), "help prints usage with the slash command")
	slash("bread")
	check(
		type(calls[2]) == "table" and calls[2][1] == "professions" and calls[2][2].query == "bread",
		"other text opens the directory as a search"
	)

	check(type(env.Hearthstead_OnAddonCompartmentClick) == "function", "addon compartment function exists")
	env.Hearthstead_OnAddonCompartmentClick()
	check(calls[3] == "toggle", "compartment click toggles")

	local obj = env.LibStub("LibDataBroker-1.1"):GetDataObjectByName("Hearthstead")
	check(obj ~= nil and obj.type == "launcher", "LDB launcher exists")
	obj.OnClick()
	check(calls[4] == "toggle", "LDB click toggles")
	local lines = {}
	obj.OnTooltipShow({
		AddLine = function(_, text)
			lines[#lines + 1] = text
		end,
	})
	check(lines[1] == ns.L.ADDON_TITLE and lines[2] == ns.L.LAUNCHER_HINT, "LDB tooltip has title and hint")
	check(env.BINDING_HEADER_HEARTHSTEAD ~= nil and env.BINDING_NAME_HEARTHSTEAD_TOGGLE ~= nil, "binding labels set")

	-- Guild window tab: fake the Communities frame with two Blizzard tabs, then fire the load.
	local made, realCreate = {}, env.CreateFrame
	env.CreateFrame = function(...)
		local b = realCreate(...)
		b.Icon = { SetTexture = function() end }
		b.points = {}
		b.SetPoint = function(self, ...)
			self.points[#self.points + 1] = { ... }
		end
		made[#made + 1] = b
		return b
	end
	local cf = realCreate("Frame")
	cf.RosterTab, cf.GuildInfoTab = realCreate("CheckButton"), realCreate("CheckButton")
	cf.RosterTab:Show()
	cf.GuildInfoTab:Show()
	cf.UpdateCommunitiesTabs = function() end
	rawset(cf, "GuildBenefitsTab", false) -- absent tabs are nil on the real frame, not stub methods
	rawset(cf, "GuildPreferredPlaySettingsTab", false)
	env.CommunitiesFrame = cf
	ns.UI.AttachGuildTab()
	env.CreateFrame = realCreate
	local tab = made[#made]
	check(tab ~= nil, "guild tab created")
	check(tab:IsShown(), "tab shows while a guild tab is visible")
	local p = tab.points[#tab.points]
	check(p and p[2] == cf.GuildInfoTab and p[3] == "BOTTOMLEFT", "tab anchors below the last visible Blizzard tab")
	cf.GuildInfoTab:Hide()
	cf:UpdateCommunitiesTabs()
	check(not tab:IsShown(), "tab hides when the selected club is not the guild")
	cf.GuildInfoTab:Show()
	cf:UpdateCommunitiesTabs()
	check(tab:IsShown(), "tab returns when the guild is selected again")
	tab.__scripts.OnClick(tab)
	check(type(calls[5]) == "table" and calls[5][1] == "professions", "click opens the professions page")

	env.CommunitiesFrame = nil
	ns.UI.Toggle, ns.UI.Open = realToggle, realOpen
end

launchers()

local function professions_page()
	print("scenario professions_page")
	local P3, ALT = "Player-1-00000003", "Player-1-00000004"
	ns.Core:SetEnabled("pagestub", false)
	ns.Core:SetEnabled("prof", false)
	ns.Core:SetEnabled("professions", true)
	check(ns.Core:IsEnabled("professions"), "the professions module is on")
	local _, deliver = wire()
	fakeGuild("Hearthfolk", {
		{ name = "Tester", guid = ME },
		{ name = "Peer Two", guid = PEER },
		{ name = "Third One", guid = P3, offline = true },
		{ name = "Third Alt", guid = ALT },
	})
	refreshRoster()
	fire("PLAYER_GUILD_UPDATE", "player")
	flushTimers("professions login")
	local store = ns.DB.Store("prof")
	check(store and store[ME] ~= nil, "own professions record collected into the store")
	local junk = { p = "hostile", k = {} }
	deliver("Peer-Two", { t = "REC", d = "prof", o = PEER, ts = GetServerTime(), h = ns.Sync.Hash(junk), data = junk })
	check(store[PEER] == nil, "a received professions record that fails validate is not stored")

	helpers.fake(env.C_Item, "GetItemNameByID", function(id)
		return id == 100 and "Mithril Bracers" or nil
	end)
	helpers.fake(env.C_Item, "GetItemInfo", function(id)
		return "Mithril Bracers", "|cff1eff00|Hitem:" .. id .. "::::::::|h[Mithril Bracers]|h|r"
	end)
	helpers.fake(env.C_Spell, "GetSpellName", function(id)
		return id == 1 and "Mithril Bracers" or nil
	end)
	local tells, links = {}, {}
	env.ChatFrameUtil = {
		SendTell = function(name)
			tells[#tells + 1] = name
		end,
		InsertLink = function(link)
			links[#links + 1] = link
			return true
		end,
	}
	local function record(r)
		return {
			ts = GetServerTime() - 7200,
			h = "00000000",
			data = { p = { [164] = { r = r, m = 300 } }, k = { [164] = { [1] = 100 } } },
		}
	end
	store[PEER], store[P3] = record(250), record(300)
	store[ALT] = { ts = 1, h = "00000000", data = { p = "hostile", k = { [164] = { ["x"] = {} } } } }
	ns.DB.Store("alts")[P3] = { ts = 1, h = "00000000", data = { a = { ALT } } }
	ns.DB.Store("alts")[ALT] = { ts = 1, h = "00000000", data = { a = { P3 } } }
	refreshRoster() -- drops the alts index
	local profSpec
	for _, m in ipairs(ns.Core:Modules()) do
		profSpec = m.name == "professions" and m.spec or profSpec
	end
	profSpec.sync.apply() -- the store changed: rebuild the professions index
	flushTimers("rebuild")
	local rebuilds, realRebuild = 0, ns.Prof.Index.Rebuild
	ns.Prof.Index.Rebuild = function(...)
		rebuilds = rebuilds + 1
		return realRebuild(...)
	end
	refreshRoster()
	ns.SyncWiring.Refresh("professions") -- own record unchanged
	flushTimers("no store change")
	check(rebuilds == 0, "a roster change or an unchanged rescan does not rebuild the index")
	ns.Prof.Index.Rebuild = realRebuild

	ns.UI.Window.Reset()
	ns.UI.Init()
	ns.UI.Open("professions", { query = "bracer" })
	check(env.HearthsteadFrame:IsShown(), "Open shows the window on the professions page")
	local view = ns.UI.BuildView("professions")
	local crafters = {}
	for _, line in ipairs(view.Lines()) do
		if line.kind == "crafter" then
			crafters[line.guid] = line
		end
	end
	check(crafters[PEER] and crafters[P3], "results list both crafters")
	check(
		crafters[PEER].status == "online" and crafters[P3].status == "alt",
		"online crafter and offline crafter with an online alt"
	)
	check(crafters[ALT] == nil, "a hostile record is skipped")

	local function whisperButton(guid)
		for _, row in ipairs(view.rows) do
			local l = row.button.line
			if l and l.kind == "crafter" and l.guid == guid and row.button:IsShown() then
				return row.button
			end
		end
	end
	local b = whisperButton(PEER)
	check(b ~= nil, "an online crafter has a whisper button")
	b.__scripts.OnClick(b)
	check(tells[1] == "Peer Two", "whisper targets the crafter's name")
	check(links[1] and links[1]:find("Hitem:100", 1, true), "whisper inserts the item link")
	local ba = whisperButton(P3)
	ba.__scripts.OnClick(ba)
	check(tells[2] == "Third Alt", "whisper to an alt's offline owner targets the online character")

	view.SetFilter({ skillLine = 164 })
	local members = {}
	for _, line in ipairs(view.Lines()) do
		members[line.guid or line.kind] = line
	end
	check(members[PEER] and members[P3] and members.prof, "browse lists the profession and its members")
	check(members[PEER].rank == 250 and members[PEER].recipes == 1, "browse rows carry rank and recipe count")
	view.SetFilter({ query = "nothing like this" })
	check(view.Lines()[1].kind == "note", "a search with no hits says so")
	ns.UI.Window.Reset()

	-- events: rescan on trade skill show; list updates debounce on a timer handle
	local cancelled, pending = 0, {}
	local realTimer = env.C_Timer.NewTimer
	helpers.fake(env.C_Timer, "NewTimer", function(seconds, fn)
		if seconds == 2 then
			pending[#pending + 1] = fn
			return {
				Cancel = function()
					cancelled = cancelled + 1
				end,
			}
		end
		return realTimer(seconds, fn)
	end)
	helpers.fake(env, "GetProfessions", function()
		return 1
	end)
	helpers.fake(env, "GetProfessionInfo", function()
		return "Blacksmithing", 0, 250, 300, 0, 0, 164
	end)
	store[ME] = nil
	fire("TRADE_SKILL_SHOW")
	check(store[ME] ~= nil, "TRADE_SKILL_SHOW rescans")
	store[ME] = nil
	fire("TRADE_SKILL_LIST_UPDATE")
	fire("TRADE_SKILL_LIST_UPDATE")
	check(#pending == 2 and cancelled == 1, "list updates cancel the previous debounce timer")
	check(store[ME] == nil, "nothing rescans before the debounce ends")
	pending[2]()
	check(store[ME] ~= nil, "the last debounce timer rescans")
	store[ME] = nil
	fire("SKILL_LINES_CHANGED")
	check(#pending == 3 and store[ME] == nil, "skill line changes debounce through the scan timer")
	pending[3]()
	check(store[ME] ~= nil, "and rescan when it ends")
	helpers.fake(env.C_Timer, "NewTimer", realTimer)

	local row
	for _, r in ipairs(ns.UI.SettingRows()) do
		row = row or (r[1] == ns.L.TOOLTIP_SETTING and r)
	end
	check(row and row[2]() == true, "tooltip setting row defaults on")
	if row then
		row[3](false)
	end
	check(ns.Core:ModuleDB("professions").tooltip == false, "tooltip setting row writes the module setting")
end

professions_page()

local function hooks()
	print("scenario hooks")
	local Hooks = ns.Prof.Hooks
	local function tip()
		local t = { lines = {} }
		t.IsForbidden = function()
			return false
		end
		function t:AddLine(text)
			self.lines[#self.lines + 1] = text
		end
		return t
	end
	local function crafterLine(t)
		for _, l in ipairs(t.lines) do
			if l:find("Guild crafters", 1, true) then
				return l
			end
		end
	end
	ns.Core:SetEnabled("professions", true)
	ns.Core:ModuleDB("professions").tooltip = true
	local t = tip()
	local data = { id = 100 }
	Hooks.OnTooltip(t, data)
	local line = crafterLine(t)
	check(
		line and line:find("Peer Two", 1, true) and line:find("Third Alt", 1, true),
		"item tooltip lists crafter names, alt via online character"
	)
	local t1b = tip()
	Hooks.OnTooltip(t1b, data) -- a refresh reuses the data table and must still get its line
	check(#t1b.lines == 1, "a refresh with the same data table still gets the line")
	local tf = tip()
	tf.IsForbidden = function()
		return true
	end
	Hooks.OnTooltip(tf, data)
	check(#tf.lines == 0, "a forbidden tooltip gets no line")
	local t2 = tip()
	Hooks.OnTooltip(t2, { id = 12345 })
	check(#t2.lines == 0, "an item nobody crafts gets no line")
	Hooks.OnTooltip(t2, {})
	check(#t2.lines == 0, "no item id gets no line")

	ns.Core:ModuleDB("professions").tooltip = false
	local t3 = tip()
	Hooks.OnTooltip(t3, { id = 100 })
	check(#t3.lines == 0, "tooltip setting off adds no line")
	ns.Core:ModuleDB("professions").tooltip = true

	local realCombat = env.InCombatLockdown
	helpers.fake(env, "InCombatLockdown", function()
		return true
	end)
	local t4 = tip()
	Hooks.OnTooltip(t4, { id = 100 })
	check(#t4.lines == 0, "combat adds no line")
	helpers.fake(env, "InCombatLockdown", realCombat)
	local realLock = env.C_ChatInfo.InChatMessagingLockdown
	helpers.fake(env.C_ChatInfo, "InChatMessagingLockdown", function()
		return true
	end)
	local t4b = tip()
	Hooks.OnTooltip(t4b, { id = 100 })
	check(#t4b.lines == 0, "chat messaging lockdown adds no line")
	helpers.fake(env.C_ChatInfo, "InChatMessagingLockdown", realLock)

	ns.Core:SetEnabled("professions", false)
	local t5 = tip()
	Hooks.OnTooltip(t5, { id = 100 })
	check(#t5.lines == 0, "module disabled adds no line")
	ns.Core:SetEnabled("professions", true)

	-- profession window button
	local calls = {}
	local realOpen = ns.UI.Open
	ns.UI.Open = function(name, filter)
		calls[#calls + 1] = { name, filter }
	end
	local pf = env.CreateFrame("Frame")
	pf.CloseButton = env.CreateFrame("Button")
	local btn = Hooks.AttachButton(pf)
	check(btn ~= nil and Hooks.AttachButton(pf) == btn, "button is created once")
	helpers.fake(env.C_TradeSkillUI, "GetBaseProfessionInfo", function()
		return { professionID = 164 }
	end)
	btn.__scripts.OnClick(btn)
	check(
		calls[1] and calls[1][1] == "professions" and calls[1][2].skillLine == 164,
		"click opens the directory on the skillLine"
	)
	helpers.fake(env.C_TradeSkillUI, "IsTradeSkillLinked", function()
		return true
	end)
	btn.__scripts.OnClick(btn)
	check(#calls == 1, "click does nothing for a linked view")
	pf:GetScript("OnShow")(pf)
	check(not btn:IsShown(), "button hides for a linked view")
	helpers.fake(env.C_TradeSkillUI, "IsTradeSkillLinked", function()
		return false
	end)
	btn.__scripts.OnEvent(btn, "TRADE_SKILL_DATA_SOURCE_CHANGED")
	check(btn:IsShown(), "button shows for our own view after a view switch")
	ns.Core:SetEnabled("professions", false)
	pf:GetScript("OnShow")(pf)
	check(not btn:IsShown(), "button hides when the module is disabled")
	btn.__scripts.OnClick(btn)
	check(#calls == 1, "click does nothing when the module is disabled")
	ns.Core:SetEnabled("professions", true)
	ns.UI.Open = realOpen
end

hooks()

local function virtual_list()
	print("scenario virtual_list")
	local H, nilLine = 20, false
	local parent = env.CreateFrame("Frame")
	local barSeen, template
	local realCreate = env.CreateFrame
	env.CreateFrame = function(kind, name, p, tpl)
		local f = realCreate(kind, name, p, tpl)
		if kind == "ScrollFrame" then
			template, f.ScrollBar = tpl, { bar = true }
		end
		return f
	end
	skinCallback({
		ScrollBar = function(bar)
			barSeen = bar
		end,
	})
	local list = ns.UI.List(parent, {
		rowHeight = H,
		rows = 10,
		create = function(row)
			row.created = true
		end,
		draw = function(row, line)
			nilLine = nilLine or line == nil
			row.shown = line
		end,
	})
	env.CreateFrame = realCreate
	skinCallback({})
	local frame = list.frame
	check(template == "ScrollFrameTemplate", "the list uses Blizzard's ScrollFrameTemplate")
	check(barSeen ~= nil and barSeen == frame.ScrollBar, "the skin's ScrollBar receives the scroll frame's bar")
	check(list.rows[1].__parent == frame, "rows sit on the scroll frame, so hiding it hides them")
	local function shown()
		local out = {}
		for i, row in ipairs(list.rows) do
			out[i] = row:IsShown() and row.shown or false
		end
		return out
	end
	local function lines(n)
		local out = {}
		for i = 1, n do
			out[i] = i
		end
		return out
	end
	check(#list.rows == 10 and list.rows[1].created, "2,000 lines with 10 rows makes 10 rows")
	list:SetLines(lines(2000), true)
	check(#list.rows == 10 and #list:Lines() == 2000, "the list keeps all the lines")
	check(shown()[1] == 1 and shown()[10] == 10, "the first rows show the first lines")
	local offset, set = 500 * H, nil
	frame.GetVerticalScroll = function()
		return offset
	end
	frame.SetVerticalScroll = function(_, to)
		offset, set = to, to
	end
	frame.__scripts.OnVerticalScroll(frame, offset)
	check(shown()[1] == 501 and shown()[10] == 510, "at offset 500 rows, row 1 shows line 501")
	frame.__scripts.OnVerticalScroll(frame, 1990 * H - 1)
	check(shown()[10] == 2000, "an offset one pixel short of the end still shows the last line")
	frame.__scripts.OnVerticalScroll(frame, offset)

	list:SetLines(lines(2000), true)
	check(set == 0 and offset == 0, "resetScroll goes back to the top from a scrolled offset")
	offset, set = 500 * H, nil
	list:SetLines(lines(3))
	check(set == 0, "fewer lines than rows bring the scroll back to the top")
	local got = shown()
	check(got[1] == 1 and got[3] == 3 and got[4] == false and got[10] == false, "rows past the lines are hidden")

	offset, set = 1990 * H, nil
	list:SetLines(lines(2000))
	check(set == nil, "a scroll inside the new content is kept")
	list:SetLines(lines(100))
	check(set == 90 * H, "a shorter list clamps the scroll to its end")
	check(shown()[1] == 91, "the clamped view shows the last page")

	list:SetRows(16)
	check(
		set == 84 * H and shown()[1] == 85 and shown()[16] == 100,
		"growing the view at the end pulls the scroll back"
	)
	local n = 0
	for _, v in ipairs(shown()) do
		n = n + (v and 1 or 0)
	end
	check(#list.rows == 16 and n == 16, "SetRows(16) then shows 16")
	check(not nilLine, "draw is never called with nil")
end

virtual_list()
