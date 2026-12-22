-- WoW AI: OpenMap. Draws WoW AI's map layers (routes, pins) on OpenMap's stitched world map.
--
-- WoW AI draws on a private overlay at a fixed frame level, which OpenMap's art covers, and
-- only places points of the zone the map is on. This addon replaces WoWAIMap.Refresh (in
-- memory; no file of either addon is touched) and draws the same layers on an overlay of its
-- own, above the art, wherever they are on the stitched world. While OpenMap isn't showing
-- its stitched map, WoW AI's own drawing is used, untouched.
--
-- There are two surfaces to draw on, one in use at a time:
--   onMap   a child of the map's canvas, which carries it along as it pans and zooms.
--   onView  in combat OpenMap makes that canvas see-through and shows its art on a view of its
--           own above it. This one lies over that, and is laid out here from OpenMapAPI.GetView().
--
-- What it relies on:
--   WoWAIMap.Refresh / .Navigate, WoWAIMapDB = { map = { layers }, hidden, nav }
--   OpenMapAPI (major 1): IsStitched, ArtTopLevel, WorldFromMap, MapFromWorld, RegisterCallback;
--   for combat also GetView, and that the canvas's alpha is 0 while OpenMap's own view is up

local PIN_SIZE, LINE_WIDTH = 16, 2.5 -- on-screen size, as WoW AI's
local ABOVE_ART = 2                  -- our overlay, this many levels over OpenMap's art
local PIN_LEVEL, CURRENT_LEVEL = 10, 20 -- pins over the overlay; the navigator's stop on top
local VIEW_STRATA, VIEW_LEVEL = "HIGH", 9400 -- onView: OpenMap's icons are in this strata too, from about 9300
local WORLD = 947                    -- Azeroth's map, which OpenMap's stitched world is laid out on
local CIRCLE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"

-- WoW AI's colours (its table is private). These, and how pins and lines are drawn, come from
-- WoW AI's Map.lua: MIT, Copyright (c) 2026 chelinho139 (LICENSE.txt).
local KIND_COLOR = {
	ore = { 0.95, 0.6, 0.25 }, herb = { 0.35, 0.95, 0.35 }, quest = { 1, 0.85, 0 }, turnin = { 0.35, 0.8, 1 },
	kill = { 1, 0.3, 0.3 }, loot = { 1, 0.5, 0.85 }, object = { 0.8, 0.6, 1 }, explore = { 0.5, 1, 1 },
	npc = { 1, 1, 1 }, trainer = { 0.95, 0.95, 0.4 }, vendor = { 0.6, 0.95, 0.6 }, dungeon = { 1, 0.45, 0.1 },
	flight = { 0.55, 0.75, 1 }, poi = { 1, 1, 1 },
}

local state = "waiting"  -- "waiting" (not set up), "on", or "off" (reason says why)
local reason
local original           -- WoW AI's own Refresh
local theirs             -- WoW AI's overlay
local checkedNative = false
local onMap, onView      -- the surfaces: { frame, pins, pinCount, lines, lineCount, Look, Place, look = {...} }
local current            -- the one in use, nil while WoW AI draws by itself
local viewError          -- why onView was given up, if it was
local callbacks = {}     -- our key for OpenMap's callbacks

local function Print(msg) print("|cff66ccff[WoW AI: OpenMap]|r " .. msg) end

local function Stitched() return OpenMapAPI.IsStitched() and true or false end

-- OpenMap's combat view is up. (Its controller view hides the canvas too, but isn't "stitched".)
local function InOwnView()
	return WorldMapFrame:GetCanvas():GetAlpha() < 0.01
		and not (type(OpenMapAPI.Showing) == "function" and OpenMapAPI.Showing() == "pad")
end

local function CanvasScale()
	local s = WorldMapFrame:GetCanvasScale()
	return type(s) == "number" and s > 0 and s or 1
end

---------------------------------------------------------------------------
-- WoW AI's overlay
---------------------------------------------------------------------------

-- It's a local of WoW AI's: known by the scale it notes on it each time it draws.
local function FindTheirs()
	if theirs then return end
	for _, f in ipairs({ WorldMapFrame:GetCanvas():GetChildren() }) do
		if type(f.drawnScale) == "number" and f:GetScript("OnUpdate") then
			theirs = f
			return
		end
	end
end

local Refresh

-- Shows one surface and hides the other; with neither, WoW AI's overlay.
local function Use(surface)
	current = surface
	for _, s in ipairs({ onMap, onView }) do s.frame:SetShown(s == surface) end
	if theirs then theirs:SetShown(surface == nil) end
end

-- Gives everything back to WoW AI for the rest of the session.
local function TurnOff(why)
	state, reason = "off", why
	Use(nil)
	if WoWAIMap.Refresh == Refresh then WoWAIMap.Refresh = original end
end

-- A WoW AI that raises its overlay above OpenMap's art handles OpenMap itself. Checked once:
-- frame levels can't be changed in combat, so not then. True if ours isn't needed.
local function HandledByWoWAI()
	if checkedNative or InCombatLockdown() then return false end
	original()
	FindTheirs()
	local top = OpenMapAPI.ArtTopLevel()
	if not theirs or type(top) ~= "number" then return false end
	checkedNative = true
	return theirs:GetFrameLevel() > top
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local function ShowTip(self)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:AddLine(self.title, 0.4, 0.8, 1)
	GameTooltip:AddLine(self.label, 1, 1, 1, true)
	GameTooltip:AddLine("Click: navigate here", 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

local function NewPin(parent)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(PIN_SIZE, PIN_SIZE)
	b.ring = b:CreateTexture(nil, "ARTWORK")
	b.ring:SetPoint("CENTER")
	b.ring:SetSize(PIN_SIZE + 4, PIN_SIZE + 4)
	b.ring:SetTexture(CIRCLE)
	b.dot = b:CreateTexture(nil, "OVERLAY")
	b.dot:SetAllPoints()
	b.dot:SetTexture(CIRCLE)
	b.num = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	b.num:SetPoint("CENTER")
	b.num:SetTextColor(0, 0, 0)
	b:RegisterForClicks("LeftButtonUp")
	b:SetScript("OnEnter", ShowTip)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	b:SetScript("OnClick", function(self) WoWAIMap.Navigate(self.layer, self.index) end)
	return b
end

-- OpenMap doesn't let a frame level on the canvas change in combat, so neither do we:
-- PLAYER_REGEN_ENABLED draws again. onView isn't on the canvas.
local function SetLevel(surface, frame, level)
	if frame:GetFrameLevel() ~= level and (surface == onView or not InCombatLockdown()) then frame:SetFrameLevel(level) end
end

local function AddPin(s, layer, index, u, v, color, isCurrent)
	s.pinCount = s.pinCount + 1
	local b = s.pins[s.pinCount]
	if not b then
		b = NewPin(s.frame)
		s.pins[s.pinCount] = b
	end
	local label, ring = layer.points[index][4], isCurrent and 1 or 0
	b.u, b.v = u, v
	b.title, b.label = layer.title or layer.name, (label and label ~= "") and label or layer.name
	b.layer, b.index = layer.name, index
	b.dot:SetVertexColor(color[1], color[2], color[3], 1)
	b.ring:SetVertexColor(ring, ring, ring, 0.9)
	b.num:SetText(layer.ordered and tostring(index) or "")
	SetLevel(s, b, s.frame:GetFrameLevel() + (isCurrent and CURRENT_LEVEL or PIN_LEVEL))
end

local function AddLine(s, u1, v1, u2, v2, color)
	s.lineCount = s.lineCount + 1
	local l = s.lines[s.lineCount]
	if not l then
		l = s.frame:CreateLine(nil, "ARTWORK")
		s.lines[s.lineCount] = l
	end
	l.u1, l.v1, l.u2, l.v2 = u1, v1, u2, v2
	l:SetColorTexture(color[1], color[2], color[3], 0.75)
end

-- A layer's pins and lines, at their points on the stitched world. Layout puts them on screen.
local function AddLayer(s, layer, nav)
	local prevU, prevV, firstU, firstV, firstColor
	for i, p in ipairs(layer.points) do
		local u, v = OpenMapAPI.WorldFromMap(p[1], p[2] / 100, p[3] / 100)
		if u then
			local color = KIND_COLOR[p[5]] or KIND_COLOR.poi
			if layer.ordered and prevU then AddLine(s, prevU, prevV, u, v, color) end
			AddPin(s, layer, i, u, v, color, nav and nav.layer == layer.name and nav.index == i)
			prevU, prevV = u, v
			if not firstU then firstU, firstV, firstColor = u, v, color end
		else
			prevU = nil -- a point off the stitched world breaks the line
		end
	end
	if layer.loop and layer.ordered and prevU and #layer.points > 2 then
		AddLine(s, prevU, prevV, firstU, firstV, firstColor)
	end
end

-- Has what the surface is laid out by changed? Notes what it is now.
local function Moved(s)
	local moved = false
	for i, value in ipairs({ s.Look() }) do
		if s.look[i] ~= value then s.look[i], moved = value, true end
	end
	return moved
end

-- Everything put where the view has it. Off the view is fine: it's clipped there. Sizes are
-- divided by the surface's scale, to stay the same on screen at any zoom.
local function Layout(s)
	local frame, Place, scale = s.frame, s.Place, 1 / s.Scale()
	for i = 1, s.pinCount do
		local b = s.pins[i]
		local x, y = Place(b.u, b.v)
		b:SetScale(scale)
		b:ClearAllPoints()
		b:SetPoint("CENTER", frame, "TOPLEFT", x / scale, -y / scale)
		b:Show()
	end
	for i = 1, s.lineCount do
		local l = s.lines[i]
		local x1, y1 = Place(l.u1, l.v1)
		local x2, y2 = Place(l.u2, l.v2)
		l:SetThickness(LINE_WIDTH * scale)
		l:SetStartPoint("TOPLEFT", frame, x1, -y1)
		l:SetEndPoint("TOPLEFT", frame, x2, -y2)
		l:Show()
	end
end

local function Draw(s)
	Use(s)
	s.Raise()
	for i = 1, s.pinCount do s.pins[i]:Hide() end
	for i = 1, s.lineCount do s.lines[i]:Hide() end
	s.pinCount, s.lineCount = 0, 0
	Moved(s)
	local db = WoWAIMapDB
	if not WorldMapFrame:GetMapID() or not db or not db.map then return end
	for _, layer in ipairs(db.map.layers or {}) do
		if not (db.hidden and db.hidden[layer.name]) then AddLayer(s, layer, db.nav) end
	end
	Layout(s)
end

local function NewSurface(frame)
	return { frame = frame, pins = {}, pinCount = 0, lines = {}, lineCount = 0, look = {} }
end

local function BuildOnMap()
	local canvas = WorldMapFrame:GetCanvas()
	local s = NewSurface(CreateFrame("Frame", nil, canvas))
	s.frame:SetAllPoints(canvas)
	s.Scale = CanvasScale
	function s.Look() return WorldMapFrame:GetMapID(), canvas:GetWidth(), canvas:GetHeight(), CanvasScale() end
	function s.Place(u, v)
		local x, y = OpenMapAPI.MapFromWorld(s.look[1], u, v)
		return x * s.look[2], y * s.look[3]
	end
	function s.Raise()
		local top = OpenMapAPI.ArtTopLevel()
		if type(top) == "number" then SetLevel(s, s.frame, top + ABOVE_ART) end
	end
	return s
end

-- The view's centre is the world point u, v; at zoom 1 the whole world just fits it.
local function BuildOnView()
	local view = WorldMapFrame.ScrollContainer
	local layers = C_Map.GetMapArtLayers(WORLD)
	local art = layers and layers[1]
	local clip = CreateFrame("Frame", nil, view or WorldMapFrame)
	clip:SetAllPoints()
	clip:SetClipsChildren(true)
	local s = NewSurface(CreateFrame("Frame", nil, clip))
	s.frame:SetAllPoints(clip)
	if not view or not art or type(OpenMapAPI.GetView) ~= "function" then viewError = "not available in this version" end
	function s.Scale() return 1 end
	function s.Look()
		local u, v, zoom = OpenMapAPI.GetView()
		return u, v, zoom, view:GetWidth(), view:GetHeight()
	end
	function s.Place(u, v)
		local look = s.look
		local w, h = look[4], look[5]
		local px = math.min(w / art.layerWidth, h / art.layerHeight) * look[3]
		return w / 2 + (u - look[1]) * art.layerWidth * px, h / 2 + (v - look[2]) * art.layerHeight * px
	end
	function s.Raise()
		if clip:GetFrameStrata() ~= VIEW_STRATA then clip:SetFrameStrata(VIEW_STRATA) end
		SetLevel(s, clip, VIEW_LEVEL)
		SetLevel(s, s.frame, VIEW_LEVEL + 1)
	end
	return s
end

-- An error of ours must not reach WoW AI, which calls Refresh while it handles the agent's reply.
-- Reported once. In the combat view only that is given up; elsewhere WoW AI draws by itself again.
local function Safely(fn)
	local ok, err = pcall(fn)
	if ok then return end
	if current == onView then
		viewError = tostring(err)
		Use(onMap) -- (unseen until combat ends, and drawn again then)
		Print("can't show routes in combat after an error. /aiopenmap says more.")
	else
		TurnOff("an error: " .. tostring(err))
		Print("stopped after an error; WoW AI draws its own map again. /aiopenmap says more.")
	end
	geterrorhandler()(err)
end

local function Wanted() return InOwnView() and not viewError and onView or onMap end

-- The view moved, or OpenMap changed what's under it. On the map: it puts another map underneath a
-- moment after a zoom or a pan, telling us of the map before it sets that map's scale, which can be
-- several times the last. Followed at once (OnCanvasScaleChanged), or a frame shows with the pins at
-- the wrong size. Each frame too: for combat's view, and for a change nothing tells of.
local function Follow()
	if state ~= "on" or not current or not WorldMapFrame:IsShown() then return end
	if not Stitched() then return Refresh() end
	Safely(function()
		if Wanted() ~= current then Draw(Wanted()) elseif Moved(current) then Layout(current) end
	end)
end

-- In place of WoWAIMap.Refresh.
function Refresh()
	if state ~= "on" then return original() end
	if not WorldMapFrame:IsShown() then return end
	if not Stitched() then
		Use(nil)
		return original()
	end
	Safely(function()
		if HandledByWoWAI() then return TurnOff("this version of WoW AI supports OpenMap itself") end
		FindTheirs()
		Draw(Wanted())
	end)
end

---------------------------------------------------------------------------
-- Setup and /aiopenmap
---------------------------------------------------------------------------

-- What's missing for this addon to work, or nil.
local function Missing()
	local wm, om = WoWAIMap, OpenMapAPI
	if type(wm) ~= "table" or type(wm.Refresh) ~= "function" or type(wm.Navigate) ~= "function" then
		return "this version of WoW AI has changed its map functions"
	end
	if type(om) ~= "table" or om.major ~= 1 then return "this version of OpenMap has a different interface" end
	for _, name in ipairs({ "IsStitched", "ArtTopLevel", "WorldFromMap", "MapFromWorld", "RegisterCallback" }) do
		if type(om[name]) ~= "function" then return "this version of OpenMap has no " .. name end
	end
end

local function Setup()
	if state ~= "waiting" or not WorldMapFrame or not WorldMapFrame.GetCanvas then return end
	reason = Missing()
	if reason then
		state = "off"
		Print("not active: " .. reason .. ".")
		return
	end
	state = "on"
	onMap, onView = BuildOnMap(), BuildOnView()
	Use(nil)
	CreateFrame("Frame", nil, WorldMapFrame):SetScript("OnUpdate", Follow)
	original = WoWAIMap.Refresh
	WoWAIMap.Refresh = Refresh
	-- WoW AI hooked these with its own function, so replacing it doesn't reach them.
	local function Changed() if state == "on" then Refresh() end end
	hooksecurefunc(WorldMapFrame, "OnMapChanged", Changed)
	WorldMapFrame:HookScript("OnShow", Changed)
	if WorldMapFrame.OnCanvasScaleChanged then hooksecurefunc(WorldMapFrame, "OnCanvasScaleChanged", Follow) end
	OpenMapAPI.RegisterCallback(callbacks, "OpenMap_StitchedChanged", Changed)
	Changed()
end

SLASH_WOWAIOPENMAP1 = "/aiopenmap"
SlashCmdList["WOWAIOPENMAP"] = function()
	if state ~= "on" then
		Print(state .. (reason and (": " .. reason) or ""))
		return
	end
	Print(string.format("on. OpenMap's map in use: %s, map %s, scale %.2f",
		Stitched() and "yes" or "no", tostring(WorldMapFrame:GetMapID()), CanvasScale()))
	Print(string.format("on the map: %d pin(s), %d line(s). Levels: art %s, ours %s, WoW AI's %s", onMap.pinCount, onMap.lineCount,
		tostring(OpenMapAPI.ArtTopLevel()), onMap.frame:GetFrameLevel(), theirs and theirs:GetFrameLevel() or "not found"))
	Print("in combat: " .. (viewError or string.format("%d pin(s), %d line(s) last drawn%s", onView.pinCount, onView.lineCount,
		current == onView and ", showing now" or "")))
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:SetScript("OnEvent", function(_, event, arg1)
	if event == "PLAYER_REGEN_ENABLED" then
		-- Next frame: OpenMap puts its map back as combat ends.
		if state == "on" then C_Timer.After(0, Refresh) end
	elseif event == "PLAYER_LOGIN" or arg1 == "Blizzard_WorldMap" then
		Setup()
	end
end)
