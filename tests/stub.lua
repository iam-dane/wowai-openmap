-- Just enough of the game's client for WoW AI's Map.lua and our Core.lua.
STUB = { events = {}, timers = {}, prints = {}, errors = {}, combat = false, map = 1432, scale = 1 }
local M = {}
local meta = { __index = M }
local noop = function() end
for _, n in ipairs({ "SetTexture", "SetVertexColor", "SetTextColor", "RegisterForClicks", "SetColorTexture",
	"SetOwner", "AddLine", "SetBackdrop", "SetBackdropColor", "SetMovable", "EnableMouse", "RegisterForDrag",
	"SetJustifyH", "SetWordWrap", "SetRotation", "SetAllPoints" }) do M[n] = noop end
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
	if STUB.combat then error("frame level set in combat") end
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
}
WorldMapFrame = New("Frame")
WorldMapFrame.shown = false
local canvas = CreateFrame("Frame", nil, WorldMapFrame)
canvas:SetSize(1000, 700)
canvas.level = 0
function WorldMapFrame:GetCanvas() return canvas end
function WorldMapFrame:GetMapID() return STUB.map end
function WorldMapFrame:GetCanvasScale() return STUB.scale end
function WorldMapFrame:OnMapChanged() end
function WorldMapFrame:OnCanvasScaleChanged() end

-- OpenMap: Loch Modan (1432) and Dun Morogh (1426) side by side on the stitched world, by the
-- same linear rectangles as OpenMap's own ToWorld / FromWorld.
local RECTS = { [1432] = { 0.2, 0.3, 0.3, 0.4 }, [1426] = { 0.1, 0.2, 0.3, 0.4 } }
OM = { stitched = true, top = 2083, cb = {} }
OpenMapAPI = {
	major = 1, version = 7,
	IsStitched = function() return OM.stitched end,
	ArtTopLevel = function() return OM.top end,
	WorldFromMap = function(m, x, y) local r = RECTS[m]; if r then return r[1] + x * (r[2] - r[1]), r[3] + y * (r[4] - r[3]) end end,
	MapFromWorld = function(m, u, v) local r = RECTS[m]; if r then return (u - r[1]) / (r[2] - r[1]), (v - r[3]) / (r[4] - r[3]) end end,
	RegisterCallback = function(_, e, fn) OM.cb[e] = fn end,
}

-- Shown pins ("x,y,number" in canvas units) and lines of WoW AI's overlay (which = 1) or ours (2).
function Overlay(which) return canvas.children[which] end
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
