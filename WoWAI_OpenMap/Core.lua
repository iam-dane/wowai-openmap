-- WoW AI: OpenMap. Draws WoW AI's map layers (routes, pins) on OpenMap's stitched world map.
--
-- WoW AI draws on a private overlay at a fixed frame level, which OpenMap's art covers, and
-- only places points of the zone the map is on. This addon replaces WoWAIMap.Refresh (in
-- memory; no file of either addon is touched) and draws the same layers on an overlay of its
-- own, above the art, wherever they are on the stitched world. While OpenMap isn't showing
-- its stitched map, WoW AI's own drawing is used, untouched.
--
-- What it relies on:
--   WoWAIMap.Refresh / .Navigate, WoWAIMapDB = { map = { layers }, hidden, nav }
--   OpenMapAPI (major 1): IsStitched, ArtTopLevel, WorldFromMap, MapFromWorld, RegisterCallback

local PIN_SIZE, LINE_WIDTH = 16, 2.5 -- on-screen size, as WoW AI's
local ABOVE_ART = 2                  -- our overlay, this many levels over OpenMap's art
local PIN_LEVEL, CURRENT_LEVEL = 10, 20 -- pins over the overlay; the navigator's stop on top
local CIRCLE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"

-- WoW AI's colours (its table is private).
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
local overlay
local pins, pinCount = {}, 0
local lines, lineCount = {}, 0
local callbacks = {}     -- our key for OpenMap's callbacks

local function Print(msg) print("|cff66ccff[WoW AI: OpenMap]|r " .. msg) end

local function Stitched() return OpenMapAPI.IsStitched() and true or false end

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
		if f ~= overlay and type(f.drawnScale) == "number" and f:GetScript("OnUpdate") then
			theirs = f
			return
		end
	end
end

local Refresh

-- Gives everything back to WoW AI for the rest of the session.
local function TurnOff(why)
	state, reason = "off", why
	if overlay then overlay:Hide() end
	if theirs then theirs:Show() end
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

local function NewPin()
	local b = CreateFrame("Button", nil, overlay)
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

-- Sizes are divided by the canvas's scale, to stay the same on screen at any zoom.
local function SizePin(b, scale)
	b:SetScale(scale)
	b:ClearAllPoints()
	b:SetPoint("CENTER", overlay, "TOPLEFT", b.x / scale, -b.y / scale)
end

local function AddLine(x1, y1, x2, y2, color, scale)
	lineCount = lineCount + 1
	local l = lines[lineCount]
	if not l then
		l = overlay:CreateLine(nil, "ARTWORK")
		lines[lineCount] = l
	end
	l:SetThickness(LINE_WIDTH * scale)
	l:SetColorTexture(color[1], color[2], color[3], 0.75)
	l:SetStartPoint("TOPLEFT", overlay, x1, -y1)
	l:SetEndPoint("TOPLEFT", overlay, x2, -y2)
	l:Show()
end

-- A frame level on the map can't change in combat: PLAYER_REGEN_ENABLED draws again.
local function SetLevel(frame, level)
	if frame:GetFrameLevel() ~= level and not InCombatLockdown() then frame:SetFrameLevel(level) end
end

local function DrawLayer(l, mapID, w, h, scale, nav)
	local prevX, prevY, firstX, firstY, firstColor
	for i, p in ipairs(l.points) do
		local x, y
		local u, v = OpenMapAPI.WorldFromMap(p[1], p[2] / 100, p[3] / 100)
		if u then x, y = OpenMapAPI.MapFromWorld(mapID, u, v) end
		if x then
			-- Outside the map underneath is fine: the stitched map shows it, and the view clips the rest.
			x, y = x * w, y * h
			local color = KIND_COLOR[p[5]] or KIND_COLOR.poi
			if l.ordered and prevX then AddLine(prevX, prevY, x, y, color, scale) end
			prevX, prevY = x, y
			if not firstX then firstX, firstY, firstColor = x, y, color end

			pinCount = pinCount + 1
			local b = pins[pinCount]
			if not b then
				b = NewPin()
				pins[pinCount] = b
			end
			local current = nav and nav.layer == l.name and nav.index == i
			local ring = current and 1 or 0
			b.title, b.label = l.title or l.name, (p[4] and p[4] ~= "") and p[4] or l.name
			b.layer, b.index = l.name, i
			b.dot:SetVertexColor(color[1], color[2], color[3], 1)
			b.ring:SetVertexColor(ring, ring, ring, 0.9)
			b.num:SetText(l.ordered and tostring(i) or "")
			SetLevel(b, overlay:GetFrameLevel() + (current and CURRENT_LEVEL or PIN_LEVEL))
			b.x, b.y = x, y
			SizePin(b, scale)
			b:Show()
		else
			prevX = nil -- a point off the stitched world breaks the line
		end
	end
	if l.loop and l.ordered and prevX and #l.points > 2 then
		AddLine(prevX, prevY, firstX, firstY, firstColor, scale)
	end
end

-- The view zoomed, or OpenMap put another map underneath: it does that a moment after a zoom or a
-- pan, telling us of the map before it sets that map's scale, which can be several times the last.
-- Followed at once (OnCanvasScaleChanged), or a frame shows with the pins at the wrong size.
local function Follow()
	if state ~= "on" or not overlay or not overlay:IsShown() or not WorldMapFrame:IsShown() then return end
	if WorldMapFrame:GetMapID() ~= overlay.forMap or WorldMapFrame:GetCanvas():GetWidth() ~= overlay.forWidth then
		return Refresh()
	end
	local canvasScale = CanvasScale()
	if canvasScale == overlay.forScale then return end
	overlay.forScale = canvasScale
	for i = 1, pinCount do SizePin(pins[i], 1 / canvasScale) end
	for i = 1, lineCount do lines[i]:SetThickness(LINE_WIDTH / canvasScale) end
end

local function BuildOverlay()
	local canvas = WorldMapFrame:GetCanvas()
	overlay = CreateFrame("Frame", nil, canvas)
	overlay:SetAllPoints(canvas)
	overlay:SetScript("OnUpdate", Follow) -- (for a change the map doesn't tell of)
end

local function Draw()
	if not overlay then BuildOverlay() end
	FindTheirs()
	if theirs then theirs:Hide() end
	overlay:Show()
	for i = 1, pinCount do pins[i]:Hide() end
	for i = 1, lineCount do lines[i]:Hide() end
	pinCount, lineCount = 0, 0

	local canvas, mapID, canvasScale = WorldMapFrame:GetCanvas(), WorldMapFrame:GetMapID(), CanvasScale()
	local w, h = canvas:GetWidth(), canvas:GetHeight()
	overlay.forMap, overlay.forWidth, overlay.forScale = mapID, w, canvasScale
	local top = OpenMapAPI.ArtTopLevel()
	if type(top) == "number" then SetLevel(overlay, top + ABOVE_ART) end

	local db = WoWAIMapDB
	if not mapID or not db or not db.map then return end
	for _, l in ipairs(db.map.layers or {}) do
		if not (db.hidden and db.hidden[l.name]) then DrawLayer(l, mapID, w, h, 1 / canvasScale, db.nav) end
	end
end

-- In place of WoWAIMap.Refresh. An error here must not reach WoW AI, which calls this while
-- it handles the agent's reply: it is reported once, and WoW AI draws by itself again.
function Refresh()
	if state ~= "on" then return original() end
	if not WorldMapFrame:IsShown() then return end
	if not Stitched() then
		if overlay then overlay:Hide() end
		if theirs then theirs:Show() end
		return original()
	end
	local ok, err = pcall(function()
		if HandledByWoWAI() then return TurnOff("this version of WoW AI supports OpenMap itself") end
		Draw()
	end)
	if not ok then
		TurnOff("an error: " .. tostring(err))
		Print("stopped after an error; WoW AI draws its own map again. /aiopenmap says more.")
		geterrorhandler()(err)
	end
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
	Print(string.format("last drawn: %d pin(s), %d line(s). Levels: art %s, ours %s, WoW AI's %s", pinCount, lineCount,
		tostring(OpenMapAPI.ArtTopLevel()), overlay and overlay:GetFrameLevel() or "none", theirs and theirs:GetFrameLevel() or "not found"))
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
