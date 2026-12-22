-- Just enough of the game's client for WoW AI's Map.lua and our Core.lua.
STUB = { events = {}, timers = {}, prints = {}, errors = {}, combat = false, map = 1432, scale = 1 }
local M = {}
local meta = { __index = M }
local noop = function() end
for _, n in ipairs({ "SetTexture", "SetVertexColor", "SetTextColor", "RegisterForClicks", "SetColorTexture",
	"SetOwner", "AddLine", "SetBackdrop", "SetBackdropColor", "SetMovable", "EnableMouse", "RegisterForDrag",
	"SetJustifyH", "SetWordWrap", "SetRotation", "SetAllPoints", "SetClipsChildren" }) do M[n] = noop end
local function New(kind, parent)
	local f = setmetatable({ kind = kind, parent = parent, shown = true, scripts = {}, hooks = {}, children = {}, regions = {}, level = parent and parent.level + 1 or 0, w = 0, h = 0 }, meta)
	return f
end
function CreateFrame(kind, name, parent)
	local f = New(kind, parent)
	if parent then table.insert(parent.children, f) end
	if name then _G[name] = f end
	return f
end
local function Region(kind) return function(self) local r = New(kind, self); table.insert(self.regions, r); return r end end
M.CreateTexture, M.CreateFontString, M.CreateLine = Region("Texture"), Region("FontString"), Region("Line")
function M:GetChildren() return (table.unpack or unpack)(self.children) end
function M:SetSize(w, h) self.w, self.h = w, h end
function M:GetWidth() return self.kind == "Frame" and self.parent and self.w == 0 and self.parent:GetWidth() or self.w end
function M:GetHeight() return self.kind == "Frame" and self.parent and self.h == 0 and self.parent:GetHeight() or self.h end
function M:GetFrameLevel() return self.level end
function M:SetFrameLevel(l)
	local p = self
	while p do
		if STUB.combat and p == WorldMapFrame:GetCanvas() then error("frame level set on the canvas in combat") end
		p = p.parent
	end
	local d = l - self.level
	self.level = l
	for _, c in ipairs(self.children) do c.level = c.level + d end
end
function M:SetThickness(t) self.thickness = t end
function M:SetScale(s) self.scale = s end
function M:ClearAllPoints() self.pt = nil end
function M:SetPoint(...) self.pt = { ... } end
function M:SetStartPoint(_, _, x, y) self.from = { x, y } end
function M:SetEndPoint(_, _, x, y) self.to = { x, y } end
function M:SetText(t) self.text = t end
function M:Show()
	local was = self.shown
	self.shown = true
	if not was then
		if self.scripts.OnShow then self.scripts.OnShow(self) end
		for _, h in ipairs(self.hooks.OnShow or {}) do h(self) end
	end
end
function M:Hide() self.shown = false end
function M:SetShown(on) if on then self:Show() else self:Hide() end end
function M:SetAlpha(a) self.alpha = a end
function M:GetAlpha() return self.alpha or 1 end
function M:SetFrameStrata(v) self.strata = v end
function M:GetFrameStrata() return self.strata or "MEDIUM" end
function M:IsShown() return self.shown end
function M:SetScript(n, fn) self.scripts[n] = fn end
function M:GetScript(n) return self.scripts[n] end
function M:HookScript(n, fn) self.hooks[n] = self.hooks[n] or {}; table.insert(self.hooks[n], fn) end
function M:RegisterEvent(e) STUB.events[e] = STUB.events[e] or {}; table.insert(STUB.events[e], self) end
function STUB.Fire(e, ...) for _, f in ipairs(STUB.events[e] or {}) do f.scripts.OnEvent(f, e, ...) end end
function STUB.RunTimers() local t = STUB.timers; STUB.timers = {}; for _, fn in ipairs(t) do fn() end end
C_Timer = { After = function(_, fn) table.insert(STUB.timers, fn) end }
function hooksecurefunc(t, n, fn) local o = t[n]; t[n] = function(...) o(...); fn(...) end end
function InCombatLockdown() return STUB.combat end
function geterrorhandler() return function(e) table.insert(STUB.errors, tostring(e)) end end
function print(m) table.insert(STUB.prints, m) end
SlashCmdList = {}
UIParent = New("Frame")
GameTooltip = New("GameTooltip")
Enum = { UIMapType = { Continent = 2, Zone = 3 } }
C_Map = {
	GetMapInfo = function(id) return { mapType = id == 1415 and 2 or 3, parentMapID = 1415 } end,
	GetBestMapForUnit = function() return 1432 end,
	GetPlayerMapPosition = function() end,
	GetMapRectOnMap = function() end,
	GetMapArtLayers = function() return { { layerWidth = 1000, layerHeight = 700 } } end,
}
WorldMapFrame = New("Frame")
WorldMapFrame.shown = false
local canvas = CreateFrame("Frame", nil, WorldMapFrame)
canvas:SetSize(1000, 700)
canvas.level = 0
WorldMapFrame.ScrollContainer = CreateFrame("Frame", nil, WorldMapFrame)
WorldMapFrame.ScrollContainer:SetSize(800, 600)
function WorldMapFrame:GetCanvas() return canvas end
function WorldMapFrame:GetMapID() return STUB.map end
function WorldMapFrame:GetCanvasScale() return STUB.scale end
function WorldMapFrame:OnMapChanged() end
function WorldMapFrame:OnCanvasScaleChanged() end

-- OpenMap: Loch Modan (1432) and Dun Morogh (1426) side by side on the stitched world, by the
-- same linear rectangles as OpenMap's own ToWorld / FromWorld.
local RECTS = { [1432] = { 0.2, 0.3, 0.3, 0.4 }, [1426] = { 0.1, 0.2, 0.3, 0.4 } }
OM = { stitched = true, top = 2083, cb = {}, u = 0.24, v = 0.36, zoom = 25 }
OpenMapAPI = {
	major = 1, version = 7,
	IsStitched = function() return OM.stitched end,
	ArtTopLevel = function() return OM.top end,
	WorldFromMap = function(m, x, y) local r = RECTS[m]; if r then return r[1] + x * (r[2] - r[1]), r[3] + y * (r[4] - r[3]) end end,
	MapFromWorld = function(m, u, v) local r = RECTS[m]; if r then return (u - r[1]) / (r[2] - r[1]), (v - r[3]) / (r[4] - r[3]) end end,
	GetView = function() if OM.stitched then return OM.u, OM.v, OM.zoom end end,
	Showing = function() return OM.showing or "stitched" end,
	RegisterCallback = function(_, e, fn) OM.cb[e] = fn end,
}

-- A fight, as OpenMap's OwnViewStart / OwnViewStop have it.
function STUB.Fight(on)
	STUB.combat = on
	canvas:SetAlpha(on and 0 or 1)
	STUB.Frame()
	if not on then STUB.Fire("PLAYER_REGEN_ENABLED"); STUB.RunTimers() end
end
-- One frame drawn: every OnUpdate under the shown map.
function STUB.Frame(f)
	f = f or WorldMapFrame
	if not f.shown then return end
	if f.scripts.OnUpdate then f.scripts.OnUpdate(f, 0.01) end
	for _, c in ipairs({ f:GetChildren() }) do STUB.Frame(c) end
end

-- Shown pins ("x,y,number" in the surface's units) and lines: 1 WoW AI's overlay, 2 ours, 3 ours in combat.
function Overlay(which)
	if which == 3 then return WorldMapFrame.ScrollContainer.children[1].children[1] end
	return canvas.children[which]
end
function Pins(which)
	local out, o = {}, Overlay(which)
	if o and o.shown then
		for _, c in ipairs(o.children) do
			if c.shown and c.pt then out[#out + 1] = string.format("%.0f,%.0f,%s", c.pt[4] * c.scale, -c.pt[5] * c.scale, c.num.text) end
		end
	end
	return table.concat(out, " ")
end
function Lines(which)
	local n = 0
	for _, r in ipairs(Overlay(which).regions) do if r.kind == "Line" and r.shown then n = n + 1 end end
	return n
end
