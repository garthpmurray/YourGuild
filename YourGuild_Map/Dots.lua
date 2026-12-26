local _, ns = ...
local L = ns.L

-- The guildmates OpenMap doesn't draw: those who share through MapUtils, whose messages it doesn't read, and everyone on
-- a map it doesn't stitch. MapUtils reads both kinds of message, so with it on there is nothing to add.
local Dots = {}
ns.Map.Dots = Dots

local MAPUTILS, OPENMAP = "MapUtils", "OpenMapLoc"
local SCALE = 10000 -- MapUtils sends 0 to 1 as 0 to 10000
local GONE = 180 -- seconds without word before a dot goes, as in MapUtils
local OPENMAP_GONE = 150 -- the same in OpenMap
local SIZE = 12
local REDRAW = 0.1 -- seconds; the map under OpenMap's view changes as you move and zoom it

local places = {} -- [guid, or the name while the roster lacks them] = { name, map, x, y, class, level, at, gone }
local onOpenMap = {} -- [same key] = when OpenMap last heard from them: it draws those itself, on its stitched map only
local canvas, driver
local pool = {}
local placed = false -- true once OpenMap asks us too

function Dots.Wanted()
	return OpenMapAPI ~= nil
		and OpenMapAPI.major == 1
		and C_AddOns.IsAddOnLoaded("OpenMap")
		and not C_AddOns.IsAddOnLoaded("MapUtils")
end

-- OpenMap's own map module. Not part of its documented API, so any piece of it may be missing.
local function openMap()
	local get = type(OpenMap) == "table" and OpenMap.GetModule
	return get and get(OpenMap, "worldmap") or {}
end

local function onMap(v)
	return v and v >= 0 and v <= 1
end

function Dots.OnMessage(prefix, text, channel, sender)
	if issecretvalue(prefix) or (prefix ~= MAPUTILS and prefix ~= OPENMAP) then
		return
	end
	if issecretvalue(text) or issecretvalue(channel) or issecretvalue(sender) or channel ~= "GUILD" then
		return
	end
	local guid = ns.Roster.GuidByName(sender)
	local key = guid or sender
	if guid then -- what came before the roster knew them is under their name
		onOpenMap[guid] = onOpenMap[guid] or onOpenMap[sender]
		onOpenMap[sender], places[sender] = nil, nil
	end
	local map, x, y, class, level
	local scale, gone = SCALE, GONE
	if prefix == OPENMAP then
		local kind = text:match("^L[01]")
		if kind == "L1" then
			onOpenMap[key] = GetTime()
		elseif kind == "L0" then -- they stopped sharing
			onOpenMap[key], places[key] = nil, nil
		end
		if kind ~= "L1" or not guid then -- without a GUID it could be your own, sent back to you
			return
		end
		map, x, y, class, level = text:match("^L1\t(%d+)\t([%d.]+)\t([%d.]+)\t(%u*)\t(%d+)")
		scale, gone = 1, OPENMAP_GONE
	else
		map, x, y, class, level = text:match("^G(%d+):(%d+):(%d+):(%u*):(%d+)")
	end
	map, x, y, level = tonumber(map), tonumber(x), tonumber(y), tonumber(level)
	if not map or not x or not y or guid == UnitGUID("player") then
		return
	end
	x, y = x / scale, y / scale
	if not onMap(x) or not onMap(y) then
		return
	end
	if map >= 2 ^ 31 or level >= 2 ^ 31 then -- the game's functions raise an error on these
		return
	end
	places[key] = {
		guid = guid,
		name = guid and ns.Roster.Get(guid).name or sender,
		map = map,
		x = x,
		y = y,
		class = class,
		level = level,
		at = GetTime(),
		gone = gone,
	}
end

-- The places to draw now: none with guild members turned off in OpenMap. Your group is left out: the game or OpenMap
-- shows it.
function Dots.List()
	local now, out, stitched = GetTime(), {}, OpenMapAPI.IsStitched()
	local db = openMap().db
	if db and db.guild == false then
		return out
	end
	for key, place in pairs(places) do
		if now - place.at > place.gone then
			places[key] = nil
		elseif
			not (stitched and onOpenMap[key] and now - onOpenMap[key] <= OPENMAP_GONE)
			and not (place.guid and C_PartyInfo.IsGUIDInGroup(place.guid))
		then
			out[#out + 1] = place
		end
	end
	return out
end

-- Where a place is on the canvas, whose map is `shown`: 0 to 1, or past that where OpenMap's view shows more.
local function onCanvas(place, shown)
	if OpenMapAPI.IsStitched() then
		local u, v = OpenMapAPI.WorldFromMap(place.map, place.x, place.y)
		if u then
			return OpenMapAPI.MapFromWorld(shown, u, v)
		end
		return
	end
	if place.map == shown then
		return place.x, place.y
	end
	local continent, world = C_Map.GetWorldPosFromMapPos(place.map, CreateVector2D(place.x, place.y))
	if not continent or not world then
		return
	end
	local map, position = C_Map.GetMapPosFromWorldPos(continent, world, shown)
	if map ~= shown or not position then
		return
	end
	local x, y = position:GetXY()
	if onMap(x) and onMap(y) then
		return x, y
	end
end

local function classColor(class)
	return class ~= "" and C_ClassColor.GetClassColor(class) or NORMAL_FONT_COLOR
end

local function onEnter(dot)
	local place = dot.place
	local color, info = classColor(place.class), C_Map.GetMapInfo(place.map)
	GameTooltip:SetOwner(dot, "ANCHOR_RIGHT")
	GameTooltip:AddLine(place.name, color.r, color.g, color.b)
	if place.level > 0 then
		GameTooltip:AddLine(L.LEVEL_FMT:format(place.level), 1, 1, 1)
	end
	GameTooltip:AddLine(L.PLACE_FMT:format(info and info.name or "", place.x * 100, place.y * 100), 1, 1, 1)
	GameTooltip:Show()
end

local function makeDot()
	local dot = CreateFrame("Frame", nil, canvas)
	dot:SetSize(SIZE, SIZE)
	dot.texture = dot:CreateTexture(nil, "OVERLAY")
	dot.texture:SetAllPoints()
	dot.texture:SetAtlas("WhiteCircle-RaidBlips") -- as OpenMap's own
	dot:SetScript("OnEnter", onEnter)
	dot:SetScript("OnLeave", GameTooltip_Hide)
	dot:SetMouseClickEnabled(false) -- clicks are the map's
	dot:SetMouseMotionEnabled(true)
	return dot
end

function Dots.Draw()
	local shown, used = WorldMapFrame:GetMapID(), 0
	if shown then
		-- In a fight OpenMap makes the game's canvas see-through and draws on one of its own, the same size.
		local own = openMap().OwnCanvas
		local parent, _, level, strata
		if own then
			parent, _, level, strata = own()
		end
		if not parent then
			parent, strata = canvas, canvas:GetFrameStrata()
			level = math.max(OpenMapAPI.ArtTopLevel and OpenMapAPI.ArtTopLevel() or 0, canvas:GetFrameLevel()) + 50
		end
		local width, height, scale = parent:GetWidth(), parent:GetHeight(), parent:GetScale()
		for _, place in ipairs(Dots.List()) do
			local x, y = onCanvas(place, shown)
			if x then
				used = used + 1
				local dot = pool[used] or makeDot()
				pool[used] = dot
				dot.place = place
				local color = classColor(place.class)
				dot.texture:SetVertexColor(color.r, color.g, color.b)
				dot:SetParent(parent)
				dot:SetFrameStrata(strata)
				dot:SetFrameLevel(level)
				dot:SetScale(1 / scale) -- the same size at any zoom
				dot:ClearAllPoints()
				dot:SetPoint("CENTER", parent, "TOPLEFT", x * width * scale, -y * height * scale)
				dot:Show()
			end
		end
	end
	for i = used + 1, #pool do
		pool[i]:Hide()
	end
end

-- The game can keep a group member's place from addons. OpenMap then looks for one they shared, or puts them in the
-- middle of their zone; this gives it the one they shared through MapUtils.
local function placeGroup()
	local mod = openMap()
	local theirs = mod.FriendPlace
	if placed or not theirs then
		return
	end
	placed = true
	function mod.FriendPlace(name, surname)
		local u, v, zone = theirs(name, surname)
		if not u and name then
			local sender = surname and surname ~= "" and name .. "-" .. surname or name
			local place = places[ns.Roster.GuidByName(sender) or sender]
			if place and GetTime() - place.at <= place.gone then
				u, v = OpenMapAPI.WorldFromMap(place.map, place.x, place.y)
			end
		end
		return u, v, zone
	end
end

function Dots.Start()
	placeGroup()
	if not driver then
		canvas = WorldMapFrame:GetCanvas()
		driver = CreateFrame("Frame", nil, canvas) -- on the canvas, so it only runs while the map is open
		local wait = 0
		driver:SetScript("OnUpdate", function(_, elapsed)
			wait = wait - elapsed
			if wait <= 0 then
				wait = REDRAW
				Dots.Draw()
			end
		end)
	end
	driver:Show()
end

function Dots.Stop()
	wipe(places)
	wipe(onOpenMap)
	if driver then
		driver:Hide()
	end
	for _, dot in ipairs(pool) do
		dot:Hide()
	end
end
