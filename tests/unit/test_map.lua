-- The Map feature: what it sends, when, and whose dots it draws.
local function vector(x, y)
	return {
		GetXY = function()
			return x, y
		end,
	}
end

-- A client with one player in a guild. Change w to move them, pass time or turn addons on.
local function world(t, w)
	w.now, w.map, w.x, w.y, w.online = w.now or 100, 1436, 0.5, 0.25, 10
	w.addons, w.sent, w.done = w.addons or {}, {}, {}
	local secret = {}
	w.secret = secret
	local spec
	local ns = {
		Map = {},
		L = {},
		Core = {
			RegisterModule = function(_, _, s)
				spec = s
			end,
		},
		Roster = {
			GuidByName = function(name)
				return not w.noRoster and ({ ["Ann-Vale"] = "ann", ["Me-Self"] = "me" })[name] or nil
			end,
			Get = function()
				return { name = "Ann Vale" }
			end,
		},
	}
	local function yes() end
	t.load({ "YourGuild_Map/Share.lua", "YourGuild_Map/Dots.lua", "YourGuild_Map/Map.lua" }, {
		OpenMapAPI = w.addons.OpenMap and (w.api or {
			major = 1,
			IsStitched = function()
				return not w.unstitched
			end,
		}) or nil,
		OpenMap = w.openmap,
		WorldMapFrame = w.frame,
		CreateFrame = w.createFrame,
		C_ClassColor = {
			GetClassColor = function()
				return { r = 1, g = 1, b = 1 }
			end,
		},
		MAUTTAB = w.maputils,
		C_AddOns = {
			IsAddOnLoaded = function(name)
				return w.addons[name] == true
			end,
		},
		C_Map = {
			GetBestMapForUnit = function()
				return w.map
			end,
			GetPlayerMapPosition = function()
				return vector(w.x, w.y)
			end,
		},
		C_ChatInfo = {
			InChatMessagingLockdown = function()
				return w.lockdown == true
			end,
			RegisterAddonMessagePrefix = yes,
		},
		C_Timer = {
			NewTicker = function(_, fn)
				w.tick = fn
				return {
					Cancel = function()
						if w.tick == fn then
							w.tick = nil
						end
					end,
				}
			end,
		},
		ChatThrottleLib = {
			SendAddonMessage = function(_, _, prefix, text, channel, _, _, done)
				t.eq(prefix, "OpenMapLoc")
				t.eq(channel, "GUILD")
				w.sent[#w.sent + 1] = text
				if done and not w.stuck then
					done()
				end
			end,
		},
		issecretvalue = function(v)
			return v == secret
		end,
		GetTime = function()
			return w.now
		end,
		IsInGuild = function()
			return not w.guildless
		end,
		IsInInstance = function()
			return w.instance == true
		end,
		GetNumGuildMembers = function()
			return 500, w.online
		end,
		UnitClass = function()
			return "Mage", "MAGE"
		end,
		UnitLevel = function()
			return 42
		end,
		UnitGUID = function()
			return "me"
		end,
		C_PartyInfo = {
			IsGUIDInGroup = function(guid)
				return w.grouped == guid
			end,
		},
	}, ns)
	-- Ticks at this many seconds from now and returns how many messages that sent.
	function w.after(seconds)
		w.now = w.now + seconds
		local before = #w.sent
		ns.Map.Share.Tick()
		return #w.sent - before
	end
	return ns.Map, spec
end

local HERE = "L1\t1436\t0.5000\t0.2500\tMAGE\t42"
local ANN = "G1436:5000:2500:MAGE:42:MapUtils:0:Alliance"

return {
	test_map_sends_openmap_format = function(t)
		local w = {}
		world(t, w)
		w.after(0)
		t.eq(w.sent[1], HERE)
	end,
	test_map_send_timing = function(t)
		local w = {}
		world(t, w)
		t.eq(w.after(0), 1)
		t.eq(w.after(59), 0, "standing still")
		t.eq(w.after(1), 1, "still there")
		w.x = 0.6
		t.eq(w.after(9), 0, "too soon")
		t.eq(w.after(1), 1, "moved")
		w.online, w.x = 100, 0.7
		t.eq(w.after(19), 0, "slower in a big guild")
		t.eq(w.after(1), 1)
		w.online, w.x = 900, 0.8
		t.eq(w.after(30), 1, "never slower than this")
	end,
	test_map_openmap_sends_itself = function(t)
		local w = { addons = { OpenMap = true } }
		world(t, w)
		t.eq(w.after(0), 0)
	end,
	test_map_follows_maputils = function(t)
		for _, case in ipairs({
			{ nil, 1 },
			{ {}, 1 },
			{ { GUILDMEMBERSHARE = true }, 1 },
			{ { GUILDMEMBERSHARE = false }, 0 },
		}) do
			local w = { addons = { MapUtils = true }, maputils = case[1] }
			world(t, w)
			t.eq(w.after(0), case[2])
		end
		local w = { maputils = { GUILDMEMBERSHARE = false } }
		world(t, w)
		t.eq(w.after(0), 1, "its settings don't count while it's off")
	end,
	test_map_stops_when_maputils_sharing_goes_off = function(t)
		local w = { addons = { MapUtils = true }, maputils = { GUILDMEMBERSHARE = true } }
		world(t, w)
		w.after(0)
		w.maputils.GUILDMEMBERSHARE = false
		t.eq(w.after(2), 1)
		t.eq(w.sent[2], "L0")
	end,
	test_map_instance_stops_once = function(t)
		local w = {}
		world(t, w)
		w.after(0)
		w.instance = true
		t.eq(w.after(2), 1)
		t.eq(w.sent[2], "L0")
		t.eq(w.after(100), 0, "told once")
		w.instance = false
		t.eq(w.after(2), 1, "back out")
		t.eq(w.sent[3], HERE)
	end,
	test_map_instance_stops_after_lockdown = function(t)
		local w = {}
		world(t, w)
		w.after(0)
		w.instance, w.lockdown = true, true
		t.eq(w.after(2), 0, "it would be lost")
		w.lockdown = false
		t.eq(w.after(2), 1)
		t.eq(w.sent[2], "L0")
	end,
	test_map_opt_out = function(t)
		local w = {}
		local _, spec = world(t, w)
		spec.onEnable()
		w.after(0)
		spec.onDisable()
		t.eq(w.sent[2], "L0")
	end,
	test_map_opt_out_during_lockdown = function(t)
		local w = {}
		local _, spec = world(t, w)
		spec.onEnable()
		w.tick()
		w.lockdown = true
		spec.onDisable()
		w.tick()
		t.eq(#w.sent, 1, "it would be lost")
		w.lockdown = false
		w.tick()
		t.eq(w.sent[2], "L0")
		t.eq(w.tick, nil, "told once")
		spec.onEnable()
		w.tick()
		t.eq(w.sent[3], HERE, "on again")
	end,
	test_map_unknown_place = function(t)
		local w = {}
		world(t, w)
		w.map = nil
		t.eq(w.after(0), 0, "no map")
		w.map = w.secret
		t.eq(w.after(0), 0, "secret map")
		w.map, w.x = 1436, w.secret
		t.eq(w.after(0), 0, "secret place")
		w.x, w.y = 0, 0
		t.eq(w.after(0), 0, "0, 0 is the game not knowing")
		w.x, w.lockdown = 0.5, true
		t.eq(w.after(0), 0, "messages locked")
		w.lockdown, w.guildless = false, true
		t.eq(w.after(0), 0, "no guild")
	end,
	test_map_one_message_waits_at_a_time = function(t)
		local w = { stuck = true }
		world(t, w)
		t.eq(w.after(0), 1)
		t.eq(w.after(100), 0)
	end,
	test_map_dots_wanted = function(t)
		for _, case in ipairs({
			{ {}, false },
			{ { MapUtils = true }, false },
			{ { OpenMap = true }, true },
			{ { OpenMap = true, MapUtils = true }, false },
		}) do
			local map, spec = world(t, { addons = case[1] })
			t.eq(map.Dots.Wanted(), case[2])
			t.eq(spec.events.CHAT_MSG_ADDON ~= nil, case[2])
		end
	end,
	test_map_reads_maputils = function(t)
		local map = world(t, { addons = { OpenMap = true } })
		map.Dots.OnMessage("MapUtils", ANN, "GUILD", "Ann-Vale")
		local list = map.Dots.List()
		t.eq(#list, 1)
		local p = list[1]
		t.eq(
			p.name .. " " .. p.map .. " " .. p.x .. " " .. p.y .. " " .. p.class .. " " .. p.level,
			"Ann Vale 1436 0.5 0.25 MAGE 42"
		)
	end,
	test_map_ignores = function(t)
		local w = { addons = { OpenMap = true } }
		local map = world(t, w)
		local on = map.Dots.OnMessage
		on("MapUtils", ANN, "GUILD", "Me-Self")
		on("MapUtils", ANN, "WHISPER", "Ann-Vale")
		on("Other", ANN, "GUILD", "Ann-Vale")
		on("MapUtils", "T!stuff", "GUILD", "Ann-Vale")
		on("MapUtils", "G1436:10001:2500:MAGE:42", "GUILD", "Ann-Vale")
		on("MapUtils", "G99999999999:5000:2500:MAGE:42", "GUILD", "Ann-Vale")
		on("MapUtils", "G1436:5000:2500:MAGE:99999999999", "GUILD", "Ann-Vale")
		on("MapUtils", w.secret, "GUILD", "Ann-Vale")
		on("MapUtils", ANN, "GUILD", w.secret)
		t.eq(#map.Dots.List(), 0)
		on("MapUtils", ANN, "GUILD", "Ann-Vale")
		w.grouped = "ann"
		t.eq(#map.Dots.List(), 0, "the game shows your group")
	end,
	test_map_no_double_dots = function(t)
		local w = { addons = { OpenMap = true } }
		local map = world(t, w)
		map.Dots.OnMessage("OpenMapLoc", HERE, "GUILD", "Ann-Vale")
		map.Dots.OnMessage("MapUtils", ANN, "GUILD", "Ann-Vale")
		t.eq(#map.Dots.List(), 0, "OpenMap draws this one")
		w.unstitched = true
		t.eq(#map.Dots.List(), 1, "but not on the game's own maps")
		w.unstitched = false
		w.now = w.now + 151
		t.eq(#map.Dots.List(), 1, "OpenMap has dropped it")
		map.Dots.OnMessage("OpenMapLoc", "L0", "GUILD", "Ann-Vale")
		t.eq(#map.Dots.List(), 0, "stopped sharing")
	end,
	test_map_draws_openmap_places_where_openmap_does_not = function(t)
		local w = { addons = { OpenMap = true }, unstitched = true }
		local map = world(t, w)
		local on = map.Dots.OnMessage
		on("OpenMapLoc", HERE, "GUILD", "Me-Self")
		on("OpenMapLoc", HERE, "GUILD", "Not-Known") -- could be you, before the roster loads
		on("OpenMapLoc", "L1\t1436\t1.5\t0.2\tMAGE\t42", "GUILD", "Ann-Vale")
		on("OpenMapLoc", "L1\t1436\t0.1.2\t0.2\tMAGE\t42", "GUILD", "Ann-Vale")
		t.eq(#map.Dots.List(), 0)
		on("OpenMapLoc", HERE, "GUILD", "Ann-Vale")
		local p = map.Dots.List()[1]
		t.eq(p.name .. " " .. p.map .. " " .. p.x .. " " .. p.y, "Ann Vale 1436 0.5 0.25")
		t.eq(p.class .. " " .. p.level, "MAGE 42")
		w.unstitched = false
		t.eq(#map.Dots.List(), 0, "OpenMap draws this one")
		w.now = w.now + 151
		t.eq(#map.Dots.List(), 0, "gone from both at once")
	end,
	test_map_one_dot_once_the_roster_loads = function(t)
		local w = { addons = { OpenMap = true }, noRoster = true }
		local map = world(t, w)
		map.Dots.OnMessage("MapUtils", ANN, "GUILD", "Ann-Vale")
		t.eq(#map.Dots.List(), 1)
		w.noRoster = false
		map.Dots.OnMessage("MapUtils", ANN, "GUILD", "Ann-Vale")
		t.eq(#map.Dots.List(), 1, "not a second one")

		w = { addons = { OpenMap = true }, noRoster = true }
		map = world(t, w)
		map.Dots.OnMessage("OpenMapLoc", HERE, "GUILD", "Ann-Vale")
		w.noRoster = false
		map.Dots.OnMessage("MapUtils", ANN, "GUILD", "Ann-Vale")
		t.eq(#map.Dots.List(), 0, "OpenMap still draws this one")
	end,
	test_map_draws_on_openmap = function(t)
		local points, made = {}, {}
		-- A frame that takes any call, and keeps where it was put.
		local function frame()
			local f = setmetatable({}, {
				__index = function()
					return function() end
				end,
			})
			f.CreateTexture = frame
			function f.SetParent(_, parent)
				f.parent = parent
			end
			function f.SetPoint(_, _, _, _, x, y)
				points[#points + 1] = x .. " " .. y
			end
			function f.SetScript(_, name, fn)
				f[name] = fn
			end
			function f.Show()
				f.shown = true
			end
			function f.Hide()
				f.shown = false
			end
			made[#made + 1] = f
			return f
		end
		local canvas = {}
		for name, value in pairs({
			GetWidth = 1000,
			GetHeight = 500,
			GetScale = 2,
			GetFrameLevel = 3,
			GetFrameStrata = "HIGH",
		}) do
			canvas[name] = function()
				return value
			end
		end
		local w = {
			addons = { OpenMap = true },
			createFrame = frame,
			api = {
				major = 1,
				IsStitched = function()
					return true
				end,
				WorldFromMap = function(map, x, y)
					if map == 1436 then
						return x / 10, y / 10
					end
				end,
				MapFromWorld = function(shown, u, v)
					t.eq(shown, 1415)
					return u * 2, v * 2
				end,
			},
			frame = {
				GetCanvas = function()
					return canvas
				end,
				GetMapID = function()
					return 1415
				end,
			},
		}
		local db = { guild = true }
		local mod = {
			db = db,
			FriendPlace = function(name)
				if name == "Cy" then
					return 7, 8
				end
				return nil, nil, 1436
			end,
		}
		w.openmap = {
			GetModule = function()
				return mod
			end,
		}
		local map = world(t, w)
		map.Dots.Start()
		map.Dots.OnMessage("MapUtils", ANN, "GUILD", "Ann-Vale")
		map.Dots.OnMessage("MapUtils", "G9:5000:2500:MAGE:42", "GUILD", "Bo-Reed") -- a map OpenMap doesn't have
		made[1].OnUpdate(made[1], 1)
		t.eq(table.concat(points, ", "), "200 -50") -- 0.1 of 1000 and 0.05 of 500, in the dot's own scale
		local dot = made[2]
		t.ok(dot.shown)
		db.guild = false
		map.Dots.Draw()
		t.ok(not dot.shown, "guild members are off in OpenMap")
		db.guild = true
		map.Dots.Draw()
		t.ok(dot.shown)

		local own -- OpenMap's own canvas, in a fight
		mod.OwnCanvas = function()
			if own then
				return own, 2, 9300, "HIGH"
			end
		end
		map.Dots.Draw()
		t.ok(dot.parent == canvas)
		own = setmetatable({}, { __index = canvas })
		map.Dots.Draw()
		t.ok(dot.parent == own, "in a fight, on OpenMap's own canvas")

		local function asked(...) -- as OpenMap does for a group member
			local u, v, zone = mod.FriendPlace(...)
			return tostring(u) .. " " .. tostring(v) .. " " .. tostring(zone)
		end
		t.eq(asked("Ann", "Vale"), "0.05 0.025 1436", "shared through MapUtils")
		t.eq(asked("Cy", "Moss"), "7 8 nil", "OpenMap's own answer comes first")
		t.eq(asked("Di", "Lake"), "nil nil 1436", "nobody shared")
		t.eq(asked(nil), "nil nil 1436")
		w.now = w.now + 181
		t.eq(asked("Ann", "Vale"), "nil nil 1436", "too old")
		map.Dots.Draw()
		t.ok(not dot.shown, "gone when it expires")
	end,
	test_map_dots_expire = function(t)
		local w = { addons = { OpenMap = true } }
		local map = world(t, w)
		map.Dots.OnMessage("MapUtils", ANN, "GUILD", "Ann-Vale")
		w.now = w.now + 180
		t.eq(#map.Dots.List(), 1)
		w.now = w.now + 1
		t.eq(#map.Dots.List(), 0)
	end,
}
