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
			c.prio == "BULK" and c.prefix == "YOURGUILD" and c.chatType == "GUILD",
			"chunk " .. i .. " uses BULK / YOURGUILD / GUILD"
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
	local LD, LS = env.LibStub("LibDeflate"), env.LibStub("YourGuild-LibSerialize")
	local text = "S" .. LD:EncodeForWoWAddonChannel(LD:CompressDeflate(LS:Serialize({ v = 2, t = "ANN" })))
	local printed = {}
	local realPrint = env.print
	env.print = function(...)
		printed[#printed + 1] = table.concat({ tostring((...)) }, " ")
	end
	fire("CHAT_MSG_ADDON", "YOURGUILD", text, "GUILD", "Someone")
	fire("CHAT_MSG_ADDON", "YOURGUILD", text, "GUILD", "Someone")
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
			fire("CHAT_MSG_ADDON", "YOURGUILD", text, "GUILD", senderName)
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
local RANKS = { [171] = { r = 1, m = 75 }, [185] = { r = 1, m = 75 }, [197] = { r = 1, m = 75 } }
local professions = { p = RANKS, k = { [185] = { [2550] = 6238 } } }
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
	local peerData = { p = RANKS, k = { [171] = { [3000] = 0 } } }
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
	local ghostData = { p = {}, k = {} }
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
	local changed = { p = RANKS, k = { [185] = { [2550] = 6238, [2551] = 6239 } } }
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
	professions = { p = RANKS, k = {} }
	ns.SyncWiring.Refresh("prof")
	flushTimers("chat lockdown")
	check(countOf(outbox, "ANN") == annAt, "chat lockdown holds sync after combat ends")
	locked = false
	fire("ADDON_RESTRICTION_STATE_CHANGED") -- the harness fires poll timers at once, so end it by event
	check(countOf(outbox, "ANN") > annAt, "sync resumes once lockdown ends")

	-- a disabled module collects and applies nothing, but the core still passes guildmates' records on
	ns.Core:SetEnabled("prof", false)
	flushTimers("disabled")
	local off = #outbox
	local appliedBefore = #applied
	professions = { p = RANKS, k = { [197] = { [9001] = 0 } } }
	ns.SyncWiring.Refresh("prof")
	deliver("Peer-Two", peerRec)
	flushTimers("disabled refresh")
	check(#outbox == off, "disabled module sends nothing")
	local newer = { t = "REC", d = "prof", o = PEER, ts = 150, h = peerRec.h, data = peerData }
	deliver("Peer-Two", newer)
	check(#applied == appliedBefore, "disabled module applies nothing")
	check(store[PEER].ts == 150, "but a guildmate's newer record is still stored")
	local recs = countOf(outbox, "REC")
	deliver("Peer-Two", { t = "PULL", d = "prof", o = { PEER } })
	flushTimers("disabled relay")
	check(countOf(outbox, "REC") == recs + 1, "and passed on to whoever asks for it")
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
env.CallErrorHandler = function(err) -- the fake's own says nothing, which would hide a window that fails to build
	check(false, err)
end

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
		seen.made[#seen.made + 1] = { template, f, parent }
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
		f.SetHeight = function(_, height)
			f.__height = height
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
	local frame = env.YourGuildFrame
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
	local tip = {}
	helpers.fake(env, "GameTooltip", {
		SetOwner = function(_, owner)
			tip.owner = owner
		end,
		SetText = function(_, text)
			tip.text = text
		end,
		Show = function()
			tip.shown = true
		end,
		Hide = function()
			tip.shown = false
		end,
	})
	if gear.__scripts.OnEnter then
		gear.__scripts.OnEnter(gear)
	end
	check(tip.owner == gear and tip.text == ns.L.SETTINGS and tip.shown == true, "the gear's tooltip says Settings")
	if gear.__scripts.OnLeave then
		gear.__scripts.OnLeave(gear)
	end
	check(tip.shown == false, "and hides when the mouse leaves")
	helpers.fake(env, "GameTooltip", nil)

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
		#calls.registered == 1 and calls.registered[1].id == "YourGuild",
		"RegisterPlugin called once over two Init calls"
	)
	check(#skinIds == 1 and skinIds[1] == "YourGuild", "RegisterSkin called once over two Init calls")
	local mods = calls.registered[1].spec.modules
	check(#mods == 1 and mods[1].title == ns.L.GUILD_ADDONS, "all the settings are one page in EllesmereUI")

	ns.UI.Open("pagestub", "iron")
	check(env.YourGuildFrame:IsShown(), "Open shows the window, not EllesmereUI")
	check(#calls.opened == 0, "Open does not call OpenPlugin")
	check(viewFilters[#viewFilters] == "iron", "the filter reaches the page's view")
	ns.UI.OpenSettings()
	local o = calls.opened[1]
	check(#calls.opened == 1 and o[1] == "YourGuild" and o[2] == "addons", "OpenSettings opens EllesmereUI's settings")

	local parent = env.CreateFrame("Frame")
	mods[1].buildPage(ns.L.GUILD_ADDONS, parent, -10)
	local t = toggles[ns.L.USE_FMT:format("Stub")]
	check(t ~= nil, "settings page has a toggle for the stub module")
	check(t.get() == true, "toggle reads enabled")
	t.set(false)
	check(not ns.Core:IsEnabled("pagestub"), "toggle disables the module")
	t.set(true)
	check(ns.Core:IsEnabled("pagestub"), "toggle re-enables the module")
	check(toggles[ns.L.USE_FMT:format("alts")] == nil, "core modules get no toggle")
	check(toggles[ns.L.TOOLTIP_SETTING] ~= nil, "a feature's own settings are on the same page")

	local realCombat = env.InCombatLockdown
	env.InCombatLockdown = function()
		return true
	end
	ns.UI.OpenSettings()
	env.InCombatLockdown = realCombat
	check(#calls.opened == 1, "no OpenPlugin in combat")

	ns.UI.Open("pagestub")
	local page = ns.UI.BuildView("pagestub").parent
	env.EllesmereUI.OpenPlugin = function(id, key)
		calls.opened[#calls.opened + 1] = { id, key }
		return false
	end
	ns.UI.OpenSettings()
	check(#calls.opened == 2 and not page:IsShown(), "OpenPlugin refuses: the window shows its own settings")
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
	for _, group in ipairs(ns.UI.SettingGroups()) do
		for _, r in ipairs(group.rows) do
			if r[1] == title then
				return r
			end
		end
	end
end

local function window_module_off()
	print("scenario window_module_off")
	stubPage()
	ns.UI.Window.Reset()
	local restore = onlyEnabled("pagestub", "professions")
	local seen = watchWindow()
	local row = settingRow(ns.L.USE_FMT:format("Stub"))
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
	local restore, hadProf = onlyEnabled(), ns.Core:IsEnabled("prof")
	ns.Core:SetEnabled("prof", false) -- it has no page, but counts as a feature that is on
	local seen = watchWindow()
	local first
	for _, m in ipairs(ns.Core:Modules()) do
		first = first or (m.spec.page and m)
	end
	local function settingsShown()
		for _, made in ipairs(seen.made) do
			if made[1] == "UICheckButtonTemplate" then
				local f = made[3] -- on the part that scrolls; showing means every frame up to the window shows
				while f ~= env.YourGuildFrame and f:IsShown() do
					f = f.__parent
				end
				return f:IsShown()
			end
		end
		return false
	end
	local row = settingRow(ns.L.USE_FMT:format(first.spec.page.title))
	local toasts, realToast = {}, ns.UI.Toast
	ns.UI.Toast = function(text)
		toasts[#toasts + 1] = text
	end
	ns.UI.Toggle()
	local title = first.spec.page.title
	check(settingsShown(), "with no module on, the window opens on the settings")
	local gear = seen.gears[1]
	gear.__scripts.OnClick(gear)
	check(settingsShown(), "and the gear stays there")
	row[3](true)
	check(#toasts == 0 and #ns.UI.Window.Tabs() == 1, "turning one on gives it a tab, while the settings show")
	row[3](false)
	check(toasts[1] == ns.L.ALL_OFF and #ns.UI.Window.Tabs() == 0, "turning the last one off says how to come back")
	row[3](true)
	local tab = tabsByText(seen)[title]
	tab.__scripts.OnClick(tab)
	check(not settingsShown() and #ns.UI.Window.Tabs() == 0, "the tab leaves settings for the page, and is gone there")
	gear.__scripts.OnClick(gear)
	check(settingsShown(), "the gear opens the settings view")
	gear.__scripts.OnClick(gear)
	check(not settingsShown(), "and leaves it again")
	ns.UI.Toast = realToast
	seen.stop()
	ns.Core:SetEnabled("prof", hadProf)
	restore()
end

local function help_page()
	print("scenario help_page")
	stubPage()
	ns.UI.Window.Reset()
	local restore = onlyEnabled("pagestub", "professions")
	local spec
	for _, m in ipairs(ns.Core:Modules()) do
		spec = m.name == "pagestub" and m.spec or spec
	end
	spec.help = {
		column = 2,
		rows = {
			{ "icon", "Do a thing", "{Click} it" },
			{ "icon", "Rule them", "{Right-click} them", officers = true },
		},
	}
	local officer, realOfficer = false, ns.Crafters.IsOfficer
	ns.Crafters.IsOfficer = function()
		return officer
	end
	local seen = watchWindow()
	seen.noTemplate = true -- so the title is a text of our own
	ns.UI.Open("pagestub")
	local gear, help = seen.gears[1], seen.gears[2]
	local page = ns.UI.BuildView("pagestub").parent
	local named = "<" .. ns.DB.GuildKey() .. "> "
	local function click(button)
		button.__scripts.OnClick(button)
	end
	-- Showing means every frame up to the window shows.
	local function showing(text)
		for _, fs in ipairs(seen.strings) do
			local f = fs.__text == text and fs or nil
			while f and f ~= env.YourGuildFrame and f:IsShown() do
				f = f.__parent
			end
			if f == env.YourGuildFrame then
				return true
			end
		end
		return false
	end
	check(help ~= nil and help.__level == 510, "a ? sits beside the gear, above Blizzard's border art")
	check(not showing(ns.L.HELP_OPEN), "help is not built before it is asked for")
	click(help)
	check(showing(ns.L.HELP_OPEN) and not page:IsShown(), "the ? shows Help in place of the page")
	check(showing(named .. ns.L.HELP), "the title says Help")
	check(showing("|cffffd100Click|cffb3b3b3 it"), "a feature's own help is on it, with the words to press in gold")
	local tabs = tabsByText(seen)
	local lit = 0
	for _, title in ipairs({ "Stub", ns.L.PROFESSIONS }) do
		lit = lit + (tabs[title].__enabled and 0 or 1)
	end
	check(lit == 0, "no tab is lit")
	check(not showing(ns.L.HELP_OFFICERS) and not showing("Rule them"), "a member sees nothing for officers")
	local scroll = seen.made[1]
	for _, made in ipairs(seen.made) do
		scroll = made[1] == "ScrollFrameTemplate" and made[2] or scroll
	end
	local child
	for _, made in ipairs(seen.made) do
		child = child or (made[3] == scroll and made[2])
	end
	local left = #ns.UI.HelpGroups()[1].rows * 42
	for _, group in ipairs(ns.UI.HelpGroups()) do
		if group.title == ns.L.PROFESSIONS then
			left = left + #group.rows * 42 + 32
		end
	end
	check(child.__height >= left + 32, "it is as tall as the taller column, so it can scroll to the end")
	for _, fs in ipairs(seen.strings) do
		if fs.__text == "|cffffd100Click|cffb3b3b3 it" then
			helpers.fake(fs, "GetStringHeight", function()
				return 500
			end)
			scroll.__scripts.OnSizeChanged(scroll, 400)
			check(
				fs.__parent.__height > 500 and child.__height > 500,
				"text that wraps makes its row and the page taller"
			)
			helpers.fake(fs, "GetStringHeight", nil)
		end
	end
	click(help)
	check(page:IsShown() and not showing(ns.L.HELP_OPEN), "a second click returns to the page")

	click(gear)
	click(help)
	check(showing(ns.L.HELP_OPEN) and showing(named .. ns.L.HELP), "the ? goes from the settings to Help")
	click(help)
	check(page:IsShown(), "and then back to the page before both")
	click(help)
	click(gear)
	check(showing(named .. ns.L.SETTINGS) and not showing(ns.L.HELP_OPEN), "the gear goes from Help to the settings")
	click(gear)
	check(page:IsShown(), "and back to the same page")

	officer = true
	click(help)
	check(showing(ns.L.HELP_OFFICERS) and showing("Rule them"), "an officer made so since sees their group")
	ns.UI.Toggle()
	ns.UI.Toggle()
	check(showing(ns.L.HELP_OPEN), "the window opens again on Help")
	officer = false
	ns.UI.Window.Refresh()
	check(not showing(ns.L.HELP_OFFICERS) and not showing("Rule them"), "and loses it again")
	ns.UI.Open("pagestub")
	check(page:IsShown() and not showing(ns.L.HELP_OPEN), "Open leaves Help")

	local none = onlyEnabled()
	ns.UI.Toggle()
	ns.UI.Toggle()
	check(showing(named .. ns.L.SETTINGS), "with everything off the window opens on the settings")
	click(help)
	check(showing(ns.L.HELP_OPEN) and not showing("Do a thing"), "Help still opens, without the features'")
	click(help)
	check(showing(named .. ns.L.SETTINGS), "and goes back to the settings")
	none()
	ns.Crafters.IsOfficer, spec.help = realOfficer, nil
	seen.stop()
	restore()
end

eui_settings_only()
standalone_window()
window_tabs()
window_module_off()
gear_from_settings()
help_page()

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
	-- Builds the window afresh; forever is what ForeverLookMajority says (nil: the call is missing, "raises": it fails).
	local function open(S, forever, noNine)
		ns.UI.Window.Reset()
		forever_layout = nil
		env.EllesmereUI = {}
		if forever ~= nil then
			env.EllesmereUI.ForeverLookMajority = function()
				return forever ~= "raises" and forever or error("broken") and nil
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
	local frame = env.YourGuildFrame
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
	check(#calls.CloseButton == 0, "Forever style: the close button stays Blizzard's red one")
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
		title = title or (fs.__text == "<" .. ns.DB.GuildKey() .. "> Stub" and fs)
	end
	check(title, "the title names the guild and the page")
	check(title and title.__parent.__level == 510, "the title sits above the border")
	ns.UI.Open("settings")
	check(#calls.Checkbox > 0, "settings checkboxes go through the skin")

	seen = open(fakeSkin(), false)
	check(not calls.Shell[1][2].noBorder, "Forever style off: the skin paints its own border")
	close = madeWith(seen, "UIPanelCloseButton")[1]
	check(calls.CloseButton[1][1] == close, "and the close button goes through the skin")
	check(#madeWith(seen, "NineSlicePanelTemplate") == 0, "Forever style off: no Blizzard border frame")
	seen = open(fakeSkin(), nil)
	check(not calls.Shell[1][2].noBorder, "no ForeverLookMajority: the skin paints its own border")
	check(#madeWith(seen, "NineSlicePanelTemplate") == 0, "no ForeverLookMajority: no Blizzard border frame")

	open(fakeSkin(), true, true)
	check(not calls.Shell[1][2].noBorder, "border frame fails: the skin keeps its own border")
	check(env.YourGuildFrame:IsShown(), "border frame fails: the window still shows")

	seen = open(fakeSkin(), "raises")
	check(not calls.Shell[1][2].noBorder, "ForeverLookMajority fails: the skin paints its own border")
	check(#madeWith(seen, "NineSlicePanelTemplate") == 0, "ForeverLookMajority fails: no Blizzard border frame")
	check(env.YourGuildFrame:IsShown(), "ForeverLookMajority fails: the window still shows")

	seen = open(nil, true)
	check(#madeWith(seen, "ButtonFrameTemplate") == 1, "skins off: the window uses ButtonFrameTemplate")
	env.EllesmereUI, env.NineSliceUtil = nil, nil
	ns.UI.Window.Reset()
	restore()
end

window_skin()

-- Collects what the client's error handler would get, whether the addon reports an error itself or lets it through.
local function catchErrors()
	local caught, realHandler = {}, env.CallErrorHandler
	local function collect(err)
		caught[#caught + 1] = tostring(err)
	end
	env.CallErrorHandler = collect
	local function try(fn, ...)
		local ok, err = pcall(fn, ...)
		if not ok then
			collect(err)
		end
	end
	local function stop()
		env.CallErrorHandler = realHandler
	end
	return caught, try, stop
end

-- Two attempts, both reported with the original error and where it was raised.
local function bothReported(caught, text)
	return #caught == 2 and caught[1]:find("tests/smoke_[%w_]+%.lua:%d+: " .. text) ~= nil and caught[2] == caught[1]
end

local function window_build_failure()
	print("scenario window_build_failure")
	stubPage()
	local restore = onlyEnabled("pagestub", "professions")
	local function escapeEntries()
		local n = 0
		for _, name in ipairs(env.UISpecialFrames) do
			n = n + (name == "YourGuildFrame" and 1 or 0)
		end
		return n
	end
	-- From the first thing the build skins to the last.
	for _, stage in ipairs({ "Font", "Tab", "Shell", "CloseButton" }) do
		ns.UI.Window.Reset()
		env.EllesmereUI = {}
		local broken = true
		skinCallback({
			[stage] = function()
				if broken then
					error("boom " .. stage)
				end
			end,
		})
		local entries = escapeEntries()
		local caught, try, stop = catchErrors()
		try(ns.UI.Open, "pagestub", stage)
		local failed = env.YourGuildFrame
		try(ns.UI.Window.Refresh)
		check(not failed:IsShown(), stage .. " fails: no window is left showing")
		try(ns.UI.Open, "pagestub")
		check(bothReported(caught, "boom " .. stage), stage .. " fails: every open reports the real error")
		check(env.YourGuildFrame ~= failed, stage .. " fails: the next open builds from scratch")
		check(escapeEntries() == entries, stage .. " fails: no Escape entry is left")
		broken = false
		local seen = watchWindow()
		try(ns.UI.Open, "pagestub")
		seen.stop()
		stop()
		local frame, tab = env.YourGuildFrame, tabsByText(seen).Stub
		check(#caught == 2 and frame:IsShown(), stage .. " works again: the window opens")
		check(tab ~= nil and tab.__parent == frame, stage .. " works again: the tabs are the new window's")
		check(escapeEntries() == entries + 1, stage .. " works again: one Escape entry")
		check(viewFilters[#viewFilters] == stage, stage .. " works again: the waiting filter arrives")
	end
	skinCallback(nil)
	env.EllesmereUI = nil
	ns.UI.Window.Reset()
	restore()
end

local function window_page_failure()
	print("scenario window_page_failure")
	stubPage()
	local restore = onlyEnabled("pagestub")
	local page
	for _, m in ipairs(ns.Core:Modules()) do
		page = m.name == "pagestub" and m.spec.page or page
	end
	local realBuild, broken, parents = page.build, "build", {}
	page.build = function(parent)
		parents[#parents + 1] = parent
		if broken == "build" then
			error("boom page")
		end
		local view = realBuild(parent)
		local realFilter = view.SetFilter
		view.SetFilter = function(filter)
			if broken == "filter" then
				error("boom filter")
			end
			realFilter(filter)
		end
		return view
	end

	ns.UI.Window.Reset()
	local caught, try, stop = catchErrors()
	try(ns.UI.Open, "pagestub", "tin")
	check(not parents[1]:IsShown(), "a page that fails to build is not shown")
	try(ns.UI.Open, "pagestub")
	check(bothReported(caught, "boom page"), "every open reports the page's real error")
	check(#parents == 2 and parents[2] ~= parents[1], "the next open builds the page in a new container")
	broken = ""
	try(ns.UI.Open, "pagestub")
	check(#caught == 2 and #parents == 3 and parents[3]:IsShown(), "the page shows once it builds")
	check(not parents[1]:IsShown() and not parents[2]:IsShown(), "and the failed ones stay hidden")
	check(viewFilters[#viewFilters] == "tin", "and the waiting filter arrives")

	ns.UI.Window.Reset()
	broken = "filter"
	try(ns.UI.Open, "pagestub", "lead")
	broken = ""
	try(ns.UI.Open, "pagestub")
	check(
		#caught == 3 and #parents == 4 and parents[4]:IsShown(),
		"a page whose first filter failed shows on the next open"
	)
	stop()
	page.build = realBuild

	ns.UI.Window.Reset()
	local brokenBox = true
	env.EllesmereUI = {}
	skinCallback({
		Checkbox = function()
			if brokenBox then
				error("boom settings")
			end
		end,
	})
	caught, try, stop = catchErrors()
	try(ns.UI.Open, "settings")
	try(ns.UI.Open, "settings")
	check(bothReported(caught, "boom settings"), "every open reports the settings view's real error")
	brokenBox = false
	try(ns.UI.Open, "settings")
	check(#caught == 2, "the settings view opens once it builds")
	stop()
	skinCallback(nil)
	env.EllesmereUI = nil
	ns.UI.Window.Reset()
	restore()
end

window_build_failure()
window_page_failure()

local function window_position()
	print("scenario window_position")
	stubPage()
	local restore = onlyEnabled("pagestub")
	local points, userPlaced, stops = {}, {}, 0
	local realCreate = env.CreateFrame
	env.CreateFrame = function(kind, name, ...)
		local f = realCreate(kind, name, ...)
		if name == "YourGuildFrame" then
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
	local frame = env.YourGuildFrame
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
	local shown = env.YourGuildFrame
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
	local frame = env.YourGuildFrame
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
	env.YourGuildFrame:Hide()
	fire("PLAYER_REGEN_ENABLED")
	check(not env.YourGuildFrame:IsShown(), "Reset clears the reopen memory")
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

	check(env.SLASH_YOURGUILD1 == "/yourguild" and env.SLASH_YOURGUILD2 == "/yg", "both slash names registered")
	local slash = env.SlashCmdList.YOURGUILD
	slash("")
	check(calls[1] == "toggle", "no arguments toggles")
	local said = {}
	local realPrint = env.print
	env.print = function(...)
		said[#said + 1] = tostring((...))
	end
	slash("help")
	env.print = realPrint
	check(
		said[1] == ns.L.HELP_FMT:format("/yourguild", "/yourguild", "/yourguild"),
		"help prints usage with the slash command"
	)
	slash("bread")
	check(
		type(calls[2]) == "table" and calls[2][1] == "professions" and calls[2][2].query == "bread",
		"other text opens the directory as a search"
	)

	check(type(env.YourGuild_OnAddonCompartmentClick) == "function", "addon compartment function exists")
	env.YourGuild_OnAddonCompartmentClick()
	check(calls[3] == "toggle", "compartment click toggles")

	local obj = env.LibStub("LibDataBroker-1.1"):GetDataObjectByName("YourGuild")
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
	check(env.BINDING_HEADER_YOURGUILD ~= nil and env.BINDING_NAME_YOURGUILD_TOGGLE ~= nil, "binding labels set")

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
	check(type(calls[5]) == "table" and calls[5][1] == nil, "click opens the window where it was left")
	local realPaged = ns.UI.PagedModules
	ns.UI.PagedModules = function()
		return { { name = "people", spec = { members = true } }, { name = "professions", spec = {} } }
	end
	tab.__scripts.OnClick(tab)
	check(calls[6][1] == "people", "or on the member list when there is one")
	ns.UI.PagedModules = realPaged

	env.CommunitiesFrame = nil
	ns.UI.Toggle, ns.UI.Open = realToggle, realOpen
end

launchers()

-- The shown row of a list whose line has this value.
local function rowOf(list, key, value)
	for _, row in ipairs(list.rows) do
		if row:IsShown() and row.line and row.line[key] == value then
			return row
		end
	end
end

local function shownRows(list)
	local n = 0
	for _, row in ipairs(list.rows) do
		n = n + (row:IsShown() and 1 or 0)
	end
	return n
end

-- The page hooks InsertLink once, on the first page built, which is before this file runs: on the fake's own stub.
local pageChat = env.ChatFrameUtil

-- These scenarios make up their own recipes; full_catalog puts the real list back.
local catalog = ns.Prof.Catalog
ns.Prof.Catalog = {}

local function professions_page()
	print("scenario professions_page")
	local P3, ALT = "Player-1-00000003", "Player-1-00000004"
	local tells, asked = {}, {}
	env.ChatFrameUtil = {
		ChooseBoxForSend = function()
			return {
				SetTellTarget = function(_, name)
					tells[#tells + 1] = name
				end,
				SetChatType = function() end,
			}
		end,
		OpenChat = function(text)
			asked[#asked + 1] = text
		end,
	}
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

	local function makers()
		return #(ns.Prof.Index.CraftersFor(100) or {})
	end
	local members = guild.members
	check(makers() == 2, "the index knows who makes an item")
	fakeGuild(nil)
	refreshRoster()
	flushTimers("no guild name")
	check(makers() == 0, "without a guild it knows nobody")
	fakeGuild("Hearthfolk", members)
	refreshRoster()
	flushTimers("guild name arrives")
	check(makers() == 2, "once the guild's name is known it reads that guild's records")

	ns.UI.Window.Reset()
	ns.UI.Init()
	local seen = watchWindow()
	ns.UI.Open("professions", { query = "bracer" })
	seen.stop()
	check(env.YourGuildFrame:IsShown(), "Open shows the window on the professions page")
	local view = ns.UI.BuildView("professions")
	local found = view.main:Lines()
	check(#found == 1 and found[1].kind == "recipe" and found[1].entry.recipeID == 1, "the search finds one recipe")
	check(view.State().recipeID == 1, "the first result is selected")
	check(view.main.rows[1].who.__text == ns.L.CRAFTER_MORE_FMT:format("Peer Two", 1), "its row names one crafter, +1")
	check(shownRows(view.main) == 1, "only that row shows")
	local first = view.main.rows[1]
	check(first.status.__text == "online" and first.button:IsShown(), "says they are online, with a button")
	first.button.__scripts.OnClick(first.button)
	check(tells[1] == "Peer Two" and asked[1]:find("Could you make", 1, true) ~= nil, "which whispers them")
	tells[1], asked[1] = nil, nil
	local crafters = {}
	for _, line in ipairs(view.panel:Lines()) do
		if line.kind == "crafter" then
			crafters[line.guid] = line
		end
	end
	check(crafters[PEER] and crafters[P3], "the panel lists both crafters")
	check(
		crafters[PEER].status == "online" and crafters[P3].status == "alt",
		"online crafter and offline crafter with an online alt"
	)
	check(crafters[ALT] == nil, "a hostile record is skipped")
	check(
		view.panel.rows[1].info.__text == "online - updated 2h ago"
			and view.panel.rows[2].info.__text == "online as Third Alt - updated 2h ago",
		"crafter rows tell status and age"
	)

	local function whisperButton(guid)
		local row = rowOf(view.panel, "guid", guid)
		return row and row.button:IsShown() and row.button or nil
	end
	local b = whisperButton(PEER)
	check(b ~= nil, "an online crafter has a whisper button")
	if b then
		b.__scripts.OnClick(b)
	end
	check(tells[1] == "Peer Two", "whisper targets the crafter's name")
	check(asked[1] and asked[1]:find("Could you make |cff1eff00|Hitem:100", 1, true), "and links the item")
	local menu
	helpers.fake(env, "UnitPopup_OpenMenu", function(_, context)
		menu = context
	end)
	local person = rowOf(view.panel, "guid", P3)
	person.__scripts.OnMouseDown(person, "RightButton")
	check(menu and menu.name == "Third Alt", "a right click on a crafter opens the game's menu, for who is online")
	menu = nil
	person.__scripts.OnMouseDown(person, "LeftButton")
	check(menu and menu.name == "Third Alt", "and so does a left click")
	local ba = whisperButton(P3)
	if ba then
		ba.__scripts.OnClick(ba)
	end
	check(tells[2] == "Third Alt", "whisper to an alt's offline owner targets the online character")

	local realIs, realNames = ns.Crafters.Is, ns.Crafters.Names
	helpers.fake(ns.Crafters, "Is", function(guid, line)
		return guid == P3 and line == 164
	end)
	helpers.fake(ns.Crafters, "Names", function()
		return "Blacksmithing"
	end)
	ns.Prof.Page.Refresh()
	person = rowOf(view.panel, "guid", P3)
	check(person.tabard:IsShown(), "a guild crafter has the guild's tabard")
	check(not rowOf(view.panel, "guid", PEER).tabard:IsShown(), "and nobody else")
	check(
		view.panel.rows[1].line.guid == P3 and view.panel.rows[2].line.guid == PEER,
		"a guild crafter who can make it now comes first"
	)
	ns.DB.Store("cd")[P3] = { ts = 1, h = "x", data = { c = { [person.line.entry.recipeID] = 5 } } }
	ns.Prof.Page.Refresh()
	person = rowOf(view.panel, "guid", P3)
	check(person.cooldown.__text == ns.L.READY, "a crafter whose cooldown is over is ready")
	check(rowOf(view.panel, "guid", PEER).cooldown.__text == "", "and nothing shows for one we know nothing of")
	ns.DB.Store("cd")[P3] = nil
	local tip
	helpers.fake(env.GameTooltip, "SetText", function(_, text)
		tip = text
	end)
	person.__scripts.OnEnter(person)
	check(tip == "Guild crafter: Blacksmithing", "the mouse over them says what the tabard means")
	local realOwned = env.GameTooltip.IsOwned
	helpers.fake(env.GameTooltip, "IsOwned", function(_, owner)
		return owner == person
	end)
	view.panel:SetLines({ rowOf(view.panel, "guid", PEER).line })
	check(tip ~= "Guild crafter: Blacksmithing", "and is about whoever the row under it now shows")
	env.GameTooltip.IsOwned = realOwned
	ns.Crafters.Is, ns.Crafters.Names = realIs, realNames
	ns.Prof.Page.Refresh()

	guild.members[2].offline = true
	refreshRoster()
	flushTimers("peer offline")
	local offline = rowOf(view.panel, "guid", PEER)
	check(offline and offline.line.status == "offline", "a roster change reaches the open page")
	check(offline and not offline.button:IsShown(), "an offline crafter has no Whisper button")
	guild.members[2].offline = nil
	refreshRoster()
	flushTimers("peer online")

	local box = view.Box()
	local typed = "bracer"
	box.GetText = function()
		return typed
	end
	box.SetText = function(_, text)
		typed = text
	end
	local side = rowOf(view.professions, "skillLine", 164)
	check(
		side ~= nil and side.info.__text == "2 crafters" and side.share.__text == "100%",
		"the profession list says how many crafters and what share of recipes"
	)
	side.__scripts.OnMouseDown(side, "RightButton")
	local state = view.State()
	check(state.skillLine == nil, "a right click selects nothing")
	side.__scripts.OnMouseDown(side, "LeftButton")
	state = view.State()
	check(state.skillLine == 164 and state.query == "" and typed == "", "a profession click ends the search")
	typed = "bracer"
	box.__scripts.OnTextChanged(box, true)
	flushTimers("typing with a profession picked")
	state = view.State()
	check(state.skillLine == nil and state.query == "bracer", "typing searches every profession")
	check(box.clear:IsShown(), "with an X to clear it")
	box.clear.__scripts.OnClick(box.clear)
	check(view.State().query == "" and typed == "", "which ends the search")
	typed = "bracer"
	box.__scripts.OnTextChanged(box, true)
	box.__scripts.OnEscapePressed(box)
	flushTimers("escape while typing")
	check(view.State().query == "" and typed == "", "and so does Escape, even before the search has run")
	view.SetFilter({ skillLine = 164 })
	state = view.State()
	check(
		state.skillLine == 164 and state.query == "" and typed == "",
		"a profession filter opens on it with the search cleared"
	)

	check(
		#view.main.rows == 8 and #view.panel.rows == 3 and #view.reagents.rows == 4,
		"Recipes: 8 rows above the panel"
	)
	typed = "zzz"
	box.__scripts.OnTextChanged(box, false)
	flushTimers("set by code")
	check(view.State().query == "", "text set by code does not search")
	box.__scripts.OnTextChanged(box, true)
	check(view.main:Lines()[1].kind ~= "note", "typing waits before it searches")
	flushTimers("typing")
	state = view.State()
	check(state.query == "zzz", "then it does")
	check(view.main.rows[1].name.__text == ns.L.NO_RESULTS, "a search with no hits says so")
	check(state.recipeID == nil and #view.panel:Lines() == 0, "and the panel lists no crafters")
	check(not view.panel.heading:IsShown(), "and has no heading")
	view.SetFilter("bracer")
	state = view.State()
	check(state.query == "bracer" and state.skillLine == nil, "a text filter searches every profession")
	check(
		view.panel.heading:IsShown() and view.panel.heading.name.__text == "Mithril Bracers",
		"the panel names the selected recipe"
	)
	ns.UI.Window.Reset()

	-- events: rescan on trade skill show; list updates debounce on a timer handle
	local cancelled, pending = 0, {}
	local realTimer = env.C_Timer.NewTimer
	helpers.fake(env.C_Timer, "NewTimer", function(seconds, fn)
		if seconds == 0.5 then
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

	local row = settingRow(ns.L.TOOLTIP_SETTING)
	check(row and row[2]() == true, "tooltip setting row defaults on")
	if row then
		row[3](false)
	end
	check(ns.Core:ModuleDB("professions").tooltip == false, "tooltip setting row writes the module setting")
	env.ChatFrameUtil = pageChat
end

professions_page()

local function rebuildProfessions()
	for _, m in ipairs(ns.Core:Modules()) do
		if m.name == "professions" then
			m.spec.sync.apply()
		end
	end
	flushTimers("professions rebuild")
end

-- PEER gets recipes 1..n, named R01, R02 ... ; returns a function that puts the store and the names back.
local function peerRecipes(n)
	local store = ns.DB.Store("prof")
	local was, realName = {}, env.C_Spell.GetSpellName
	for guid, rec in pairs(store) do
		was[guid] = rec
	end
	for guid in pairs(was) do
		store[guid] = nil
	end
	local k = {}
	for i = 1, n do
		k[i] = 0
	end
	store[PEER] = { ts = 1, h = "0", data = { p = { [164] = { r = 250, m = 300 } }, k = { [164] = k } } }
	helpers.fake(env.C_Spell, "GetSpellName", function(id)
		return ("R%02d"):format(id)
	end)
	rebuildProfessions()
	return k,
		function()
			store[PEER] = nil
			for guid, rec in pairs(was) do
				store[guid] = rec
			end
			helpers.fake(env.C_Spell, "GetSpellName", realName)
			rebuildProfessions()
		end
end

local function guild_crafters_page()
	print("scenario guild_crafters_page")
	local _, restore = peerRecipes(20)
	ns.UI.Window.Reset()
	local officer, realOfficer = false, ns.Crafters.IsOfficer
	ns.Crafters.IsOfficer = function()
		return officer
	end
	ns.UI.Open("professions")
	local view = ns.UI.BuildView("professions")
	check(not view.pin:IsShown(), "members have no Guild crafters entry")
	officer = true
	view.Refresh()
	check(view.pin:IsShown(), "officers have one")
	view.pin.__scripts.OnMouseDown(view.pin, "LeftButton")
	check(view.crafters.frame:IsShown() and not view.main.frame:IsShown(), "it takes the place of the recipes")
	local function member()
		for _, r in ipairs(view.crafters.list.rows) do
			if r:IsShown() and r.line.kind == "member" then
				return r
			end
		end
	end
	local row = member()
	check(row ~= nil and row.check:IsShown(), "members are listed by profession, each with a box")
	local guid, line = row.line.guid, row.line.skillLine
	local function box(r) -- the fake's checkbox doesn't keep its state
		local on
		r.check.SetChecked, r.check.GetChecked = function(_, v)
			on = v
		end, function()
			return on
		end
	end
	box(row)
	row.check:SetChecked(true)
	row.check.__scripts.OnClick(row.check)
	check(ns.Crafters.Is(guid, line), "the box makes a guild crafter")
	row = member()
	box(row)
	row.check:SetChecked(false)
	row.check.__scripts.OnClick(row.check)
	check(not ns.Crafters.Is(guid, line), "and undoes it")
	local search, typed = view.crafters.box, "tw pe"
	search.GetText = function()
		return typed
	end
	search.SetText = function(_, text) -- as in the game, text set by code is a change too
		typed = text
		search.__scripts.OnTextChanged(search, false)
	end
	search.__scripts.OnTextChanged(search, true)
	local hits = view.crafters.list:Lines()
	check(#hits == 2 and hits[2].guid == PEER and not hits[1].canClose, "officers can search the members")
	typed = "nobody"
	search.__scripts.OnTextChanged(search, true)
	check(view.crafters.list:Lines()[1].text == ns.L.NO_MEMBERS, "and are told when nobody matches")
	search.clear.__scripts.OnClick(search.clear)
	check(member() ~= nil and typed == "", "the X lists everyone again")
	view.SetFilter({ query = "xx" })
	check(not view.crafters.frame:IsShown() and view.main.frame:IsShown(), "a search goes back to the recipes")
	view.pin.__scripts.OnMouseDown(view.pin, "LeftButton")
	officer = false
	view.Refresh()
	check(not view.crafters.frame:IsShown() and not view.pin:IsShown(), "someone no longer an officer loses it")
	ns.Crafters.IsOfficer = realOfficer
	restore()
end

local function prof_window_refresh()
	print("scenario prof_window_refresh")
	local k, restore = peerRecipes(20)
	ns.UI.Window.Reset()
	ns.UI.Open("professions", { skillLine = 164 })
	local view = ns.UI.BuildView("professions")
	local frame, offset = view.main.frame, 0
	frame.GetVerticalScroll = function()
		return offset
	end
	frame.SetVerticalScroll = function(_, to)
		offset = to
	end
	check(shownRows(view.main) == 8 and view.State().recipeID == 1, "eight rows show and the first recipe is selected")
	offset = 36
	frame.__scripts.OnVerticalScroll(frame, offset)
	local second = view.main.rows[1]
	second.__scripts.OnMouseDown(second, "LeftButton")
	check(view.State().recipeID == 2 and view.panel:Lines()[1].entry.recipeID == 2, "a click selects the recipe")
	check(second.selected:IsShown() and not view.main.rows[2].selected:IsShown(), "only its row is marked")
	rebuildProfessions()
	view.Refresh()
	local state = view.State()
	check(
		state.recipeID == 2 and state.skillLine == 164 and offset == 36,
		"a refresh keeps the recipe, the profession and the scroll"
	)
	view.SetFilter("R0")
	check(view.State().recipeID == 1 and offset == 0, "a new search selects the first recipe and goes to the top")
	view.SetFilter({ skillLine = 164 })
	second = view.main.rows[2]
	second.__scripts.OnMouseDown(second, "LeftButton")
	k[2] = nil
	rebuildProfessions()
	check(view.State().recipeID == 1, "the selected recipe's last owner is gone: the first one is selected")
	local store = ns.DB.Store("prof")
	store[PEER] = nil
	rebuildProfessions()
	state = view.State()
	check(state.skillLine == nil and state.recipeID == nil, "the selected profession is gone: back to All")
	ns.UI.Window.Reset()
	restore()
end

-- Makes a list's scroll offset real; returns a function that reads it.
local function fakeScroll(list)
	local frame, offset = list.frame, 0
	frame.GetVerticalScroll = function()
		return offset
	end
	frame.SetVerticalScroll = function(_, to)
		offset = to
		frame.__scripts.OnVerticalScroll(frame, to)
	end
	return function()
		return offset
	end
end

local function clickRow(row)
	row.__scripts.OnMouseDown(row, "LeftButton")
end

-- The page opens with no list; a click on All professions gives every recipe.
local function showAll(view)
	clickRow(view.professions.rows[1])
end

local ENGINEERING = 333 -- any profession the test guild does not have yet

-- PEER learns it, with more recipes (101 to 115) than the list has rows, or forgets it.
local function peerEngineering(known)
	local data = ns.DB.Store("prof")[PEER].data
	data.p[ENGINEERING] = known and { r = 1, m = 300 } or nil
	local recipes = {}
	for i = 101, 115 do
		recipes[i] = 0
	end
	data.k[ENGINEERING] = known and recipes or nil
	rebuildProfessions()
end

local function prof_window_wanted()
	print("scenario prof_window_wanted")
	local _, restore = peerRecipes(20)
	ns.UI.Window.Reset()
	ns.UI.Open("professions", { skillLine = ENGINEERING })
	local view = ns.UI.BuildView("professions")
	local offset = fakeScroll(view.main)
	check(view.State().skillLine == nil and #view.main:Lines() == 20, "a profession nobody has yet shows All")
	view.Refresh()
	check(view.State().skillLine == nil, "and still does after a refresh without it")
	view.main.frame:SetVerticalScroll(52)
	peerEngineering(true)
	local state = view.State()
	check(
		state.skillLine == ENGINEERING and #view.main:Lines() == 15 and state.recipeID == 101,
		"it is selected when it appears, with its first recipe"
	)
	check(offset() == 0, "and the list starts at the top")
	peerEngineering(false)
	check(view.State().skillLine == nil, "once it is gone again the page is back to All")
	peerEngineering(true)
	check(view.State().skillLine == nil, "and stays there when it comes back")
	peerEngineering(false)

	local box = view.Box()
	box.GetText = function()
		return "R"
	end
	for what, choose in pairs({
		["a click on All"] = function()
			clickRow(view.professions.rows[1])
		end,
		["a click on another profession"] = function()
			clickRow(rowOf(view.professions, "skillLine", 164))
		end,
		["typing"] = function()
			box.__scripts.OnTextChanged(box, true)
		end,
		["a text filter"] = function()
			view.SetFilter("R")
		end,
		["another profession filter"] = function()
			view.SetFilter({ skillLine = 164 })
		end,
	}) do
		view.SetFilter({ skillLine = ENGINEERING })
		choose()
		local chosen = view.State().skillLine
		peerEngineering(true)
		flushTimers("typing")
		check(chosen ~= ENGINEERING and view.State().skillLine == chosen, what .. " drops the wanted profession")
		peerEngineering(false)
	end
	ns.UI.Window.Reset()
	restore()
end

local function prof_window_selection()
	print("scenario prof_window_selection")
	local _, restore = peerRecipes(20)
	ns.UI.Window.Reset()
	local seen = watchWindow()
	ns.UI.Open("professions")
	seen.stop()
	local view = ns.UI.BuildView("professions")
	local main, offset = view.main, fakeScroll(view.main)
	local function selectedProf()
		for _, row in ipairs(view.professions.rows) do
			if row:IsShown() and row.selected:IsShown() then
				return row.line.kind
			end
		end
	end
	check(view.State().home and #main:Lines() == 0 and not main.frame:IsShown(), "it opens with no list")
	check(view.Box():IsShown() and selectedProf() == nil, "only the search box, and no profession picked")
	view.Box().__scripts.OnArrowPressed(view.Box(), "DOWN")
	check(view.State().recipeID == nil, "an arrow has nothing to move through")
	showAll(view)
	check(
		#main:Lines() == 20 and main.frame:IsShown() and selectedProf() == "all",
		"All professions lists every recipe"
	)
	view.Refresh()
	check(#main:Lines() == 20, "and a refresh keeps it")
	view.Box().clear.__scripts.OnClick(view.Box().clear)
	check(view.State().home, "clearing the search goes back to the start")
	showAll(view)
	local function markedRow()
		for i, row in ipairs(main.rows) do
			if row:IsShown() and row.line.kind == "recipe" and row.selected:IsShown() then
				return i, row.line.entry.recipeID
			end
		end
	end

	main.frame:SetVerticalScroll(324)
	clickRow(main.rows[6])
	check(view.State().recipeID == 15, "recipe 15 is selected")
	main.frame:SetVerticalScroll(0)
	view.SetFilter({ skillLine = 164, recipeID = 15 })
	local _, marked = markedRow()
	check(marked == 15 and view.State().recipeID == 15, "a filter naming a recipe brings it into view")
	main.frame:SetVerticalScroll(0)
	view.Refresh()
	check(offset() == 0, "a refresh does not scroll back to it")

	clickRow(main.rows[3])
	check(view.State().recipeID == 3, "recipe 3 is selected")
	local passedOn
	local realModified, realHandle = env.IsModifiedClick, env.HandleModifiedItemClick
	env.IsModifiedClick = function()
		return true
	end
	env.HandleModifiedItemClick = function(link)
		passedOn = link
	end
	local realLink = env.C_Spell.GetSpellLink
	helpers.fake(env.C_Spell, "GetSpellLink", function(id)
		return "link " .. id
	end)
	clickRow(main.rows[4])
	check(passedOn == "link 4" and view.State().recipeID == 3, "a modified click goes to the game, not the selection")
	env.IsModifiedClick, env.HandleModifiedItemClick = realModified, realHandle
	helpers.fake(env.C_Spell, "GetSpellLink", realLink)
	clickRow(rowOf(view.professions, "skillLine", 164))
	check(view.State().recipeID == 1 and markedRow() == 1, "a profession click selects the first recipe")
	clickRow(main.rows[3])
	local box = view.Box()
	box.GetText = function()
		return "R0"
	end
	box.__scripts.OnTextChanged(box, true)
	flushTimers("typing")
	check(view.State().recipeID == 1 and markedRow() == 1, "typing selects the first recipe")
	box.__scripts.OnArrowPressed(box, "DOWN")
	check(view.State().recipeID == 2, "the down arrow selects the next")
	box.__scripts.OnArrowPressed(box, "UP")
	box.__scripts.OnArrowPressed(box, "UP")
	check(view.State().recipeID == 1, "the up arrow the one before, and stops at the first")
	box.__scripts.OnTextChanged(box, true)
	box.__scripts.OnArrowPressed(box, "DOWN")
	flushTimers("typing")
	check(view.State().recipeID == 2, "an arrow right after typing moves in the new results")

	-- Materials: "zinc" names two, "zinc bar" one. Neither is a recipe's name.
	local realCatalog, realItem = ns.Prof.Catalog, env.C_Item.GetItemNameByID
	ns.Prof.Catalog = { [164] = { 1, 0, 0, 1, "901,1", 2, 0, 0, 1, "902,1", 3, 0, 0, 1, "902,1" } }
	helpers.fake(env.C_Item, "GetItemNameByID", function(id)
		return id == 901 and "Zinc Bar" or id == 902 and "Zinc Ore" or realItem(id)
	end)
	view.SetFilter("zinc")
	check(#main:Lines() == 2 and view.State().recipeID == nil, "several materials show as closed headings")
	box.__scripts.OnArrowPressed(box, "DOWN")
	check(view.State().recipeID == nil, "with nothing for the arrows to move through")
	clickRow(main.rows[2])
	check(#main:Lines() == 4 and view.State().recipeID == 2, "a click opens one and selects its first recipe")
	box.__scripts.OnArrowPressed(box, "DOWN")
	check(view.State().recipeID == 3, "the arrows move through it")
	clickRow(main.rows[2])
	check(#main:Lines() == 2 and view.State().recipeID == 3, "closing it keeps the selection")
	view.SetFilter("zinc bar")
	check(#main:Lines() == 2 and view.State().recipeID == 1, "a single material starts open")
	ns.Prof.Catalog = realCatalog
	helpers.fake(env.C_Item, "GetItemNameByID", realItem)
	ns.UI.Window.Reset()
	restore()
end

-- Item names arrive one by one, over several frames.
local function prof_window_names()
	print("scenario prof_window_names")
	local k, restore = peerRecipes(3)
	local realName, realAfter = env.C_Item.GetItemNameByID, env.C_Timer.After
	local names, waiting = {}, {}
	helpers.fake(env.C_Item, "GetItemNameByID", function(id)
		return names[id]
	end)
	for i = 1, 3 do
		k[i] = 200 + i
	end
	rebuildProfessions()
	ns.UI.Window.Reset()
	ns.UI.Open("professions")
	flushTimers("names page")
	local view, refreshes = ns.UI.BuildView("professions"), 0
	showAll(view)
	local realRefresh = view.Refresh
	view.Refresh = function()
		refreshes = refreshes + 1
		realRefresh()
	end
	helpers.fake(env.C_Timer, "After", function(seconds, fn)
		waiting[#waiting + 1] = { seconds, fn }
	end)
	-- Runs the timers due within a frame; the longer ones keep waiting.
	local function frame()
		local due = waiting
		waiting = {}
		for _, timer in ipairs(due) do
			if timer[1] == 0 then
				timer[2]()
			else
				waiting[#waiting + 1] = timer
			end
		end
	end
	local function burst()
		for i = 1, 3 do
			names[200 + i] = "Named " .. i
			fire("ITEM_DATA_LOAD_RESULT", 200 + i, true)
			frame()
		end
	end
	burst()
	check(refreshes == 0 and #waiting == 1, "names arriving over several frames wait for one refresh")
	for _, timer in ipairs(waiting) do
		timer[2]()
	end
	waiting = {}
	check(refreshes == 1 and view.main:Lines()[1].text == "Named 1", "one refresh shows them")
	burst()
	check(#waiting == 1, "a later burst gets its own refresh")
	helpers.fake(env.C_Timer, "After", realAfter)
	for _, timer in ipairs(waiting) do
		timer[2]()
	end
	helpers.fake(env.C_Item, "GetItemNameByID", realName)
	ns.UI.Window.Reset()
	restore()
end

local function prof_window_focus()
	print("scenario prof_window_focus")
	ns.UI.Window.Reset()
	ns.UI.Open("professions")
	local view, foci = ns.UI.BuildView("professions"), 0
	local box = view.Box()
	box.SetFocus = function()
		foci = foci + 1
	end
	box.IsVisible = function(self)
		local f = self
		while f and f ~= env.UIParent do
			if not f:IsShown() then
				return false
			end
			f = f.__parent
		end
		return true
	end
	check(foci == 0, "opening does not focus the box at once")
	flushTimers("focus")
	check(foci == 1, "the box gets the focus once timers run")
	view.Focus()
	env.YourGuildFrame:Hide()
	flushTimers("focus, hidden")
	check(foci == 1, "a window hidden first gets no focus")
	env.YourGuildFrame:Show()
	view.Focus()
	local realCombat = env.InCombatLockdown
	env.InCombatLockdown = function()
		return true
	end
	flushTimers("focus, combat")
	env.InCombatLockdown = realCombat
	check(foci == 1, "no focus in combat")
	ns.UI.Window.Reset()
end

local function prof_window_skin()
	print("scenario prof_window_skin")
	local _, restore = peerRecipes(2)
	local calls, accent = {}, { 0.1, 0.2, 0.3 }
	local S = {
		GetAccentColor = function()
			return unpack(accent)
		end,
	}
	for _, kind in ipairs({ "EditBox", "Button", "Tab", "SetTabSelection", "Panel", "SquareIcon", "Font" }) do
		calls[kind] = {}
		S[kind] = function(...)
			calls[kind][#calls[kind] + 1] = { ... }
		end
	end
	local function open(skin)
		ns.UI.Window.Reset()
		env.EllesmereUI = skin and {} or nil
		skinCallback(skin)
		local seen = watchWindow()
		ns.UI.Open("professions")
		seen.stop()
		local view = ns.UI.BuildView("professions")
		showAll(view)
		local row, color = view.main.rows[1], {}
		row.selected.SetColorTexture = function(_, ...)
			color = { ... }
		end
		local function selectedColor()
			view.main:Redraw()
			return ("%.2f %.2f %.2f %.2f"):format(unpack(color))
		end
		return view, seen, selectedColor
	end

	local view, seen, selectedColor = open(S)
	check(#view.professions.rows == 16, "with a skin, All and 12 professions fit")
	check(
		#madeWith(seen, "UIPanelButtonTemplate") == 0,
		"skinned buttons are plain, so no script redraws Blizzard's art"
	)
	check(calls.EditBox[1][1] == view.Box(), "the search box goes through the skin")
	check(
		#calls.Panel == 2 and calls.Panel[2][1] == view.panel.frame.__parent.__parent,
		"both panels go through the skin"
	)
	check(#calls.SquareIcon > 0 and #calls.Font > 0, "icons and texts go through the skin")
	local whispers = 0
	for _, c in ipairs(calls.Button) do
		whispers = whispers + (c[1].__text == ns.L.WHISPER and 1 or 0)
	end
	check(whispers == 12, "every Whisper button goes through the skin")
	check(selectedColor() == "0.10 0.20 0.30 0.35", "the selected row takes the skin's accent colour")
	accent = { 0.4, 0.5, 0.6 }
	check(selectedColor() == "0.40 0.50 0.60 0.35", "and follows a change on the next redraw")
	S.GetAccentColor = function()
		error("broken")
	end
	check(selectedColor() == "1.00 0.82 0.00 0.35", "a failing accent call gives gold")
	S.GetAccentColor = nil
	check(selectedColor() == "1.00 0.82 0.00 0.35", "a skin with no accent call gives gold")

	view, seen, selectedColor = open(nil)
	check(selectedColor() == "1.00 0.82 0.00 0.35", "without a skin the selected row is gold")
	check(#view.professions.rows == 16, "without a skin, All and 12 professions fit")
	check(#madeWith(seen, "InsetFrameTemplate") == 2, "without a skin the panels use Blizzard's inset")
	check(#madeWith(seen, "UIPanelButtonTemplate") == 14, "and the buttons Blizzard's button")
	ns.UI.Window.Reset()
	restore()
end

local function shift_click_link()
	print("scenario shift_click_link")
	ns.Core:SetEnabled("pagestub", false)
	ns.Core:SetEnabled("prof", false)
	ns.Core:SetEnabled("professions", true)
	wire()
	-- The roster professions_page uses: a smaller one would purge the records of guildmates it leaves out.
	fakeGuild("Hearthfolk", {
		{ name = "Tester", guid = ME },
		{ name = "Peer Two", guid = PEER },
		{ name = "Third One", guid = "Player-1-00000003", offline = true },
		{ name = "Third Alt", guid = "Player-1-00000004" },
	})
	refreshRoster()
	fire("PLAYER_GUILD_UPDATE", "player")
	flushTimers("shift click login")
	local k, restore = peerRecipes(2)
	k[1] = 100
	rebuildProfessions()
	ns.UI.Window.Reset()
	ns.UI.Open("professions")
	local view = ns.UI.BuildView("professions")
	showAll(view)
	local box = view.Box()
	local inBox, sets, shown = false, 0, nil
	local function watchBox(b, hasFocus)
		helpers.fake(b, "HasFocus", hasFocus)
		local realSetText = b.SetText
		helpers.fake(b, "SetText", function(self, text)
			sets, shown = sets + 1, text
			return realSetText(self, text)
		end)
	end
	watchBox(box, function()
		return inBox
	end)
	local cleared = 0
	helpers.fake(box, "ClearFocus", function()
		cleared = cleared + 1
	end)
	local link = "|cff1eff00|Hitem:100::::::::|h[Mithril Bracers]|h|r"
	local function click(text)
		pageChat.InsertLink(text)
	end
	local function untouched(what)
		check(view.State().query == "" and sets == 0 and #view.main:Lines() == 2, what)
	end

	click(link)
	untouched("an unfocused box ignores a shift-clicked item")
	inBox = true
	click("|cff71d5ff|Hspell:1|h[Mithril Bracers]|h|r")
	untouched("a spell link is ignored")
	local realSecret = env.issecretvalue
	env.issecretvalue = function()
		return true
	end
	click(link) -- a secret is still type "string"; only the guard tells it apart
	env.issecretvalue = realSecret
	untouched("a secret value is rejected before any string operation")
	click(nil)
	untouched("a non-string is ignored")
	local row = rowOf(view.panel, "guid", PEER)
	local button = row and row.button
	check(button ~= nil, "the panel has a Whisper button")
	local realBox = pageChat.ChooseBoxForSend
	helpers.fake(pageChat, "ChooseBoxForSend", function()
		return { SetTellTarget = function() end, SetChatType = function() end }
	end)
	if button then
		button.__scripts.OnClick(button)
	end
	helpers.fake(pageChat, "ChooseBoxForSend", realBox)
	untouched("a Whisper click leaves the search alone")

	click(link)
	local found = view.main:Lines()
	check(
		view.State().query == link and #found == 1 and found[1].entry.recipeID == 1,
		"a focused box searches the link"
	)
	check(sets == 1 and shown == link, "and shows it in the box")
	check(cleared == 0, "the box keeps its focus, ready for the next shift-click")

	local installs, realHook = 0, env.hooksecurefunc
	env.hooksecurefunc = function(...)
		installs = installs + 1
		return realHook(...)
	end
	ns.UI.Window.Reset()
	ns.UI.Open("professions")
	env.hooksecurefunc = realHook
	check(installs == 0, "building the page again installs no second hook")
	view = ns.UI.BuildView("professions")
	box = view.Box()
	sets = 0
	watchBox(box, function()
		return true
	end)
	click(link)
	check(sets == 1 and view.State().query == link, "after a rebuild one click searches once, on the current page")
	ns.UI.Window.Reset()
	restore()
end

guild_crafters_page()
prof_window_refresh()
prof_window_wanted()
prof_window_selection()
prof_window_names()
prof_window_focus()
shift_click_link()
prof_window_skin()

local function full_catalog()
	print("scenario full_catalog")
	ns.Prof.Catalog = catalog
	local _, restore = peerRecipes(2) -- made-up recipes 1 and 2, on top of the real ones
	ns.UI.Window.Reset()
	local seen = watchWindow()
	ns.UI.Open("professions", { skillLine = 164 })
	seen.stop()
	local view = ns.UI.BuildView("professions")
	local recipes, groups = 0, {}
	for _, line in ipairs(view.main:Lines()) do
		if line.kind == "group" then
			groups[#groups + 1] = line.text
		else
			recipes = recipes + 1
		end
	end
	check(recipes == 443, "Blacksmithing lists its 441 recipes and the two known ones")
	check(#groups == 33 and groups[1] == "Camping" and groups[33] == ns.L.OTHER, "under the game's 32 groups and Other")
	local shown, tips = #view.main:Lines(), {}
	clickRow(view.main.rows[1])
	check(#view.main:Lines() == shown - 3, "a click on a heading hides its three recipes")
	clickRow(view.main.rows[1])
	check(#view.main:Lines() == shown, "and another shows them")
	view.main:ShowLine(1)
	local row
	for _, r in ipairs(view.main.rows) do
		row = row or (r.line.kind == "recipe" and r.line.entry.recipeID > 2 and r) or nil
	end
	check(row ~= nil and row.who.__text == ns.L.NO_CRAFTER, "a recipe nobody can make says so")
	---@cast row -nil
	row.__scripts.OnMouseDown(row, "LeftButton")
	local said
	for _, line in ipairs(view.panel:Lines()) do
		said = said or line.text == ns.L.NO_CRAFTER
	end
	check(said, "and so does its panel")
	helpers.fake(env, "GameTooltip", {
		SetOwner = function() end,
		Show = function() end,
		Hide = function()
			tips[#tips + 1] = "hide"
		end,
		IsOwned = function()
			return false
		end,
		SetItemByID = function(_, id)
			tips[#tips + 1] = id
		end,
		AddLine = function() end,
	})
	local cell = view.reagents.rows[1]
	check(cell:IsShown() and cell.info.__text:find("^%d+/%d+$") ~= nil, "the panel lists the recipe's reagents")
	row.__scripts.OnEnter(row)
	cell.__scripts.OnEnter(cell)
	row.__scripts.OnLeave(row)
	check(
		tips[1] == row.line.entry.id and tips[2] == cell.line.id and tips[3] == "hide",
		"recipes and reagents show the item's tooltip under the mouse"
	)
	helpers.fake(env, "GameTooltip", nil)
	-- A recipe with a reagent something makes, and one with a reagent nothing does.
	local function recipeWith(craftable)
		for _, e in ipairs(ns.Prof.Index.List(nil, 164)) do
			for i, r in ipairs(ns.Prof.Lines.Reagents(e)) do
				if i <= #view.reagents.rows and (r.recipe ~= nil) == craftable then
					return e.recipeID, i, r.recipe
				end
			end
		end
	end
	local back = view.panel.heading.back
	local plainID, plainAt = recipeWith(false)
	view.SetFilter({ skillLine = 164, recipeID = plainID })
	clickRow(view.reagents.rows[plainAt])
	check(view.State().recipeID == plainID and not back:IsShown(), "a click on a reagent nothing makes does nothing")
	local fromID, at, made = recipeWith(true)
	view.SetFilter({ query = "", recipeID = fromID })
	clickRow(view.reagents.rows[at])
	local now = view.State()
	check(
		now.recipeID == made.recipeID and now.skillLine == made.skillLine and back:IsShown(),
		"a click on one that can be crafted opens its recipe, with a Back button"
	)
	back.__scripts.OnClick(back)
	now = view.State()
	check(
		now.recipeID == fromID and now.skillLine == nil and not back:IsShown(),
		"which returns to the recipe and the list it was in"
	)
	clickRow(view.reagents.rows[at])
	view.SetFilter({ skillLine = 164 })
	check(not back:IsShown(), "and is gone once you go somewhere else")
	view.SetFilter({ query = "", recipeID = fromID })
	clickRow(view.reagents.rows[at])
	local box = view.Box()
	box.GetText = function()
		return "zz"
	end
	box.__scripts.OnTextChanged(box, true)
	back.__scripts.OnClick(back)
	check(view.State().query == "zz", "a click on it while the search is still waiting does nothing")
	flushTimers("typing")

	-- Where a recipe comes from, with the sources addon and without it.
	local heading, opened = view.panel.heading, nil
	local ends = {} -- what each right end is tied to
	for _, part in ipairs({ "name", "source", "back" }) do
		helpers.fake(heading[part], "SetPoint", function(_, point, to)
			if point == "RIGHT" then
				ends[part] = to
			end
		end)
	end
	helpers.fake(ns.Prof.CopyBox, "Open", function(url, title)
		opened = url .. " " .. title
	end)
	view.SetFilter({ query = "", recipeID = fromID })
	check(
		heading.source.__text == ns.Prof.Lines.Source(heading.entry) and not heading.wowhead:IsShown(),
		"without the sources addon the title is as it was"
	)
	check(ends.name == heading.ask, "and its name ends at Ask guild")
	local texts = { [fromID] = "Trained in Ironforge" }
	helpers.fake(env, "YourGuildSources", {
		Text = function(id)
			return texts[id]
		end,
		Link = function(id)
			return "https://example.com/" .. id
		end,
	})
	local function drawn(id, text, canGoBack)
		local leftmost = canGoBack and heading.back or heading.wowhead
		check(
			heading.line.entry.recipeID == id
				and heading.source.__text == ns.Prof.Lines.Source(heading.entry) .. " - " .. text
				and heading.wowhead:IsShown()
				and heading.back:IsShown() == canGoBack
				and ends.name == leftmost
				and ends.source == nil -- it runs under the buttons, whichever show
				and ends.back == heading.wowhead,
			text .. (canGoBack and ", with Back" or "")
		)
	end
	view.SetFilter({ query = "", recipeID = fromID })
	drawn(fromID, "Trained in Ironforge", false)
	clickRow(view.reagents.rows[at])
	drawn(made.recipeID, ns.L.SOURCE_UNKNOWN, true)
	heading.wowhead.__scripts.OnClick(heading.wowhead)
	check(
		opened == "https://example.com/" .. made.recipeID .. " " .. heading.line.text,
		"the button opens the link to copy"
	)
	back.__scripts.OnClick(back)
	drawn(fromID, "Trained in Ironforge", false)
	texts = { [made.recipeID] = "Quest: Pain" }
	view.SetFilter({ query = "", recipeID = fromID })
	drawn(fromID, ns.L.SOURCE_UNKNOWN, false)
	clickRow(view.reagents.rows[at])
	drawn(made.recipeID, "Quest: Pain", true)
	helpers.fake(env, "YourGuildSources", nil)

	check(#view.professions:Lines() == 16, "every profession is listed, under three headings")
	check(view.professions:Lines()[1].detail:find("^%d+ of 2209 recipes$") ~= nil, "All counts every recipe")
	ns.UI.Window.Reset()
	ns.Prof.Catalog = {}
	restore()
end

local function copy_box()
	print("scenario copy_box")
	ns.UI.Window.Reset()
	ns.UI.Open("professions")
	local mac = false
	helpers.fake(env, "IsMacClient", function()
		return mac
	end)
	local calls, text = {}, nil
	local seen = watchWindow()
	local realCreate = env.CreateFrame
	env.CreateFrame = function(kind, ...)
		local f = realCreate(kind, ...)
		if kind == "EditBox" then
			f.SetText = function(_, to)
				text = to
			end
			for _, name in ipairs({ "HighlightText", "SetFocus", "ClearFocus" }) do
				f[name] = function()
					calls[name] = (calls[name] or 0) + 1
				end
			end
		end
		return f
	end
	ns.Prof.CopyBox.Open("https://example.com/a", "Mithril Bracers")
	env.CreateFrame = realCreate
	seen.stop()
	local frame = ns.Prof.CopyBox.frame
	local box = frame.box
	check(frame:IsShown() and text == "https://example.com/a", "the copy box shows the link")
	check(calls.HighlightText == 1 and calls.SetFocus == 1, "selected, with the keyboard in it")
	check(frame.title.__text == "Mithril Bracers", "names the recipe")
	check(frame.hint.__text == ns.L.COPY_HINT_FMT:format("Ctrl+C"), "and says how to copy it")
	text = "x"
	box.__scripts.OnTextChanged(box, true)
	check(text == "https://example.com/a" and calls.HighlightText == 2, "typing over the link puts it back, selected")
	box.__scripts.OnTextChanged(box, false)
	check(calls.HighlightText == 2, "and text set by code changes nothing")
	box.__scripts.OnMouseUp(box)
	check(calls.HighlightText == 3, "a click in it keeps the link selected")
	box.__scripts.OnEnterPressed(box)
	check(calls.HighlightText == 4 and not calls.ClearFocus, "and Enter keeps the keyboard there")
	box.__scripts.OnEscapePressed(box)
	check(not frame:IsShown(), "Escape closes it")
	mac = true
	ns.Prof.CopyBox.Open("https://example.com/b", "Elixir")
	check(ns.Prof.CopyBox.frame == frame and frame:IsShown(), "it opens again")
	check(text == "https://example.com/b", "with the new link")
	check(frame.title.__text == "Elixir", "and the new name")
	check(frame.hint.__text == ns.L.COPY_HINT_FMT:format("Cmd+C"), "and a Mac's own keys")
	frame.close.__scripts.OnClick(frame.close)
	check(not frame:IsShown(), "the X closes it too")
	ns.UI.Window.Reset()
	ns.UI.Open("professions")
	ns.Prof.CopyBox.Open("https://example.com/c", "Elixir")
	check(ns.Prof.CopyBox.frame:GetParent() == env.YourGuildFrame, "a rebuilt window gets its own")
	ns.UI.Window.Reset()
end

copy_box()

full_catalog()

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
		function t:AddDoubleLine(left, right)
			self.lines[#self.lines + 1] = left .. " | " .. right
		end
		return t
	end
	ns.Core:SetEnabled("professions", true)
	ns.Core:ModuleDB("professions").tooltip = true
	local t = tip()
	local data = { id = 100 }
	Hooks.OnTooltip(t, data)
	local block = table.concat(t.lines, "\n")
	check(block:find("\nCrafted by | ", 1, true) ~= nil, "an item's tooltip has a Crafted by block")
	check(
		block:find("\nPeer Two | online", 1, true) and block:find("\nThird Alt | online", 1, true),
		"with a line per crafter, an alt's owner as the online character"
	)
	check(t.lines[#t.lines] == ns.L.ALT_CLICK, "and the Alt-click hint")
	local t1b = tip()
	Hooks.OnTooltip(t1b, data) -- a refresh reuses the data table and must still get its line
	check(#t1b.lines == #t.lines, "a refresh with the same data table still gets the block")
	local tf = tip()
	tf.IsForbidden = function()
		return true
	end
	Hooks.OnTooltip(tf, data)
	check(#tf.lines == 0, "a forbidden tooltip gets no line")
	local t2 = tip()
	Hooks.OnTooltip(t2, { id = 12345 })
	check(#t2.lines == 0, "an item no recipe makes gets no line")
	Hooks.OnTooltip(t2, {})
	check(#t2.lines == 0, "no item id gets no line")
	Hooks.OnSpellTooltip(t2, { id = 100 })
	check(#t2.lines == 0, "a spell that is no recipe gets no line")
	Hooks.OnSpellTooltip(t2, { id = 1 })
	check(table.concat(t2.lines, "\n") == block, "an enchant's tooltip has the same block")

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

	local calls = {}
	local realOpen = ns.UI.Open
	ns.UI.Open = function(name, filter)
		calls[#calls + 1] = { name, filter }
	end

	-- catalogue items: one nobody can make, and Alt-click
	local realFor = ns.Prof.Index.CraftersFor
	helpers.fake(ns.Prof.Index, "CraftersFor", function(id)
		return id == 7 and {} or nil, { skillLine = 164 }
	end)
	local t6 = tip()
	Hooks.OnTooltip(t6, { id = 7 })
	check(t6.lines[#t6.lines] == ns.L.NO_CRAFTER, "an item nobody can make yet says No known crafter")
	helpers.fake(ns.Prof.Index, "CraftersFor", function()
		local many = {}
		for n = 1, 100 do
			many[n] = { guid = "many" .. n, status = n == 1 and "online" or "offline" }
		end
		return many, { skillLine = 164 }
	end)
	local realGet = ns.Roster.Get
	ns.Roster.Get = function(guid)
		return { name = "Crafter " .. guid }
	end
	local t7 = tip()
	Hooks.OnTooltip(t7, { id = 7 })
	ns.Roster.Get, ns.Prof.Index.CraftersFor = realGet, realFor
	check(
		#t7.lines == 9 and t7.lines[3] == "Crafter many1 | online" and t7.lines[8] == "and 95 more",
		"a hundred crafters take five lines and a count"
	)
	local alt, other = true, false
	local real = { env.IsAltKeyDown, env.IsShiftKeyDown }
	helpers.fake(env, "IsAltKeyDown", function()
		return alt
	end)
	helpers.fake(env, "IsShiftKeyDown", function()
		return other
	end)
	Hooks.OnItemClick("|cffffffff|Hitem:12345::|h[x]|h|r")
	Hooks.OnItemClick(nil)
	other = true
	Hooks.OnItemClick("|cffffffff|Hitem:100::|h[x]|h|r")
	check(#calls == 0, "Alt-click leaves alone what no recipe makes, and other modifiers")
	other = false
	Hooks.OnItemClick("|cffffffff|Hitem:100::|h[x]|h|r")
	check(#calls == 1 and calls[1][2].recipeID == 1, "Alt-click on an item opens the window on its recipe")
	Hooks.OnItemClick("|cffffffff|Hspell:100|h[x]|h|r")
	Hooks.OnItemClick("|cffffffff|Hspell:1|h[x]|h|r")
	Hooks.OnItemClick("|cffffffff|Henchant:1|h[x]|h|r")
	check(#calls == 3 and calls[3][2].recipeID == 1, "and on an enchant, but not on any other spell")
	helpers.fake(env, "IsAltKeyDown", real[1])
	helpers.fake(env, "IsShiftKeyDown", real[2])
	calls[1], calls[2], calls[3] = nil, nil, nil

	-- profession window tab
	local pf = env.CreateFrame("Frame")
	pf.BookPage = env.CreateFrame("Frame", nil, pf)
	pf.BookPage:Hide()
	pf.ProfessionsOverviewTab = env.CreateFrame("Frame", nil, pf)
	pf.rightProfessionTabs = { env.CreateFrame("Frame", nil, pf), env.CreateFrame("Frame", nil, pf) }
	pf.rightProfessionTabs[2]:Hide()
	pf.RefreshRightTabs = function() end
	local tab = Hooks.AttachTab(pf)
	local under
	tab.SetPoint = function(_, _, anchor)
		under = anchor
	end
	pf:RefreshRightTabs()
	check(under == pf.rightProfessionTabs[1], "the tab sits under the last of Blizzard's that shows")
	pf.rightProfessionTabs[2]:Show()
	pf:RefreshRightTabs()
	check(under == pf.rightProfessionTabs[2], "and moves down when a profession is learned")
	check(tab ~= nil and Hooks.AttachTab(pf) == tab, "the tab is created once")
	local function clickTab()
		tab:GetScript("OnMouseUp")(tab, "LeftButton", true)
	end
	helpers.fake(env.C_TradeSkillUI, "GetBaseProfessionInfo", function()
		return { professionID = 164 }
	end)
	clickTab()
	check(
		calls[1] and calls[1][1] == "professions" and calls[1][2].skillLine == 164,
		"on a profession's page the tab opens the directory on it"
	)
	helpers.fake(env.C_TradeSkillUI, "IsTradeSkillLinked", function()
		return true
	end)
	clickTab()
	check(#calls == 2 and calls[2][2] == nil, "on someone else's linked one it just opens")
	helpers.fake(env.C_TradeSkillUI, "IsTradeSkillLinked", function()
		return false
	end)
	pf.BookPage:Show()
	clickTab()
	check(#calls == 3 and calls[3][2] == nil, "and on the overview too")
	ns.Core:SetEnabled("professions", false)
	pf:GetScript("OnShow")(pf)
	check(not tab:IsShown(), "the tab hides when the module is disabled")
	ns.Core:SetEnabled("professions", true)

	-- the search on the overview page
	local Strip = ns.Prof.Strip
	check(Strip.Attach(pf) == nil, "no search on a window without the three lower boxes")
	local content = env.CreateFrame("Frame", nil, pf.BookPage)
	pf.BookPage.ProfessionsContentFrame = content
	local heights = {}
	for n = 1, 3 do
		local card = env.CreateFrame("Frame", nil, content)
		heights[n] = 275
		card.GetHeight = function()
			return heights[n]
		end
		card.SetHeight = function(_, h)
			heights[n] = h
		end
		content["SecondaryProfession" .. n] = card
	end
	local inCombat = env.InCombatLockdown
	env.InCombatLockdown = function()
		return true
	end
	local made = watchWindow()
	local strip = Strip.Attach(pf)
	made.stop()
	check(not strip:IsShown() and heights[1] == 275, "in combat Blizzard's boxes are left alone")
	env.InCombatLockdown = inCombat
	strip.__scripts.OnEvent(strip, "PLAYER_REGEN_ENABLED")
	check(strip:IsShown() and heights[1] == 213 and heights[3] == 213, "after it they make room for the search")

	flushTimers("strip sync") -- nothing of the store may be waiting when the test swaps it
	local _, restore = peerRecipes(20)
	local typed = "R0"
	strip.box.GetText = function()
		return typed
	end
	strip.box.SetText = function(_, text)
		typed = text
	end
	strip.box.__scripts.OnTextChanged(strip.box, true)
	check(not strip.results:IsShown(), "typing waits before it searches")
	flushTimers("strip typing")
	check(strip.results:IsShown() and #strip.list:Lines() == 9, "then lists the matches")
	local first = strip.list.rows[1]
	check(first.info.__text == "Peer Two" and first.button:IsShown(), "with who makes it, and Whisper")
	local told
	local realTell = env.ChatFrameUtil
	env.ChatFrameUtil = {
		ChooseBoxForSend = function()
			return {
				SetTellTarget = function(_, name)
					told = name
				end,
				SetChatType = function() end,
			}
		end,
		OpenChat = function() end,
	}
	first.button.__scripts.OnClick(first.button)
	env.ChatFrameUtil = realTell
	check(told == "Peer Two", "which whispers them")
	local box, lines = strip.box, strip.list:Lines()
	local function press(key)
		box.__scripts.OnArrowPressed(box, key)
	end
	local function marked()
		local at
		for _, row in ipairs(strip.list.rows) do
			if row:IsShown() and row.bar:IsShown() then
				check(at == nil, "one result is marked")
				at = row.line.entry.recipeID
			end
		end
		return at
	end
	check(marked() == lines[1].entry.recipeID, "the first result is marked")
	press("UP")
	press("LEFT")
	check(marked() == lines[1].entry.recipeID, "up stops at the top, and left and right are the box's own")
	press("DOWN")
	press("DOWN")
	strip.search()
	check(marked() == lines[3].entry.recipeID, "the arrows move the mark, and new data leaves it there")
	for _ = 1, #lines do
		press("DOWN")
	end
	check(marked() == lines[#lines].entry.recipeID, "down stops at the end, scrolled into view")
	box.__scripts.OnEnterPressed(box)
	check(calls[#calls][2].recipeID == lines[#lines].entry.recipeID, "Enter opens the marked one")
	typed = "R01"
	box.__scripts.OnTextChanged(box, true)
	box.__scripts.OnEnterPressed(box)
	check(calls[#calls][2].query == "R01", "right after typing, Enter searches first")
	local count = #calls
	typed = "nothing has this name"
	box.__scripts.OnTextChanged(box, true)
	box.__scripts.OnEnterPressed(box)
	check(#calls == count, "and with no results it opens nothing")

	-- a recipe of our own
	local did = {}
	local realIsMe = ns.Prof.Lines.IsMe
	helpers.fake(ns.Prof.Lines, "IsMe", function()
		return true
	end)
	helpers.fake(env.C_TradeSkillUI, "CloseTradeSkill", function()
		did[#did + 1] = "close"
	end)
	local shown
	helpers.fake(env.C_TradeSkillUI, "OpenRecipe", function(id)
		did[#did + 1] = id
		shown = strip.results:IsShown()
	end)
	typed = "R0"
	box.__scripts.OnTextChanged(box, true)
	box.__scripts.OnEnterPressed(box)
	check(did[1] == "close" and did[2] == lines[1].entry.recipeID and #calls == count, "our own opens in Blizzard's")
	check(shown and not strip.results:IsShown(), "before the results hide, or the game blocks it")
	helpers.fake(env, "InCombatLockdown", function()
		return true
	end)
	typed = "R0"
	box.__scripts.OnTextChanged(box, true)
	box.__scripts.OnEnterPressed(box)
	check(#did == 2 and #calls == count + 1, "but not in a fight")
	helpers.fake(env, "InCombatLockdown", inCombat)
	helpers.fake(ns.Prof.Lines, "IsMe", realIsMe)

	typed = "R0"
	box.__scripts.OnTextChanged(box, true)
	flushTimers("strip typing again")
	clickRow(strip.list.rows[3])
	local opened = calls[#calls][2]
	check(opened.query == "R0" and opened.recipeID == 3, "a click opens the window on that recipe")
	check(typed == "" and not strip.results:IsShown(), "and clears the search")
	ns.UI.Open = realOpen
	ns.UI.Window.Reset()
	ns.UI.Open("professions", opened)
	check(ns.UI.BuildView("professions").State().recipeID == 3, "the window selects it")
	ns.UI.Window.Reset()
	restore()
	ns.Core:SetEnabled("professions", false)
	pf.BookPage:GetScript("OnShow")(pf.BookPage)
	check(not strip:IsShown() and heights[1] == 275, "the boxes get their size back when the module is disabled")
	ns.Core:SetEnabled("professions", true)
end

hooks()

local function virtual_list()
	print("scenario virtual_list")
	local H, nilLine = 20, false
	local parent = env.CreateFrame("Frame")
	local barSeen, template, hidesIdleBar
	local realCreate = env.CreateFrame
	env.CreateFrame = function(kind, name, p, tpl)
		local f = realCreate(kind, name, p, tpl)
		if kind == "ScrollFrame" then
			template = tpl
			f.ScrollBar = {
				ClearAllPoints = function() end,
				SetPoint = function() end,
				SetHideIfUnscrollable = function(_, hide)
					hidesIdleBar = hide
				end,
			}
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
	check(hidesIdleBar == true, "a bar with nothing to scroll hides")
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

	local range = 0
	frame.UpdateScrollChildRect = function()
		range = (#list:Lines() - 10) * H
	end
	-- Like the real bar, which sends the frame back to the end of the range it knows.
	helpers.fake(frame, "SetVerticalScroll", function(_, to)
		offset = math.min(to, range)
		set = offset
	end)
	offset, set = 0, nil
	list:ShowLine(10)
	check(set == nil, "ShowLine leaves the scroll alone for a line in view")
	list:ShowLine(11)
	check(set == H and shown()[10] == 11, "a line below the view scrolls just into it")
	list:ShowLine(100)
	check(set == 90 * H and shown()[10] == 100, "the last line too")
	list:ShowLine(50)
	check(set == 49 * H and shown()[1] == 50, "a line above the view becomes the first row")
	list:ShowLine(100)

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
