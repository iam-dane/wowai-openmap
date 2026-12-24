// Runs Core.lua next to WoW AI's real Map.lua in a Lua VM. Map.lua is read from the installed
// addon; set WOWAI_DIR to use another copy. OpenMap and the client are stubs (stub.lua).
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const luaparse = require('luaparse');
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require('fengari');

const WOWAI = process.env.WOWAI_DIR || 'C:/Program Files (x86)/World of Warcraft/_forever_/Interface/AddOns/WoWAI';
const read = (...p) => fs.readFileSync(path.join(...p), 'utf8').replace(/^\uFEFF/, '');
const CORE = read(__dirname, '..', 'WoWAI_OpenMap', 'Core.lua');
const MAP = read(WOWAI, 'Map.lua');

const ROUTE = `{ epoch = "e", version = 1, layers = { { name = "walk", title = "Walk", ordered = true, loop = false, points = {
  { 1432, 50, 50, "Thelsamar", "poi" }, { 1426, 50, 50, "Kharanos", "npc" }, { 1432, 20, 20, "Back", "quest" } } } } }`;

// before: Lua run after WoW AI loads and before ours does.
function start({ before = '', map = MAP, open = true } = {}) {
  const L = lauxlib.luaL_newstate();
  lualib.luaL_openlibs(L);
  const run = (code, name = 'WoWAI') => {
    if (lauxlib.luaL_loadstring(L, to_luastring(code)) !== lua.LUA_OK) throw new Error(to_jsstring(lua.lua_tostring(L, -1)));
    lua.lua_pushstring(L, to_luastring(name));
    if (lua.lua_pcall(L, 1, 0, 0) !== lua.LUA_OK) throw new Error(to_jsstring(lua.lua_tostring(L, -1)));
  };
  const get = (expr) => {
    run(`RESULT = tostring(${expr})`);
    lua.lua_getglobal(L, to_luastring('RESULT'));
    const s = to_jsstring(lua.lua_tostring(L, -1));
    lua.lua_pop(L, 1);
    return s;
  };
  run(read(__dirname, 'stub.lua'));
  run(map);
  run('STUB.Fire("ADDON_LOADED", "WoWAI")');
  if (before) run(before);
  run(CORE, 'WoWAI_OpenMap');
  run('STUB.Fire("PLAYER_LOGIN")');
  run(`WoWAIMap.Sync(${ROUTE})`);
  if (open) run('WorldMapFrame:Show()');
  return { run, get };
}
const ours = (vm) => vm.get('Pins(2)');
const noErrors = (vm) => assert.equal(vm.get('table.concat(STUB.errors, "|")'), '');

test('Core.lua is valid Lua 5.1, the game\'s version', () => {
  luaparse.parse(CORE, { luaVersion: '5.1' });
});

test('a route across zones is drawn whole, above OpenMap\'s art, and WoW AI\'s own is hidden', () => {
  const vm = start();
  assert.equal(ours(vm), '500,350,1 -500,350,2 200,140,3');
  assert.equal(vm.get('Lines(2)'), '2');
  assert.equal(vm.get('Overlay(1).shown'), 'false');
  assert.equal(vm.get('Overlay(2).level'), '2085');
  noErrors(vm);
});

test('a loop closes', () => {
  const vm = start();
  vm.run('WoWAIMapDB.map.layers[1].loop = true; WoWAIMap.Refresh()');
  assert.equal(vm.get('Lines(2)'), '3');
});

test('the map underneath changing (WoW AI\'s own hook) moves the pins and leaves its overlay hidden', () => {
  const vm = start();
  vm.run('STUB.map = 1426; WorldMapFrame:OnMapChanged()');
  assert.equal(ours(vm), '1500,350,1 500,350,2 1200,140,3');
  assert.equal(vm.get('Overlay(1).shown'), 'false');
});

test('zooming redraws the pins at the same screen size', () => {
  const vm = start();
  vm.run('STUB.scale = 4; STUB.Frame()');
  assert.equal(vm.get('Overlay(2).children[1].scale'), '0.25');
  assert.equal(ours(vm), '500,350,1 -500,350,2 200,140,3');
});

test('OpenMap switching the map underneath leaves no frame with pins at the last map\'s scale', () => {
  const vm = start();
  // As OpenMap's Switch does, all in one frame: the new map first, then its scale. No OnUpdate runs.
  vm.run('STUB.map = 1426; WorldMapFrame:OnMapChanged(); STUB.scale = 8; WorldMapFrame:OnCanvasScaleChanged()');
  assert.equal(vm.get('Overlay(2).children[1].scale'), '0.125');
  assert.equal(vm.get('Overlay(2).regions[1].thickness'), '0.3125');
  assert.equal(ours(vm), '1500,350,1 500,350,2 1200,140,3');
  noErrors(vm);
});

test('a route arriving while the map is open, hide and show, and a pin click', () => {
  const vm = start();
  vm.run('SlashCmdList.WOWAIMAP("hide walk")');
  assert.equal(ours(vm), '');
  vm.run('SlashCmdList.WOWAIMAP("show walk")');
  assert.notEqual(ours(vm), '');
  vm.run('local b = Overlay(2).children[2]; b.scripts.OnEnter(b); b.scripts.OnClick(b)');
  assert.equal(vm.get('WoWAIMapDB.nav.index'), '2');
  assert.equal(vm.get('Overlay(2).children[2].level - Overlay(2).level'), '20'); // the current stop on top
  vm.run(`local m = ${ROUTE}; m.version = 2; m.layers[1].points[3] = nil; WoWAIMap.Sync(m)`);
  assert.equal(ours(vm), '500,350,1 -500,350,2');
  noErrors(vm);
});

test('on Blizzard\'s map WoW AI draws by itself, and ours comes back with OpenMap\'s', () => {
  const vm = start();
  vm.run('OM.stitched = false; OM.cb.OpenMap_StitchedChanged("OpenMap_StitchedChanged", false)');
  assert.equal(ours(vm), '');
  assert.equal(vm.get('Pins(1)'), '500,350,1 200,140,3');
  vm.run('OM.stitched = true; OM.cb.OpenMap_StitchedChanged("OpenMap_StitchedChanged", true)');
  assert.equal(vm.get('Pins(1)'), '');
  assert.equal(ours(vm), '500,350,1 -500,350,2 200,140,3');
});

test('opened in combat: no frame level is touched until it ends', () => {
  const vm = start({ open: false });
  vm.run('STUB.combat = true');
  // (WoW AI 0.6.0 sets its own pins\' levels in combat; only ours are judged here)
  vm.run('local m = getmetatable(WorldMapFrame).__index; local set = m.SetFrameLevel; m.SetFrameLevel = function(self, l) if STUB.combat and self.parent == Overlay(1) then return end return set(self, l) end');
  vm.run('WorldMapFrame:Show()');
  noErrors(vm);
  assert.notEqual(vm.get('Overlay(2).level'), '2085');
  vm.run('STUB.combat = false; STUB.Fire("PLAYER_REGEN_ENABLED"); STUB.RunTimers()');
  assert.equal(vm.get('Overlay(2).level'), '2085');
  noErrors(vm);
});

test('takes over from a WoW AI that draws above OpenMap\'s art itself (0.6.1 on), in and out of combat', () => {
  const raising = MAP.replace('function M.Refresh()', 'function M.Refresh()\n\tif overlay and OpenMapAPI and not InCombatLockdown() then overlay:SetFrameLevel(OpenMapAPI.ArtTopLevel() + 2) end');
  assert.notEqual(raising, MAP);
  const vm = start({ map: raising });
  assert.equal(vm.get('Overlay(1).level'), '2085'); // it did raise itself
  const mine = (when) => {
    assert.equal(vm.get('Overlay(1).shown'), 'false', when);
    assert.equal(ours(vm), '500,350,1 -500,350,2 200,140,3', when);
  };
  mine('opened');
  vm.run('WorldMapFrame:OnMapChanged()');
  mine('its own hook drew again');
  vm.run('SlashCmdList.WOWAIOPENMAP("")');
  assert.match(vm.get('STUB.prints[#STUB.prints - 2]'), /on\. OpenMap's map in use: yes/);
  vm.run(FIGHT);
  assert.equal(vm.get('Pins(3)'), '600,160,1 -1400,160,2 0,-260,3');
  vm.run('STUB.Fight(false)');
  mine('after the fight');
  noErrors(vm);
});

test('a changed WoW AI or OpenMap: said, and nothing replaced', () => {
  for (const before of ['OpenMapAPI.major = 2', 'OpenMapAPI.WorldFromMap = nil', 'WoWAIMap.Navigate = nil']) {
    const vm = start({ before: `${before}; WAS = WoWAIMap.Refresh`, open: false });
    assert.equal(vm.get('WoWAIMap.Refresh == WAS'), 'true');
    assert.match(vm.get('table.concat(STUB.prints, "|")'), /not active/);
  }
});

test('an error while drawing is reported once and gives the map back to WoW AI', () => {
  const vm = start({ before: 'WAS = WoWAIMap.Refresh', open: false });
  vm.run('OpenMapAPI.WorldFromMap = function() error("boom") end; WorldMapFrame:Show(); WorldMapFrame:OnMapChanged()');
  assert.equal(vm.get('#STUB.errors'), '1');
  assert.equal(vm.get('WoWAIMap.Refresh == WAS'), 'true');
  assert.equal(vm.get('Overlay(1).shown'), 'true');
});

test('/aiopenmap says how things are, on and off', () => {
  const vm = start();
  vm.run('SlashCmdList.WOWAIOPENMAP("")');
  assert.match(vm.get('STUB.prints[#STUB.prints - 1]'), /3 pin\(s\), 2 line\(s\)\. Levels: art 2083, ours 2085, WoW AI's (2000|2085)/);
  assert.match(vm.get('STUB.prints[#STUB.prints]'), /in combat: 0 pin/);
});

// The map at scale 2, scrolled to (.4, .6) of Loch Modan: OpenMap's GetView says .24, .36 at zoom 25.
const FIGHT = 'STUB.scale = 2; STUB.Frame(); STUB.Fight(true)';

test('in combat the route moves to a layer over OpenMap\'s own view, at the same place on screen', () => {
  const vm = start();
  vm.run(FIGHT);
  // On the canvas pin 1 is at 500,350: from the view's middle (400,300 px) that's (500 - 400) * 2, (350 - 420) * 2.
  assert.equal(vm.get('Pins(3)'), '600,160,1 -1400,160,2 0,-260,3');
  assert.equal(vm.get('Lines(3)'), '2');
  assert.equal(ours(vm), '');
  assert.equal(vm.get('Overlay(3).parent.strata .. Overlay(3).parent.level'), 'HIGH9400');
  assert.equal(vm.get('Overlay(3).children[1].level'), '9421'); // the stop navigated to
  assert.equal(vm.get('Overlay(3).children[2].level'), '9411');
  noErrors(vm);
});

test('in combat it follows a drag, a zoom, a pin click and a resize', () => {
  const vm = start();
  vm.run(FIGHT);
  vm.run('OM.u = 0.25; OM.v = 0.35; STUB.Frame()');
  assert.equal(vm.get('Pins(3)'), '400,300,1 -1600,300,2 -200,-120,3');
  vm.run('OM.zoom = 50; STUB.Frame()');
  assert.equal(vm.get('Pins(3)'), '400,300,1 -3600,300,2 -800,-540,3');
  assert.equal(vm.get('Overlay(3).children[1].scale'), '1.0'); // the same size at any zoom
  vm.run('WorldMapFrame.ScrollContainer:SetSize(1000, 600); STUB.Frame()');
  assert.match(vm.get('Pins(3)'), /^500,300,1 /);
  vm.run('local b = Overlay(3).children[2]; b.scripts.OnClick(b)');
  assert.equal(vm.get('WoWAIMapDB.nav.index'), '2');
  assert.equal(vm.get('Overlay(3).children[2].level'), '9421');
  noErrors(vm);
});

test('the fight over, the route is back on the map; closing the map in one is fine too', () => {
  const vm = start();
  vm.run(FIGHT + '; STUB.Fight(false)');
  assert.equal(ours(vm), '500,350,1 -500,350,2 200,140,3');
  assert.equal(vm.get('Pins(3)'), '');
  vm.run('STUB.Fight(true); WorldMapFrame:Hide(); STUB.Fight(false); WorldMapFrame:Show(); STUB.Frame()');
  assert.equal(ours(vm), '500,350,1 -500,350,2 200,140,3');
  assert.equal(vm.get('Overlay(2).level'), '2085');
  noErrors(vm);
});

test('combat without OpenMap\'s own view, and the controller view, leave the map\'s layer in use', () => {
  const vm = start();
  vm.run('STUB.combat = true; STUB.Frame()');
  assert.notEqual(ours(vm), '');
  vm.run('STUB.combat = false; OM.showing = "pad"; WorldMapFrame:GetCanvas():SetAlpha(0); STUB.Frame()');
  assert.equal(vm.get('Pins(3)'), '');
  noErrors(vm);
});

test('an error in combat gives up only the combat layer', () => {
  const vm = start();
  vm.run('OpenMapAPI.GetView = function() error("boom") end; ' + FIGHT + '; STUB.Frame(); STUB.Frame()');
  assert.equal(vm.get('#STUB.errors'), '1');
  vm.run('STUB.Fight(false)');
  assert.equal(ours(vm), '500,350,1 -500,350,2 200,140,3');
  vm.run('SlashCmdList.WOWAIOPENMAP("")');
  assert.match(vm.get('STUB.prints[#STUB.prints]'), /in combat: .*boom/);
});
